import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../platform.dart';
import '../storage/repo.dart';
import 'installer.dart';
import 'release_key.dart';
import 'update_service.dart';
import 'version.dart';

/// Builds the updater for this platform. Mobile gets an inert service (iOS
/// updates through AltStore, Android through Obtainium), and so does a store
/// install (Snap Store, Flathub, Microsoft Store update it themselves).
Future<UpdateService> createUpdateService(
  Repo repo, {
  void Function()? exitApp,
}) async {
  if (!isDesktop || storeManaged) return UpdateService.disabled();
  final info = await PackageInfo.fromPlatform();
  final current = AppVersion.tryParse(info.version);
  final platform = currentUpdatePlatform();
  if (current == null || platform == null) return UpdateService.disabled();
  return UpdateService(
    currentVersion: current,
    platform: platform,
    tempDir: await getTemporaryDirectory(),
    installer: installerForCurrentPlatform(),
    // a real quit (flushes and closes the database), never a hide
    exitApp: exitApp ?? UpdateService.defaultExit,
    linuxAppImage: Platform.environment['APPIMAGE'] != null,
    windowsArm64: Abi.current() == Abi.windowsArm64,
    autoCheckEnabled: () async =>
        await repo.getSetting(updateAutoCheckKey) != '0',
    betaChannel: () async => await repo.getSetting(updateChannelKey) == 'beta',
  );
}
