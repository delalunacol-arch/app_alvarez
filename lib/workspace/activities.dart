import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'forms.dart';

class ActivityScreen extends StatefulWidget {
  const ActivityScreen({
    super.key,
    required this.home,
    required this.view,
    this.createOnOpen = false,
  });
  final bool createOnOpen;
  final HomeData home;
  final String view;
  @override
  State<ActivityScreen> createState() => _ActivityState();
}

class _ActivityState extends State<ActivityScreen> {
  @override
  void initState() {
    super.initState();
    if (widget.createOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) act(add);
      });
    }
  }

  HomeData get home => widget.home;
  String get kind => switch (widget.view) {
    'Eventos' => 'evento',
    'Compras' => 'compra',
    _ => 'servicio',
  };
  late final stream = home.client
      .from('activities')
      .stream(primaryKey: ['id'])
      .eq('family_id', home.id)
      .order('due', ascending: true);
  late final members = home.members();
  bool busy = false;
  Future<void> act(Future<void> Function() fn) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await fn();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final people = kind == 'servicio' ? await members : <String, String>{};
    if (!mounted) return;
    final v = await formValues(context, 'Crear $kind', [
      const Entry('Nombre'),
      if (kind == 'evento') ...[
        const Entry('Meta COP', number: true, initial: '0'),
        const Entry('Portada', options: ['Sin foto', 'Elegir foto']),
      ],
      if (kind == 'servicio')
        Entry('Responsable', options: people.values.toList()),
      if (kind == 'servicio')
        const Entry('Repetición', options: ['mensual', 'semanal', 'ninguna']),
    ]);
    if (v == null || !mounted) return;
    final due = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (due == null) return;
    String? photo;
    if (v['Portada'] == 'Elegir foto') {
      final bytes = await chooseImage();
      if (bytes == null) return;
      photo = '${home.id}/${home.uid}/${const Uuid().v4()}.jpg';
      await home.client.storage
          .from('raices-events')
          .uploadBinary(
            photo,
            bytes,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
    }
    await home.client.from('activities').insert({
      'family_id': home.id,
      'kind': kind,
      'title': v['Nombre'],
      'due': day(due),
      'target': int.parse(v['Meta COP'] ?? '0'),
      'recurrence': v['Repetición'] ?? 'ninguna',
      'photo': photo,
      if (people.isNotEmpty)
        'responsible': people.keys.firstWhere(
          (k) => people[k] == v['Responsable'],
        ),
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      FilledButton.icon(
        onPressed: busy ? null : () => act(add),
        icon: const Icon(Icons.add),
        label: Text('Crear $kind'),
      ),
      Expanded(
        child: StreamBuilder(
          stream: stream,
          builder: (_, s) {
            if (s.hasError) {
              return const Center(
                child: Text('No se pudo consultar la actividad.'),
              );
            }
            if (!s.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final rows = s.data!.where((r) => r['kind'] == kind).toList();
            if (rows.isEmpty) {
              return Center(
                child: Text('Aún no hay ${widget.view.toLowerCase()}.'),
              );
            }
            return ListView(
              children: [
                for (final r in rows)
                  Card(
                    child: Column(
                      children: [
                        if (r['photo'] != null)
                          FutureBuilder(
                            future: home.client.storage
                                .from('raices-events')
                                .createSignedUrl(r['photo'], 60),
                            builder: (_, s) => s.hasData
                                ? Image.network(
                                    s.data!,
                                    height: 120,
                                    fit: BoxFit.cover,
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ListTile(
                          title: Text(r['title']),
                          subtitle: kind == 'servicio'
                              ? FutureBuilder(
                                  future: members,
                                  builder: (_, snap) => Text(
                                    "${r['due']} · ${r['done'] ? 'Pagado' : 'Pendiente'} · ${r['recurrence']}\nResponsable: ${snap.data?[r['responsible']] ?? 'Sin asignar'}",
                                  ),
                                )
                              : Text(
                                  "${r['due']} · ${r['done'] ? 'Finalizado' : r['recurrence']}",
                                ),
                        ),
                        if (kind == 'compra' && !r['done'])
                          CheckboxListTile(
                            title: const Text('En el carrito'),
                            value: r['picked'] ?? false,
                            onChanged: busy
                                ? null
                                : (v) => act(() async {
                                    await home.client.rpc(
                                      'pick_item',
                                      params: {'p_id': r['id'], 'p_picked': v},
                                    );
                                  }),
                          ),
                        if (kind == 'evento')
                          ListTile(
                            title: Text(
                              '${cop(r['collected'])} / ${cop(r['target'])}',
                            ),
                            subtitle: LinearProgressIndicator(
                              value: r['target'] == 0
                                  ? 0
                                  : (r['collected'] / r['target']).clamp(
                                      0.0,
                                      1.0,
                                    ),
                            ),
                          ),
                        if (!r['done'] && (kind == 'evento' || home.financial))
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => act(() async {
                                    await movement(context, home, activity: r);
                                  }),
                            child: Text(
                              kind == 'evento'
                                  ? 'Colaborar'
                                  : kind == 'compra'
                                  ? 'Finalizar con factura'
                                  : 'Registrar pago con soporte',
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ],
  );
}
