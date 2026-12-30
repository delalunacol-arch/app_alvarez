import 'package:material_ui/material_ui.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../workspace/forms.dart';
import '../retro_sound.dart';
import 'wallet.dart';
import 'finance.dart';
import 'mascot.dart';
import 'import_csv.dart';
import 'exports.dart';
import '../workspace/pixel.dart';
part 'forest.dart';
part 'ledger.dart';
part 'planning.dart';

const _amount = Entry('Monto COP', number: true);
const _photo = Entry('Comprobante', options: ['Sin foto', 'Adjuntar imagen']);
const _groups = {
  'Día a día': [
    'Resumen',
    'Mis movimientos',
    'Cuentas',
    'Tu Bosque',
    'Pagos',
    'Reportes personales',
  ],
  'Para planear': ['Metas', 'Deudas', 'Flujo de caja', 'Por cobrar y pagar'],
  'Extras': ['Importar CSV', 'Dividir gastos', 'Ingresos variables'],
};

class Personal extends StatefulWidget {
  const Personal({
    super.key,
    required this.client,
    required this.uid,
    this.family,
    this.back,
  });
  final SupabaseClient client;
  final String uid;
  final HomeData? family;
  final VoidCallback? back;
  @override
  State<Personal> createState() => _PersonalState();
}

class _PersonalState extends State<Personal> {
  late Future<Wallet> future = fetch();
  Future<Wallet> fetch() => Wallet(
    widget.client,
    widget.uid,
  ).load().timeout(const Duration(seconds: 22));
  String page = 'Resumen', filter = 'Este mes', search = '';
  DateTimeRange? range;
  void filterHistory(String value) => setState(() => filter = value);
  void searchHistory(String value) => setState(() => search = value);
  bool busy = false;
  void refresh() => setState(() => future = fetch());
  Future<void> run(Future<void> Function() fn) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await fn();
      if (mounted) refresh();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget action(
    String text,
    Future<void> Function() fn, {
    IconData icon = Icons.add,
  }) => FilledButton.tonalIcon(
    onPressed: busy ? null : () => run(fn),
    icon: Icon(icon),
    label: Text(text),
  );
  Future<void> menu() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final g in _groups.entries) ...[
              Text(g.key, style: Theme.of(ctx).textTheme.titleMedium),
              Wrap(
                spacing: 8,
                children: [
                  for (final name in g.value)
                    ChoiceChip(
                      label: Text(name),
                      selected: name == page,
                      onSelected: (_) => Navigator.pop(ctx, name),
                    ),
                ],
              ),
              const SizedBox(height: 14),
            ],
          ],
        ),
      ),
    );
    if (mounted && chosen != null) {
      retro.play('tap_blip');
      setState(() => page = chosen);
      if (chosen == 'Importar CSV') {
        final w = await future;
        if (mounted) await run(() => import(w));
      }
    }
  }

  Future<void> import(Wallet w) async {
    final rows = await Navigator.push<List<RowData>>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            StatementImport(accounts: w['accounts'], ledger: w.ledger),
      ),
    );
    if (rows == null) return;
    await widget.client.from('personal_transactions').insert(rows);
    if (mounted) {
      setState(() => page = 'Mis movimientos');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${rows.length} movimientos importados.')),
      );
    }
  }

  Future<void> quick(Wallet w, String kind) async {
    final accounts = w.choices('accounts'), cats = w.choices('categories');
    if (kind == 'transferencia' && accounts.length < 2) {
      setState(() => page = 'Cuentas');
      throw const FormatException('Agrega una segunda cuenta para transferir.');
    }
    final v = await formValues(context, 'Registrar $kind', [
      Entry(
        'Concepto',
        initial: kind == 'transferencia' ? 'Transferencia' : '',
      ),
      _amount,
      Entry('Fecha', initial: day(w.today)),
      Entry('Cuenta', options: accounts.keys.toList()),
      if (kind == 'transferencia')
        Entry('Destino', options: accounts.keys.toList().reversed.toList())
      else
        Entry(
          'Categoría',
          options: [
            'Sin categoría',
            ...cats.keys.where((n) => n != 'Sin categoría'),
          ],
        ),
      const Entry('Notas', optional: true),
      const Entry('Referencia', optional: true),
      _photo,
    ]);
    if (v == null) return;
    final amount = int.parse(v['Monto COP']!);
    if (amount <= 0 || v['Destino'] == v['Cuenta']) {
      throw const FormatException(
        'Usa un monto positivo y cuentas diferentes.',
      );
    }
    final date = day(parseDate(v['Fecha']!));
    final path = await w.receipt(v['Comprobante'] == 'Adjuntar imagen');
    await w.save('transactions', {
      'operation_id': const Uuid().v4(),
      'kind': kind,
      'amount_cop': amount,
      'transaction_date': date,
      'account_id': accounts[v['Cuenta']],
      'destination_account_id': accounts[v['Destino']],
      'category_id': cats[v['Categoría']],
      'notes': v['Notas'],
      'transfer_reference': v['Referencia'],
      'receipt_path': path,
      'concept': v['Concepto'],
    });
    if (mounted) {
      if (kind == 'ingreso') celebrate(context);
      retro.play(
        kind == 'ingreso'
            ? 'coin_income'
            : kind == 'gasto'
            ? 'expense_boop'
            : 'tap_blip',
      );
    }
  }

  Future<void> account(Wallet w) async {
    final v = await formValues(context, 'Nueva cuenta', [
      const Entry('Nombre'),
      const Entry(
        'Tipo',
        options: ['Banco', 'Billetera', 'Efectivo', 'Tarjeta', 'Inversión'],
      ),
      const Entry('Saldo inicial COP', number: true, initial: '0'),
    ]);
    if (v == null) return;
    await w.save('accounts', {
      'name': v['Nombre'],
      'kind': v['Tipo'],
      'opening':
          int.parse(v['Saldo inicial COP']!) *
          (v['Tipo'] == 'Tarjeta' ? -1 : 1),
    });
  }

  Future<void> recurring(Wallet w) async {
    final accounts = w.choices('accounts');
    final v = await formValues(context, 'Pago recurrente', [
      const Entry('Nombre'),
      _amount,
      Entry('Cuenta', options: accounts.keys.toList()),
      const Entry(
        'Frecuencia',
        options: ['Mensual', 'Semanal', 'Quincenal', 'Anual'],
      ),
      Entry('Vencimiento', initial: day(w.today)),
      const Entry('Avisar días antes', number: true, initial: '3'),
    ]);
    if (v == null) return;
    await w.save('recurring_payments', {
      'name': v['Nombre'],
      'amount': int.parse(v['Monto COP']!),
      'account_id': accounts[v['Cuenta']],
      'frequency': v['Frecuencia'],
      'due': day(parseDate(v['Vencimiento']!)),
      'notice_days': int.parse(v['Avisar días antes']!),
    });
  }

  Future<void> pay(Wallet w, RowData row, String source, {int? extra}) async {
    final recurring = source == 'recurrente';
    final accounts = w.choices('accounts');
    final v = await formValues(
      context,
      recurring ? 'Pagar ${cop(row['amount'])}' : 'Confirmar abono',
      [
        if (!recurring)
          Entry(
            'Abono COP',
            number: true,
            initial: "${extra ?? row['amount']}",
          ),
        Entry(
          'Cuenta',
          options: {
            if (recurring) w.account(row['account_id']),
            ...accounts.keys,
          }.toList(),
        ),
        _photo,
      ],
    );
    if (v == null) return;
    final amount = recurring ? row['amount'] : int.parse(v['Abono COP']!);
    if (amount <= 0 || amount > row['amount']) {
      throw const FormatException(
        'El abono debe estar dentro del saldo pendiente.',
      );
    }
    await widget.client.rpc(
      'wallet_payment',
      params: {
        'p_id': row['id'],
        'p_source': source,
        'p_expected': (recurring ? row['due'] : row['amount']).toString(),
        'p_amount': amount,
        'p_operation': const Uuid().v4(),
        'p_account': accounts[v['Cuenta']],
        'p_path': await w.receipt(v['Comprobante'] == 'Adjuntar imagen'),
      },
    );
    retro.play(row['kind'] == 'Cobrar' ? 'coin_income' : 'expense_boop');
  }

  Future<void> report(Wallet w, String format) async {
    final v = await formValues(context, 'Exportar $format', [
      const Entry('Periodo', options: ['Mes', 'Día']),
      Entry('Fecha', initial: day(w.today)),
    ]);
    if (v == null) return;
    final date = day(parseDate(v['Fecha']!));
    await exportWallet(
      w,
      v['Periodo'] == 'Día' ? date : date.substring(0, 7),
      format,
    );
  }

  List<Widget> overview(Wallet w) {
    final alerts = w.budgets.where(
      (b) => w.spending(b['category_id']) >= b['amount'] * .8,
    );
    final spending = <String, int>{};
    for (final r in w.monthly(w.period).where((r) => r['kind'] == 'gasto')) {
      spending.update(
        w.category(r),
        (n) => n + (r['amount_cop'] as int),
        ifAbsent: () => r['amount_cop'],
      );
    }
    final months = [
      for (int i = 3; i >= 0; i--)
        day(DateTime(w.today.year, w.today.month - i)).substring(0, 7),
    ];
    final t = Theme.of(context);
    return [
      Card(
        color: t.colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Saldo total en cuentas'),
              Text(
                cop(
                  w['accounts'].fold<int>(
                    0,
                    (sum, a) => sum + balance(a, w.ledger),
                  ),
                ),
                style: t.textTheme.headlineSmall,
              ),
              const Text('Patrimonio neto'),
              Text(
                cop(w.worth),
                style: t.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Divider(),
              Text('Disponible proyectado · ${cop(w.forecast)}'),
              Text('Saldo líquido · ${cop(w.liquid)}'),
            ],
          ),
        ),
      ),
      Wrap(
        spacing: 6,
        children: [
          action('Ingreso', () => quick(w, 'ingreso')),
          action('Gasto', () => quick(w, 'gasto'), icon: Icons.remove),
          action(
            'Transferir',
            () => quick(w, 'transferencia'),
            icon: Icons.swap_horiz,
          ),
        ],
      ),
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Streak(widget.client, key: ObjectKey(w)),
          ActionChip(
            avatar: const Icon(Icons.forest),
            label: const Text('Tu Bosque'),
            onPressed: () => setState(() => page = 'Tu Bosque'),
          ),
        ],
      ),
      strength(w),
      for (final a in alerts)
        Tip(
          "${w.category(a)} alcanzó el ${w.spending(a['category_id']) >= a['amount'] ? '100' : '80'} %. ¿Revisamos el tope?",
          onTap: () => setState(() => page = 'Tu Bosque'),
        ),
      if (w.upcoming.isNotEmpty)
        Tip(
          "Próximo pago · ${w.upcoming.first['name']}",
          onTap: () => setState(() => page = 'Pagos'),
        )
      else if (alerts.isEmpty)
        const Tip('¡Un registro hoy y seguimos creciendo!'),
      Text('Gastos de ${w.period}', style: t.textTheme.titleLarge),
      if (spending.isEmpty)
        const ListTile(title: Text('Aún no registras gastos.'))
      else ...[
        SizedBox(
          height: 160,
          child: PieChart(
            PieChartData(
              centerSpaceRadius: 42,
              sections: [
                for (final (i, e) in spending.entries.indexed)
                  PieChartSectionData(
                    color: _palette.values.elementAt(i % _palette.length),
                    value: e.value.toDouble(),
                    showTitle: false,
                    radius: 30,
                  ),
              ],
            ),
          ),
        ),
        for (final (i, e) in spending.entries.indexed)
          ListTile(
            dense: true,
            leading: Icon(
              Icons.circle,
              size: 14,
              color: _palette.values.elementAt(i % _palette.length),
            ),
            title: Text(e.key),
            trailing: Text(cop(e.value)),
          ),
      ],
      Text('Ingresos y gastos', style: t.textTheme.titleLarge),
      SizedBox(
        height: 146,
        child: BarChart(
          BarChartData(
            titlesData: const FlTitlesData(show: false),
            gridData: const FlGridData(show: false),
            borderData: FlBorderData(show: false),
            alignment: BarChartAlignment.spaceAround,
            barGroups: [
              for (final (i, m) in months.indexed)
                BarChartGroupData(
                  x: i,
                  barRods: [
                    for (final kind in ['ingreso', 'gasto'])
                      BarChartRodData(
                        toY: w.total(m, kind).toDouble(),
                        color: kind == 'ingreso'
                            ? _palette['Musgo']
                            : _palette['Arcilla'],
                        width: 15,
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [for (final m in months) Text(m)],
      ),
      Text(
        "Ingresos ${cop(w.total(w.period, 'ingreso'))} · Gastos ${cop(w.total(w.period, 'gasto'))}",
      ),
      if (widget.family?.financial == true)
        action('Convertir en aporte familiar', () async {
          await movement(context, widget.family!, pocket: true);
        }, icon: Icons.cottage),
      if (const bool.fromEnvironment('RAICES_LOCAL') &&
          ['localhost', '127.0.0.1', '10.0.2.2'].contains(
            Uri.parse(const String.fromEnvironment('SUPABASE_URL')).host,
          ))
        action('Cargar datos demo', () async {
          await w.client.rpc('seed_local_wallet');
        }),
    ];
  }

  List<Widget> content(Wallet w) => switch (page) {
    'Resumen' => overview(w),
    'Mis movimientos' => history(w),
    'Cuentas' => [
      action('Agregar cuenta', () => account(w)),
      const Text(
        'En tarjetas, el saldo inicial corresponde al valor adeudado.',
      ),
      for (final a in w['accounts'])
        ListTile(
          title: Text(a['name']),
          subtitle: Text(a['kind']),
          trailing: Text(cop(balance(a, w.ledger))),
        ),
      action('Transferir', () => quick(w, 'transferencia')),
    ],
    'Tu Bosque' => forest(w),
    'Pagos' => [
      action('Nuevo pago recurrente', () => recurring(w)),
      for (final r in w['recurring_payments'])
        Card(
          child: Column(
            children: [
              ListTile(
                title: Text(r['name']),
                subtitle: Text(
                  "${r['due']} · ${r['frequency']} · ${w.account(r['account_id'])}",
                ),
                trailing: Text(cop(r['amount'])),
              ),
              action(
                'Registrar pago ahora',
                () => pay(w, r, 'recurrente'),
                icon: Icons.done,
              ),
            ],
          ),
        ),
    ],
    'Reportes personales' => [
      for (final f in ['PDF', 'XLSX'])
        action('Descargar $f', () => report(w, f), icon: Icons.download),
    ],
    'Importar CSV' => [
      action(
        'Seleccionar archivo o pegar texto',
        () => import(w),
        icon: Icons.upload_file,
      ),
    ],
    _ => planning(w),
  };
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: future,
    builder: (_, s) {
      if (s.hasError) {
        return Center(
          child: TextButton(
            onPressed: refresh,
            child: const Text('No se pudo consultar tu espacio. Reintentar'),
          ),
        );
      }
      if (!s.hasData) return const Center(child: CircularProgressIndicator());
      return ListView(
        key: ValueKey(page),
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  page,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Actualizar',
                onPressed: busy ? null : refresh,
                icon: const Icon(Icons.refresh),
              ),
              FilledButton.icon(
                onPressed: busy ? null : menu,
                icon: const Icon(Icons.grid_view_rounded),
                label: const Text('Menú personal'),
              ),
            ],
          ),
          if (widget.back != null)
            TextButton.icon(
              onPressed: widget.back,
              icon: const Icon(Icons.cottage_outlined),
              label: const Text('Volver a Familia'),
            ),
          if (busy) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          ...content(s.data!),
        ],
      );
    },
  );
}
