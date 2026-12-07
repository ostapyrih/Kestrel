# Codec 2

Kestrel bundles the speech codec from [Codec 2 v1.2.0](https://github.com/drowe67/codec2/tree/06d4c11e699b0351765f10398abb4f663a984f36) as a shared library. Codec 2 is licensed under the [GNU LGPL 2.1](COPYING). Copyright and license notices, including the Kiss FFT terms, remain in the corresponding source files.

The files here cover the codec modes 700C, 1200, 1300, 1400, 1600, 2400 and 3200. The Dart build hook in `app/hook/build.dart` compiles this directory and the C bindings in `app/native/voice_codec.c`. Run the usual Flutter build for the target to rebuild the library from this source. The build hook packages it as a separate library or Apple framework.

Kestrel adds stack allocation macros for MSVC and makes the decoder's random state thread-local. The bundled codebook C files are generated from the text tables in this directory with the upstream generator. From this directory, regenerate them with the following commands.

```sh
cc -o /tmp/kestrel-codec2-gen generate_codebook.c -lm
/tmp/kestrel-codec2-gen lsp_cb codebook/lsp[1-9].txt codebook/lsp10.txt > codebook.c
/tmp/kestrel-codec2-gen lsp_cbd codebook/dlsp[1-9].txt codebook/dlsp10.txt > codebookd.c
/tmp/kestrel-codec2-gen lsp_cbjmv codebook/lspjmv[1-3].txt > codebookjmv.c
/tmp/kestrel-codec2-gen ge_cb codebook/gecb.txt > codebookge.c
/tmp/kestrel-codec2-gen newamp1vq_cb codebook/train_120_[12].txt > codebooknewamp1.c
/tmp/kestrel-codec2-gen newamp1_energy_cb codebook/newamp1_energy_q.txt > codebooknewamp1_energy.c
```
