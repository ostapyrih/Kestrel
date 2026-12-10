import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';

/// Strings of the location and paper message screens (Ukrainian default,
/// English fallback), kept apart from the main l10n tables like the call
/// and LoRa strings.
String sst(
  BuildContext context,
  String key, [
  Map<String, String> args = const {},
]) {
  final lang = Strings.of(context).lang;
  var s = (lang == 'en' ? _en[key] : _uk[key]) ?? _uk[key] ?? key;
  args.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

const _uk = <String, String>{
  // paper messages (PaperMessage.dc.html)
  'paper_title': 'Паперове повідомлення',
  'paper_hint':
      'Зашифроване повідомлення для {name} у вигляді QR-коду або посилання. '
      'Його можна роздрукувати, сфотографувати чи передати будь-як: '
      'прочитати зможе лише {name}.',
  'paper_text': 'Текст',
  'paper_bytes': '{used} з ~{limit} байт',
  'paper_make': 'Створити код',
  'paper_copy': 'Копіювати посилання',
  'paper_share': 'Поділитися',
  'paper_copied': 'Посилання скопійовано',
  'paper_saved_hint':
      'Повідомлення є в чаті як записане на папір. Змінили текст? Створіть '
      'новий код.',
  'paper_unknown_key':
      'Ключ співрозмовника ще невідомий: він має хоч раз зʼявитися в мережі '
      '(анонс), тоді можна писати на папері.',
  'paper_too_long': 'Текст не вміщається в один QR-код',
  'paper_failed': 'Не вдалося створити код',
  'paper_received_title': 'Отримали паперове?',
  'paper_scan': 'Відсканувати QR',
  'paper_paste': 'Вставити посилання lxm://',
  'paper_paste_title': 'Посилання lxm://',
  'paper_read': 'Прочитати',
  'paper_cancel': 'Скасувати',
  'paper_in_delivered': 'Повідомлення прочитано, воно в чаті',
  'paper_in_duplicate': 'Це повідомлення вже є в чаті',
  'paper_in_invalid': 'Це не паперове повідомлення LXMF',
  'paper_in_not_for_us': 'Повідомлення адресоване не вам',
  'paper_in_failed': 'Не вдалося зберегти повідомлення',
  // location (LocationShare.dc.html, DesktopLocation.dc.html)
  'loc_title': 'Місце для {name}',
  'loc_current': 'Поточне місце',
  'loc_locating': 'Визначаю місце…',
  'loc_accuracy': '±{m} м',
  'loc_refresh': 'Уточнити',
  'loc_send_once': 'Надіслати один раз',
  'loc_live_title': 'Ділитися наживо',
  'loc_live_start': 'Почати ділитися',
  'loc_live_stop': 'Перестати ділитися',
  'loc_live_until': 'Ділитеся до {time}',
  'loc_min': '{n} хв',
  'loc_hour': '{n} год',
  'loc_hint':
      'Місце йде в полі телеметрії LXMF, тож його побачать і в Sideband. '
      'Через LoRa оновлення рідшають, щоб не забивати ефір.',
  'loc_desktop_hint':
      'На компʼютері місце береться з системи, а якщо його немає, '
      'координати можна вписати.',
  'loc_lat': 'Широта',
  'loc_lon': 'Довгота',
  'loc_bad_coords':
      'Координати мають бути числами: широта від −90 до 90, '
      'довгота від −180 до 180',
  'loc_denied': 'Немає дозволу на місце: увімкніть його в налаштуваннях',
  'loc_off': 'Служби геолокації вимкнено',
  'loc_failed': 'Не вдалося визначити місце',
  'loc_bubble': 'Місце',
  'loc_open_map': 'Відкрити на карті',
  'loc_updated': 'оновлено {time}',
};

const _en = <String, String>{
  'paper_title': 'Paper message',
  'paper_hint':
      'An encrypted message for {name} as a QR code or a link. Print it, '
      'photograph it or pass it on any way you like: only {name} can read it.',
  'paper_text': 'Text',
  'paper_bytes': '{used} of ~{limit} bytes',
  'paper_make': 'Create code',
  'paper_copy': 'Copy link',
  'paper_share': 'Share',
  'paper_copied': 'Link copied',
  'paper_saved_hint':
      'The message is in the chat as written to paper. Changed the text? '
      'Create a new code.',
  'paper_unknown_key':
      "The contact's key is not known yet: once they appear on the network "
      '(an announce), you can write to them on paper.',
  'paper_too_long': 'The text does not fit one QR code',
  'paper_failed': 'Could not create the code',
  'paper_received_title': 'Got a paper message?',
  'paper_scan': 'Scan QR code',
  'paper_paste': 'Paste an lxm:// link',
  'paper_paste_title': 'lxm:// link',
  'paper_read': 'Read',
  'paper_cancel': 'Cancel',
  'paper_in_delivered': 'Message read, it is in the chat',
  'paper_in_duplicate': 'This message is already in the chat',
  'paper_in_invalid': 'This is not an LXMF paper message',
  'paper_in_not_for_us': 'The message is addressed to someone else',
  'paper_in_failed': 'Could not save the message',
  'loc_title': 'Location for {name}',
  'loc_current': 'Current location',
  'loc_locating': 'Finding your location…',
  'loc_accuracy': '±{m} m',
  'loc_refresh': 'Refresh',
  'loc_send_once': 'Send once',
  'loc_live_title': 'Share live',
  'loc_live_start': 'Start sharing',
  'loc_live_stop': 'Stop sharing',
  'loc_live_until': 'Sharing until {time}',
  'loc_min': '{n} min',
  'loc_hour': '{n} h',
  'loc_hint':
      'The location goes in the LXMF telemetry field, so Sideband shows it '
      'too. Over LoRa updates come less often to keep the air free.',
  'loc_desktop_hint':
      'On a computer the location comes from the system; without it, type '
      'the coordinates in.',
  'loc_lat': 'Latitude',
  'loc_lon': 'Longitude',
  'loc_bad_coords':
      'Coordinates must be numbers: latitude from −90 to 90, '
      'longitude from −180 to 180',
  'loc_denied': 'No location permission: allow it in the settings',
  'loc_off': 'Location services are off',
  'loc_failed': 'Could not find your location',
  'loc_bubble': 'Location',
  'loc_open_map': 'Open in a map',
  'loc_updated': 'updated {time}',
};
