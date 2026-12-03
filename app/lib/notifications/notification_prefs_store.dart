import '../storage/repo.dart';
import 'notification_models.dart';

/// Settings keys of the notification feature.
abstract final class NotifKeys {
  static const enabled = 'notif_enabled';
  static const content = 'notif_content';
  static const sound = 'notif_sound';
  static const muted = 'notif_muted';

  /// Desktop: the unread count on the tray icon (dock badge on macOS).
  static const trayBadge = 'tray_badge';

  /// Android foreground service ("Run in background"); default on.
  static const background = 'run_in_background';

  /// The one-time permission / battery explanations were shown.
  static const askedBattery = 'notif_asked_battery';
  static const askedPermission = 'notif_asked_permission';
}

/// Reads and writes [NotificationPrefs] in the settings table. Every flag
/// defaults to on; the mutes are a list of [muteKey]s.
class NotificationPrefsStore {
  NotificationPrefsStore(this.repo);
  final Repo repo;

  Future<NotificationPrefs> load() async => NotificationPrefs(
    enabled: flag(await repo.getSetting(NotifKeys.enabled)),
    showContent: flag(await repo.getSetting(NotifKeys.content)),
    sound: flag(await repo.getSetting(NotifKeys.sound)),
    mutedChats: parseMuted(await repo.getSetting(NotifKeys.muted)),
    mutedUntil: parseMuteUntil(await repo.getSetting(NotifKeys.muted)),
  );

  Future<bool> backgroundOn() async =>
      flag(await repo.getSetting(NotifKeys.background));

  Future<void> setFlag(String key, bool on) =>
      repo.setSetting(key, on ? '1' : '0');

  /// Mutes (until [until], or until unmuted when null) or unmutes a chat.
  /// Expired timed mutes are dropped on the way.
  Future<void> setMuted(
    String identity,
    String? peerHash,
    bool muted, {
    DateTime? until,
  }) async {
    final stored = await repo.getSetting(NotifKeys.muted);
    final keys = parseMuted(stored);
    final ends = parseMuteUntil(stored);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final e in ends.entries.toList()) {
      if (e.value <= now) {
        keys.remove(e.key);
        ends.remove(e.key);
      }
    }
    final k = muteKey(identity, peerHash);
    if (muted) {
      keys.add(k);
      if (until == null) {
        ends.remove(k);
      } else {
        ends[k] = until.millisecondsSinceEpoch;
      }
    } else {
      keys.remove(k);
      ends.remove(k);
    }
    await repo.setSetting(
      NotifKeys.muted,
      [for (final key in keys) ends[key] == null ? key : '$key\t${ends[key]}']
          .join('\n'),
    );
  }

  static bool flag(String? stored) => stored != '0';

  /// The muted keys; a line is `key` or `key<TAB>until-ms`.
  static Set<String> parseMuted(String? stored) => {
    for (final l in (stored ?? '').split('\n'))
      if (l.trim().isNotEmpty) l.split('\t').first.trim(),
  };

  /// When the timed mutes end (ms since epoch), by key.
  static Map<String, int> parseMuteUntil(String? stored) {
    final out = <String, int>{};
    for (final l in (stored ?? '').split('\n')) {
      final parts = l.split('\t');
      if (parts.length < 2) continue;
      final until = int.tryParse(parts[1].trim());
      if (until != null) out[parts[0].trim()] = until;
    }
    return out;
  }
}
