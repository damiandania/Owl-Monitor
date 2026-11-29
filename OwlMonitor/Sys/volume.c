#include "volume.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#define DM_MAX_CHANNELS 32
#define DM_RAMP_SECONDS 0.020   /* full-scale gain change takes this long */
#define DM_MAX_GAIN 4.0f

struct dm_vol {
    _Atomic float target;        /* linear gain to move to; written by any thread */
    float current;               /* the gain actually applied; audio thread only */
    float slope;                 /* largest change of `current` per frame */
    _Atomic uint32_t callbacks;
    _Atomic float peak;
    _Atomic float in_peak;
};

dm_vol *dm_vol_create(float gain, double sample_rate) {
    dm_vol *v = (dm_vol *)calloc(1, sizeof(dm_vol));
    if (v == NULL) return NULL;
    if (!(gain >= 0.0f)) gain = 0.0f;
    if (gain > DM_MAX_GAIN) gain = DM_MAX_GAIN;
    atomic_init(&v->target, gain);
    v->current = 0.0f;           /* fade in from silence */
    double rate = sample_rate > 1000.0 ? sample_rate : 48000.0;
    v->slope = (float)(1.0 / (DM_RAMP_SECONDS * rate));
    atomic_init(&v->callbacks, 0);
    atomic_init(&v->peak, 0.0f);
    atomic_init(&v->in_peak, 0.0f);
    return v;
}

void dm_vol_destroy(dm_vol *v) { free(v); }

void dm_vol_set_gain(dm_vol *v, float gain) {
    if (v == NULL) return;
    if (!(gain >= 0.0f)) gain = 0.0f;   /* also catches NaN */
    if (gain > DM_MAX_GAIN) gain = DM_MAX_GAIN;
    atomic_store_explicit(&v->target, gain, memory_order_relaxed);
}

uint32_t dm_vol_callbacks(const dm_vol *v) {
    return v ? atomic_load_explicit(&((dm_vol *)v)->callbacks, memory_order_relaxed) : 0;
}

float dm_vol_take_peak(dm_vol *v) {
    return v ? atomic_exchange_explicit(&v->peak, 0.0f, memory_order_relaxed) : 0.0f;
}

float dm_vol_take_input_peak(dm_vol *v) {
    return v ? atomic_exchange_explicit(&v->in_peak, 0.0f, memory_order_relaxed) : 0.0f;
}

/* One channel of a buffer list: where its first sample is and how far apart consecutive samples are. */
typedef struct { float *base; int stride; } dm_chan;

/* Flatten a list into per-channel (pointer, stride); returns the channel count and the frame count of
   the shortest buffer. Planar buffers (1 channel each) and interleaved ones both work. */
static int dm_channels(const AudioBufferList *list, dm_chan *out, int max, int *frames) {
    int n = 0;
    int minFrames = -1;
    if (list == NULL) { *frames = 0; return 0; }
    for (UInt32 b = 0; b < list->mNumberBuffers; b++) {
        const AudioBuffer *buf = &list->mBuffers[b];
        int ch = (int)buf->mNumberChannels;
        if (ch <= 0 || buf->mData == NULL) continue;
        int f = (int)(buf->mDataByteSize / (sizeof(float) * (size_t)ch));
        if (minFrames < 0 || f < minFrames) minFrames = f;
        for (int c = 0; c < ch && n < max; c++) {
            out[n].base = (float *)buf->mData + c;
            out[n].stride = ch;
            n++;
        }
    }
    *frames = minFrames < 0 ? 0 : minFrames;
    return n;
}

void dm_vol_render(dm_vol *v, const AudioBufferList *in, AudioBufferList *out) {
    if (v == NULL || out == NULL) return;
    atomic_fetch_add_explicit(&v->callbacks, 1, memory_order_relaxed);

    dm_chan outs[DM_MAX_CHANNELS], ins[DM_MAX_CHANNELS];
    int outFrames = 0, inFrames = 0;
    int nOut = dm_channels(out, outs, DM_MAX_CHANNELS, &outFrames);

    /* Silence everything first: whatever we don't fill (extra channels, missing input) stays quiet. */
    for (UInt32 b = 0; b < out->mNumberBuffers; b++) {
        if (out->mBuffers[b].mData != NULL) memset(out->mBuffers[b].mData, 0, out->mBuffers[b].mDataByteSize);
    }
    int nIn = dm_channels(in, ins, DM_MAX_CHANNELS, &inFrames);
    if (nOut == 0 || nIn == 0) return;

    int frames = outFrames < inFrames ? outFrames : inFrames;
    float target = atomic_load_explicit(&v->target, memory_order_relaxed);
    float cur = v->current;
    float slope = v->slope;
    float peak = 0.0f, inPeak = 0.0f;
    /* Which input channel feeds each output channel: same index; a mono input feeds them all. */
    int map[DM_MAX_CHANNELS];
    for (int c = 0; c < nOut; c++) map[c] = c < nIn ? c : (nIn == 1 ? 0 : -1);

    for (int f = 0; f < frames; f++) {
        float diff = target - cur;
        if (diff > slope) cur += slope;
        else if (diff < -slope) cur -= slope;
        else cur = target;
        for (int c = 0; c < nOut; c++) {
            int m = map[c];
            if (m < 0) continue;
            float x = ins[m].base[(size_t)f * (size_t)ins[m].stride];
            float s = x * cur;
            outs[c].base[(size_t)f * (size_t)outs[c].stride] = s;
            float a = fabsf(s);
            if (a > peak) peak = a;
            float ai = fabsf(x);
            if (ai > inPeak) inPeak = ai;
        }
    }
    v->current = cur;
    float old = atomic_load_explicit(&v->peak, memory_order_relaxed);
    if (peak > old) atomic_store_explicit(&v->peak, peak, memory_order_relaxed);
    float oldIn = atomic_load_explicit(&v->in_peak, memory_order_relaxed);
    if (inPeak > oldIn) atomic_store_explicit(&v->in_peak, inPeak, memory_order_relaxed);
}
