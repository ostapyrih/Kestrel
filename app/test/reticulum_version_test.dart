import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/platform.dart';

void main() {
  test('About shows the RNS release the reticulum package implements', () {
    final pubspec = File('../packages/reticulum/pubspec.yaml')
        .readAsStringSync();
    final v = RegExp(
      r'^version:\s*([0-9.]+)',
      multiLine: true,
    ).firstMatch(pubspec)!.group(1);
    expect(reticulumVersion, v);
  });
}
