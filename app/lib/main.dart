import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reticulum/reticulum.dart';
import 'package:material_ui/material_ui.dart';

import 'theme/notices.dart';

import 'package:nativeapi/nativeapi.dart' as napi;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'bridge/bridge_connection.dart';
import 'crypto/sodium_curves.dart';
import 'bridge/bridge_service.dart';
import 'call/call_providers.dart';
import 'call/call_screen.dart';
import 'call/call_strings.dart';
import 'notifications/notification_models.dart';
import 'l10n/strings.dart';
import 'lora/ble_link.dart' show enableBleBackground;
import 'lora/ios_keep_alive.dart';
import 'lora/lora_model.dart';
import 'lora/lora_providers.dart';
import 'lora/lora_service.dart';
import 'lora/lora_transports.dart';
import 'node/heard.dart';
import 'node/identity_store.dart';
import 'node/node_service.dart';
import 'desktop/desktop_settings.dart';
import 'desktop/desktop_shell.dart';
import 'desktop/desktop_strings.dart';
import 'desktop/native_desktop.dart';
import 'desktop/smooth_wheel.dart';
import 'desktop/window_frame.dart';
import 'notifications/background_entry.dart';
import 'notifications/background_service.dart';
import 'notifications/local_notification_sink.dart';
import 'notifications/notification_host.dart';
import 'notifications/notification_prefs_store.dart';
import 'notifications/notification_providers.dart';
import 'notifications/notification_runtime.dart';
import 'notifications/notification_strings.dart';
import 'screens/chat_screen.dart';
import 'nomadnet/nomad_providers.dart';
import 'nomadnet/nomad_service.dart';
import 'nomadnet/nomad_store.dart';
import 'platform.dart';
import 'providers.dart';
import 'screens/home_shell.dart';
import 'theme/kestrel_theme.dart';
import 'storage/database.dart';
import 'storage/repo.dart';
import 'update/update_bootstrap.dart';
import 'nomadnet/micron/micron_layout.dart';
import 'update/update_service.dart';
import 'update/update_ui.dart';

Future<void> main() async {
  // desktop: mouse-wheel notches glide instead of jumping
  if (isDesktop) {
    SmoothWheelBinding();
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  // iOS: before any Bluetooth call, so a connected RNode keeps the app
  // running in the background
  await enableBleBackground();
  initDatabaseFactory();
  registerMicronFontLicense();
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('native/codec2/COPYING');
    yield LicenseEntryWithLineBreaks(['Codec 2'], license);
    final opus = await rootBundle.loadString('native/opus/COPYING');
    yield LicenseEntryWithLineBreaks(['Opus'], opus);
  });
  // native X25519/Ed25519; pure Dart stays if libsodium does not load
  final nativeCrypto = await SodiumCurves.install();
  debugPrint('curve backend: ${nativeCrypto ? 'libsodium' : 'pure Dart'}');
  // Development: KESTREL_DATA_DIR runs a separate profile (its own database
  // and a throwaway identity that lives only in memory), e.g. for profiling
  // next to the installed app without touching its data or its address.
  final devDir = Platform.environment['KESTREL_DATA_DIR'];
  final dir = devDir != null && devDir.isNotEmpty
      ? await Directory(devDir).create(recursive: true)
      : await getApplicationSupportDirectory();
  final adb = await AppDatabase.open(p.join(dir.path, 'kestrel.db'));
  final repo = Repo(adb);
  final rnsDir = Directory(p.join(dir.path, 'rns'));
  await rnsDir.create(recursive: true);
  final SecretStore secrets = devDir != null && devDir.isNotEmpty
      ? MemorySecretStore()
      : platformSecretStore(dir);
  final node = NodeService(
    repo: repo,
    secrets: secrets,
    rnsStorage: JsonFileStorage(rnsDir),
  );
  final bridge = BridgeService(
    repo: repo,
    ownDeviceId: () => toHex(node.bridgeIdentity.hash),
    identity: () => node.bridgeIdentity,
    sendAsB: node.sendMessage,
    secrets: secrets,
    apiFactory: (key, allowFallback) => BridgeConnection(
      rns: node.rns,
      identity: node.bridgeIdentity,
      bridgePublicKey: key,
      router: node.router,
      allowFallback: allowFallback,
    ),
  );
  node.bridge = bridge;
  final nomad = NomadService(node: node, store: NomadStore(adb));
  final lora = LoraService(
    store: LoraStore(repo),
    node: node,
    transports: PluginLoraTransports(),
  );
  final heard = HeardService(store: HeardStore(adb));
  // Closing the window hides it to the tray; every real exit (tray menu,
  // updater, setting off, Cmd+Q) goes through shutdown() and closes the
  // database cleanly.
  Future<void>? shuttingDown;
  late final BackgroundModeController background;
  Future<void> shutdown() => shuttingDown ??= () async {
    for (final step in <Future<void> Function()>[
      () => background.shutdown(),
      bridge.vault.flushHistory,
      bridge.stop,
      lora.stop, // radio off before the node goes away
      heard.stop,
      node.stop,
      adb.close,
    ]) {
      try {
        await step().timeout(const Duration(seconds: 2));
      } catch (e) {
        debugPrint('shutdown step failed: $e');
      }
    }
  }();
  // Notifications: local ones on every platform (no APNs, no FCM). A tap
  // opens its chat; a tap that launched the app is handled once the first
  // frame is up.
  void Function(int chatId)? openChat;
  final sink = LocalNotificationSink();
  final launchChat = await sink.init(onTap: (id) => openChat?.call(id));
  // the language chosen in Appearance, for the tray and notifications
  unawaited(
    repo.watch(() => repo.getSetting(SettingKeys.appLanguage)).forEach((v) {
      Strings.chosenLanguage = (v == 'uk' || v == 'en') ? v : null;
    }),
  );
  final focus = ChatFocus()..attach();
  final notifications = NotificationRuntime(
    repo: repo,
    sink: sink,
    focus: focus,
    lang: deviceLang,
    markRead: (id) async {
      await bridge.markRead(id).catchError((Object _) {});
      await repo.markRead(id);
      unawaited(node.publishRead(id));
    },
  )..start();
  background = BackgroundModeController(
    service: platformBackgroundService(),
    isOn: notifications.store.backgroundOn,
    title: () => notifText(deviceLang(), 'n_fg_title'),
    text: () => notifText(deviceLang(), 'n_fg_text'),
  );
  final shell = DesktopShell(
    desktop: isDesktop,
    window: NativeWindowHost(),
    tray: NativeTrayHost(),
    closeToTray: () async =>
        closeToTrayFrom(await repo.getSetting(closeToTrayKey)),
    shutdown: shutdown,
    exitProcess: () async {
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    },
    labels: () {
      final lang = deviceLang();
      return TrayLabels(
        open: desktopText(lang, 'tray_open'),
        quit: desktopText(lang, 'tray_quit'),
        tooltip: (n) => n > 0
            ? desktopText(lang, 'tray_tooltip_unread', {'n': '$n'})
            : desktopText(lang, 'tray_tooltip'),
      );
    },
  );
  final updates =
      await createUpdateService(repo, exitApp: () => unawaited(shell.quit()))
        ..start();
  // The UI comes up immediately; the node starts in the background and the
  // connection indicator reports progress.
  unawaited(
    node.start().then((_) => bridge.start()).catchError((Object e) {
      debugPrint('node start failed: $e');
    }),
  );
  // Android: the foreground service keeps all of the above alive in the
  // background; the toggle in Settings starts and stops it.
  unawaited(background.apply());
  unawaited(
    repo
        .watch(notifications.store.backgroundOn)
        .forEach((_) => unawaited(background.apply())),
  );
  // iOS: periodic background checks, decided by the system
  if (Platform.isIOS) {
    unawaited(scheduleIosInboxCheck());
  }
  unawaited(nomad.start());
  unawaited(lora.start());
  // iOS: stay alive in the background while an RNode is connected
  if (LoraKeepAlive.supported) LoraKeepAlive(lora: lora).start();
  unawaited(node.ready.then((_) => heard.start(node.rns.heard)));
  // browsing history is uploaded in batches; send what is left on the way out
  AppLifecycleListener(
    onHide: () {
      unawaited(bridge.vault.flushHistory());
      if (Platform.isIOS) unawaited(scheduleIosInboxCheck());
    },
    onPause: () {
      unawaited(bridge.vault.flushHistory());
      unawaited(node.persist());
    },
    // back from the background (or the tray): fetch what arrived meanwhile
    // and exchange heads with the other devices
    onResume: () => unawaited(node.catchUp()),
  );
  if (isDesktop) {
    // Windows / Linux: the app draws its own window buttons (WindowFrame)
    useCustomTitleBar = customTitleBarPlatform;
    // macOS: no grey title bar, the traffic lights sit over the app
    useMacTitleBar = Platform.isMacOS;
    // exits the platform asks for (Cmd+Q, session end) close the database too
    AppLifecycleListener(
      onExitRequested: () async {
        await shutdown();
        return AppExitResponse.exit;
      },
      onDetach: () => unawaited(shutdown()),
    );
    unawaited(
      shell.start().then((_) {
        if (useCustomTitleBar) unawaited(hideSystemTitleBar());
        unawaited(
          repo
              .watch(() async {
                final chats = await repo.chats();
                return chats.fold<int>(0, (a, c) => a + c.unread);
              })
              .forEach((n) => unawaited(shell.setUnread(n))),
        );
        unawaited(
          repo
              .watch(() => repo.getSetting(NotifKeys.trayBadge))
              .forEach(
                (v) => unawaited(
                  shell.setBadgeEnabled(NotificationPrefsStore.flag(v)),
                ),
              ),
        );
        if (Platform.isMacOS) {
          // Dock click on a hidden window brings it back
          napi.Application.instance.addListener((e) {
            if (e is napi.ApplicationActivatedEvent) {
              unawaited(shell.showIfHidden());
            }
          });
        }
      }),
    );
  }
  final appearance = await Appearance.load(repo);
  final container = ProviderContainer(
    overrides: [
      repoProvider.overrideWithValue(repo),
      initialAppearanceProvider.overrideWithValue(appearance),
      nodeProvider.overrideWithValue(node),
      bridgeProvider.overrideWithValue(bridge),
      nomadServiceProvider.overrideWithValue(nomad),
      loraControllerProvider.overrideWithValue(lora),
      updateServiceProvider.overrideWithValue(updates),
      chatFocusProvider.overrideWithValue(focus),
      notificationSinkProvider.overrideWithValue(sink),
      backgroundServiceProvider.overrideWithValue(background.service),
      backgroundModeProvider.overrideWithValue(background),
    ],
  );
  openChat = (id) {
    if (isDesktop) unawaited(shell.showWindow());
    container.read(homeSectionProvider.notifier).select(HomeSection.chats);
    container.read(selectedChatProvider.notifier).select(id);
    final nav = appNavigatorKey.currentState;
    final ctx = appNavigatorKey.currentContext;
    if (nav == null || ctx == null) return;
    if (MediaQuery.sizeOf(ctx).width >= wideLayoutBreakpoint) return;
    nav.popUntil((r) => r.isFirst);
    nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(chatId: id)));
  };
  appOpenChat = openChat;
  // the phone rings from the start, whatever screen is open; away from
  // the app an incoming call also shows as a notification of its chat
  container.read(callServiceProvider).views.listen((v) {
    final chat = v?.chatId;
    if (v == null || chat == null) return;
    // phones ring in the system call screen (CallKit / Telecom)
    if (container.read(callServiceProvider).system != null) return;
    if (v.phase == CallPhase.incoming && !focus.appActive) {
      unawaited(
        sink
            .show(
              NotificationRequest(
                chatId: chat,
                title: v.name,
                body: ctFor(deviceLang(), 'call_notify_title'),
                sound: true,
                count: 1,
              ),
            )
            .catchError((Object _) {}),
      );
    }
  });
  runApp(
    UncontrolledProviderScope(container: container, child: const KestrelApp()),
  );
  if (launchChat != null) {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => openChat?.call(launchChat),
    );
  }
}

/// Opens a chat the way a notification tap does (set in `main`).
void Function(int chatId)? appOpenChat;

/// The root navigator (notification taps navigate through it).
final appNavigatorKey = GlobalKey<NavigatorState>();

class KestrelApp extends ConsumerWidget {
  const KestrelApp({super.key, this.home});

  /// Overridable for tests and screenshots.
  final Widget? home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appearanceProvider);
    final themes = themesFor(appearance);
    return MaterialApp(
      title: 'Kestrel',
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      builder: (context, child) => WindowFrame(
        child: NotificationHost(
          navigatorKey: appNavigatorKey,
          child: UpdateHost(
            navigatorKey: appNavigatorKey,
            child: NoticeHost(
              child: CallHost(
                onOpenChat: (id) => appOpenChat?.call(id),
                child: child!,
              ),
            ),
          ),
        ),
      ),
      localizationsDelegates: Strings.delegates,
      supportedLocales: Strings.supportedLocales,
      locale: appearance.locale,
      localeListResolutionCallback: Strings.resolve,
      theme: themes.light,
      darkTheme: themes.dark,
      themeMode: themes.mode,
      home: home ?? const HomeShell(),
    );
  }
}
