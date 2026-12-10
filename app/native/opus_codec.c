// Thin wrapper around the vendored libopus (native/opus) for Dart FFI:
// the opus_*_ctl calls are variadic, so the encoder setup happens here.

#include <stddef.h>

#include "opus.h"

#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT __attribute__((visibility("default")))
#endif

// Mono encoder at [rate] Hz. [voip] picks OPUS_APPLICATION_VOIP over
// OPUS_APPLICATION_AUDIO; [bitrate] is the target in bits per second and
// [max_bandwidth] an OPUS_BANDWIDTH_* value. Null on failure.
EXPORT OpusEncoder *kestrel_opus_encoder_create(int rate, int voip,
                                                int bitrate,
                                                int max_bandwidth) {
  int err = 0;
  OpusEncoder *enc = opus_encoder_create(
      rate, 1, voip ? OPUS_APPLICATION_VOIP : OPUS_APPLICATION_AUDIO, &err);
  if (err != OPUS_OK || enc == NULL) return NULL;
  opus_encoder_ctl(enc, OPUS_SET_BITRATE(bitrate));
  opus_encoder_ctl(enc, OPUS_SET_MAX_BANDWIDTH(max_bandwidth));
  if (voip) opus_encoder_ctl(enc, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
  return enc;
}

EXPORT void kestrel_opus_encoder_destroy(OpusEncoder *enc) {
  opus_encoder_destroy(enc);
}

// Encodes one frame of [frame_size] samples; returns the packet length or
// a negative OPUS_* error.
EXPORT int kestrel_opus_encode(OpusEncoder *enc, const opus_int16 *pcm,
                               int frame_size, unsigned char *out,
                               int max_bytes) {
  return opus_encode(enc, pcm, frame_size, out, max_bytes);
}

// Mono decoder at [rate] Hz (stereo packets are downmixed). Null on failure.
EXPORT OpusDecoder *kestrel_opus_decoder_create(int rate) {
  int err = 0;
  OpusDecoder *dec = opus_decoder_create(rate, 1, &err);
  if (err != OPUS_OK) return NULL;
  return dec;
}

EXPORT void kestrel_opus_decoder_destroy(OpusDecoder *dec) {
  opus_decoder_destroy(dec);
}

// Decodes one packet into at most [max_samples] samples; a null [data]
// conceals a lost packet. Returns the samples or a negative OPUS_* error.
EXPORT int kestrel_opus_decode(OpusDecoder *dec, const unsigned char *data,
                               int len, opus_int16 *pcm, int max_samples) {
  return opus_decode(dec, data, len, pcm, max_samples, 0);
}
