part of 'personal.dart';

const _palette = {
  'Bosque': Color(0xff386a50),
  'Musgo': Color(0xff5e8c61),
  'Arcilla': Color(0xffbb683e),
  'Ocre': Color(0xffa47c25),
  'Lago': Color(0xff427381),
  'Ciruela': Color(0xff775572),
};
const _symbols = {
  'Casa': Icons.home,
  'Mercado': Icons.shopping_cart,
  'Transporte': Icons.directions_bus,
  'Salud': Icons.medical_services,
  'Trabajo': Icons.work,
  'Ocio': Icons.sports_esports,
  'Ahorro': Icons.savings,
  'Comida': Icons.restaurant,
  'Café': Icons.local_cafe,
  'Verduras': Icons.eco,
  'Pan': Icons.bakery_dining,
  'Carro': Icons.directions_car,
  'Moto': Icons.two_wheeler,
  'Gasolina': Icons.local_gas_station,
  'Bicicleta': Icons.pedal_bike,
  'Taxi': Icons.local_taxi,
  'Parqueo': Icons.local_parking,
  'Farmacia': Icons.local_pharmacy,
  'Gimnasio': Icons.fitness_center,
  'Mascota': Icons.pets,
  'Agua': Icons.water_drop,
  'Luz': Icons.lightbulb,
  'Gas': Icons.local_fire_department,
  'Internet': Icons.wifi,
  'Arriendo': Icons.apartment,
  'Streaming': Icons.live_tv,
  'Ropa': Icons.checkroom,
  'Regalos': Icons.card_giftcard,
  'Educación': Icons.school,
  'Libros': Icons.menu_book,
  'Viajes': Icons.flight,
  'Hotel': Icons.hotel,
  'Herramientas': Icons.handyman,
  'Tecnología': Icons.computer,
  'Teléfono': Icons.smartphone,
  'Diversión': Icons.celebration,
  'Imprevistos': Icons.warning_amber,
  'Belleza': Icons.spa,
  'Seguro': Icons.shield,
  'Bebé': Icons.child_friendly,
  'Música': Icons.headphones,
  'Cine': Icons.movie,
  'Deporte': Icons.sports_soccer,
  'Limpieza': Icons.cleaning_services,
  'Impuestos': Icons.receipt_long,
  'Crédito': Icons.credit_card,
  'Envíos': Icons.local_shipping,
};

enum BudgetMood { comfortable, tight, exceeded }

BudgetMood budgetMood(int spent, int limit) => spent > limit
    ? BudgetMood.exceeded
    : spent * 4 >= limit * 3
    ? BudgetMood.tight
    : BudgetMood.comfortable;

extension _Forest on _PersonalState {
  Future<void> concept(Wallet w, [RowData? row]) async {
    final limit = w.budgets
        .where((r) => r['category_id'] == row?['id'])
        .firstOrNull?['amount'];
    final name = TextEditingController(text: row?['name'] ?? '');
    final amount = TextEditingController(text: limit?.toString() ?? '');
    String icon = row?['icon'] ?? 'Casa', color = row?['color'] ?? 'Bosque';
    final form = GlobalKey<FormState>();
    final values = await showDialog<({String name, int limit})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(row == null ? 'Nuevo concepto' : 'Editar concepto'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: name,
                      decoration: const InputDecoration(labelText: 'Concepto'),
                      maxLength: 100,
                      validator: (v) =>
                          v!.trim().isEmpty ||
                              v.trim().toLowerCase() == 'sin categoría'
                          ? 'Escribe un nombre diferente'
                          : null,
                    ),
                    TextFormField(
                      controller: amount,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Tope COP · ${w.period}',
                      ),
                      validator: (s) => (int.tryParse(s ?? '') ?? 0) <= 0
                          ? 'Usa un monto positivo'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      children: [
                        for (final c in _palette.entries)
                          IconButton(
                            tooltip: c.key,
                            onPressed: () => update(() => color = c.key),
                            icon: Icon(
                              color == c.key
                                  ? Icons.check_circle
                                  : Icons.circle,
                              color: c.value,
                            ),
                          ),
                      ],
                    ),
                    Text(
                      'Ícono · $icon',
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                    Wrap(
                      children: [
                        for (final e in _symbols.entries)
                          IconButton(
                            tooltip: e.key,
                            style: IconButton.styleFrom(
                              backgroundColor: icon == e.key
                                  ? _palette[color]
                                  : null,
                              foregroundColor: icon == e.key
                                  ? Colors.white
                                  : null,
                            ),
                            onPressed: () => update(() => icon = e.key),
                            icon: Icon(e.value),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(ctx, (
                    name: name.text.trim(),
                    limit: int.parse(amount.text),
                  ));
                }
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    if (values == null) return;
    await w.client.rpc(
      'save_concept',
      params: {
        'p_id': row?['id'],
        'p_name': values.name,
        'p_icon': icon,
        'p_color': color,
        'p_period': '${w.period}-01',
        'p_limit': values.limit,
      },
    );
  }

  List<Widget> forest(Wallet w) => [
    Text(
      'Presupuestos · ${w.period}',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    const Text(
      'Clasifica cada gasto al registrarlo o edítalo desde tu historial personal.',
    ),
    action('Nuevo concepto', () => concept(w)),
    for (final row
        in w['categories']..sort((a, b) => a['name'].compareTo(b['name'])))
      Builder(
        builder: (ctx) {
          final int? limit = w.budgets
              .where((b) => b['category_id'] == row['id'])
              .firstOrNull?['amount'];
          final spent = w.spending(row['id']);
          final (face, tone, status) = limit == null
              ? (
                  Icons.sentiment_neutral,
                  const Color(0xff526b62),
                  'Sin límite este mes',
                )
              : switch (budgetMood(spent, limit)) {
                  BudgetMood.comfortable => (
                    Icons.sentiment_very_satisfied,
                    const Color(0xff24764a),
                    'Cómodo',
                  ),
                  BudgetMood.tight => (
                    Icons.sentiment_dissatisfied,
                    const Color(0xffbd790e),
                    'Ajustado',
                  ),
                  BudgetMood.exceeded => (
                    Icons.sentiment_very_dissatisfied,
                    const Color(0xffbb3629),
                    'Superado',
                  ),
                };
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: _palette[row['color']],
                        foregroundColor: Colors.white,
                        child: Icon(_symbols[row['icon']] ?? Icons.eco),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          "${row['name']}${row['archived'] ? ' · Archivado' : ''}",
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                      ),
                      Icon(face, color: tone, size: 36, semanticLabel: status),
                      PopupMenuButton<String>(
                        tooltip: 'Gestionar concepto',
                        onSelected: (value) => run(() async {
                          if (value == 'Editar') {
                            await concept(w, row);
                          } else if (value == 'Eliminar') {
                            if (await confirmRemoval(
                              'Eliminar concepto',
                              'Se quitarán sus límites. Los movimientos seguirán en tu historial sin categoría.',
                            )) {
                              await w.client.rpc(
                                'remove_concept',
                                params: {'p_id': row['id']},
                              );
                            }
                          } else {
                            await w.save('categories', {
                              'archived': !row['archived'],
                            }, existing: row);
                          }
                        }),
                        itemBuilder: (_) => [
                          for (final text in [
                            'Editar',
                            row['archived'] ? 'Restaurar' : 'Archivar',
                            'Eliminar',
                          ])
                            PopupMenuItem(value: text, child: Text(text)),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: limit == null ? 0 : (spent / limit).clamp(0, 1),
                    minHeight: 9,
                    borderRadius: BorderRadius.circular(8),
                    color: tone,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "${cop(spent)}${limit == null ? '' : ' de ${cop(limit)}'} · $status",
                  ),
                  if (limit == null)
                    TextButton(
                      onPressed: () => run(() => concept(w, row)),
                      child: const Text('Definir tope'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
  ];
  Widget strength(Wallet w) {
    final funds = w['accounts'].fold<int>(
      0,
      (n, r) => n + balance(r, w.ledger),
    );
    final total = funds + sumCop(w['goals'], 'saved');
    final level = powerLevel(total), last = level == levels.length - 1;
    final progress = last
        ? 1.0
        : ((total - milestones[level]) /
                  (milestones[level + 1] - milestones[level]))
              .clamp(0.0, 1.0);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: CustomPaint(
                size: const Size.square(100),
                painter: PixelHero(w.avatar, level: level),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nivel privado · ${levels[level]}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('Cuentas y metas · ${cop(total)}'),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: progress),
                  Text(
                    last
                        ? 'Nivel máximo'
                        : '${cop(milestones[level + 1] - total)} para ${levels[level + 1]}',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
