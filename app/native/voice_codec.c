#include "codec2.h"

#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT __attribute__((visibility("default")))
#endif

EXPORT struct CODEC2 *kestrel_codec2_create(int mode) {
  return codec2_create(mode);
}

EXPORT void kestrel_codec2_destroy(struct CODEC2 *codec) {
  codec2_destroy(codec);
}

EXPORT void kestrel_codec2_encode(struct CODEC2 *codec, unsigned char *bits,
                                  short *speech) {
  codec2_encode(codec, bits, speech);
}

EXPORT void kestrel_codec2_decode(struct CODEC2 *codec, short *speech,
                                  const unsigned char *bits) {
  codec2_decode(codec, speech, bits);
}
