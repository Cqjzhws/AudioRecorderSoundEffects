//
//  SFMaxDSP.h
//  AudioRecorderSoundEffects
//
//  Shared "最强音效" mastering chain used by every realtime path:
//  low-sub shelf -> bass shelf -> presence peak -> air shelf ->
//  harmonic exciter -> stereo width -> linked compressor -> output gain.
//  The end-of-chain limiter stays in each processor (once, after balance).
//
//  Header-only so the AudioQueue / AVPlayer / AwemeCore paths share the exact
//  same formulas without an extra translation unit.
//

#ifndef SFMaxDSP_h
#define SFMaxDSP_h

#include <math.h>
#include <stdint.h>
#include <string.h>

#define SFMAX_CHANNELS 8
#define SFMAX_PI 3.14159265358979323846f

// Global counter incremented by every realtime path when it actually applies
// DSP, used by the status line to prove effects are running.
extern volatile uint64_t gSFAppliedFrames;

typedef struct {
    float b0, b1, b2, a1, a2;
} SFMaxBiquad;

typedef struct {
    float x1, x2, y1, y2;
} SFMaxBiquadState;

typedef struct {
    SFMaxBiquad subShelf;
    SFMaxBiquad bassShelf;
    SFMaxBiquad presencePeak;
    SFMaxBiquad airShelf;
    float exciter;
    float exciterAlpha;
    float dcR;
    float width;
    float thresholdDb;
    float ratio;
    float attackCoeff;
    float releaseCoeff;
    float outputGain;
    int compressorEnabled;
} SFMaxDSPParams;

typedef struct {
    SFMaxBiquadState sub[SFMAX_CHANNELS];
    SFMaxBiquadState bass[SFMAX_CHANNELS];
    SFMaxBiquadState presence[SFMAX_CHANNELS];
    SFMaxBiquadState air[SFMAX_CHANNELS];
    float exciterLP[SFMAX_CHANNELS];
    float exciterDCx[SFMAX_CHANNELS];
    float exciterDCy[SFMAX_CHANNELS];
    float envelope;
    float gain;
    int initialized;
} SFMaxDSPState;

static inline float SFMaxClamp(float value, float low, float high) {
    if (value < low) return low;
    if (value > high) return high;
    return value;
}

static inline float SFMaxSanitize(float value) {
    if (!isfinite(value)) return 0.0f;
    if (fabsf(value) < 1e-20f) return 0.0f;
    if (value > 8.0f) return 8.0f;
    if (value < -8.0f) return -8.0f;
    return value;
}

static inline void SFMaxBiquadIdentity(SFMaxBiquad *c) {
    c->b0 = 1.0f;
    c->b1 = 0.0f;
    c->b2 = 0.0f;
    c->a1 = 0.0f;
    c->a2 = 0.0f;
}

static inline void SFMaxBiquadNormalize(SFMaxBiquad *c, float b0, float b1,
                                         float b2, float a0, float a1, float a2) {
    if (fabsf(a0) < 1e-9f) {
        SFMaxBiquadIdentity(c);
        return;
    }
    c->b0 = b0 / a0;
    c->b1 = b1 / a0;
    c->b2 = b2 / a0;
    c->a1 = a1 / a0;
    c->a2 = a2 / a0;
}

static inline void SFMaxLowShelf(float sampleRate, float frequency, float gainDb,
                                  SFMaxBiquad *c) {
    if (fabsf(gainDb) < 0.01f || frequency <= 10.0f ||
        frequency >= sampleRate * 0.49f) {
        SFMaxBiquadIdentity(c);
        return;
    }
    float A = powf(10.0f, gainDb / 40.0f);
    float w0 = 2.0f * SFMAX_PI * frequency / sampleRate;
    float cosw = cosf(w0);
    float sinw = sinf(w0);
    float alpha = sinw / sqrtf(2.0f);
    float sqrtA = sqrtf(A);
    float b0 = A * ((A + 1.0f) - (A - 1.0f) * cosw + 2.0f * sqrtA * alpha);
    float b1 = 2.0f * A * ((A - 1.0f) - (A + 1.0f) * cosw);
    float b2 = A * ((A + 1.0f) - (A - 1.0f) * cosw - 2.0f * sqrtA * alpha);
    float a0 = (A + 1.0f) + (A - 1.0f) * cosw + 2.0f * sqrtA * alpha;
    float a1 = -2.0f * ((A - 1.0f) + (A + 1.0f) * cosw);
    float a2 = (A + 1.0f) + (A - 1.0f) * cosw - 2.0f * sqrtA * alpha;
    SFMaxBiquadNormalize(c, b0, b1, b2, a0, a1, a2);
}

static inline void SFMaxHighShelf(float sampleRate, float frequency, float gainDb,
                                   SFMaxBiquad *c) {
    if (fabsf(gainDb) < 0.01f || frequency <= 10.0f ||
        frequency >= sampleRate * 0.49f) {
        SFMaxBiquadIdentity(c);
        return;
    }
    float A = powf(10.0f, gainDb / 40.0f);
    float w0 = 2.0f * SFMAX_PI * frequency / sampleRate;
    float cosw = cosf(w0);
    float sinw = sinf(w0);
    float alpha = sinw / sqrtf(2.0f);
    float sqrtA = sqrtf(A);
    float b0 = A * ((A + 1.0f) + (A - 1.0f) * cosw + 2.0f * sqrtA * alpha);
    float b1 = -2.0f * A * ((A - 1.0f) + (A + 1.0f) * cosw);
    float b2 = A * ((A + 1.0f) + (A - 1.0f) * cosw - 2.0f * sqrtA * alpha);
    float a0 = (A + 1.0f) - (A - 1.0f) * cosw + 2.0f * sqrtA * alpha;
    float a1 = 2.0f * ((A - 1.0f) - (A + 1.0f) * cosw);
    float a2 = (A + 1.0f) - (A - 1.0f) * cosw - 2.0f * sqrtA * alpha;
    SFMaxBiquadNormalize(c, b0, b1, b2, a0, a1, a2);
}

static inline void SFMaxPeaking(float sampleRate, float frequency, float gainDb,
                                float q, SFMaxBiquad *c) {
    if (fabsf(gainDb) < 0.01f || frequency <= 10.0f ||
        frequency >= sampleRate * 0.49f) {
        SFMaxBiquadIdentity(c);
        return;
    }
    float A = powf(10.0f, gainDb / 40.0f);
    float w0 = 2.0f * SFMAX_PI * frequency / sampleRate;
    float cosw = cosf(w0);
    float alpha = sinf(w0) / (2.0f * q);
    float b0 = 1.0f + alpha * A;
    float b1 = -2.0f * cosw;
    float b2 = 1.0f - alpha * A;
    float a0 = 1.0f + alpha / A;
    float a1 = -2.0f * cosw;
    float a2 = 1.0f - alpha / A;
    SFMaxBiquadNormalize(c, b0, b1, b2, a0, a1, a2);
}

static inline float SFMaxBiquadStep(SFMaxBiquadState *state,
                                    const SFMaxBiquad *coeff, float input) {
    float output = coeff->b0 * input + coeff->b1 * state->x1 +
                   coeff->b2 * state->x2 - coeff->a1 * state->y1 -
                   coeff->a2 * state->y2;
    state->x2 = state->x1;
    state->x1 = input;
    state->y2 = state->y1;
    state->y1 = output;
    return output;
}

static inline void SFMaxResetState(SFMaxDSPState *state) {
    memset(state, 0, sizeof(*state));
    state->gain = 1.0f;
    state->initialized = 1;
}

static inline void SFMaxDSPBuild(SFMaxDSPParams *params, float sampleRate,
                                 float subDb, float bassDb, float presenceDb,
                                 float airDb, float exciter, float width,
                                 float thresholdDb, float ratio,
                                 float attackMs, float releaseMs,
                                 float outputDb, int compressorEnabled) {
    SFMaxLowShelf(sampleRate, 60.0f, SFMaxClamp(subDb, 0.0f, 12.0f),
                  &params->subShelf);
    SFMaxLowShelf(sampleRate, 120.0f, SFMaxClamp(bassDb, 0.0f, 12.0f),
                  &params->bassShelf);
    SFMaxPeaking(sampleRate, 3200.0f, SFMaxClamp(presenceDb, 0.0f, 12.0f),
                 0.9f, &params->presencePeak);
    SFMaxHighShelf(sampleRate, 10000.0f, SFMaxClamp(airDb, 0.0f, 12.0f),
                   &params->airShelf);
    params->exciter = SFMaxClamp(exciter, 0.0f, 1.0f);
    params->exciterAlpha = expf(-2.0f * SFMAX_PI * 3000.0f / sampleRate);
    params->exciterAlpha = SFMaxClamp(params->exciterAlpha, 0.0f, 0.9999f);
    params->dcR = SFMaxClamp(1.0f - 2.0f * SFMAX_PI * 20.0f / sampleRate,
                             0.99f, 0.9999f);
    params->width = SFMaxClamp(width, 0.0f, 1.0f);
    params->thresholdDb = SFMaxClamp(thresholdDb, -40.0f, 0.0f);
    params->ratio = SFMaxClamp(ratio, 1.0f, 8.0f);
    float attackSeconds = SFMaxClamp(attackMs, 1.0f, 200.0f) / 1000.0f;
    float releaseSeconds = SFMaxClamp(releaseMs, 20.0f, 1000.0f) / 1000.0f;
    params->attackCoeff = expf(-1.0f / (attackSeconds * sampleRate));
    params->releaseCoeff = expf(-1.0f / (releaseSeconds * sampleRate));
    params->outputGain = powf(10.0f, SFMaxClamp(outputDb, -12.0f, 12.0f) / 20.0f);
    params->compressorEnabled = compressorEnabled ? 1 : 0;
}

static inline void SFMaxDSPProcess(SFMaxDSPState *state,
                                   const SFMaxDSPParams *params,
                                   float **planes, uint32_t frames,
                                   uint32_t channels, int planar) {
    if (!state || !params || !planes || frames == 0 || channels == 0) {
        return;
    }
    if (!state->initialized) {
        SFMaxResetState(state);
    }
    if (channels > SFMAX_CHANNELS) {
        channels = SFMAX_CHANNELS;
    }

    // 1. Shelves and presence.
    for (uint32_t c = 0; c < channels; c++) {
        for (uint32_t i = 0; i < frames; i++) {
            float value = planar ? planes[c][i] : planes[0][i * channels + c];
            value = SFMaxBiquadStep(&state->sub[c], &params->subShelf, value);
            value = SFMaxBiquadStep(&state->bass[c], &params->bassShelf, value);
            value = SFMaxBiquadStep(&state->presence[c], &params->presencePeak, value);
            value = SFMaxBiquadStep(&state->air[c], &params->airShelf, value);
            if (planar) {
                planes[c][i] = value;
            } else {
                planes[0][i * channels + c] = value;
            }
        }
    }

    // 2. Harmonic exciter (3 kHz high-pass, tanh harmonics).
    if (params->exciter > 0.001f) {
        float alpha = params->exciterAlpha;
        float dcR = params->dcR;
        for (uint32_t c = 0; c < channels; c++) {
            float lp = state->exciterLP[c];
            float dcx = state->exciterDCx[c];
            float dcy = state->exciterDCy[c];
            for (uint32_t i = 0; i < frames; i++) {
                float input = planar ? planes[c][i] : planes[0][i * channels + c];
                lp = lp * alpha + input * (1.0f - alpha);
                float high = input - lp;
                high = SFMaxClamp(high, -1.0f, 1.0f);
                float harmonic = params->exciter * 0.35f * tanhf(high * 2.0f);
                harmonic = SFMaxClamp(harmonic, -0.5f, 0.5f);
                float output = input + harmonic;
                // Remove DC introduced by the asymmetric harmonic term.
                float blocked = output - dcx + dcR * dcy;
                dcx = output;
                dcy = blocked;
                output = dcy;
                if (planar) {
                    planes[c][i] = output;
                } else {
                    planes[0][i * channels + c] = output;
                }
            }
            state->exciterLP[c] = lp;
            state->exciterDCx[c] = dcx;
            state->exciterDCy[c] = dcy;
        }
    }

    // 3. Stereo width (mid/side).
    if (params->width > 0.001f && channels >= 2) {
        float sideGain = 1.0f + params->width * 0.8f;
        for (uint32_t i = 0; i < frames; i++) {
            float left = planar ? planes[0][i] : planes[0][i * channels];
            float right = planar ? planes[1][i] : planes[0][i * channels + 1];
            float mid = (left + right) * 0.5f;
            float side = (left - right) * 0.5f * sideGain;
            if (planar) {
                planes[0][i] = mid + side;
                planes[1][i] = mid - side;
            } else {
                planes[0][i * channels] = mid + side;
                planes[0][i * channels + 1] = mid - side;
            }
        }
    }

    // 4. Linked compressor.
    if (params->compressorEnabled) {
        float attack = params->attackCoeff;
        float release = params->releaseCoeff;
        float envelope = state->envelope;
        float gain = state->gain;
        float threshold = params->thresholdDb;
        float ratio = params->ratio;
        for (uint32_t i = 0; i < frames; i++) {
            float peak = 0.0f;
            for (uint32_t c = 0; c < channels; c++) {
                float value = planar ? planes[c][i] : planes[0][i * channels + c];
                float magnitude = fabsf(value);
                if (magnitude > peak) peak = magnitude;
            }
            if (peak > envelope) {
                envelope = attack * envelope + (1.0f - attack) * peak;
            } else {
                envelope = release * envelope + (1.0f - release) * peak;
            }
            // log2f/exp2f are much cheaper than log10f/powf and the scaling
            // factors are exact identities.
            float envDb = 6.020599913f * log2f(envelope + 1e-9f);
            float targetDb = 0.0f;
            if (envDb > threshold) {
                targetDb = (threshold - envDb) * (1.0f - 1.0f / ratio);
            }
            float targetGain = exp2f(targetDb * 0.1660964047f);
            if (targetGain < gain) {
                gain = attack * gain + (1.0f - attack) * targetGain;
            } else {
                gain = release * gain + (1.0f - release) * targetGain;
            }
            if (gain > 8.0f) gain = 8.0f;
            if (gain < 0.0f) gain = 0.0f;
            for (uint32_t c = 0; c < channels; c++) {
                if (planar) {
                    planes[c][i] *= gain;
                } else {
                    planes[0][i * channels + c] *= gain;
                }
            }
        }
        state->envelope = envelope;
        state->gain = gain;
    }

    // 5. Output trim (the limiter is applied once at the very end by the host).
    if (fabsf(params->outputGain - 1.0f) > 0.0001f) {
        for (uint32_t c = 0; c < channels; c++) {
            for (uint32_t i = 0; i < frames; i++) {
                if (planar) {
                    planes[c][i] *= params->outputGain;
                } else {
                    planes[0][i * channels + c] *= params->outputGain;
                }
            }
        }
    }

    // Block-level safety net: a single scan replaces per-sample sanitising.
    for (uint32_t c = 0; c < channels; c++) {
        for (uint32_t i = 0; i < frames; i++) {
            float *value = planar ? &planes[c][i] : &planes[0][i * channels + c];
            if (!isfinite(*value)) *value = 0.0f;
        }
    }
}

#endif
