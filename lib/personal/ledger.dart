part of 'personal.dart';

extension _Ledger on _PersonalState {
  Future<bool> confirmRemoval(String title, String description) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(description),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirmar eliminación'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> removePersonal(Wallet w, RowData row) async {
    if (!await confirmRemoval(
      'Eliminar movimiento',
      "${row['concept']} · ${cop(row['amount_cop'])}\nSe actualizará el saldo de la cuenta.",
    )) {
      return;
    }
    await w.client
        .from('personal_transactions')
        .delete()
        .eq('user_id', w.uid)
        .eq('id', row['id'])
        .select('id')
        .single();
  }

  Future<void> editPersonal(Wallet w, RowData row) async {
    final accounts = w.choices('accounts');
    final cats = {
      for (final c in w['categories'])
        if (!c['archived'] || c['id'] == row['category_id']) c['name']: c['id'],
    };
    final values = await formValues(context, 'Editar movimiento', [
      Entry('Concepto', initial: row['concept']),
      Entry('Monto COP', number: true, initial: "${row['amount_cop']}"),
      Entry('Fecha', initial: row['transaction_date']),
      Entry(
        'Tipo',
        options: {row['kind'] as String, 'ingreso', 'gasto'}.toList(),
      ),
      Entry(
        'Cuenta',
        options: {w.account(row['account_id']), ...accounts.keys}.toList(),
      ),
      Entry(
        'Categoría',
        options: {
          w.category(row),
          'Sin categoría',
          ...cats.keys.cast<String>(),
        }.toList(),
      ),
      Entry('Notas', initial: row['notes'] ?? '', optional: true),
      Entry(
        'Referencia',
        initial: row['transfer_reference'] ?? '',
        optional: true,
      ),
    ]);
    if (values == null) return;
    final amount = int.parse(values['Monto COP']!);
    if (amount < 1) throw const FormatException('El monto debe ser positivo.');
    await w.save('transactions', {
      'concept': values['Concepto'],
      'amount_cop': amount,
      'transaction_date': day(parseDate(values['Fecha']!)),
      'kind': values['Tipo'],
      'account_id': accounts[values['Cuenta']],
      'category_id': cats[values['Categoría']],
      'notes': values['Notas'],
      'transfer_reference': values['Referencia'],
    }, existing: row);
  }

  List<Widget> history(Wallet w) {
    final start = switch (filter) {
      'Hoy' => w.today,
      'Semana' => w.today.subtract(Duration(days: w.today.weekday - 1)),
      'Rango' => range!.start,
      _ => DateTime(w.today.year, w.today.month),
    };
    final end = switch (filter) {
      'Hoy' => start,
      'Semana' => start.add(const Duration(days: 6)),
      'Rango' => range!.end,
      _ => DateTime(w.today.year, w.today.month + 1, 0),
    };
    final rows = w.ledger.where(
      (r) =>
          r['transaction_date'].compareTo(day(start)) >= 0 &&
          r['transaction_date'].compareTo(day(end)) <= 0 &&
          "${r['concept']} ${w.category(r)}".toLowerCase().contains(
            search.toLowerCase(),
          ),
    );
    return [
      Wrap(
        spacing: 6,
        children: [
          for (final f in ['Hoy', 'Semana', 'Este mes', 'Rango'])
            ChoiceChip(
              label: Text(f),
              selected: filter == f,
              onSelected: (_) async {
                if (f == 'Rango') {
                  final selected = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2200),
                  );
                  if (selected == null || !mounted) return;
                  range = selected;
                }
                filterHistory(f);
              },
            ),
        ],
      ),
      TextField(
        decoration: const InputDecoration(
          labelText: 'Buscar concepto o categoría',
          prefixIcon: Icon(Icons.search),
        ),
        onChanged: (s) => searchHistory(s),
      ),
      if (rows.isEmpty)
        const ListTile(title: Text('Sin movimientos para este filtro.')),
      for (final r in rows)
        Builder(
          builder: (ctx) {
            final c = w['categories']
                .where((c) => c['id'] == r['category_id'])
                .firstOrNull;
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                _symbols[c?['icon']] ?? Icons.receipt_long,
                color: _palette[c?['color']],
              ),
              title: Text(r['concept']),
              subtitle: Text(
                "${r['transaction_date']} · ${w.category(r)}\n${w.account(r['account_id'])}${r['destination_account_id'] == null ? '' : ' → ${w.account(r['destination_account_id'])}'}",
              ),
              trailing: Text(
                cop(r['amount_cop']),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: r['kind'] == 'gasto'
                      ? const Color(0xffc67d4b)
                      : r['kind'] == 'ingreso'
                      ? const Color(0xff5e8c61)
                      : null,
                ),
              ),
              onTap: () => showDialog<void>(
                context: ctx,
                builder: (ctx) => AlertDialog(
                  scrollable: true,
                  title: Text(r['concept']),
                  content: Column(
                    children: [
                      Text("${r['kind']} · ${cop(r['amount_cop'])}"),
                      Text(r['notes'] ?? ''),
                      Text(r['transfer_reference'] ?? ''),
                      if (r['receipt_path'] != null)
                        FutureBuilder(
                          future: w.client.storage
                              .from('raices-personal')
                              .download(r['receipt_path']),
                          builder: (_, s) => s.hasData
                              ? Image.memory(s.data!)
                              : Text(
                                  s.hasError
                                      ? 'Comprueba tu conexión'
                                      : 'Cargando soporte…',
                                ),
                        ),
                    ],
                  ),
                  actions: [
                    if (r['linked_kind'] == null &&
                        r['kind'] != 'transferencia') ...[
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          run(() => editPersonal(w, r));
                        },
                        child: const Text('Editar'),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          run(() => removePersonal(w, r));
                        },
                        child: const Text('Eliminar'),
                      ),
                    ],
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cerrar'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
    ];
  }
}
