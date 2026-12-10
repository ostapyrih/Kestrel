import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'call_service.dart';
import 'system_call_ui.dart';

/// Calls on the node's LXST phone. Read once at start (HomeShell) so
/// incoming calls ring from the first moment.
final callServiceProvider = Provider<CallService>((ref) {
  final node = ref.watch(nodeProvider);
  final s = CallService(
    repo: ref.watch(repoProvider),
    telephone: () => node.telephone,
    telephoneChanges: node.telephoneChanges,
    // CallKit / Telecom: rings on the lock screen, shows in the call list
    system: platformSystemCallUi(),
  );
  ref.onDispose(s.close);
  return s;
});

/// The call to show, null when there is none.
final callViewProvider = StreamProvider<CallView?>((ref) async* {
  final s = ref.watch(callServiceProvider);
  yield s.view;
  yield* s.views;
});

/// The call screen is hidden behind a bar (the user opened the chat).
class CallMinimized extends Notifier<bool> {
  @override
  bool build() {
    // every new call opens full
    ref.listen(callViewProvider, (prev, next) {
      final was = prev?.value?.active ?? false;
      final now = next.value?.active ?? false;
      if (now && !was) state = false;
    });
    return false;
  }

  void set(bool v) => state = v;
}

final callMinimizedProvider = NotifierProvider<CallMinimized, bool>(
  CallMinimized.new,
);
