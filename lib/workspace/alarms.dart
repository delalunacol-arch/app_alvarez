import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'forms.dart';
import '../retro_sound.dart';

Future<void> sendAlarm(BuildContext context, HomeData home) async {
  final contacts = await home.client.rpc<List>(
    'alarm_contacts',
    params: {'p_family': home.id},
  );
  if (!context.mounted) return;
  if (contacts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Para enviar una alarma necesitas otro integrante activo en tu hogar.',
        ),
      ),
    );
    return;
  }
  final people = {
    for (final p in contacts)
      "${p['display_name']} · ${p['user_id'].toString().substring(0, 4)}":
          p['user_id'],
  };
  final v = await formValues(context, 'Enviar alarma', [
    Entry(
      'Destinatario',
      options: ['Toda la familia', 'Familia principal', ...people.keys],
    ),
    const Entry('Título'),
    const Entry('Mensaje', optional: true),
    const Entry('Prioridad', options: ['suave', 'importante', 'urgente']),
    const Entry('Enviar en minutos', number: true, initial: '0'),
  ]);
  if (v == null) return;
  final target = v['Destinatario'];
  await home.client.from('family_alarms').insert({
    'family_id': home.id,
    'target_scope': people.containsKey(target)
        ? 'usuario'
        : target == 'Toda la familia'
        ? 'todos'
        : 'familia_principal',
    'target_user_id': people[target],
    'urgency': v['Prioridad'],
    'title': v['Título'],
    'message': v['Mensaje'],
    'scheduled_for': DateTime.now()
        .toUtc()
        .add(Duration(minutes: int.parse(v['Enviar en minutos']!)))
        .toIso8601String(),
  });
}

class AlarmCenter extends StatefulWidget {
  const AlarmCenter({
    super.key,
    required this.home,
    required this.builder,
    required this.chat,
  });
  final HomeData home;
  final Widget Function(List<RowData> rows, bool active) builder;
  final VoidCallback chat;
  @override
  State<AlarmCenter> createState() => _AlarmState();
}

class _AlarmState extends State<AlarmCenter>
    with SingleTickerProviderStateMixin {
  late final AnimationController pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
  );
  late final StreamSubscription subscription;
  late final Timer clock;
  Timer? vibrate;
  List<RowData> rows = [], eligible = [];
  RowData? active;
  bool muted = false;
  bool busy = false;
  int generation = 0;
  final seen = <String>{};
  @override
  void initState() {
    super.initState();
    subscription = widget.home.client
        .from('family_alarms')
        .stream(primaryKey: ['id'])
        .eq('family_id', widget.home.id)
        .order('created_at', ascending: false)
        .listen(
          (data) {
            rows = data;
            refresh();
          },
          onError: (_) {
            if (mounted) setState(() => rows = []);
          },
        );
    clock = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
  }

  Future<void> refresh() async {
    final seq = ++generation;
    try {
      final candidates = rows
          .where(
            (r) =>
                ['activa', 'vista'].contains(r['status']) &&
                !DateTime.parse(r['scheduled_for']).isAfter(DateTime.now()) &&
                r['sender_id'] != widget.home.uid,
          )
          .toList();
      final deliveries = candidates.isEmpty
          ? []
          : await widget.home.client
                .from('alarm_recipients')
                .select('alarm_id')
                .eq('user_id', widget.home.uid)
                .isFilter('acknowledged_at', null)
                .inFilter('alarm_id', candidates.map((r) => r['id']).toList());
      if (!mounted || seq != generation) return;
      eligible = candidates
          .where((r) => deliveries.any((d) => d['alarm_id'] == r['id']))
          .toList();
      final next = eligible.where((r) => r['urgency'] != 'suave').firstOrNull;
      if (next?['id'] != active?['id']) {
        stop();
        active = next;
        muted = false;
        if (next != null) {
          if (!MediaQuery.disableAnimationsOf(context)) {
            pulse.repeat(reverse: true);
          }
          retro.play(next['sound_key'], loop: true);
          vibrate = Timer.periodic(const Duration(seconds: 2), (_) {
            if (retro.enabled && retro.volume > 0) {
              HapticFeedback.mediumImpact();
            }
          });
        }
      }
      for (final r in eligible.where((r) => r['urgency'] == 'suave')) {
        if (active == null && seen.add(r['id'])) retro.play('alarm_soft');
      }
      setState(() {});
    } catch (_) {
      if (mounted) setState(() {});
    }
  }

  void stop() {
    vibrate?.cancel();
    pulse.stop();
    retro.stop();
  }

  @override
  void dispose() {
    clock.cancel();
    subscription.cancel();
    stop();
    pulse.dispose();
    super.dispose();
  }

  Future<void> answer(String reply) async {
    if (busy) return;
    stop();
    muted = true;
    setState(() => busy = true);
    try {
      await widget.home.client.rpc(
        'answer_alarm',
        params: {'p_id': active!['id'], 'p_reply': reply},
      );
      stop();
      active = null;
      await refresh();
      if (mounted && reply == 'Responder en el chat') widget.chat();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.builder(rows, eligible.isNotEmpty),
      if (active != null)
        Positioned.fill(
          child: Material(
            child: AnimatedBuilder(
              animation: pulse,
              builder: (_, _) => Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: const Color(0xffbb4535),
                    width: 4 + 6 * pulse.value,
                  ),
                ),
                child: SafeArea(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(26),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.notifications_active,
                            size: 64,
                            color: Color(0xffbb4535),
                          ),
                          Text(active!['urgency'].toString().toUpperCase()),
                          Text(
                            active!['title'],
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          Text(active!['message']),
                          if (muted) const Text('Sonido detenido'),
                          const SizedBox(height: 24),
                          for (final reply in [
                            'Entendido',
                            'Voy en camino',
                            'Responder en el chat',
                          ])
                            FilledButton.tonal(
                              onPressed: busy ? null : () => answer(reply),
                              child: Text(
                                reply == 'Entendido'
                                    ? '¡Entendido! (Detener)'
                                    : reply,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

class AlarmHistory extends StatelessWidget {
  const AlarmHistory({super.key, required this.home, required this.rows});
  final HomeData home;
  final List<RowData> rows;
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      FilledButton.icon(
        icon: const Icon(Icons.add_alert),
        label: const Text('Enviar alarma'),
        onPressed: () async {
          try {
            await sendAlarm(context, home);
          } catch (e) {
            if (context.mounted) showFailure(context, e);
          }
        },
      ),
      if (rows.isEmpty) const ListTile(title: Text('Todavía no hay alarmas.')),
      for (final r in rows)
        Card(
          child: ListTile(
            title: Text(r['title']),
            subtitle: Text(
              "${r['sender_id'] == home.uid ? 'Enviada' : 'Recibida'} · ${r['urgency']} · ${r['status']}\n${r['message']}",
            ),
            trailing: ['activa', 'vista'].contains(r['status'])
                ? IconButton(
                    tooltip: r['sender_id'] == home.uid
                        ? 'Cancelar'
                        : 'Entendido',
                    icon: Icon(
                      r['sender_id'] == home.uid
                          ? Icons.cancel_outlined
                          : Icons.done,
                    ),
                    onPressed: () async {
                      try {
                        await home.client.rpc(
                          'answer_alarm',
                          params: {
                            'p_id': r['id'],
                            'p_reply': r['sender_id'] == home.uid
                                ? 'cancelar'
                                : 'Entendido',
                          },
                        );
                      } catch (e) {
                        if (context.mounted) showFailure(context, e);
                      }
                    },
                  )
                : null,
          ),
        ),
    ],
  );
}
