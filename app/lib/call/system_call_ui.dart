import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

import '../desktop/desktop_strings.dart' show deviceLang;
import 'call_strings.dart';

/// Something the user did in the phone's own call screen.
sealed class SystemCallEvent {
  const SystemCallEvent(this.id);

  /// The call's id (a UUID), as passed to [SystemCallUi].
  final String id;
}

/// The user answered in the system screen (lock screen, notification).
class SystemCallAnswered extends SystemCallEvent {
  const SystemCallAnswered(super.id);
}

/// The user declined or hung up in the system screen, or it stopped
/// ringing.
class SystemCallEnded extends SystemCallEvent {
  const SystemCallEnded(super.id);
}

/// The user muted or unmuted in the system screen.
class SystemCallMuted extends SystemCallEvent {
  const SystemCallMuted(super.id, {required this.muted});
  final bool muted;
}

/// iOS: CallKit activated or released the audio session.
class SystemCallAudioSession extends SystemCallEvent {
  const SystemCallAudioSession({required this.active}) : super('');
  final bool active;
}

/// The phone's own call machinery: CallKit on iOS, a self-managed Telecom
/// ConnectionService on Android. Incoming calls ring on the lock screen,
/// calls show in the status bar and the system's call list, and other apps
/// (music, other calls) give way the way they do for a phone call.
abstract class SystemCallUi {
  /// The system plays the ringtone for incoming calls.
  bool get ringsItself;

  /// iOS: CallKit owns the audio session. The microphone may start only
  /// once [SystemCallAudioSession] says it is active.
  bool get ownsAudioSession;

  Stream<SystemCallEvent> get events;

  Future<void> incoming({
    required String id,
    required String name,
    required String handle,
    required Duration ringTime,
  });

  Future<void> outgoing({
    required String id,
    required String name,
    required String handle,
  });

  /// The call is answered in the app ([outgoing] false) or the other side
  /// answered ([outgoing] true).
  Future<void> connected(String id, {required bool outgoing});

  Future<void> ended(String id);

  Future<void> muted(String id, {required bool muted});
}

/// A random version 4 UUID (CallKit insists on one).
String newCallUuid([math.Random? random]) {
  final r = random ?? math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// The phone's call UI, null on desktops.
SystemCallUi? platformSystemCallUi() =>
    (Platform.isIOS || Platform.isAndroid) ? CallkitSystemCallUi() : null;

/// [SystemCallUi] on `flutter_callkit_incoming`.
class CallkitSystemCallUi implements SystemCallUi {
  CallkitSystemCallUi() {
    // lives as long as the app (one per CallService)
    FlutterCallkitIncoming.onEvent.listen(
      _onEvent,
      onError: (Object e) => debugPrint('callkit: $e'),
    );
    if (Platform.isAndroid) {
      // Android 13+: the ringing notification needs the notification
      // permission, Android 14+: the full-screen permission for the lock
      // screen. Both prompts are no-ops once granted.
      unawaited(
        _guard(() async {
          await FlutterCallkitIncoming.requestNotificationPermission({
            'title': ctFor(deviceLang(), 'call_notify_title'),
            'rationaleMessagePermission': ctFor(
              deviceLang(),
              'call_perm_notify',
            ),
            'postNotificationMessageRequired': ctFor(
              deviceLang(),
              'call_perm_notify',
            ),
          });
          if (!await FlutterCallkitIncoming.canUseFullScreenIntent()) {
            await FlutterCallkitIncoming.requestFullIntentPermission();
          }
        }),
      );
    }
  }

  final _events = StreamController<SystemCallEvent>.broadcast();
  final Map<String, CallKitParams> _calls = {};

  @override
  bool get ringsItself => true;

  @override
  bool get ownsAudioSession => Platform.isIOS;

  @override
  Stream<SystemCallEvent> get events => _events.stream;

  void _onEvent(CallEvent? e) {
    final out = switch (e) {
      CallEventActionCallAccept(:final callKitParams) => SystemCallAnswered(
        callKitParams.id,
      ),
      CallEventActionCallDecline(:final callKitParams) ||
      CallEventActionCallEnded(
        :final callKitParams,
      ) => SystemCallEnded(callKitParams.id),
      CallEventActionCallTimeout(:final id) => SystemCallEnded(id),
      CallEventActionCallToggleMute(:final id, :final isMuted) =>
        SystemCallMuted(id, muted: isMuted),
      CallEventActionCallToggleAudioSession(:final isActive) =>
        SystemCallAudioSession(active: isActive),
      _ => null,
    };
    if (out != null && !_events.isClosed) _events.add(out);
  }

  CallKitParams _params({
    required String id,
    required String name,
    required String handle,
    Duration ringTime = const Duration(seconds: 60),
  }) {
    final lang = deviceLang();
    return CallKitParams(
      id: id,
      nameCaller: name,
      appName: 'Kestrel',
      handle: handle,
      type: 0,
      duration: ringTime.inMilliseconds,
      missedCallNotification: NotificationParams(
        showNotification: true,
        isShowCallback: false,
        subtitle: ctFor(lang, 'call_missed'),
      ),
      callingNotification: NotificationParams(
        showNotification: true,
        isShowCallback: false,
        subtitle: ctFor(lang, 'call_ongoing'),
        callbackText: ctFor(lang, 'call_hangup'),
      ),
      extra: <String, dynamic>{'hash': handle},
      android: AndroidParams(
        isCustomNotification: false,
        isShowLogo: false,
        isShowCallID: false,
        ringtonePath: 'system_ringtone_default',
        backgroundColor: '#0E1116',
        actionColor: '#4CAF50',
        textColor: '#ffffff',
        incomingCallNotificationChannelName: ctFor(lang, 'call_incoming'),
        missedCallNotificationChannelName: ctFor(lang, 'call_missed'),
        isShowFullLockedScreen: true,
        isImportant: true,
        textAccept: ctFor(lang, 'call_answer'),
        textDecline: ctFor(lang, 'call_decline'),
      ),
      ios: const IOSParams(
        handleType: 'generic',
        supportsVideo: false,
        maximumCallGroups: 1,
        maximumCallsPerCallGroup: 1,
        supportsDTMF: false,
        supportsHolding: false,
        supportsGrouping: false,
        supportsUngrouping: false,
        includesCallsInRecents: true,
        configureAudioSession: true,
        audioSessionMode: 'voiceChat',
        audioSessionActive: true,
        audioSessionPreferredSampleRate: 48000,
        audioSessionPreferredIOBufferDuration: 0.02,
      ),
    );
  }

  @override
  Future<void> incoming({
    required String id,
    required String name,
    required String handle,
    required Duration ringTime,
  }) => _guard(() async {
    final p = _calls[id] = _params(
      id: id,
      name: name,
      handle: handle,
      ringTime: ringTime,
    );
    await FlutterCallkitIncoming.showCallkitIncoming(p);
  });

  @override
  Future<void> outgoing({
    required String id,
    required String name,
    required String handle,
  }) => _guard(() async {
    final p = _calls[id] = _params(id: id, name: name, handle: handle);
    await FlutterCallkitIncoming.startCall(p);
  });

  @override
  Future<void> connected(String id, {required bool outgoing}) =>
      _guard(() async {
        final p = _calls[id];
        if (!outgoing && Platform.isAndroid && p != null) {
          // answered in the app: the ringing notification goes away
          await FlutterCallkitIncoming.hideCallkitIncoming(p);
        }
        await FlutterCallkitIncoming.setCallConnected(id);
      });

  @override
  Future<void> ended(String id) => _guard(() async {
    _calls.remove(id);
    await FlutterCallkitIncoming.endCall(id);
  });

  @override
  Future<void> muted(String id, {required bool muted}) =>
      _guard(() => FlutterCallkitIncoming.muteCall(id, isMuted: muted));

  static Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } on Object catch (e) {
      // the call still works in the app's own screen
      debugPrint('callkit: $e');
    }
  }
}
