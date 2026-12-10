# libopus (vendored)

Opus 1.6.1 from <https://opus-codec.org/downloads/>
(`opus-1.6.1.tar.gz`, SHA256 `6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1`).

Only what a floating-point build without SIMD and without the deep-learning
extras (DRED, deep PLC, OSCE) needs: the public headers, `src/`, `celt/`,
`silk/` and `silk/float/` sources and headers. `sources.txt` lists the C
files that `app/hook/build.dart` compiles (`OPUS_SOURCES`,
`OPUS_SOURCES_FLOAT`, `CELT_SOURCES`, `SILK_SOURCES`, `SILK_SOURCES_FLOAT`
from the release's `*_sources.mk`). Licence: BSD, see `COPYING`.

To update: unpack a new release, copy the same files over, regenerate
`sources.txt` from the `.mk` lists and check that `flutter test` still
builds the hook.
