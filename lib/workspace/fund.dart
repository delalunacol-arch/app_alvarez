import 'package:material_ui/material_ui.dart';

import '../personal/finance.dart' show bogotaToday;
import 'forms.dart';

class CommonFund extends StatefulWidget {
  const CommonFund(this.home, {super.key});
  final HomeData home;
  @override
  State<CommonFund> createState() => _FundState();
}

class _FundState extends State<CommonFund> {
  HomeData get home => widget.home;
  DateTime month = bogotaToday();
  late var data = load();
  bool saving = false;
  Future<
    ({
      Map<String, String> names,
      List<RowData> rows,
      Map<String, RowData> rules,
      Map<String, RowData> repayments,
    })
  >
  load() async {
    final period = day(DateTime(month.year, month.month));
    final names = await home.members(internal: true);
    final rows = await home.rows(
      'household_movements',
      month: period,
      order: 'day',
    );
    final rules = await home.client
        .from('family_contribution_rules')
        .select()
        .eq('family_id', home.id);
    final repayments = <String, RowData>{};
    final expenses = rows.where((r) => r['kind'] == 'gasto').toList();
    for (int i = 0; i < expenses.length; i += 40) {
      final e = expenses.skip(i).take(40);
      for (final r
          in await home.client
              .from('family_reimbursements')
              .select()
              .eq('family_id', home.id)
              .inFilter('movement_id', e.map((r) => r['id']).toList())) {
        repayments[r['movement_id']] = r;
      }
    }
    return (
      names: names,
      rows: rows.where((r) => !r['voided']).toList(),
      rules: <String, RowData>{for (final r in rules) r['member_id']: r},
      repayments: repayments,
    );
  }

  void refresh([int shift = 0]) => setState(() {
    month = DateTime(month.year, month.month + shift);
    data = load();
  });
  Future<void> save(Future<void> Function() edit) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await edit();
      if (mounted) refresh();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> rule(String id, String name, RowData? old) async {
    final mode = old?['mode'] ?? 'Iguales';
    final v = await formValues(context, 'Aporte de $name', [
      Entry(
        'Reparto',
        options: {'$mode', 'Iguales', 'Porcentaje', 'Fijo'}.toList(),
      ),
      Entry(
        'COP o % de gastos · 0 si iguales',
        initial: "${old?['amount'] ?? 0}",
        number: true,
      ),
    ]);
    if (v == null) return;
    final n = int.parse(v.values.last);
    if (v['Reparto'] == 'Porcentaje' && n > 100) {
      throw const FormatException('El porcentaje debe estar entre 0 y 100.');
    }
    await home.client.from('family_contribution_rules').upsert({
      'family_id': home.id,
      'member_id': id,
      'mode': v['Reparto'],
      'amount': v['Reparto'] == 'Iguales' ? 0 : n,
    }, onConflict: 'family_id,member_id');
  }

  Future<void> assign(
    RowData row,
    Map<String, String> names,
    RowData? old,
  ) async {
    final people = {for (final e in names.entries) e.value: e.key};
    final payer = names[old?['payer'] ?? row['author']];
    final debtor = names[old?['debtor']];
    final state = old?['settled'] == true ? 'Pagado' : 'Pendiente';
    final v = await formValues(context, row['concept'], [
      Entry('Pagó', options: {?payer, ...people.keys}.toList()),
      Entry('Debe', options: {?debtor, 'Fondo común', ...people.keys}.toList()),
      Entry('Estado', options: {state, 'Pendiente', 'Pagado'}.toList()),
    ]);
    if (v == null) return;
    if (v['Pagó'] == v['Debe']) {
      throw const FormatException('Elige otra persona o el fondo común.');
    }
    await home.client.from('family_reimbursements').upsert({
      'family_id': home.id,
      'movement_id': row['id'],
      'payer': people[v['Pagó']],
      'debtor': people[v['Debe']],
      'settled': v['Estado'] == 'Pagado',
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (_, s) {
      if (s.hasError) {
        return Center(
          child: TextButton(
            onPressed: refresh,
            child: const Text('Reintentar cargar el fondo'),
          ),
        );
      }
      if (s.connectionState != ConnectionState.done || !s.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final d = s.data!;
      int sum(Iterable<RowData> rows) =>
          rows.fold(0, (v, r) => v + (r['amount'] as int));
      final expenses = d.rows.where((r) => r['kind'] == 'gasto');
      final cost = sum(expenses);
      final balance = sum(d.rows.where((r) => r['kind'] != 'gasto')) - cost;
      final style = Theme.of(context).textTheme;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: () => refresh(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${month.month} / ${month.year}'),
              IconButton(
                onPressed: () => refresh(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: ListTile(
              title: const Text('Disponible del mes'),
              subtitle: Text(cop(balance), style: style.headlineSmall),
            ),
          ),
          if (saving) const LinearProgressIndicator(),
          Text('Gastos colectivos · ${cop(cost)}', style: style.titleMedium),
          for (final cat in expenses.map((r) => r['category']).toSet())
            ListTile(
              dense: true,
              title: Text(cat),
              trailing: Text(
                cop(sum(expenses.where((r) => r['category'] == cat))),
              ),
            ),
          OutlinedButton.icon(
            onPressed: saving
                ? null
                : () => save(() async {
                    await movement(context, home);
                  }),
            icon: const Icon(Icons.add),
            label: const Text('Registrar movimiento'),
          ),
          Text('Aportes del mes', style: style.titleLarge),
          Text(
            'Cuotas sobre ${cop(cost)} de gastos familiares. Las reglas se aplican a todos los meses.',
          ),
          for (final e in d.names.entries)
            Builder(
              builder: (_) {
                final r = d.rules[e.key];
                final n = r?['amount'] ?? 0;
                final target = switch (r?['mode']) {
                  'Fijo' => n,
                  'Porcentaje' => (cost * n / 100).round(),
                  _ => (cost / d.names.length).round(),
                };
                final paid = sum(
                  d.rows.where(
                    (r) => r['kind'] == 'aporte' && r['author'] == e.key,
                  ),
                );
                return ListTile(
                  title: Text(e.value),
                  subtitle: Text(
                    "${cop(paid)} de ${cop(target)} · ${r?['mode'] == 'Porcentaje' ? '$n %' : r?['mode'] ?? 'Iguales'}",
                  ),
                  trailing: home.admin ? const Icon(Icons.tune) : null,
                  onTap: home.admin
                      ? () => save(() => rule(e.key, e.value, r))
                      : null,
                );
              },
            ),
          Text('Gastos y reembolsos', style: style.titleLarge),
          if (expenses.isEmpty) const Text('Sin gastos en este mes.'),
          for (final row in expenses.toList().reversed)
            Builder(
              builder: (_) {
                final r = d.repayments[row['id']];
                return ListTile(
                  title: Text("${row['concept']} · ${cop(row['amount'])}"),
                  subtitle: Text(
                    "${row['day']} · ${r == null ? 'Sin asignar' : 'Pagó ${d.names[r['payer']] ?? 'Integrante'} · ${r['settled'] ? 'Reembolsado' : 'Debe ${d.names[r['debtor']] ?? 'Fondo común'}'}'}",
                  ),
                  trailing: home.admin ? const Icon(Icons.edit_outlined) : null,
                  onTap: home.admin
                      ? () => save(() => assign(row, d.names, r))
                      : null,
                );
              },
            ),
        ],
      );
    },
  );
}
