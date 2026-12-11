# drm_hwcomposer (AOSP external/drm_hwcomposer) as an AIDL composer3 service, built with the
# NDK outside AOSP for munch: minigbm buffers (BufferInfoMinigbm, stable-c IMapper import),
# no libui / libbase /
# HIDL. C libraries (libcutils, liblog, libsync, libbinder_ndk, libhardware) are linked
# against copies pulled from the phone (devlibs/); C++ ones are not used across the ABI.
project('munch-hwc3', ['c', 'cpp'], default_options : ['cpp_std=gnu++20', 'buildtype=release', 'cpp_rtti=false', 'b_ndebug=true'])

top = '@ACK@/gfx'
hwc = top / 'drm_hwcomposer'
aosp = top / 'aosp'

incs = include_directories(
  hwc,
  'shim',
  top / 'aidl-gen/include',
  aosp / 'interfaces/common/support/include',
  aosp / 'interfaces/graphics/mapper/stable-c/include',
  aosp / 'native/libs/binder/ndk/include_platform',
  aosp / 'native/libs/binder/ndk/include_cpp',
  aosp / 'native/libs/binder/ndk/include_ndk',
  aosp / 'native/libs/nativebase/include',
  aosp / 'native/libs/arect/include',
  aosp / 'native/libs/nativewindow/include',
  aosp / 'core/libcutils/include',
  aosp / 'core/libutils/include',
  aosp / 'core/libsync/include',
  aosp / 'core/libsystem/include',
  aosp / 'libbase/include',
  aosp / 'logging/liblog/include',
  aosp / 'libhardware/include',
  top / 'sysroot/include',
  top / 'sysroot/include/libdrm',
)

srcs = []
foreach f : [
  'bufferinfo/BufferInfoGetter.cpp',
  'bufferinfo/legacy/BufferInfoMinigbm.cpp',
  'compositor/DrmKmsPlan.cpp', 'compositor/FlatteningController.cpp',
  'drm/DrmAtomicStateManager.cpp', 'drm/DrmConnector.cpp', 'drm/DrmCrtc.cpp',
  'drm/DrmDevice.cpp', 'drm/DrmDisplayPipeline.cpp', 'drm/DrmEncoder.cpp',
  'drm/DrmFbImporter.cpp', 'drm/DrmHwc.cpp', 'drm/DrmMode.cpp', 'drm/DrmPlane.cpp',
  'drm/DrmProperty.cpp', 'drm/ResourceManager.cpp', 'drm/UEventListener.cpp',
  'drm/VSyncWorker.cpp',
  'backend/Backend.cpp', 'backend/BackendClient.cpp', 'backend/BackendManager.cpp',
  'hwc2_device/DrmHwcTwo.cpp', 'hwc2_device/HwcDisplay.cpp',
  'hwc2_device/HwcDisplayConfigs.cpp', 'hwc2_device/HwcLayer.cpp',
  'hwc2_device/hwc2_device.cpp',
  'utils/LibdisplayEdidWrapper.cpp', 'utils/fd.cpp', 'utils/properties.cpp',
  'utils/StableCMapper.cpp',
  'hwc3/Composer.cpp', 'hwc3/ComposerClient.cpp', 'hwc3/DrmHwcThree.cpp',
  'hwc3/Utils.cpp', 'hwc3/service.cpp',
]
  srcs += hwc / f
endforeach
srcs += aosp / 'interfaces/common/support/NativeHandle.cpp'
srcs += run_command('find', top / 'aidl-gen/src', '-name', '*.cpp', check : true).stdout().strip().split('\n')

devlibs = top / 'devlibs'
link = [
  devlibs / 'libcutils.so', devlibs / 'libhardware.so', '-llog', '-ldl',
  devlibs / 'stub/libbinder_ndk.so', devlibs / 'stub/libsync.so',
  top / 'sysroot/lib/libdrm.a',
  '-Wl,--allow-shlib-undefined',
]

executable('android.hardware.composer.hwc3-service.drm', srcs,
  include_directories : incs,
  cpp_args : ['-DANDROID', '-DHAL_COLOR_MODE_DISPLAY_BT2020=13', '-DHWC2_INCLUDE_STRINGIFICATION', '-DHWC2_USE_CPP11', '-DLOG_TAG="drmhwc"',
              '-Wno-unused-parameter', '-Wno-deprecated-declarations'],
  link_args : link,
  install : true, install_dir : 'bin/hw')
