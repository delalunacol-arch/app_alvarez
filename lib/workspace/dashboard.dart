import '../personal/mascot.dart';
import 'alarms.dart';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../retro_sound.dart';
import 'forms.dart';
import 'reports.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.home,
    required this.view,
    required this.go,
  });
  final HomeData home;
  final String view;
  final ValueChanged<String> go;
  @override
  State<DashboardScreen> createState() => _DashboardState();
}

class _DashboardState extends State<DashboardScreen> {
  HomeData get home => widget.home;
  DateTime month = DateTime.now().toUtc().subtract(const Duration(hours: 5));
  String get period => day(DateTime(month.year, month.month));
  late Future<RowData> data = load();
  String? selectedDay;
  bool busy = false;
  int slice = 0;
  Future<RowData> load() async {
    if (!home.financial) throw StateError('Sin acceso');
    final rows = await home.rows(
      'household_movements',
      month: period,
      order: 'day',
    );
    final plans = await home.rows(
      'family_plans',
      month: period,
      date: 'period',
    );
    final people = await home.client.rpc<List>(
      'visible_avatars',
      params: {'p_ids': rows.map((r) => r['author']).toSet().toList()},
    );
    final now = DateTime.now().toUtc().subtract(const Duration(hours: 5));
    final previous = day(DateTime(now.year, now.month - 1));
    final backed =
        now.day > 7 ||
        (await home.client.rpc<bool>(
          'month_backed_up',
          params: {'p_family': home.id, 'p_month': previous},
        ));
    return {
      'rows': rows,
      'plans': plans,
      'names': {for (final p in people) p['user_id']: p['display_name']},
      'days': backed ? 0 : 8 - now.day,
      'activities': await home.client
          .from('activities')
          .select()
          .eq('family_id', home.id)
          .eq('done', false)
          .order('due')
          .limit(4),
      if (home.admin && widget.view == 'Reportes')
        'archive': await home.rows(
          'monthly_archives',
          month: period,
          date: 'period',
        ),
      if (home.admin && widget.view == 'Auditoría')
        'audit': await home.rows('finance_audit', order: 'created_at'),
      if (home.admin && widget.view == 'Storage')
        'receipts': await home.rows('receipts'),
    };
  }

  void refresh() {
    setState(() => data = load());
  }

  Future<void> run(Future<void> Function() work) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await work();
      if (mounted) refresh();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> plan() async {
    final v = await formValues(context, 'Presupuestos y metas', [
      const Entry(
        'Categoría',
        options: [...categories, 'El Bosque', 'Fondo de emergencia'],
      ),
      const Entry('Objetivo COP', number: true),
      const Entry('Reservado COP', number: true, initial: '0'),
    ]);
    if (v == null) return;
    await home.client.from('family_plans').upsert({
      'family_id': home.id,
      'period': period,
      'category': v['Categoría'],
      'limit_cop': int.parse(v['Objetivo COP']!),
      'saved': int.parse(v['Reservado COP']!),
    }, onConflict: 'family_id,period,category');
    if (int.parse(v['Reservado COP']!) >= int.parse(v['Objetivo COP']!)) {
      if (mounted) celebrate(context, goal: true);
      await retro.play('event_victory');
    }
  }

  Future<void> correct(RowData r) async {
    final v = await formValues(context, 'Revisar movimiento', [
      const Entry('Acción', options: ['Editar', 'Anular']),
      Entry('Concepto', initial: r['concept']),
      Entry('Monto COP', number: true, initial: "${r['amount']}"),
      const Entry('Motivo'),
    ]);
    if (v == null) return;
    await home.client.rpc(
      'correct_operation',
      params: {
        'p_id': r['id'],
        'p_version': r['version'],
        'p_amount': int.parse(v['Monto COP']!),
        'p_concept': v['Concepto'],
        'p_void': v['Acción'] == 'Anular',
        'p_reason': v['Motivo'],
      },
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (_, s) {
      if (s.hasError) {
        return Center(
          child: TextButton(
            onPressed: refresh,
            child: const Text('No se pudo cargar el hogar. Reintentar'),
          ),
        );
      }
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      final d = s.data!,
          rows = (d['rows'] as List<RowData>)
              .where((r) => selectedDay == null || r['day'] == selectedDay)
              .toList(),
          plans = d['plans'] as List<RowData>;
      final ranking = <String, int>{}, spent = <String, int>{};
      int income = 0, expense = 0, contributions = 0;
      for (final r in rows.where((r) => !r['voided'])) {
        final n = r['amount'] as int;
        if (r['kind'] == 'gasto') {
          expense += n;
          spent.update(r['category'], (a) => a + n, ifAbsent: () => n);
        } else {
          income += n;
          if (r['kind'] == 'aporte') {
            contributions += n;
            ranking.update(r['author'], (a) => a + n, ifAbsent: () => n);
          }
        }
      }
      final entries = ranking.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final theme = Theme.of(context);
      final palette = [
        theme.colorScheme.primary,
        const Color(0xff87934d),
        const Color(0xffbb684d),
        const Color(0xffdaa342),
        const Color(0xff57765e),
        const Color(0xff465b60),
      ];
      Widget title(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 10),
        child: Text(text, style: theme.textTheme.titleLarge),
      );
      Widget button(
        String label,
        IconData icon,
        Future<void> Function() callback,
      ) => OutlinedButton.icon(
        onPressed: busy ? null : () => run(callback),
        icon: Icon(icon),
        label: Text(label),
      );
      final forest = widget.view == 'El Bosque', dash = widget.view == 'Inicio';
      return ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(home.name, style: theme.textTheme.titleLarge),
                    Text(
                      home.admin
                          ? 'Administrador del hogar'
                          : 'Miembro de la familia',
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Mes anterior',
                onPressed: () {
                  selectedDay = null;
                  month = DateTime(month.year, month.month - 1);
                  refresh();
                },
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${month.month}/${month.year}'),
              IconButton(
                tooltip: 'Mes siguiente',
                onPressed: () {
                  selectedDay = null;
                  month = DateTime(month.year, month.month + 1);
                  refresh();
                },
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (['Inicio', 'Movimientos', 'Reportes'].contains(widget.view))
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_outlined),
                  label: Text(selectedDay ?? 'Elegir día'),
                  onPressed: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: selectedDay == null
                          ? month
                          : DateTime.parse(selectedDay!),
                      firstDate: DateTime(1900),
                      lastDate: DateTime(2200),
                    );
                    if (date == null || !mounted) return;
                    month = date;
                    selectedDay = day(date);
                    refresh();
                  },
                ),
                if (selectedDay != null)
                  ActionChip(
                    label: const Text('Ver mes'),
                    onPressed: () => setState(() => selectedDay = null),
                  ),
                if (dash) Streak(home.client, key: ObjectKey(d)),
              ],
            ),
          if (busy) const LinearProgressIndicator(),
          if (dash) ...[
            if (d['days'] > 0)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.timer),
                  title: Text(
                    "Quedan ${d['days']} días para respaldar el mes anterior",
                  ),
                  onTap: home.admin ? () => widget.go('Reportes') : null,
                ),
              ),
            LayoutBuilder(
              builder: (ctx, c) => Wrap(
                children: [
                  for (final k in [
                    ('Entradas totales', income),
                    ('Gastos totales', expense),
                    ('Balance disponible', income - expense),
                    ('Aportes', contributions),
                  ])
                    SizedBox(
                      width: c.maxWidth / 2,
                      child: Card(
                        color: k.$1 == 'Balance disponible'
                            ? theme.colorScheme.primaryContainer
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.all(15),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(k.$1),
                              Text(
                                cop(k.$2),
                                style: theme.textTheme.titleMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Wrap(
              spacing: 6,
              children: [
                button('Registrar gasto/aporte', Icons.add, () async {
                  await movement(context, home);
                }),
                ActionChip(
                  label: const Text('Enviar alarma'),
                  onPressed: busy
                      ? null
                      : () => run(() => sendAlarm(context, home)),
                ),
                ActionChip(
                  label: const Text('Crear evento'),
                  onPressed: () => widget.go('Crear evento'),
                ),
                if (home.admin)
                  ActionChip(
                    label: const Text('Ver reportes'),
                    onPressed: () => widget.go('Reportes'),
                  ),
              ],
            ),
            Tip(
              (d['activities'] as List).isEmpty
                  ? 'Consulta el fondo común y revisa los aportes.'
                  : "Próximo pendiente · ${d['activities'].first['title']} · ${d['activities'].first['due']}",
              onTap: () => widget.go(
                (d['activities'] as List).isEmpty
                    ? 'Fondo común'
                    : switch (d['activities'].first['kind']) {
                        'compra' => 'Compras',
                        'evento' => 'Eventos',
                        _ => 'Recordatorios',
                      },
              ),
            ),
            title('¿Quién aporta más?'),
            if (entries.isEmpty)
              const Text('Aún no hay aportes en este período.')
            else ...[
              SizedBox(
                height: 150,
                child: PieChart(
                  PieChartData(
                    centerSpaceRadius: 34,
                    sections: [
                      for (var i = 0; i < entries.length; i++)
                        PieChartSectionData(
                          value: entries[i].value.toDouble(),
                          radius: i == slice ? 38 : 30,
                          color: palette[i % palette.length],
                          showTitle: false,
                        ),
                    ],
                    pieTouchData: PieTouchData(
                      touchCallback: (event, response) {
                        final i = response?.touchedSection?.touchedSectionIndex;
                        if (event is FlTapUpEvent && i != null && i >= 0) {
                          setState(() => slice = i);
                        }
                      },
                    ),
                  ),
                ),
              ),
              for (final e in entries)
                Text(
                  "${d['names'][e.key] ?? 'Integrante'}   ${cop(e.value)} · ${(100 * e.value / contributions).toStringAsFixed(1)}%",
                ),
            ],
            title(
              selectedDay == null
                  ? 'Ingresos y gastos del mes'
                  : 'Ingresos y gastos del día',
            ),
            SizedBox(
              height: 125,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  titlesData: const FlTitlesData(show: false),
                  borderData: FlBorderData(show: false),
                  gridData: const FlGridData(show: false),
                  barGroups: [
                    for (final e in [
                      (0, income, const Color(0xff5e8c61)),
                      (1, expense, const Color(0xffc67d4b)),
                    ])
                      BarChartGroupData(
                        x: e.$1,
                        barRods: [
                          BarChartRodData(
                            toY: e.$2.toDouble(),
                            color: e.$3,
                            width: 48,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            const Row(
              children: [
                Expanded(child: Center(child: Text('Entradas'))),
                Expanded(child: Center(child: Text('Gastos'))),
              ],
            ),
          ],
          if ((dash && selectedDay == null) || forest) ...[
            title('El Bosque'),
            for (final cat in [
              'El Bosque',
              'Fondo de emergencia',
              ...categories,
            ])
              Builder(
                builder: (_) {
                  final p = plans
                      .where((p) => p['category'] == cat)
                      .firstOrNull;
                  final n = categories.contains(cat)
                      ? spent[cat] ?? 0
                      : p?['saved'] ?? 0;
                  final max = p?['limit_cop'];
                  final pct = max == null ? 0.0 : n / max;
                  return ListTile(
                    leading: Icon(
                      categories.contains(cat)
                          ? Icons.category_outlined
                          : pct >= 1
                          ? Icons.forest
                          : Icons.eco,
                    ),
                    title: Text(cat),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(
                          value: pct.clamp(0.0, 1.0),
                          color: categories.contains(cat) && pct >= .80
                              ? const Color(0xffc67d4b)
                              : null,
                        ),
                        Text(
                          '${cop(n)} · ${max == null ? 'Sin objetivo' : cop(max)}',
                        ),
                      ],
                    ),
                  );
                },
              ),
            if (home.admin)
              button('Ajustar presupuesto o meta', Icons.tune, plan),
          ],
          if (dash) ...[
            title('Resumen del día'),
            if ((d['activities'] as List).isEmpty)
              const Text('Sin actividades pendientes.'),
            for (final r in d['activities'])
              ListTile(title: Text(r['title']), subtitle: Text(r['due'])),
          ],
          if (widget.view == 'Movimientos') ...[
            button('Registrar movimiento', Icons.add, () async {
              await movement(context, home);
            }),
            for (final r in rows.reversed)
              ListTile(
                title: Text(r['concept']),
                subtitle: Text(
                  "${r['day']} · ${r['voided'] ? 'Anulado' : r['category']}",
                ),
                trailing: Text(cop(r['amount'])),
                onTap: home.admin && !r['voided']
                    ? () => run(() => correct(r))
                    : null,
              ),
          ],
          if (widget.view == 'Reportes' && home.admin) ...[
            for (final f in ['PDF', 'XLSX'])
              button(
                'Exportar $f',
                Icons.download,
                () => exportMonth(home, period, f, onlyDay: selectedDay),
              ),
            for (final r in d['archive'])
              ListTile(
                title: Text(
                  "${r['format']} · ${r['report_day'] ?? 'Mes completo'}",
                ),
                subtitle: Text(r['created_at']),
              ),
          ],
          if (widget.view == 'Auditoría' && home.admin)
            for (final r in (d['audit'] as List).reversed)
              ListTile(
                title: Text(r['reason']),
                subtitle: Text(r['created_at']),
              ),
          if (widget.view == 'Storage' && home.admin) ...[
            title(
              "${(d['receipts'] as List).where((r) => r['path'] != null).fold<int>(0, (n, r) => n + (r['bytes'] as int)) ~/ 1024} KB de comprobantes",
            ),
            for (final r in d['receipts'])
              ListTile(
                title: Text(r['evidence_type']),
                subtitle: Text(r['purged_at'] ?? r['evidence_expires_at']),
                trailing: Icon(
                  r['hold_evidence'] ? Icons.lock : Icons.lock_open,
                ),
                onTap: () => run(() async {
                  final v = await formValues(context, 'Cambiar retención', [
                    const Entry('Motivo'),
                  ]);
                  if (v != null) {
                    await home.client.rpc(
                      'hold_receipt',
                      params: {
                        'p_id': r['id'],
                        'p_hold': !r['hold_evidence'],
                        'p_reason': v['Motivo'],
                      },
                    );
                  }
                }),
              ),
          ],
        ],
      );
    },
  );
}
