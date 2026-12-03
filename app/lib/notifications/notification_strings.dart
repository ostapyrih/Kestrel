import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'notification_models.dart';

const _uk = <String, String>{
  'n_title': 'Сповіщення',
  'n_enable': 'Сповіщення про повідомлення',
  'n_content': 'Показувати текст',
  'n_content_hint': 'Інакше лише «Нове повідомлення»',
  'n_sound': 'Звук',
  'n_new_message': 'Нове повідомлення',
  'n_new_messages': 'Нових повідомлень: {n}',
  'n_mute_chat': 'Вимкнути сповіщення чату',
  'n_unmute_chat': 'Увімкнути сповіщення чату',
  'n_background': 'Тримати зʼєднання',
  'n_background_hint': 'Постійне сповіщення, щоб Android не зупиняв вузол',
  'n_battery': 'Дозволити роботу без обмежень батареї',
  'n_battery_why':
      'Щоб повідомлення приходили у фоні, Android не повинен «присипляти» '
      'Kestrel. Дозвольте роботу без обмежень батареї на наступному екрані.',
  'n_allow': 'Дозволити',
  'n_later': 'Пізніше',
  'n_fg_title': 'Kestrel підключено',
  'n_fg_text': 'Тримає зʼєднання з мережею для нових повідомлень',
  'n_ios_info':
      'iOS не дає програмам без Apple-сервера (APNs) отримувати повідомлення '
      'миттєво. Kestrel тримає зʼєднання, поки програма відкрита, а у фоні '
      'iOS сама час від часу будить його, щоб перевірити пошту на вузлі; '
      'коли саме і як часто, вирішує iOS (від хвилин до годин), тож '
      'сповіщення можуть запізнюватися. Якщо програму закрито свайпом, '
      'перевірок не буде.',
  'n_enable_hint': 'Коли застосунок у фоні',
  'n_enable_desktop': 'Сповіщення системи',
  'n_enable_hint_desktop': 'Коли вікно згорнуте або в треї',
  'n_sound_mobile': 'Звук і вібрація',
  'n_bg_section': 'Робота у фоні',
  'n_battery_row': 'Оптимізація батареї',
  'n_battery_on': 'Увімкнена: вимкніть для Kestrel',
  'n_battery_off': 'Вимкнена для Kestrel',
  'n_muted_section': 'Вимкнені чати',
  'n_unmute': 'Увімкнути',
  'n_mute_for': 'Вимкнути сповіщення',
  'n_mute_hour': 'На годину',
  'n_mute_morning': 'До ранку',
  'n_mute_forever': 'Доки не ввімкну',
  'n_muted_forever': 'завжди',
  'n_muted_morning': 'до ранку',
  'n_muted_until': 'до {t}',
  'n_tray_badge': 'Лічильник на значку в треї',
};

const _en = <String, String>{
  'n_title': 'Notifications',
  'n_enable': 'Message notifications',
  'n_content': 'Show text',
  'n_content_hint': 'Otherwise only "New message"',
  'n_sound': 'Sound',
  'n_new_message': 'New message',
  'n_new_messages': '{n} new messages',
  'n_mute_chat': 'Mute chat notifications',
  'n_unmute_chat': 'Unmute chat notifications',
  'n_background': 'Keep the connection',
  'n_background_hint':
      'A persistent notification so Android does not stop the node',
  'n_battery': 'Allow unrestricted battery use',
  'n_battery_why':
      'To receive messages in the background Android must not put Kestrel '
      'to sleep. Allow unrestricted battery use on the next screen.',
  'n_allow': 'Allow',
  'n_later': 'Later',
  'n_fg_title': 'Kestrel is connected',
  'n_fg_text': 'Keeping the network connection for new messages',
  'n_ios_info':
      'Without an Apple push server (APNs) iOS cannot deliver messages '
      'instantly. Kestrel keeps its connection while the app is open; in '
      'the background iOS wakes it up from time to time to check the mail '
      'node, and iOS decides when and how often (minutes to hours), so '
      'notifications can be late. If you swipe the app away there are no '
      'checks.',
  'n_enable_hint': 'When the app is in the background',
  'n_enable_desktop': 'System notifications',
  'n_enable_hint_desktop': 'When the window is minimised or in the tray',
  'n_sound_mobile': 'Sound and vibration',
  'n_bg_section': 'Running in the background',
  'n_battery_row': 'Battery optimisation',
  'n_battery_on': 'On: turn it off for Kestrel',
  'n_battery_off': 'Off for Kestrel',
  'n_muted_section': 'Muted chats',
  'n_unmute': 'Unmute',
  'n_mute_for': 'Mute notifications',
  'n_mute_hour': 'For an hour',
  'n_mute_morning': 'Until morning',
  'n_mute_forever': 'Until I unmute',
  'n_muted_forever': 'always',
  'n_muted_morning': 'until morning',
  'n_muted_until': 'until {t}',
  'n_tray_badge': 'Unread count on the tray icon',
};

String notifText(
  String lang,
  String key, [
  Map<String, String> args = const {},
]) {
  var s = (lang == 'en' ? _en[key] : _uk[key]) ?? _uk[key] ?? key;
  args.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

/// [notifText] for the language of [context].
String nf(
  BuildContext context,
  String key, [
  Map<String, String> args = const {},
]) => notifText(Strings.of(context).lang, key, args);

/// Words for notifications in [lang] (no BuildContext needed).
NotificationText notificationTextFor(String lang) => NotificationText(
  appName: 'Kestrel',
  newMessage: notifText(lang, 'n_new_message'),
  newMessages: (n) => notifText(lang, 'n_new_messages', {'n': '$n'}),
);
