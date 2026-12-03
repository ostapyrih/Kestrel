import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';

/// LoRa / RNode strings (Ukrainian default, English fallback), kept apart
/// from the main l10n tables like the NomadNet and updater strings.
String lt(
  BuildContext context,
  String key, [
  Map<String, String> args = const {},
]) => ltFor(Strings.of(context).lang, key, args);

String ltFor(String lang, String key, [Map<String, String> args = const {}]) {
  var s = (lang == 'en' ? _en[key] : _uk[key]) ?? _uk[key] ?? key;
  args.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

const _uk = <String, String>{
  'lora_title': 'LoRa радіо',
  'lora_subtitle_off': 'RNode вимкнено',
  'lora_enable': 'Використовувати RNode (LoRa)',
  'lora_enable_hint':
      'Працює разом з інтернет-зʼєднанням: Reticulum використовує обидва.',
  'lora_regs_title': 'Місцеві правила радіозвʼязку',
  'lora_regs_body':
      'Ви самі відповідаєте за дотримання місцевих правил: дозволені частоти, '
      'максимальна потужність та обмеження робочого циклу (duty cycle) у вашій '
      'країні. Типові значення — піддіапазон ЄС 869,4–869,65 МГц на законному '
      'максимумі потужності (27 дБм ERP, duty cycle 10 %); це не юридична '
      'порада.',
  'lora_regs_accept': 'Розумію, увімкнути',
  'lora_cancel': 'Скасувати',
  'lora_device': 'Пристрій',
  'lora_no_device': 'Пристрій не вибрано',
  'lora_pick_ble': 'Обрати RNode (Bluetooth)',
  'lora_pick_usb': 'Обрати порт (USB)',
  'lora_change_device': 'Змінити',
  'lora_scanning': 'Пошук RNode…',
  'lora_scan_again': 'Шукати ще раз',
  'lora_no_devices_ble': 'RNode не знайдено. Увімкніть Bluetooth на RNode (режим сполучення) і повторіть.',
  'lora_no_devices_usb':
      'Послідовних портів не знайдено. Підключіть RNode по USB.',
  'lora_refresh': 'Оновити',
  'lora_pairing_hint': 'Перший раз ОС попросить PIN-код, який RNode показує на екрані (режим сполучення).',
  'lora_unsupported': 'Цей тип зʼєднання недоступний на цій платформі.',
  'lora_state_online': 'Підключено',
  'lora_state_connecting': 'Підключення…',
  'lora_state_offline': 'Не підключено',
  'lora_error': 'Помилка: {e}',
  'lora_firmware': 'Прошивка',
  'lora_platform': 'Платформа',
  'lora_last_packet': 'Останній пакет',
  'lora_last_packet_none': 'пакетів ще не було',
  'lora_rssi_snr': 'RSSI {rssi} dBm · SNR {snr} dB',
  'lora_bitrate': 'Швидкість в ефірі',
  'lora_bitrate_value': '{v} біт/с',
  'lora_airtime_packet': 'Ефір на пакет 500 Б',
  'lora_airtime_value': '≈ {s} с',
  'lora_airtime_used': 'Використано ефіру',
  'lora_airtime_used_value': '{short} % (15 с) · {long} % (1 год)',
  'lora_channel_load': 'Завантаження каналу',
  'lora_noise_floor': 'Рівень шуму',
  'lora_dbm': '{v} дБм',
  'lora_battery': 'Батарея RNode',
  'lora_battery_discharging': 'розряджається',
  'lora_battery_charging': 'заряджається',
  'lora_battery_charged': 'заряджено',
  'lora_battery_drain': '−{v} %/год, ≈ {h} год',
  'lora_temperature': 'Температура',
  'lora_celsius': '{v} °C',
  'lora_radio': 'Параметри радіо',
  'lora_preset': 'Пресет',
  'lora_preset_eu869': 'EU 869,525 МГц · 10 % (як Meshtastic EU_868)',
  'lora_preset_eu869_narrow': 'EU 869,618 МГц · 62,5 кГц · 10 % (вузький)',
  'lora_preset_reticulum_eu':
      'Reticulum EU 867,2 МГц · 1 % (приклад із документації)',
  'lora_preset_faster': 'Швидше (869,525 МГц, SF7, коротша дальність)',
  'lora_preset_longer': 'Далі (869,525 МГц, SF10, повільніше)',
  'lora_preset_custom': 'Свої значення',
  'lora_preset_source': 'Типово: під-діапазон EU 869,4–869,65 МГц, де дозволено 10 % ефіру (як у Meshtastic EU_868): 869,525 МГц, 125 кГц, SF8, CR 4/5, 7 дБм, ліміт ефіру 10 %.',
  'lora_duty': 'Ліміт ефіру (duty cycle), % за годину',
  'lora_err_longAirtimeLimit': 'Ліміт має бути від 0 до 100 %',
  'lora_frequency': 'Частота, МГц',
  'lora_bandwidth': 'Ширина смуги, кГц',
  'lora_sf': 'Spreading factor (SF)',
  'lora_cr': 'Coding rate (CR)',
  'lora_txpower': 'Потужність, дБм',
  'lora_txpower_hint':
      'Законний максимум на цій частоті: {max} дБм. Якщо плата слабша, '
      'RNode сам обмежить до свого максимуму.',
  'lora_txpower_over':
      'Більше за законний максимум на цій частоті ({max} дБм).',
  'lora_txpower_used': 'Потужність радіо',
  'lora_flow': 'Керування потоком (flow control)',
  'lora_flow_hint': 'Чекати сигналу «готово» від RNode між пакетами.',
  'lora_apply': 'Застосувати до радіо',
  'lora_applied': 'Параметри застосовано.',
  'lora_err_frequency': 'Частота має бути від 137 до 3000 МГц',
  'lora_err_bandwidth': 'Смуга має бути від 7,8 до 1625 кГц',
  'lora_err_txPower': 'Потужність має бути від 0 до 37 дБм',
  'lora_err_spreadingFactor': 'SF має бути від 5 до 12',
  'lora_err_codingRate': 'CR має бути від 5 до 8',
  'lora_err_number': 'Введіть число',
  'lora_warning_short':
      'Ви відповідаєте за місцеві правила: частоти, потужність, duty cycle.',
  'lora_large_hint':
      'Великі повідомлення та файли по LoRa не надсилаються (ліміт {kb} КБ).',
};

const _en = <String, String>{
  'lora_title': 'LoRa radio',
  'lora_subtitle_off': 'RNode is off',
  'lora_enable': 'Use an RNode (LoRa)',
  'lora_enable_hint':
      'Runs alongside the internet connection: Reticulum uses both.',
  'lora_regs_title': 'Local radio regulations',
  'lora_regs_body':
      'You are responsible for following the radio rules where you operate: '
      'allowed frequencies, maximum power and duty-cycle limits. The defaults '
      'use the 869.4-869.65 MHz EU sub-band at its legal maximum power '
      '(27 dBm ERP, 10 % duty cycle); this is not legal advice.',
  'lora_regs_accept': 'I understand, enable',
  'lora_cancel': 'Cancel',
  'lora_device': 'Device',
  'lora_no_device': 'No device selected',
  'lora_pick_ble': 'Choose an RNode (Bluetooth)',
  'lora_pick_usb': 'Choose a port (USB)',
  'lora_change_device': 'Change',
  'lora_scanning': 'Scanning for RNodes…',
  'lora_scan_again': 'Scan again',
  'lora_no_devices_ble':
      'No RNode found. Turn on Bluetooth pairing mode on the RNode and retry.',
  'lora_no_devices_usb': 'No serial ports found. Plug the RNode in over USB.',
  'lora_refresh': 'Refresh',
  'lora_pairing_hint': 'The first time the OS asks for the PIN the RNode shows on its display (pairing mode).',
  'lora_unsupported': 'This connection type is not available on this platform.',
  'lora_state_online': 'Connected',
  'lora_state_connecting': 'Connecting…',
  'lora_state_offline': 'Not connected',
  'lora_error': 'Error: {e}',
  'lora_firmware': 'Firmware',
  'lora_platform': 'Platform',
  'lora_last_packet': 'Last packet',
  'lora_last_packet_none': 'no packets yet',
  'lora_rssi_snr': 'RSSI {rssi} dBm · SNR {snr} dB',
  'lora_bitrate': 'On-air bitrate',
  'lora_bitrate_value': '{v} bit/s',
  'lora_airtime_packet': 'Airtime per 500 B packet',
  'lora_airtime_value': '≈ {s} s',
  'lora_airtime_used': 'Airtime used',
  'lora_airtime_used_value': '{short} % (15 s) · {long} % (1 h)',
  'lora_channel_load': 'Channel load',
  'lora_noise_floor': 'Noise floor',
  'lora_dbm': '{v} dBm',
  'lora_battery': 'RNode battery',
  'lora_battery_discharging': 'discharging',
  'lora_battery_charging': 'charging',
  'lora_battery_charged': 'charged',
  'lora_battery_drain': '−{v} %/h, ≈ {h} h left',
  'lora_temperature': 'Temperature',
  'lora_celsius': '{v} °C',
  'lora_radio': 'Radio parameters',
  'lora_preset': 'Preset',
  'lora_preset_eu869': 'EU 869.525 MHz · 10 % (like Meshtastic EU_868)',
  'lora_preset_eu869_narrow': 'EU 869.618 MHz · 62.5 kHz · 10 % (narrow)',
  'lora_preset_reticulum_eu': 'Reticulum EU 867.2 MHz · 1 % (manual example)',
  'lora_preset_faster': 'Faster (869.525 MHz, SF7, shorter range)',
  'lora_preset_longer': 'Longer range (869.525 MHz, SF10, slower)',
  'lora_preset_custom': 'Custom',
  'lora_preset_source': 'Default: the EU 869.4-869.65 MHz sub-band, where 10 % airtime is allowed (as in Meshtastic EU_868): 869.525 MHz, 125 kHz, SF8, CR 4/5, 7 dBm, 10 % airtime limit.',
  'lora_duty': 'Airtime limit (duty cycle), % per hour',
  'lora_err_longAirtimeLimit': 'The limit must be 0 to 100 %',
  'lora_frequency': 'Frequency, MHz',
  'lora_bandwidth': 'Bandwidth, kHz',
  'lora_sf': 'Spreading factor (SF)',
  'lora_cr': 'Coding rate (CR)',
  'lora_txpower': 'TX power, dBm',
  'lora_txpower_hint':
      'Legal maximum on this frequency: {max} dBm. If the board cannot do '
      'that, the RNode caps it at its own maximum.',
  'lora_txpower_over': 'Above the legal maximum on this frequency ({max} dBm).',
  'lora_txpower_used': 'Radio TX power',
  'lora_flow': 'Flow control',
  'lora_flow_hint': 'Wait for the RNode\'s "ready" signal between packets.',
  'lora_apply': 'Apply to the radio',
  'lora_applied': 'Parameters applied.',
  'lora_err_frequency': 'Frequency must be 137 to 3000 MHz',
  'lora_err_bandwidth': 'Bandwidth must be 7.8 to 1625 kHz',
  'lora_err_txPower': 'TX power must be 0 to 37 dBm',
  'lora_err_spreadingFactor': 'SF must be 5 to 12',
  'lora_err_codingRate': 'CR must be 5 to 8',
  'lora_err_number': 'Enter a number',
  'lora_warning_short':
      'You are responsible for local rules: frequencies, power, duty cycle.',
  'lora_large_hint':
      'Large messages and files are not sent over LoRa (limit {kb} KB).',
};
