/*
 * Audio HAL (legacy audio_hw_device, version 2.0) for the mainline sound card of the Xiaomi
 * POCO F4 over tinyalsa, in place of QTI's audio.primary.kona. The speakers play through
 * MultiMedia1 into tertiary MI2S (the kernel runs the speaker protection of the DSP with
 * them), the bottom microphone is captured through MultiMedia2. 48 kHz, 16 bits; volume,
 * resampling and mixing are the framework's. The controls are those of the UCM profile of
 * the 7.4 project (~/mainline/rootfs/overlay/usr/share/alsa/ucm2/Xiaomi/munch).
 */
#define LOG_TAG "audio.munch"

#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <android/log.h>
#include <sys/system_properties.h>
#include <hardware/audio.h>
#include <hardware/hardware.h>
#include <system/audio.h>
#include <tinyalsa/asoundlib.h>

#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)
#define ARRAY(a) (sizeof(a) / sizeof((a)[0]))

#define CARD_NAME "POCO F4"
#define RATE 48000
#define OUT_DEVICE 0	/* MultiMedia1 */
#define IN_DEVICE 1	/* MultiMedia2 */
#define VOICE_DEVICE 5	/* CS-Voice, no data passes the CPU */
#define VOICE_RATE 8000
#define VOICE_PERIOD 1024
#define OUT_PERIOD 960	/* 20 ms */
#define IN_PERIOD 960
#define PERIODS 4

struct control {
	const char *name;
	const char *value;	/* enum string, or a number */
};

static const struct control speaker_on[] = {
	{ "TERT_MI2S_RX Audio Mixer MultiMedia1", "1" },
};
static const struct control speaker_off[] = {
	{ "TERT_MI2S_RX Audio Mixer MultiMedia1", "0" },
};
static const struct control mic_on[] = {
	{ "MultiMedia2 Mixer TX_CODEC_DMA_TX_3", "1" },
	{ "ADC1_MIXER Switch", "1" },
	{ "ADC1 Switch", "1" },
	{ "TX0 MODE", "ADC_NORMAL" },
	{ "ADC1 Volume", "12" },
	{ "TX_DEC0 Volume", "102" },
	{ "TX DEC0 MUX", "SWR_MIC" },
	{ "TX SMIC MUX0", "ADC0" },
	{ "TX_AIF1_CAP Mixer DEC0", "1" },
};
static const struct control mic_off[] = {
	{ "TX_AIF1_CAP Mixer DEC0", "0" },
	{ "ADC1_MIXER Switch", "0" },
	{ "ADC1 Switch", "0" },
	{ "TX0 MODE", "ADC_INVALID" },
	{ "MultiMedia2 Mixer TX_CODEC_DMA_TX_3", "0" },
};

struct dev {
	struct audio_hw_device device;	/* first */
	bool mic_mute;
	pthread_mutex_t voice_lock;
	struct pcm *voice_rx, *voice_tx;
	int voice_card;
	audio_devices_t voice_out;
};

/* A call keeps the microphone on when a recording stream stops. */
static bool in_call;

/* The card number depends on the probe order (snd-aloop is also there). */
static int find_card(void)
{
	for (int card = 0; card < 8; card++) {
		struct mixer *m = mixer_open(card);
		bool ours;

		if (!m)
			continue;
		ours = strstr(mixer_get_name(m), CARD_NAME) != NULL;
		mixer_close(m);
		if (ours)
			return card;
	}
	return -1;
}

static void apply(int card, const struct control *c, size_t n)
{
	struct mixer *m = mixer_open(card);

	if (!m) {
		ALOGE("cannot open the mixer of card %d", card);
		return;
	}
	for (size_t i = 0; i < n; i++) {
		struct mixer_ctl *ctl = mixer_get_ctl_by_name(m, c[i].name);
		char *end;
		long v = strtol(c[i].value, &end, 10);
		int ret = -ENOENT;

		if (ctl && *end)
			ret = mixer_ctl_set_enum_by_string(ctl, c[i].value);
		else if (ctl)
			for (unsigned int j = 0; j < mixer_ctl_get_num_values(ctl); j++)
				ret = mixer_ctl_set_value(ctl, j, v);
		if (ret)
			ALOGE("control '%s' = %s: %d", c[i].name, c[i].value, ret);
	}
	mixer_close(m);
}

static int64_t frames_to_us(size_t frames)
{
	return (int64_t)frames * 1000000 / RATE;
}

/* ------------------------------------------------------------------ call */

/*
 * The voice of a call goes between the modem and the ADSP. The host only routes the voice
 * services to the speaker and the microphone and keeps the two directions of CS-Voice open.
 */
static const struct control voice_on[] = {
	{ "TERT_MI2S_RX Voice Mixer CS-Voice", "1" },
	{ "ADC1_MIXER Switch", "1" },
	{ "ADC1 Switch", "1" },
	{ "TX0 MODE", "ADC_NORMAL" },
	{ "ADC1 Volume", "12" },
	{ "TX_DEC0 Volume", "102" },
	{ "TX DEC0 MUX", "SWR_MIC" },
	{ "TX SMIC MUX0", "ADC0" },
	{ "TX_AIF1_CAP Mixer DEC0", "1" },
	{ "CS-Voice Capture Mixer TX_CODEC_DMA_TX_3", "1" },
};
static const struct control voice_off[] = {
	{ "CS-Voice Capture Mixer TX_CODEC_DMA_TX_3", "0" },
	{ "TERT_MI2S_RX Voice Mixer CS-Voice", "0" },
	{ "TX_AIF1_CAP Mixer DEC0", "0" },
	{ "ADC1_MIXER Switch", "0" },
	{ "ADC1 Switch", "0" },
	{ "TX0 MODE", "ADC_INVALID" },
};

static struct pcm *voice_open(int card, unsigned int flags)
{
	struct pcm_config config = {
		.channels = 1,
		.rate = VOICE_RATE,
		.period_size = VOICE_PERIOD,
		.period_count = 2,
		.format = PCM_FORMAT_S16_LE,
	};
	struct pcm *pcm = pcm_open(card, VOICE_DEVICE, flags, &config);
	const char *dir = flags & PCM_IN ? "uplink" : "downlink";

	if (pcm && pcm_is_ready(pcm) && !pcm_prepare(pcm))
		return pcm;
	ALOGE("voice %s: %s", dir, pcm ? pcm_get_error(pcm) : "no memory");
	if (pcm)
		pcm_close(pcm);
	return NULL;
}

/* both with voice_lock held */
static void voice_stop(struct dev *dev)
{
	if (!in_call)
		return;
	if (dev->voice_tx)
		pcm_close(dev->voice_tx);
	if (dev->voice_rx)
		pcm_close(dev->voice_rx);
	dev->voice_tx = dev->voice_rx = NULL;
	apply(dev->voice_card, voice_off, ARRAY(voice_off));
	in_call = false;
	ALOGI("call audio off");
}

static void voice_start(struct dev *dev)
{
	char on[PROP_VALUE_MAX] = "";

	if (in_call)
		return;
	/* the voice path takes the modem down for now: only on request */
	__system_property_get("vendor.munch.voice", on);
	if (strcmp(on, "1")) {
		ALOGI("call audio off by vendor.munch.voice");
		return;
	}
	dev->voice_card = find_card();
	if (dev->voice_card < 0) {
		ALOGE("no sound card '%s'", CARD_NAME);
		return;
	}
	in_call = true;
	apply(dev->voice_card, voice_on, ARRAY(voice_on));
	dev->voice_rx = voice_open(dev->voice_card, PCM_OUT);
	dev->voice_tx = voice_open(dev->voice_card, PCM_IN);
	ALOGI("call audio on: downlink %s, uplink %s, device 0x%x",
	      dev->voice_rx ? "up" : "FAILED", dev->voice_tx ? "up" : "FAILED",
	      dev->voice_out);
}

/* ---------------------------------------------------------------- output */

struct out {
	struct audio_stream_out stream;	/* first */
	pthread_mutex_t lock;
	struct pcm *pcm;
	int card;
	uint64_t written;		/* since the stream was opened */
	audio_devices_t device;
	struct dev *dev;
};

static void out_close_pcm(struct out *out)
{
	if (!out->pcm)
		return;
	pcm_close(out->pcm);
	out->pcm = NULL;
	apply(out->card, speaker_off, ARRAY(speaker_off));
	ALOGI("output standby");
}

static int out_open_pcm(struct out *out)
{
	struct pcm_config config = {
		.channels = 2,
		.rate = RATE,
		.period_size = OUT_PERIOD,
		.period_count = PERIODS,
		.format = PCM_FORMAT_S16_LE,
	};

	out->card = find_card();
	if (out->card < 0) {
		ALOGE("no sound card '%s'", CARD_NAME);
		return -ENODEV;
	}
	apply(out->card, speaker_on, ARRAY(speaker_on));
	out->pcm = pcm_open(out->card, OUT_DEVICE, PCM_OUT | PCM_MONOTONIC, &config);
	if (!out->pcm || !pcm_is_ready(out->pcm)) {
		ALOGE("output pcm: %s", out->pcm ? pcm_get_error(out->pcm) : "no memory");
		if (out->pcm)
			pcm_close(out->pcm);
		out->pcm = NULL;
		apply(out->card, speaker_off, ARRAY(speaker_off));
		return -EIO;
	}
	ALOGI("output on card %d", out->card);
	return 0;
}

static ssize_t out_write(struct audio_stream_out *stream, const void *buffer, size_t bytes)
{
	struct out *out = (struct out *)stream;
	size_t frames = bytes / 4;
	int ret;

	pthread_mutex_lock(&out->lock);
	ret = out->pcm ? 0 : out_open_pcm(out);
	if (!ret) {
		int n = pcm_write(out->pcm, buffer, bytes);

		if (n) {
			ALOGE("write: %d %s", n, pcm_get_error(out->pcm));
			out_close_pcm(out);
			ret = n;
		}
	}
	out->written += frames;
	pthread_mutex_unlock(&out->lock);
	/* Keep the pace of the stream when there is nothing to play on. */
	if (ret)
		usleep(frames_to_us(frames));
	return bytes;
}

static int out_get_presentation_position(const struct audio_stream_out *stream,
					 uint64_t *frames, struct timespec *ts)
{
	struct out *out = (struct out *)stream;
	unsigned int avail;
	int ret = -ENODATA;

	pthread_mutex_lock(&out->lock);
	if (out->pcm && !pcm_get_htimestamp(out->pcm, &avail, ts)) {
		int64_t queued = (int64_t)OUT_PERIOD * PERIODS - avail;

		if (queued >= 0 && out->written >= (uint64_t)queued) {
			*frames = out->written - queued;
			ret = 0;
		}
	}
	pthread_mutex_unlock(&out->lock);
	return ret;
}

static int out_get_render_position(const struct audio_stream_out *stream, uint32_t *dsp_frames)
{
	uint64_t frames;
	struct timespec ts;
	int ret = out_get_presentation_position(stream, &frames, &ts);

	if (!ret)
		*dsp_frames = frames;
	return ret;
}

static int out_standby(struct audio_stream *stream)
{
	struct out *out = (struct out *)stream;

	pthread_mutex_lock(&out->lock);
	out_close_pcm(out);
	pthread_mutex_unlock(&out->lock);
	return 0;
}

static uint32_t get_rate(const struct audio_stream *s) { (void)s; return RATE; }
static int set_rate(struct audio_stream *s, uint32_t r) { (void)s; return r == RATE ? 0 : -EINVAL; }
static audio_format_t get_format(const struct audio_stream *s) { (void)s; return AUDIO_FORMAT_PCM_16_BIT; }
static int set_format(struct audio_stream *s, audio_format_t f) { (void)s; return f == AUDIO_FORMAT_PCM_16_BIT ? 0 : -EINVAL; }
static size_t out_get_buffer_size(const struct audio_stream *s) { (void)s; return OUT_PERIOD * 4; }
static audio_channel_mask_t out_get_channels(const struct audio_stream *s) { (void)s; return AUDIO_CHANNEL_OUT_STEREO; }
static int stream_dump(const struct audio_stream *s, int fd) { (void)s; (void)fd; return 0; }
static int stream_set_parameters(struct audio_stream *s, const char *kv) { (void)s; (void)kv; return 0; }
static char *stream_get_parameters(const struct audio_stream *s, const char *keys) { (void)s; (void)keys; return strdup(""); }
static int stream_effect(const struct audio_stream *s, effect_handle_t e) { (void)s; (void)e; return 0; }
static audio_devices_t out_get_device(const struct audio_stream *s) { return ((const struct out *)s)->device; }
static int out_set_device(struct audio_stream *s, audio_devices_t d) { ((struct out *)s)->device = d; return 0; }

static int out_set_parameters(struct audio_stream *s, const char *kv)
{
	const char *r = strstr(kv, "routing=");

	if (r) {
		struct out *out = (struct out *)s;
		audio_devices_t d = strtoul(r + 8, NULL, 10);

		if (d) {
			out->device = d;
			if (out->dev)
				out->dev->voice_out = d;
			ALOGI("routing 0x%x%s", d, in_call ? " (in call)" : "");
		}
	}
	return 0;
}
static uint32_t out_get_latency(const struct audio_stream_out *s) { (void)s; return OUT_PERIOD * PERIODS * 1000 / RATE; }
static int out_set_volume(struct audio_stream_out *s, float l, float r) { (void)s; (void)l; (void)r; return -ENOSYS; }
static int out_next_write(const struct audio_stream_out *s, int64_t *t) { (void)s; (void)t; return -ENOSYS; }

/* ----------------------------------------------------------------- input */

struct in {
	struct audio_stream_in stream;	/* first */
	pthread_mutex_t lock;
	struct pcm *pcm;
	int card;
	bool muted_by_device;
	struct dev *dev;
	audio_devices_t device;
};

static void in_close_pcm(struct in *in)
{
	if (!in->pcm)
		return;
	pcm_close(in->pcm);
	in->pcm = NULL;
	if (!in_call)
		apply(in->card, mic_off, ARRAY(mic_off));
	ALOGI("input standby");
}

static int in_open_pcm(struct in *in)
{
	struct pcm_config config = {
		.channels = 1,
		.rate = RATE,
		.period_size = IN_PERIOD,
		.period_count = PERIODS,
		.format = PCM_FORMAT_S16_LE,
	};

	in->card = find_card();
	if (in->card < 0)
		return -ENODEV;
	apply(in->card, mic_on, ARRAY(mic_on));
	in->pcm = pcm_open(in->card, IN_DEVICE, PCM_IN | PCM_MONOTONIC, &config);
	if (!in->pcm || !pcm_is_ready(in->pcm)) {
		ALOGE("input pcm: %s", in->pcm ? pcm_get_error(in->pcm) : "no memory");
		if (in->pcm)
			pcm_close(in->pcm);
		in->pcm = NULL;
		apply(in->card, mic_off, ARRAY(mic_off));
		return -EIO;
	}
	ALOGI("input on card %d", in->card);
	return 0;
}

static ssize_t in_read(struct audio_stream_in *stream, void *buffer, size_t bytes)
{
	struct in *in = (struct in *)stream;
	size_t frames = bytes / 2;
	int ret;

	pthread_mutex_lock(&in->lock);
	ret = in->pcm ? 0 : in_open_pcm(in);
	if (!ret) {
		int n = pcm_read(in->pcm, buffer, bytes);

		if (n) {
			ALOGE("read: %d %s", n, pcm_get_error(in->pcm));
			in_close_pcm(in);
			ret = n;
		}
	}
	pthread_mutex_unlock(&in->lock);
	if (ret) {
		usleep(frames_to_us(frames));
		memset(buffer, 0, bytes);
	} else if (in->dev->mic_mute) {
		memset(buffer, 0, bytes);
	}
	return bytes;
}

static int in_standby(struct audio_stream *stream)
{
	struct in *in = (struct in *)stream;

	pthread_mutex_lock(&in->lock);
	in_close_pcm(in);
	pthread_mutex_unlock(&in->lock);
	return 0;
}

static size_t in_get_buffer_size(const struct audio_stream *s) { (void)s; return IN_PERIOD * 2; }
static audio_channel_mask_t in_get_channels(const struct audio_stream *s) { (void)s; return AUDIO_CHANNEL_IN_MONO; }
static audio_devices_t in_get_device(const struct audio_stream *s) { return ((const struct in *)s)->device; }
static int in_set_device(struct audio_stream *s, audio_devices_t d) { ((struct in *)s)->device = d; return 0; }
static int in_set_gain(struct audio_stream_in *s, float g) { (void)s; (void)g; return 0; }
static uint32_t in_frames_lost(struct audio_stream_in *s) { (void)s; return 0; }

/* ---------------------------------------------------------------- device */

static int open_output_stream(struct audio_hw_device *device, audio_io_handle_t handle,
			      audio_devices_t devices, audio_output_flags_t flags,
			      struct audio_config *config, struct audio_stream_out **stream_out,
			      const char *address)
{
	struct out *out = calloc(1, sizeof(*out));
	struct audio_stream *s;

	(void)handle; (void)flags; (void)address;
	if (!out)
		return -ENOMEM;
	config->sample_rate = RATE;
	config->channel_mask = AUDIO_CHANNEL_OUT_STEREO;
	config->format = AUDIO_FORMAT_PCM_16_BIT;
	pthread_mutex_init(&out->lock, NULL);
	out->device = devices;
	out->dev = (struct dev *)device;
	s = &out->stream.common;
	s->get_sample_rate = get_rate;
	s->set_sample_rate = set_rate;
	s->get_buffer_size = out_get_buffer_size;
	s->get_channels = out_get_channels;
	s->get_format = get_format;
	s->set_format = set_format;
	s->standby = out_standby;
	s->dump = stream_dump;
	s->get_device = out_get_device;
	s->set_device = out_set_device;
	s->set_parameters = out_set_parameters;
	s->get_parameters = stream_get_parameters;
	s->add_audio_effect = stream_effect;
	s->remove_audio_effect = stream_effect;
	out->stream.get_latency = out_get_latency;
	out->stream.set_volume = out_set_volume;
	out->stream.write = out_write;
	out->stream.get_render_position = out_get_render_position;
	out->stream.get_next_write_timestamp = out_next_write;
	out->stream.get_presentation_position = out_get_presentation_position;
	*stream_out = &out->stream;
	return 0;
}

static void close_output_stream(struct audio_hw_device *device, struct audio_stream_out *stream)
{
	(void)device;
	out_standby(&stream->common);
	free(stream);
}

static bool in_config_ok(const struct audio_config *c)
{
	return c->sample_rate == RATE && c->channel_mask == AUDIO_CHANNEL_IN_MONO &&
	       c->format == AUDIO_FORMAT_PCM_16_BIT;
}

static int open_input_stream(struct audio_hw_device *device, audio_io_handle_t handle,
			     audio_devices_t devices, struct audio_config *config,
			     struct audio_stream_in **stream_in, audio_input_flags_t flags,
			     const char *address, audio_source_t source)
{
	struct in *in;
	struct audio_stream *s;

	(void)handle; (void)flags; (void)address; (void)source;
	*stream_in = NULL;
	if (!in_config_ok(config)) {
		/* Propose what we have: the framework opens again and converts. */
		config->sample_rate = RATE;
		config->channel_mask = AUDIO_CHANNEL_IN_MONO;
		config->format = AUDIO_FORMAT_PCM_16_BIT;
		return -EINVAL;
	}
	in = calloc(1, sizeof(*in));
	if (!in)
		return -ENOMEM;
	pthread_mutex_init(&in->lock, NULL);
	in->dev = (struct dev *)device;
	in->device = devices;
	s = &in->stream.common;
	s->get_sample_rate = get_rate;
	s->set_sample_rate = set_rate;
	s->get_buffer_size = in_get_buffer_size;
	s->get_channels = in_get_channels;
	s->get_format = get_format;
	s->set_format = set_format;
	s->standby = in_standby;
	s->dump = stream_dump;
	s->get_device = in_get_device;
	s->set_device = in_set_device;
	s->set_parameters = stream_set_parameters;
	s->get_parameters = stream_get_parameters;
	s->add_audio_effect = stream_effect;
	s->remove_audio_effect = stream_effect;
	in->stream.set_gain = in_set_gain;
	in->stream.read = in_read;
	in->stream.get_input_frames_lost = in_frames_lost;
	*stream_in = &in->stream;
	return 0;
}

static void close_input_stream(struct audio_hw_device *device, struct audio_stream_in *stream)
{
	(void)device;
	in_standby(&stream->common);
	free(stream);
}

static int init_check(const struct audio_hw_device *d) { (void)d; return 0; }
static int set_voice_volume(struct audio_hw_device *d, float v) { (void)d; (void)v; return 0; }
static int set_volume_nosys(struct audio_hw_device *d, float v) { (void)d; (void)v; return -ENOSYS; }
static int get_volume_nosys(struct audio_hw_device *d, float *v) { (void)d; (void)v; return -ENOSYS; }
static int set_mute_nosys(struct audio_hw_device *d, bool m) { (void)d; (void)m; return -ENOSYS; }
static int get_mute_nosys(struct audio_hw_device *d, bool *m) { (void)d; (void)m; return -ENOSYS; }
static int set_mode(struct audio_hw_device *d, audio_mode_t m)
{
	struct dev *dev = (struct dev *)d;

	ALOGI("mode %d", m);
	pthread_mutex_lock(&dev->voice_lock);
	if (m == AUDIO_MODE_IN_CALL)
		voice_start(dev);
	else
		voice_stop(dev);
	pthread_mutex_unlock(&dev->voice_lock);
	return 0;
}

static int set_mic_mute(struct audio_hw_device *d, bool m)
{
	struct dev *dev = (struct dev *)d;
	const struct control gain = { "TX_DEC0 Volume", m ? "0" : "102" };

	dev->mic_mute = m;
	pthread_mutex_lock(&dev->voice_lock);
	if (in_call)
		apply(dev->voice_card, &gain, 1);
	pthread_mutex_unlock(&dev->voice_lock);
	return 0;
}
static int get_mic_mute(const struct audio_hw_device *d, bool *m) { *m = ((const struct dev *)d)->mic_mute; return 0; }
static int dev_set_parameters(struct audio_hw_device *d, const char *kv) { (void)d; (void)kv; return 0; }
static char *dev_get_parameters(const struct audio_hw_device *d, const char *keys) { (void)d; (void)keys; return strdup(""); }
static int dev_dump(const struct audio_hw_device *d, int fd) { (void)d; (void)fd; return 0; }

static size_t get_input_buffer_size(const struct audio_hw_device *d, const struct audio_config *c)
{
	(void)d;
	return in_config_ok(c) ? IN_PERIOD * 2 : 0;
}

static int dev_close(struct hw_device_t *device)
{
	free(device);
	return 0;
}

static int dev_open(const hw_module_t *module, const char *name, hw_device_t **device)
{
	struct dev *dev;

	if (strcmp(name, AUDIO_HARDWARE_INTERFACE))
		return -EINVAL;
	dev = calloc(1, sizeof(*dev));
	if (!dev)
		return -ENOMEM;
	pthread_mutex_init(&dev->voice_lock, NULL);
	dev->voice_out = AUDIO_DEVICE_OUT_EARPIECE;
	dev->device.common.tag = HARDWARE_DEVICE_TAG;
	dev->device.common.version = AUDIO_DEVICE_API_VERSION_2_0;
	dev->device.common.module = (struct hw_module_t *)module;
	dev->device.common.close = dev_close;
	dev->device.init_check = init_check;
	dev->device.set_voice_volume = set_voice_volume;
	dev->device.set_master_volume = set_volume_nosys;
	dev->device.get_master_volume = get_volume_nosys;
	dev->device.set_master_mute = set_mute_nosys;
	dev->device.get_master_mute = get_mute_nosys;
	dev->device.set_mode = set_mode;
	dev->device.set_mic_mute = set_mic_mute;
	dev->device.get_mic_mute = get_mic_mute;
	dev->device.set_parameters = dev_set_parameters;
	dev->device.get_parameters = dev_get_parameters;
	dev->device.get_input_buffer_size = get_input_buffer_size;
	dev->device.open_output_stream = open_output_stream;
	dev->device.close_output_stream = close_output_stream;
	dev->device.open_input_stream = open_input_stream;
	dev->device.close_input_stream = close_input_stream;
	dev->device.dump = dev_dump;
	*device = &dev->device.common;
	ALOGI("opened");
	return 0;
}

static struct hw_module_methods_t methods = {
	.open = dev_open,
};

__attribute__((visibility("default"))) struct audio_module HAL_MODULE_INFO_SYM = {
	.common = {
		.tag = HARDWARE_MODULE_TAG,
		.module_api_version = AUDIO_MODULE_API_VERSION_0_1,
		.hal_api_version = HARDWARE_HAL_API_VERSION,
		.id = AUDIO_HARDWARE_MODULE_ID,
		.name = "POCO F4 tinyalsa audio HAL",
		.author = "munch port",
		.methods = &methods,
	},
};
