import 'dart:async';

import 'package:flutter/material.dart';

import '../util/dates.dart';
import 'scope.dart';
import 'theme.dart';

/// «Система на обслуговуванні» (sql/0025), as on the web: a superadmin
/// switches it on in Адміністрування; while it's on, everyone else sees a
/// banner over the CRM and can't use it — and the database refuses their
/// changes anyway.
class MaintenanceState {
  const MaintenanceState({this.on = false, this.message, this.since});
  final bool on;
  final String? message;
  final String? since;
}

/// The latest known state, shared by the gate and the switch.
final maintenance = ValueNotifier<MaintenanceState>(const MaintenanceState());

/// Asks the server; keeps the last known state when it can't be reached.
Future<void> refreshMaintenance(BuildContext context) async {
  try {
    final row = await context.storeRead.api.fetchMaintenance();
    if (row == null) return;
    maintenance.value = MaintenanceState(
      on: row['maintenance_mode'] == true,
      message: row['maintenance_message'] as String?,
      since: row['maintenance_since'] as String?,
    );
  } catch (_) {
    // Offline or not migrated yet.
  }
}

String _since(String? iso) {
  if (iso == null) return '';
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  return '${formatDateDMY(isoDate(d))} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Wraps the signed-in CRM: checks every 30 seconds and when the app comes
/// back to the foreground.
class MaintenanceGate extends StatefulWidget {
  const MaintenanceGate({super.key, required this.child, required this.onSignOut});
  final Widget child;
  final Future<void> Function() onSignOut;

  @override
  State<MaintenanceGate> createState() => _MaintenanceGateState();
}

class _MaintenanceGateState extends State<MaintenanceGate> with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) refreshMaintenance(context);
    });
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) refreshMaintenance(context);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) refreshMaintenance(context);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    return ValueListenableBuilder<MaintenanceState>(
      valueListenable: maintenance,
      builder: (context, m, child) {
        final banner = m.on && store.isSuperAdmin;
        final blocked = m.on && !store.isSuperAdmin;
        // The same tree whatever the state, so the CRM underneath is never
        // rebuilt from scratch when maintenance is switched on or off.
        return Stack(
          children: [
            Column(
              children: [
                if (banner)
                  Material(
                    color: context.c.alertSoft,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          children: [
                            const Text('🛠️ '),
                            Expanded(
                              child: Text(
                                'Режим обслуговування увімкнено — інші користувачі зараз не можуть працювати в CRM.',
                                style: TextStyle(color: context.c.alertText, fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox.shrink(),
                Expanded(
                  child: ExcludeSemantics(
                    excluding: blocked,
                    child: AbsorbPointer(
                      absorbing: blocked,
                      // Visible but not usable underneath.
                      child: Opacity(opacity: blocked ? 0.4 : 1, child: child),
                    ),
                  ),
                ),
              ],
            ),
            if (blocked)
              Positioned.fill(
                child: _MaintenanceCard(state: m, onSignOut: widget.onSignOut),
              ),
          ],
        );
      },
      child: widget.child,
    );
  }
}

class _MaintenanceCard extends StatelessWidget {
  const _MaintenanceCard({required this.state, required this.onSignOut});
  final MaintenanceState state;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Material(
      color: c.paper.withValues(alpha: 0.6),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('🛠️', style: TextStyle(fontSize: 40)),
                    const SizedBox(height: 10),
                    Text(
                      'Система на обслуговуванні',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      state.message ?? 'Зараз ми оновлюємо CRM. Вносити й переглядати дані тимчасово не можна — спробуйте трохи пізніше.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.inkSoft, height: 1.4),
                    ),
                    if (state.since != null) ...[
                      const SizedBox(height: 6),
                      Text('З ${_since(state.since)}', style: TextStyle(color: c.inkSoft, fontSize: 12)),
                    ],
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton(
                          onPressed: () => refreshMaintenance(context),
                          child: const Text('Перевірити знову'),
                        ),
                        OutlinedButton(onPressed: onSignOut, child: const Text('Вийти')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'CRM відкриється сама, щойно обслуговування закінчиться.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.inkSoft, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The superadmin's switch in Адміністрування.
class MaintenanceSwitch extends StatefulWidget {
  const MaintenanceSwitch({super.key, this.dense = false});
  final bool dense;

  @override
  State<MaintenanceSwitch> createState() => _MaintenanceSwitchState();
}

class _MaintenanceSwitchState extends State<MaintenanceSwitch> {
  bool _saving = false;

  Future<void> _set(bool on) async {
    String? message;
    if (on) {
      message = await showDialog<String>(context: context, builder: (_) => const _TurnOnDialog());
      if (message == null || !mounted) return;
    }
    final store = context.storeRead;
    setState(() => _saving = true);
    final ok = await store.online(
      () => store.api.setMaintenanceMode(on, message),
      done: on ? 'Режим обслуговування увімкнено' : 'Режим обслуговування вимкнено — CRM знову доступна',
      reload: false,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) await refreshMaintenance(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return ValueListenableBuilder<MaintenanceState>(
      valueListenable: maintenance,
      // Its own Material: the desktop sidebar paints a background of its own.
      builder: (context, m, _) => Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          dense: widget.dense,
          value: m.on,
          onChanged: _saving ? null : _set,
          activeThumbColor: c.alert,
          secondary: widget.dense ? null : Icon(Icons.construction_rounded, color: m.on ? c.alertText : c.inkSoft),
          title: const Text('Система на обслуговуванні', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(
            m.on
                ? 'Увімкнено${m.since == null ? '' : ' з ${_since(m.since)}'}. Інші користувачі не можуть працювати.'
                      '${m.message == null ? '' : '\n«${m.message}»'}'
                : 'Вимкнено',
          ),
        ),
      ),
    );
  }
}

/// Confirms switching on; returns the message for users ('' for none), or
/// null when cancelled.
class _TurnOnDialog extends StatefulWidget {
  const _TurnOnDialog();

  @override
  State<_TurnOnDialog> createState() => _TurnOnDialogState();
}

class _TurnOnDialogState extends State<_TurnOnDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Режим обслуговування', style: TextStyle(fontWeight: FontWeight.w800)),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Усі, крім суперадміністраторів, побачать банер і не зможуть працювати в CRM, доки ви його не вимкнете.',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          maxLength: 200,
          decoration: const InputDecoration(
            labelText: 'Повідомлення для користувачів (необов\'язково)',
            hintText: 'Оновлюємо систему до 18:00',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Скасувати')),
      FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: const Text('Так, увімкнути')),
    ],
  );
}
