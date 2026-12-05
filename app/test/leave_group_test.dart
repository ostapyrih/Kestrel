import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/group/group_runtime.dart';
import 'package:kestrel/group/group_service.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/identity_store.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/group_screens.dart';
import 'package:kestrel/screens/home_shell.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:kestrel_core/kestrel_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reticulum/reticulum.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixtures.dart';

/// A node whose group is real (two devices) but never syncs.
class _GroupNode extends FakeNode {
  _GroupNode(this._group);

  final GroupService _group;

  @override
  GroupService get group => _group;

  @override
  GroupRuntime? get groupRuntime => null;
}

/// A node still starting: its group keys are not loaded yet.
class _StartingNode extends _GroupNode {
  _StartingNode(super.group);

  @override
  Future<void> get ready => Completer<void>().future;
}

void main() {
  setUpAll(sqfliteFfiInit);

  Future<_GroupNode> node(WidgetTester tester, {bool alone = false}) async {
    late _GroupNode n;
    await tester.runAsync(() async {
      final adb = await AppDatabase.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      addTearDown(adb.close);
      final g = GroupService(repo: Repo(adb), secrets: MemorySecretStore());
      await g.init();
      if (!alone) {
        final other = await Identity.generate();
        g.state.devices.put(
          GroupDevice.of(other, name: 'Phone', platform: 't'),
        );
      }
      n = _GroupNode(g);
    });
    return n;
  }

  void english(WidgetTester tester) {
    tester.platformDispatcher.localeTestValue = const Locale('en');
    tester.platformDispatcher.localesTestValue = [const Locale('en')];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  }

  testWidgets('own device: "Leave the group" asks first, then leaves', (
    tester,
  ) async {
    english(tester);
    final n = await node(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: fixtureOverrides(conn: NodeConnection.online, node: n),
        child: const KestrelApp(home: MyDevicesScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(ValueKey('group-device-${n.group.ownId}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('device-remove')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('device-leave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leave-group-dialog')), findsOneWidget);
    expect(find.textContaining('keep everything'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leave-group-confirm')));
    await tester.pump();
    expect(n.leaveCalls, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('while the node starts, the page says so instead of failing', (
    tester,
  ) async {
    english(tester);
    late _StartingNode n;
    await tester.runAsync(() async {
      final adb = await AppDatabase.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      addTearDown(adb.close);
      n = _StartingNode(
        GroupService(repo: Repo(adb), secrets: MemorySecretStore()),
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: fixtureOverrides(conn: NodeConnection.offline, node: n),
        child: const KestrelApp(home: MyDevicesScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(find.text('Starting node...'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a device alone has nothing to leave', (tester) async {
    english(tester);
    final n = await node(tester, alone: true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: fixtureOverrides(conn: NodeConnection.online, node: n),
        child: const KestrelApp(home: MyDevicesScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(ValueKey('group-device-${n.group.ownId}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('device-leave')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('removed by another device: the home screen says so', (
    tester,
  ) async {
    english(tester);
    final n = FakeNode();
    await tester.pumpWidget(
      ProviderScope(
        overrides: fixtureOverrides(conn: NodeConnection.online, node: n),
        child: const KestrelApp(home: HomeShell()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    n.groupLeftC.add(const GroupLeft(removedBy: 'Laptop'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('group-left-dialog')), findsOneWidget);
    expect(find.textContaining('"Laptop" removed this device'), findsOneWidget);
  });
}
