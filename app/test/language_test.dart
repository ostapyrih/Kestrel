import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/l10n/strings.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/theme/kestrel_theme.dart';

void main() {
  Locale pick(List<String> codes) => Strings.resolve([
    for (final c in codes) Locale(c),
  ], Strings.supportedLocales);

  test('the system language: Ukrainian or English, English for the rest', () {
    expect(pick(['uk']), const Locale('uk'));
    expect(pick(['en']), const Locale('en'));
    expect(pick(['de']), const Locale('en'));
    expect(pick(['pl', 'uk']), const Locale('uk'));
    expect(pick([]), const Locale('en'));
  });

  test('the Appearance language overrides the system', () {
    Appearance a(String? v) =>
        Appearance.fromSettings((k) => k == SettingKeys.appLanguage ? v : null);
    expect(a(null).locale, isNull);
    expect(a('').locale, isNull);
    expect(a('uk').locale, const Locale('uk'));
    expect(a('en').locale, const Locale('en'));
    expect(a('xx').locale, isNull);
  });
}
