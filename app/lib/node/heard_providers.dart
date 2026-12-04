import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/database.dart';
import '../providers.dart';
import 'heard.dart';

/// The `heard` table of the app database.
final heardStoreProvider = Provider<HeardStore>(
  (ref) => HeardStore(ref.watch(repoProvider).adb),
);

/// Heard over LoRa (this device's radio or a sibling's), newest first.
final loraHeardProvider = StreamProvider<List<HeardRow>>((ref) {
  final s = ref.watch(heardStoreProvider);
  return s.watch(
    () => s.list(loraOnly: true, limit: 100),
    coalesce: AppDatabase.announceCoalesce,
  );
});
