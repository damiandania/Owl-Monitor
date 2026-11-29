#ifndef DM_VOLUME_H
#define DM_VOLUME_H

#include <CoreAudio/CoreAudioTypes.h>
#include <stdint.h>

/// The real-time half of the software volume: out = in × gain, with the gain ramped so a change never
/// clicks. It runs on Core Audio's I/O thread, so it lives in C — no Swift runtime, no allocation, no
/// locks, no Objective-C — and talks to the rest of the app only through atomics. Opaque: create it
/// once, hand the pointer to the I/O callback, destroy it after the device has stopped.
typedef struct dm_vol dm_vol;

/// A new processor at `sample_rate`. `gain` is the linear gain to settle on (0 = silent, 1 = unity);
/// the processor STARTS at silence and ramps up to it, so an engine restart can't blast the output.
/// Never returns NULL for a valid rate; NULL only if allocation fails.
dm_vol *dm_vol_create(float gain, double sample_rate);
void dm_vol_destroy(dm_vol *v);

/// Set the linear gain to move to (clamped to 0...4). Any thread, wait-free. The audio thread glides
/// to it over a few milliseconds.
void dm_vol_set_gain(dm_vol *v, float gain);

/// Render one I/O cycle: copy `in` to `out` multiplied by the (ramping) gain. Channels are mapped by
/// index (a mono input is copied to every output channel; output channels past the input's are
/// silenced). Both lists must hold interleaved or planar 32-bit float PCM — what an aggregate device
/// always presents. `in` may be NULL (silence is written). Real-time safe.
void dm_vol_render(dm_vol *v, const AudioBufferList *in, AudioBufferList *out);

/// Number of render calls so far — a heartbeat that proves the I/O callback is alive.
uint32_t dm_vol_callbacks(const dm_vol *v);

/// Highest output sample magnitude since the last call (then reset) — 0...1+, for diagnostics.
float dm_vol_take_peak(dm_vol *v);

/// Highest INPUT sample magnitude since the last call (then reset): what the tap delivered, before the gain.
/// Tells "the tap hears nothing" apart from "the volume is at zero".
float dm_vol_take_input_peak(dm_vol *v);

#endif /* DM_VOLUME_H */
