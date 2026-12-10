import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';

/// Call strings (Ukrainian default, English fallback), kept apart from the
/// main l10n tables like the LoRa and NomadNet strings.
String ct(
  BuildContext context,
  String key, [
  Map<String, String> args = const {},
]) => ctFor(Strings.of(context).lang, key, args);

String ctFor(String lang, String key, [Map<String, String> args = const {}]) {
  var s = (lang == 'en' ? _en[key] : _uk[key]) ?? _uk[key] ?? key;
  args.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

const _uk = <String, String>{
  'call': 'Подзвонити',
  'call_dialing': 'Зʼєднання…',
  'call_ringing': 'Дзвоню…',
  'call_incoming': 'Вхідний дзвінок',
  'call_connecting': 'Підключення…',
  'call_internet': 'інтернет',
  'call_lora': 'LoRa',
  'call_mic': 'Мікрофон',
  'call_speaker': 'Динамік',
  'call_chat': 'Чат',
  'call_answer': 'Відповісти',
  'call_decline': 'Відхилити',
  'call_hangup': 'Завершити',
  'call_ended': 'Дзвінок завершено',
  'call_end_busy': 'Абонент зайнятий',
  'call_end_rejected': 'Абонент відхилив дзвінок',
  'call_end_noanswer': 'Немає відповіді',
  'call_end_unreachable': 'Не вдалося зʼєднатися',
  'call_no_mic': 'Немає доступу до мікрофона: вас не чути',
  'call_busy': 'Уже йде інший дзвінок',
  'call_unknown_key': 'Ключ співрозмовника ще невідомий. Дочекайтеся його анонсу і спробуйте ще раз.',
  'call_hint_lora':
      'Дзвінок через LoRa: Codec2 700C, звук як у рації і з затримкою. '
      'Для дзвінків увімкніть на RNode пресет «Дзвінки».',
  'call_hint_internet': 'Дзвінок наскрізно зашифрований Reticulum.',
  'call_notify_title': 'Вхідний дзвінок',
  'call_missed': 'Пропущений дзвінок',
  'call_ongoing': 'Дзвінок Kestrel',
  'call_perm_notify': 'Дозвольте сповіщення, щоб бачити вхідні дзвінки на заблокованому екрані.',
};

const _en = <String, String>{
  'call': 'Call',
  'call_dialing': 'Connecting…',
  'call_ringing': 'Ringing…',
  'call_incoming': 'Incoming call',
  'call_connecting': 'Connecting…',
  'call_internet': 'internet',
  'call_lora': 'LoRa',
  'call_mic': 'Microphone',
  'call_speaker': 'Speaker',
  'call_chat': 'Chat',
  'call_answer': 'Answer',
  'call_decline': 'Decline',
  'call_hangup': 'End',
  'call_ended': 'Call ended',
  'call_end_busy': 'Busy',
  'call_end_rejected': 'Call declined',
  'call_end_noanswer': 'No answer',
  'call_end_unreachable': 'Could not connect',
  'call_no_mic': 'No microphone access: the other side cannot hear you',
  'call_busy': 'Another call is in progress',
  'call_unknown_key': "The contact's key is not known yet. Wait for their announce and try again.",
  'call_hint_lora':
      'Call over LoRa: Codec2 700C, walkie-talkie sound with a delay. '
      'For calls, set the RNode to the "Calls" preset.',
  'call_hint_internet': 'The call is end-to-end encrypted by Reticulum.',
  'call_notify_title': 'Incoming call',
  'call_missed': 'Missed call',
  'call_ongoing': 'Kestrel call',
  'call_perm_notify':
      'Allow notifications to see incoming calls on the lock screen.',
};
