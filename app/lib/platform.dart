import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Application windows at least this wide (logical px) get the two-pane layout.
const double wideLayoutBreakpoint = 900;

bool get isDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// A keyboard shortcut as the platform writes it: `⌘K` on macOS and iPadOS
/// (hardware keyboards), `Ctrl+K` elsewhere.
String shortcutLabel(String key) => switch (defaultTargetPlatform) {
  TargetPlatform.macOS || TargetPlatform.iOS => '⌘$key',
  _ => 'Ctrl+$key',
};

/// Installed from a store (Snap Store, Flathub, Microsoft Store): the store
/// updates the app, so its own updater stays off.
bool get storeManaged => storeManagedFor(
  Platform.environment,
  Platform.resolvedExecutable,
  windows: Platform.isWindows,
);

/// [storeManaged] for a given environment and executable path (tests).
bool storeManagedFor(
  Map<String, String> env,
  String executable, {
  bool windows = false,
}) {
  if (env.containsKey('SNAP') || env.containsKey('FLATPAK_ID')) return true;
  // an MSIX package runs from C:\Program Files\WindowsApps\<package>\
  return windows && executable.toLowerCase().contains(r'\windowsapps\');
}

/// sqflite has no desktop plugin; on desktop it runs on `sqlite3` via FFI
/// (the sqlite3 package bundles the native library). Mobile is unchanged.
void initDatabaseFactory() {
  if (isDesktop) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
}

/// Default for the per-install "device name" setting.
String defaultDeviceName() {
  if (Platform.isWindows) return 'Windows PC';
  if (Platform.isMacOS) return 'Mac';
  if (Platform.isLinux) return 'Linux';
  if (Platform.isAndroid) return 'Android';
  if (Platform.isIOS) return 'iPhone';
  return 'Device';
}

/// Platform name for the bridge protocol (`[a-z0-9][a-z0-9._-]*`).
String platformId() {
  if (Platform.isWindows) return 'windows';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isLinux) return 'linux';
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  return 'unknown';
}

/// Operating system name for people (About).
String platformName() {
  if (Platform.isWindows) return 'Windows';
  if (Platform.isMacOS) return 'macOS';
  if (Platform.isLinux) return 'Linux';
  if (Platform.isAndroid) return 'Android';
  if (Platform.isIOS) return 'iOS';
  return Platform.operatingSystem;
}

/// The Python RNS release the bundled `reticulum` package implements (its
/// version without the `+n` fix suffix; a test keeps the two in step).
const reticulumVersion = '1.6.2';
