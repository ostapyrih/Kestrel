import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reticulum/reticulum.dart';

import '../l10n/strings.dart';
import '../node/node_service.dart';
import '../providers.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'propagation_nodes_screen.dart';

/// Strings of the "Mail via node" feature (Ukrainian default, English
/// fallback), kept apart from the main table like the updater strings.
String pt(
  BuildContext context,
  String key, [
  Map<String, String> args = const {},
]) {
  final en = Strings.of(context).lang == 'en';
  var s = (en ? _en[key] : _uk[key]) ?? _uk[key] ?? key;
  args.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

/// Label of a message route (`direct`, `propagated`, ...).
String routeLabel(BuildContext context, String route) => switch (route) {
  'via_bridge' => Strings.of(context).t('route_via_bridge'),
  'propagated' => pt(context, 'mail_route_node'),
  _ => route,
};

const _uk = <String, String>{
  'mail_title': 'Пошта через вузол',
  'mail_hint':
      'Якщо співрозмовник не в мережі, повідомлення чекає на вузлі, і він '
      'забере його пізніше.',
  'mail_auto': 'Вибирати вузол автоматично',
  'mail_auto_hint': 'Найближчий, що відповідає',
  'mail_current': 'Поточний вузол',
  'mail_all_nodes': 'Усі вузли',
  'mail_last_title': 'Остання перевірка',
  'mail_check': 'Перевірити',
  'mail_route_node': 'через вузол',
  'mail_node_auto': 'Автоматично (найближчий вузол)',
  'mail_node_none': 'Вузол ще не знайдено',
  'mail_nodes_empty':
      'Жодного вузла розсилки ще не чути. Вони зʼявляються з анонсів мережі.',
  'mail_node_hops': 'стрибків: {n}',
  'mail_node_disabled': 'вимкнений',
  'mail_node_cost': 'вартість штампа {c}',
  'mail_node_seen': 'чутно {t}',
  'mail_node_pinned': 'закріплений',
  'mail_node_unknown': 'Невідомий вузол {h}',
  'mail_interval': 'Перевіряти пошту',
  'mail_interval_off': 'Вручну',
  'mail_interval_min': 'кожні {n} хв',
  'mail_interval_hour': 'щогодини',
  'mail_check_now': 'Перевірити пошту',
  'mail_checking': 'Перевіряємо...',
  'mail_phase_path': 'Шукаємо шлях до вузла...',
  'mail_phase_link': 'Зʼєднуємося з вузлом...',
  'mail_phase_list': 'Запитуємо список листів...',
  'mail_phase_receive': 'Завантажуємо листи... {p}%',
  'mail_phase_persist': 'Зберігаємо листи...',
  'mail_phase_confirm': 'Підтверджуємо отримання...',
  'mail_never': 'Пошту ще не перевіряли',
  'mail_result_ok': 'нових листів: {n}',
  'mail_result_ok_left': 'нових листів: {n}, ще на вузлі: {m}',
  'mail_err_noNode': 'вузол не знайдено',
  'mail_err_nodeDisabled': 'вузол не приймає листи',
  'mail_err_noPath': 'немає шляху до вузла',
  'mail_err_linkFailed': 'не вдалося зʼєднатися з вузлом',
  'mail_err_noIdentity': 'вузол не розпізнав вашу ідентичність',
  'mail_err_noAccess': 'вузол не дозволяє вам забирати пошту',
  'mail_err_transferFailed': 'передача перервалася',
  'mail_err_invalidResponse': 'вузол відповів незрозуміло',
  'mail_err_timeout': 'вузол не відповів вчасно',
  'mail_err_disabled': 'на цьому пристрої перевірку вимкнено',
  'mail_err_stopped': 'зупинено',
  'send_via_node': 'Надіслати через вузол',
  'mail_change': 'Змінити',
  'mail_nodes_title': 'Вузол розсилки',
  'mail_search': 'Пошук за назвою або хешем',
  'mail_search_none': 'Нічого не знайдено',
  'mail_node_default': 'типовий',
  'mail_node_current_badge': 'зараз',
  'mail_node_reset': 'Скинути до типового',
  'mail_node_default_down': 'Типовий вузол недоступний, використовуємо {node}',
  'mail_node_default_down_none': 'Типовий вузол недоступний',
  'mail_node_not_heard': 'ще не чути',
  'mail_node_heard': 'чутно {t}',
};

const _en = <String, String>{
  'mail_title': 'Mail via node',
  'mail_hint':
      'If the other person is offline, the message waits on the node and '
      'they fetch it later.',
  'mail_auto': 'Choose the node automatically',
  'mail_auto_hint': 'The nearest one that answers',
  'mail_current': 'Current node',
  'mail_all_nodes': 'All nodes',
  'mail_last_title': 'Last check',
  'mail_check': 'Check',
  'mail_route_node': 'via node',
  'mail_node_auto': 'Automatic (nearest node)',
  'mail_node_none': 'No node found yet',
  'mail_nodes_empty':
      'No propagation node heard yet. They show up from network announces.',
  'mail_node_hops': '{n} hops',
  'mail_node_disabled': 'disabled',
  'mail_node_cost': 'stamp cost {c}',
  'mail_node_seen': 'heard {t}',
  'mail_node_pinned': 'pinned',
  'mail_node_unknown': 'Unknown node {h}',
  'mail_interval': 'Check mail',
  'mail_interval_off': 'Manually',
  'mail_interval_min': 'every {n} min',
  'mail_interval_hour': 'hourly',
  'mail_check_now': 'Check mail',
  'mail_checking': 'Checking...',
  'mail_phase_path': 'Looking for a path to the node...',
  'mail_phase_link': 'Connecting to the node...',
  'mail_phase_list': 'Asking for the message list...',
  'mail_phase_receive': 'Downloading messages... {p}%',
  'mail_phase_persist': 'Saving messages...',
  'mail_phase_confirm': 'Confirming receipt...',
  'mail_never': 'Mail has not been checked yet',
  'mail_result_ok': 'new messages: {n}',
  'mail_result_ok_left': 'new messages: {n}, still on the node: {m}',
  'mail_err_noNode': 'no node found',
  'mail_err_nodeDisabled': 'the node does not accept messages',
  'mail_err_noPath': 'no path to the node',
  'mail_err_linkFailed': 'could not connect to the node',
  'mail_err_noIdentity': 'the node did not recognise your identity',
  'mail_err_noAccess': 'the node does not let you fetch mail',
  'mail_err_transferFailed': 'transfer interrupted',
  'mail_err_invalidResponse': 'unexpected answer from the node',
  'mail_err_timeout': 'the node did not answer in time',
  'mail_err_disabled': 'checking is turned off on this device',
  'mail_err_stopped': 'stopped',
  'send_via_node': 'Send via node',
  'mail_change': 'Change',
  'mail_nodes_title': 'Propagation node',
  'mail_search': 'Search by name or hash',
  'mail_search_none': 'Nothing found',
  'mail_node_default': 'default',
  'mail_node_current_badge': 'current',
  'mail_node_reset': 'Reset to default',
  'mail_node_default_down': 'Default node unreachable, using {node}',
  'mail_node_default_down_none': 'Default node unreachable',
  'mail_node_not_heard': 'not heard yet',
  'mail_node_heard': 'heard {t}',
};

/// One-line description of a sync result, e.g. `new messages: 2`.
String syncResultText(BuildContext context, LxmSyncResult r) {
  if (r.ok) {
    return r.remaining > 0
        ? pt(context, 'mail_result_ok_left', {
            'n': '${r.delivered}',
            'm': '${r.remaining}',
          })
        : pt(context, 'mail_result_ok', {'n': '${r.delivered}'});
  }
  return pt(context, 'mail_err_${r.error.name}');
}

/// Text for a sync phase while it is running.
String syncPhaseText(BuildContext context, LxmSyncProgress p) =>
    switch (p.phase) {
      LxmSyncPhase.pathRequested => pt(context, 'mail_phase_path'),
      LxmSyncPhase.linkEstablishing => pt(context, 'mail_phase_link'),
      LxmSyncPhase.listing => pt(context, 'mail_phase_list'),
      LxmSyncPhase.receiving => pt(context, 'mail_phase_receive', {
        'p': '${(p.progress * 100).round()}',
      }),
      LxmSyncPhase.persisting => pt(context, 'mail_phase_persist'),
      LxmSyncPhase.confirming => pt(context, 'mail_phase_confirm'),
      _ => pt(context, 'mail_checking'),
    };

String nodeShortHash(String hex) =>
    hex.length <= 12 ? hex : '${hex.substring(0, 8)}...';

String nodeLabel(LxmPropagationNode n) => n.name ?? nodeShortHash(n.hashHex);

String agoText(BuildContext context, DateTime t) {
  final d = DateTime.now().difference(t);
  final en = Strings.of(context).lang == 'en';
  if (d.inMinutes < 1) return en ? 'just now' : 'щойно';
  if (d.inHours < 1) {
    return en ? '${d.inMinutes} min ago' : '${d.inMinutes} хв тому';
  }
  if (d.inDays < 1) return en ? '${d.inHours} h ago' : '${d.inHours} год тому';
  return en ? '${d.inDays} d ago' : '${d.inDays} дн тому';
}

/// Live propagation state for the settings section.
final propagationProvider = StreamProvider<PropagationView>((ref) async* {
  final n = ref.watch(nodeProvider);
  await n.ready;
  yield n.propagation;
  yield* n.propagationChanges;
});

const _intervals = [0, 5, 15, 30, 60];

/// Settings -> "Mail via node" (`Network.dc.html`, `DesktopNetwork.dc.html`):
/// automatic choice, the current node (phone) or the heard nodes to pick
/// (desktop), the last check with "Check" and the check interval.
class PropagationSettingsSection extends ConsumerWidget {
  const PropagationSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final node = ref.read(nodeProvider);
    final v = ref.watch(propagationProvider).value;
    final desktop = SettingsPage.isDesktopPane(context);
    if (v == null) {
      return Column(
        key: const ValueKey('mail-section'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(pt(context, 'mail_title')),
          Text(Strings.of(context).t('starting')),
        ],
      );
    }
    void openList() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PropagationNodesScreen()),
    );
    final auto = v.choice != PropagationChoice.pinned;
    final checking = v.syncing;
    final check = OutlinedButton(
      key: const ValueKey('mail-check-now'),
      style: desktop
          ? null
          : OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
      onPressed: checking ? null : node.syncMail,
      child: Text(
        checking
            ? pt(context, 'mail_checking')
            : pt(context, desktop ? 'mail_check_now' : 'mail_check'),
      ),
    );
    String intervalLabel(int m) => switch (m) {
      0 => pt(context, 'mail_interval_off'),
      60 => pt(context, 'mail_interval_hour'),
      _ => pt(context, 'mail_interval_min', {'n': '$m'}),
    };
    final current = _intervals.contains(v.intervalMinutes)
        ? v.intervalMinutes
        : defaultPropagationIntervalMinutes;
    // the value with a chevron; a tap opens the choices in a MenuCard
    final interval = Builder(
      builder: (anchor) => InkWell(
        key: const ValueKey('mail-interval'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => showMenuCard(
          anchor,
          key: const ValueKey('mail-interval-menu'),
          width: 200,
          items: [
            for (final m in _intervals)
              MenuCardItem(
                intervalLabel(m),
                key: ValueKey('mail-interval-$m'),
                selected: m == current,
                onTap: () => node.setPropagationInterval(m),
              ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                intervalLabel(current),
                style: TextStyle(color: c.muted, fontSize: 14),
              ),
              const SizedBox(width: 4),
              Icon(Icons.expand_more, size: 18, color: c.muted),
            ],
          ),
        ),
      ),
    );
    final nodes = [...v.nodes]..sort((a, b) => a.hops.compareTo(b.hops));
    final active = v.active == null ? null : toHex(v.active!);
    return Column(
      key: const ValueKey('mail-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(pt(context, 'mail_title')),
        const SizedBox(height: 12),
        KCardList(
          children: [
            KestrelRow(
              title: pt(context, 'mail_auto'),
              subtitle: pt(context, 'mail_auto_hint'),
              trailing: Switch(
                key: const ValueKey('mail-auto-switch'),
                value: auto,
                onChanged: (on) {
                  if (on) {
                    node.resetPropagationNode();
                  } else if (active != null) {
                    node.setPropagationNode(active);
                  } else {
                    openList();
                  }
                },
              ),
            ),
            if (desktop)
              for (final n in nodes.take(6))
                KestrelRow(
                  key: ValueKey('mail-pick-${n.hashHex}'),
                  leading: _Check(on: n.hashHex == active),
                  title: nodeLabel(n),
                  subtitle: _shortHash(n.hashHex),
                  monoSubtitle: true,
                  trailing: Text(
                    pt(context, 'mail_node_hops', {'n': '${n.hops}'}),
                    style: TextStyle(color: c.muted, fontSize: 12.5),
                  ),
                  onTap: () => node.setPropagationNode(n.hashHex),
                )
            else
              KestrelRow(
                key: const ValueKey('mail-change'),
                title: pt(context, 'mail_current'),
                subtitle: currentNodeText(context, v),
                onTap: openList,
              ),
            if (desktop && nodes.length > 6)
              KestrelRow(
                key: const ValueKey('mail-change'),
                title: pt(context, 'mail_all_nodes'),
                onTap: openList,
              ),
            if (!desktop)
              KestrelRow(
                key: const ValueKey('mail-last'),
                title: pt(context, 'mail_last_title'),
                subtitle: lastCheckText(context, v),
                trailing: check,
              ),
            KestrelRow(title: pt(context, 'mail_interval'), trailing: interval),
          ],
        ),
        const SizedBox(height: 12),
        if (desktop)
          Row(
            children: [
              check,
              const SizedBox(width: 8),
              Flexible(child: _LastCheck(view: v)),
            ],
          )
        else
          Text(
            pt(context, 'mail_hint'),
            style: TextStyle(color: c.muted, fontSize: 13, height: 1.45),
          ),
      ],
    );
  }
}

String _shortHash(String h) =>
    h.length <= 8 ? h : '${h.substring(0, 4)}…${h.substring(h.length - 4)}';

/// The round check of a node row (`.check` / `.check.on`).
class _Check extends StatelessWidget {
  const _Check({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? c.accent : Colors.transparent,
        border: Border.all(color: on ? c.accent : c.muted, width: 1.5),
      ),
    );
  }
}

/// The node in use: name, pinned / default, hops and when it was heard.
String currentNodeText(BuildContext context, PropagationView view) {
  final n = view.activeNode;
  final label = n != null
      ? nodeLabel(n)
      : (view.active != null ? nodeShortHash(toHex(view.active!)) : null);
  final defaultDown =
      view.choice == PropagationChoice.defaultNode && view.defaultUnreachable;
  if (label == null) {
    return pt(
      context,
      defaultDown ? 'mail_node_default_down_none' : 'mail_node_none',
    );
  }
  if (defaultDown) {
    return pt(context, 'mail_node_default_down', {'node': label});
  }
  final name = switch (view.choice) {
    PropagationChoice.pinned => '$label (${pt(context, 'mail_node_pinned')})',
    PropagationChoice.defaultNode =>
      '$label (${pt(context, 'mail_node_default')})',
    PropagationChoice.automatic => label,
  };
  final detail = n != null
      ? nodeDetail(context, n)
      : pt(context, 'mail_node_not_heard');
  return '$name · $detail';
}

/// "3 min ago · new messages: 2", the phase while checking, or "never".
String lastCheckText(BuildContext context, PropagationView view) {
  if (view.syncing) return syncPhaseText(context, view.progress);
  final r = view.lastSync;
  if (r == null) return pt(context, 'mail_never');
  return '${agoText(context, r.at)} · ${syncResultText(context, r)}';
}

class _LastCheck extends StatelessWidget {
  const _LastCheck({required this.view});
  final PropagationView view;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final failed = !view.syncing && view.lastSync?.ok == false;
    return Text(
      lastCheckText(context, view),
      key: const ValueKey('mail-last'),
      style: TextStyle(color: failed ? c.danger : c.muted, fontSize: 13),
    );
  }
}

/// "Hops, last heard" detail line of a node.
String nodeDetail(BuildContext context, LxmPropagationNode n) => [
  pt(context, 'mail_node_hops', {'n': '${n.hops}'}),
  if (!n.enabled) pt(context, 'mail_node_disabled'),
  pt(context, 'mail_node_heard', {'t': agoText(context, n.lastSeen)}),
].join(' · ');
