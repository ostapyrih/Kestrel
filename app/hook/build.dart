import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  const source = 'native/codec2';
  final windows = input.config.code.targetOS == OS.windows;
  await CBuilder.library(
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
});
