import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final windows = input.config.code.targetOS == OS.windows;
  await _codec2(input, output, windows);
  await _opus(input, output, windows);
});

Future<void> _codec2(
  BuildInput input,
  BuildOutputBuilder output,
  bool windows,
) {
  const source = 'native/codec2';
  return CBuilder.library(
    name: 'kestrel_codec2',
    assetName: 'codec2',
    linkModePreference: LinkModePreference.dynamic,
    includes: [source],
    libraries: [if (!windows) 'm'],
    defines: {if (windows) '_USE_MATH_DEFINES': null},
    std: windows ? 'c11' : 'gnu11',
    flags: [if (!windows) '-fvisibility=hidden'],
    sources: [
      'native/voice_codec.c',
      for (final name in const [
        'codec2',
        'codec2_fft',
        'lpc',
        'nlp',
        'postfilter',
        'sine',
        'kiss_fft',
        'kiss_fftr',
        'linreg',
        'interp',
        'lsp',
        'mbest',
        'newamp1',
        'phase',
        'quantise',
        'pack',
        'codebook',
        'codebookd',
        'codebookge',
        'codebookjmv',
        'codebooknewamp1',
        'codebooknewamp1_energy',
      ])
        '$source/$name.c',
    ],
  ).run(input: input, output: output);
}

/// libopus 1.6.1 (native/opus/README.md): floating point, plain C (no SIMD
/// run-time detection), without the deep-learning extras.
Future<void> _opus(
  BuildInput input,
  BuildOutputBuilder output,
  bool windows,
) async {
  const source = 'native/opus';
  final list = File.fromUri(input.packageRoot.resolve('$source/sources.txt'));
  output.dependencies.add(list.uri);
  final files = (await list.readAsLines())
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty);
  await CBuilder.library(
    name: 'kestrel_opus',
    assetName: 'opus',
    linkModePreference: LinkModePreference.dynamic,
    includes: [
      '$source/include',
      '$source/celt',
      '$source/silk',
      '$source/silk/float',
      '$source/src',
    ],
    libraries: [if (!windows) 'm'],
    defines: {
      'OPUS_BUILD': null,
      'USE_ALLOCA': null,
      'HAVE_LRINTF': null,
      'HAVE_LRINT': null,
      if (windows) '_USE_MATH_DEFINES': null,
    },
    std: windows ? 'c11' : 'gnu11',
    flags: [if (!windows) '-fvisibility=hidden'],
    sources: ['native/opus_codec.c', for (final f in files) '$source/$f'],
  ).run(input: input, output: output);
}
