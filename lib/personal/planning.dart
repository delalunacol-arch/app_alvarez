part of 'personal.dart';

extension _Planning on _PersonalState {
  Future<void> goal(Wallet w, [RowData? old]) async {
    final v = await formValues(context, 'Meta de ahorro', [
      if (old == null) ...[
        const Entry('Nombre'),
        _amount,
        Entry('Fecha límite', initial: day(w.today)),
      ],
      Entry('Saldo apartado', number: true, initial: "${old?['saved'] ?? 0}"),
    ]);
    if (v == null) return;
    final saved = int.parse(v['Saldo apartado']!);
    final target = old?['amount'] ?? int.parse(v['Monto COP']!);
    await w.save('goals', {
      if (old == null) ...{
        'name': v['Nombre'],
        'amount': target,
        'due': day(parseDate(v['Fecha límite']!)),
      },
      'saved': saved,
    }, existing: old);
    if ((old?['saved'] ?? 0) < target && saved >= target && mounted) {
      celebrate(context, goal: true);
      retro.play('event_victory');
    }
  }

  Future<void> debt(Wallet w) async {
    final v = await formValues(context, 'Deuda', [
      const Entry('Nombre'),
      _amount,
      const Entry('Cuota mensual', number: true),
      const Entry('Interés %', initial: '0'),
      const Entry('Tasa', options: ['E.A.', 'Mensual']),
      const Entry('Cuotas', number: true),
      Entry('Fecha de corte', initial: day(w.today)),
      Entry('Fecha de pago', initial: day(w.today)),
    ]);
    if (v == null) return;
    final rate = double.parse(v['Interés %']!.replaceAll(',', '.'));
    if (!rate.isFinite || rate < 0) {
      throw const FormatException('Revisa el interés.');
    }
    await w.save('debts', {
      'name': v['Nombre'],
      'amount': int.parse(v['Monto COP']!),
      'installment': int.parse(v['Cuota mensual']!),
      'rate': rate,
      'rate_kind': v['Tasa'],
      'terms': int.parse(v['Cuotas']!),
      'cutoff': day(parseDate(v['Fecha de corte']!)),
      'due': day(parseDate(v['Fecha de pago']!)),
    });
  }

  Future<void> simulate(Wallet w, RowData row) async {
    final baseline = amortize(row, 0);
    var extra = 0;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, update) {
          final after = amortize(row, extra);
          return AlertDialog(
            scrollable: true,
            title: const Text('Simular abono extra'),
            content: Column(
              children: [
                Text('Capital · ${cop(row['amount'])}'),
                Slider(
                  min: 0,
                  max: (row['amount'] as int).toDouble(),
                  value: extra.toDouble(),
                  onChanged: (v) => update(() => extra = v.round()),
                ),
                Text(cop(extra)),
                if (baseline == null || after == null)
                  const Text(
                    'La cuota actual requiere revisión para cubrir el interés.',
                  )
                else
                  Text(
                    'Con cuota constante ahorrarías ${baseline.months - after.months} meses y ${cop(baseline.interest - after.interest)} de intereses.',
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cerrar'),
              ),
              FilledButton(
                onPressed: extra == 0 ? null : () => Navigator.pop(ctx, true),
                child: const Text('Preparar abono real'),
              ),
            ],
          );
        },
      ),
    );
    if (confirm == true && mounted) await pay(w, row, 'deuda', extra: extra);
  }

  Future<void> iou(Wallet w) async {
    final v = await formValues(context, 'Cuenta pendiente', [
      const Entry('Persona'),
      const Entry('Concepto'),
      const Entry('Acción', options: ['Cobrar', 'Pagar']),
      _amount,
      Entry('Fecha', initial: day(w.today)),
    ]);
    if (v == null) return;
    final n = int.parse(v['Monto COP']!);
    await w.save('ious', {
      'name': v['Persona'],
      'concept': v['Concepto'],
      'kind': v['Acción'],
      'original': n,
      'amount': n,
      'due': day(parseDate(v['Fecha']!)),
    });
  }

  Future<void> split(Wallet w) async {
    final v = await formValues(context, 'Dividir gasto', [
      const Entry('Concepto'),
      _amount,
      const Entry('Pagó'),
      const Entry('Reparto', options: ['Iguales', 'Porcentaje', 'Exacto']),
      const Entry('Ana, Luis o Ana=60, Luis=40'),
    ]);
    if (v == null) return;
    final amount = int.parse(v['Monto COP']!);
    final shares = distribute(
      amount,
      v['Reparto']!,
      v['Ana, Luis o Ana=60, Luis=40']!,
    );
    await w.client.rpc(
      'save_split',
      params: {
        'p_id': const Uuid().v4(),
        'p_name': v['Concepto'],
        'p_amount': amount,
        'p_mode': v['Reparto'],
        'p_payer': v['Pagó'],
        'p_shares': shares,
      },
    );
  }

  Future<void> preferences(Wallet w) async {
    final v = await formValues(context, 'Reserva sobre ingresos reales', [
      const Entry('Porcentaje de colchón', number: true, initial: '10'),
    ]);
    if (v == null) return;
    final value = int.parse(v['Porcentaje de colchón']!);
    if (value > 100) throw const FormatException('El máximo es 100 %.');
    await w.save('preferences', {
      'reserve_percent': value,
    }, existing: w['preferences'].firstOrNull);
  }

  List<Widget> planning(Wallet w) {
    final income = w.total(w.period, 'ingreso');
    final pct = w['preferences'].firstOrNull?['reserve_percent'] ?? 0;
    final reserve = (income * pct / 100).round();
    return switch (page) {
      'Metas' => [
        action('Nueva meta', () => goal(w)),
        for (final g in w['goals'])
          Card(
            child: ListTile(
              onTap: () => run(() => goal(w, g)),
              title: Text("${g['name']} · ${g['due']}"),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: (g['saved'] / g['amount']).clamp(0.0, 1.0),
                  ),
                  Text(
                    "${cop(g['saved'])} de ${cop(g['amount'])}\nAparta ${cop(monthlyNeed(g, w.today))} al mes",
                  ),
                ],
              ),
              trailing: const Icon(Icons.edit_outlined),
            ),
          ),
      ],
      'Deudas' => [
        action('Registrar deuda', () => debt(w)),
        for (final r in w['debts'])
          Card(
            child: Column(
              children: [
                ListTile(
                  title: Text(r['name']),
                  subtitle: Text(
                    "Pago ${r['due']} · Corte ${r['cutoff']}\n${r['terms']} cuotas de ${cop(r['installment'])} · ${r['rate']} % ${r['rate_kind']}",
                  ),
                  trailing: Text(cop(r['amount'])),
                ),
                if (r['amount'] > 0)
                  action(
                    'Simular abono',
                    () => simulate(w, r),
                    icon: Icons.calculate_outlined,
                  ),
              ],
            ),
          ),
      ],
      'Flujo de caja' => [
        ListTile(
          title: const Text('Saldo líquido'),
          trailing: Text(cop(w.liquid)),
        ),
        for (final r in [...w['recurring_payments'], ...w['debts']])
          if (projectionCost(r, w.today) > 0)
            ListTile(
              title: Text(r['name']),
              subtitle: Text(r['due']),
              trailing: Text('− ${cop(projectionCost(r, w.today))}'),
            ),
        Card(
          child: ListTile(
            title: const Text('Disponible a fin de mes'),
            subtitle: Text(
              cop(w.forecast),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
        ),
      ],
      'Por cobrar y pagar' => [
        action('Nueva cuenta pendiente', () => iou(w)),
        for (final r in w['ious'])
          ListTile(
            title: Text("${r['kind']} · ${r['name']}"),
            subtitle: Text("${r['concept']} · ${r['due']} · ${r['status']}"),
            trailing: Text(cop(r['amount'])),
            onTap: r['amount'] == 0
                ? null
                : () => run(() => pay(w, r, 'cuenta')),
          ),
      ],
      'Dividir gastos' => [
        action('Dividir cuenta', () => split(w)),
        const ListTile(title: Text('Balance neto')),
        for (final n in simplify(w['split_expenses'], w['split_shares']))
          ListTile(
            title: Text('${n.from} → ${n.to}'),
            trailing: Text(cop(n.amount)),
          ),
        for (final e in w['split_expenses'])
          Card(
            child: ExpansionTile(
              title: Text(e['name']),
              subtitle: Text("Pagó ${e['payer']} · ${cop(e['amount'])}"),
              children: [
                for (final r in w['split_shares'].where(
                  (r) =>
                      r['expense_id'] == e['id'] && r['person'] != e['payer'],
                ))
                  CheckboxListTile(
                    title: Text(r['person']),
                    subtitle: Text(cop(r['amount'])),
                    value: r['paid'],
                    onChanged: (v) => run(
                      () => w.save('split_shares', {'paid': v}, existing: r),
                    ),
                  ),
              ],
            ),
          ),
      ],
      _ => [
        ListTile(
          title: const Text('Ingreso recibido este mes'),
          trailing: Text(cop(income)),
        ),
        ListTile(
          title: Text('Reserva sugerida · $pct %'),
          trailing: Text(cop(reserve)),
        ),
        ListTile(
          title: const Text('Presupuesto tras reserva'),
          trailing: Text(cop(income - reserve)),
        ),
        action('Configurar porcentaje', () => preferences(w), icon: Icons.tune),
      ],
    };
  }
}
