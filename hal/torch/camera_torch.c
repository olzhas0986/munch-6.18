/*
 * A camera HAL module that is only a flashlight, in place of CamX (camera.qcom.so), which
 * needs the downstream camera driver. It reports one back camera with a flash unit so that
 * the framework offers the torch, drives the LED of leds-qcom-flash, and refuses to open
 * the camera.
 */
#define LOG_TAG "camera.torch"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <string.h>
#include <unistd.h>

#include <android/log.h>
#include <hardware/camera_common.h>
#include <system/camera_metadata.h>

#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

#define LED "/sys/class/leds/white:torch/brightness"
#define LEVEL "255"
#define W 640
#define H 480

static const camera_module_callbacks_t *callbacks;
static camera_metadata_t *metadata;
static pthread_once_t once = PTHREAD_ONCE_INIT;

static void add(uint32_t tag, const void *data, size_t count)
{
	if (add_camera_metadata_entry(metadata, tag, data, count))
		ALOGE("cannot add tag 0x%x", tag);
}

#define ADD(tag, type, ...)                                        \
	do {                                                       \
		const type v[] = { __VA_ARGS__ };                  \
		add(tag, v, sizeof(v) / sizeof(v[0]));             \
	} while (0)

static void build_metadata(void)
{
	metadata = allocate_camera_metadata(32, 1024);
	if (!metadata)
		return;

	ADD(ANDROID_FLASH_INFO_AVAILABLE, uint8_t, ANDROID_FLASH_INFO_AVAILABLE_TRUE);
	ADD(ANDROID_LENS_FACING, uint8_t, ANDROID_LENS_FACING_BACK);
	ADD(ANDROID_SENSOR_ORIENTATION, int32_t, 90);
	ADD(ANDROID_INFO_SUPPORTED_HARDWARE_LEVEL, uint8_t,
	    ANDROID_INFO_SUPPORTED_HARDWARE_LEVEL_LIMITED);
	ADD(ANDROID_REQUEST_AVAILABLE_CAPABILITIES, uint8_t,
	    ANDROID_REQUEST_AVAILABLE_CAPABILITIES_BACKWARD_COMPATIBLE);
	/* The framework expects a minimal stream description of any camera. */
	ADD(ANDROID_SENSOR_INFO_ACTIVE_ARRAY_SIZE, int32_t, 0, 0, W, H);
	ADD(ANDROID_SENSOR_INFO_PIXEL_ARRAY_SIZE, int32_t, W, H);
	ADD(ANDROID_CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES, int32_t, 30, 30);
	ADD(ANDROID_SCALER_AVAILABLE_STREAM_CONFIGURATIONS, int32_t,
	    HAL_PIXEL_FORMAT_BLOB, W, H, 0,
	    HAL_PIXEL_FORMAT_IMPLEMENTATION_DEFINED, W, H, 0,
	    HAL_PIXEL_FORMAT_YCbCr_420_888, W, H, 0);
	ADD(ANDROID_SCALER_AVAILABLE_MIN_FRAME_DURATIONS, int64_t,
	    HAL_PIXEL_FORMAT_BLOB, W, H, 33333333,
	    HAL_PIXEL_FORMAT_IMPLEMENTATION_DEFINED, W, H, 33333333,
	    HAL_PIXEL_FORMAT_YCbCr_420_888, W, H, 33333333);
	ADD(ANDROID_SCALER_AVAILABLE_STALL_DURATIONS, int64_t,
	    HAL_PIXEL_FORMAT_BLOB, W, H, 33333333);
}

static int set_led(const char *value)
{
	int fd = open(LED, O_WRONLY | O_CLOEXEC);
	ssize_t n;
	int err;

	if (fd < 0) {
		err = errno;
		ALOGE("open %s: %s", LED, strerror(err));
		return -err;
	}
	n = write(fd, value, strlen(value));
	err = n < 0 ? errno : 0;
	close(fd);
	if (err)
		ALOGE("write %s: %s", LED, strerror(err));
	return -err;
}

static int get_number_of_cameras(void)
{
	return 1;
}

static int get_camera_info(int id, struct camera_info *info)
{
	if (id != 0)
		return -EINVAL;
	pthread_once(&once, build_metadata);
	if (!metadata)
		return -ENOMEM;
	memset(info, 0, sizeof(*info));
	info->facing = CAMERA_FACING_BACK;
	info->orientation = 90;
	info->device_version = CAMERA_DEVICE_API_VERSION_3_5;
	info->static_camera_characteristics = metadata;
	info->resource_cost = 100;
	return 0;
}

static int set_callbacks(const camera_module_callbacks_t *cb)
{
	callbacks = cb;
	return 0;
}

static void get_vendor_tag_ops(vendor_tag_ops_t *ops)
{
	memset(ops, 0, sizeof(*ops));
}

static int set_torch_mode(const char *id, bool enabled)
{
	int ret;

	if (!id || strcmp(id, "0"))
		return -EINVAL;
	ret = set_led(enabled ? LEVEL : "0");
	ALOGI("torch %s: %d", enabled ? "on" : "off", ret);
	if (!ret && callbacks)
		callbacks->torch_mode_status_change(callbacks, id,
			enabled ? TORCH_MODE_STATUS_AVAILABLE_ON :
				  TORCH_MODE_STATUS_AVAILABLE_OFF);
	return ret;
}

static int init(void)
{
	ALOGI("flashlight only camera module");
	return 0;
}

static int open_device(const struct hw_module_t *module, const char *id,
		       struct hw_device_t **device)
{
	(void)module;
	(void)device;
	ALOGI("camera %s cannot be opened", id);
	return -ENODEV;
}

static struct hw_module_methods_t methods = {
	.open = open_device,
};

__attribute__((visibility("default"))) camera_module_t HAL_MODULE_INFO_SYM = {
	.common = {
		.tag = HARDWARE_MODULE_TAG,
		.module_api_version = CAMERA_MODULE_API_VERSION_2_4,
		.hal_api_version = HARDWARE_HAL_API_VERSION,
		.id = CAMERA_HARDWARE_MODULE_ID,
		.name = "Flashlight only camera module",
		.author = "munch port",
		.methods = &methods,
	},
	.get_number_of_cameras = get_number_of_cameras,
	.get_camera_info = get_camera_info,
	.set_callbacks = set_callbacks,
	.get_vendor_tag_ops = get_vendor_tag_ops,
	.set_torch_mode = set_torch_mode,
	.init = init,
};
