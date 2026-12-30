import 'package:material_ui/material_ui.dart';

import '../personal/finance.dart';
import 'forms.dart';

typedef HistoryItem = ({
  String date,
  String group,
  String title,
  String detail,
  IconData icon,
  Color color,
});
List<HistoryItem> historyItems(
  String uid,
  List<RowData> personal,
  List<RowData> household,
  List<RowData> events,
  List<RowData> purposes,
  Map<String, RowData> targets,
  Map<String, String> people,
) {
  final items = <HistoryItem>[];
  const green = Color(0xff207049),
      red = Color(0xffaa4336),
      blue = Color(0xff326889),
      pink = Color(0xff983d69),
      amber = Color(0xff935709);
  final shared = {
    for (final r in [...household, ...events, ...purposes])
      if (r['author'] == uid) r['id'],
  };
  void add(
    String date,
    String group,
    String title,
    String detail,
    IconData icon,
    Color color,
  ) {
    items.add((
      date: date,
      group: group,
      title: title,
      detail: detail,
      icon: icon,
      color: color,
    ));
  }

  for (final r in personal) {
    if (r['linked_kind'] != null && shared.contains(r['operation_id'])) {
      continue;
    }
    final amount = cop(r['amount_cop']);
    final (label, icon, color) = switch (r['kind']) {
      'ingreso' => ('Ingreso personal · + $amount', Icons.south_west, green),
      'transferencia' => ('Transferencia · $amount', Icons.swap_horiz, blue),
      _ => ('Gasto personal · − $amount', Icons.north_east, red),
    };
    add(r['transaction_date'], 'Personal', label, r['concept'], icon, color);
  }
  for (final r in [...household, ...purposes]) {
    final who = r['author'] == uid ? 'Tú' : people[r['author']] ?? 'Integrante';
    final purpose = targets[r['purpose_id']];
    final expense = r['kind'] == 'gasto';
    final label = expense
        ? 'Gasto del hogar · −'
        : r['kind'] == 'ingreso'
        ? 'Ingreso del hogar · +'
        : '$who → Hogar ·';
    final title = r['voided'] == true ? 'Anulado · $label' : label;
    add(
      r['day'],
      'Familia',
      "$title ${cop(r['amount'])}",
      purpose?['title'] ?? r['concept'] ?? 'Propósito familiar',
      expense ? Icons.shopping_bag_outlined : Icons.cottage_outlined,
      expense ? red : blue,
    );
  }
  for (final r in events) {
    final target = targets[r['activity_id']];
    final mine = r['author'] == uid;
    final name = people[r['author']] ?? 'Un integrante';
    final amount = cop(r['amount']);
    final received = !mine && target?['creator'] == uid;
    final title = target?['title'] ?? 'Evento de ayuda';
    add(
      r['day'],
      'Eventos',
      received ? '★ $name te aportó $amount' : '♥ Evento: $title',
      received
          ? title
          : mine
          ? 'Tu aporte · − $amount'
          : '$name aportó $amount',
      received ? Icons.star : Icons.favorite,
      received ? amber : pink,
    );
  }
  items.sort((a, b) => b.date.compareTo(a.date));
  return items;
}

class Timeline extends StatefulWidget {
  const Timeline(this.home, {super.key});
  final HomeData home;
  @override
  State<Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<Timeline> {
  DateTime month = bogotaToday();
  String filter = 'Todos';
  String? selected;
  late var data = load();
  Future<List<HistoryItem>> load() async {
    final home = widget.home;
    final period = day(DateTime(month.year, month.month));
    final end = day(DateTime(month.year, month.month + 1));
    final personal = <RowData>[];
    for (int i = 0; ; i += 500) {
      final batch = await home.client
          .from('personal_transactions')
          .select()
          .eq('user_id', home.uid)
          .gte('transaction_date', period)
          .lt('transaction_date', end)
          .order('id')
          .range(i, i + 499);
      personal.addAll(batch);
      if (batch.length < 500) break;
    }
    final targets = [
      ...await home.rows('activities'),
      if (home.financial) ...await home.rows('household_purposes'),
    ];
    return historyItems(
      home.uid,
      personal,
      home.financial
          ? await home.rows('household_movements', month: period)
          : [],
      await home.rows('event_contributions', month: period),
      home.financial
          ? await home.rows('purpose_contributions', month: period)
          : [],
      {for (final t in targets) t['id']: t},
      await home.members(),
    );
  }

  void shift(int n) => setState(() {
    month = DateTime(month.year, month.month + n);
    selected = null;
    data = load();
  });
  Future<void> pick() async {
    final d = await showDatePicker(
      context: context,
      initialDate: month,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (d == null || !mounted) return;
    setState(() {
      month = d;
      selected = day(d);
      data = load();
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Mes anterior',
            icon: const Icon(Icons.chevron_left),
            onPressed: () => shift(-1),
          ),
          TextButton.icon(
            onPressed: pick,
            label: Text(selected ?? '${month.month} / ${month.year}'),
            icon: const Icon(Icons.calendar_month),
          ),
          IconButton(
            tooltip: 'Mes siguiente',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => shift(1),
          ),
          if (selected != null)
            IconButton(
              tooltip: 'Ver mes',
              onPressed: () => setState(() => selected = null),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
      Wrap(
        spacing: 6,
        children: [
          for (final group in [
            'Todos',
            'Personal',
            if (widget.home.financial) 'Familia',
            'Eventos',
          ])
            ChoiceChip(
              showCheckmark: false,
              label: Text(group),
              selected: filter == group,
              onSelected: (_) => setState(() => filter = group),
            ),
        ],
      ),
      Expanded(
        child: FutureBuilder(
          future: data,
          builder: (_, s) {
            if (s.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => shift(0),
                  child: const Text('Reintentar cargar historial'),
                ),
              );
            }
            if (s.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final rows = s.data!
                .where(
                  (r) =>
                      (filter == 'Todos' || filter == r.group) &&
                      (selected == null || r.date == selected),
                )
                .toList();
            if (rows.isEmpty) {
              return const Center(
                child: Text('Sin registros para esta fecha.'),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: rows.length,
              itemBuilder: (ctx, i) {
                final r = rows[i];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (i == 0 || rows[i - 1].date != r.date)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          r.date.split('-').reversed.join('/'),
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                      ),
                    IntrinsicHeight(
                      child: Row(
                        children: [
                          SizedBox(
                            width: 40,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                VerticalDivider(
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .outlineVariant,
                                ),
                                CircleAvatar(
                                  backgroundColor: r.color,
                                  foregroundColor: Colors.white,
                                  radius: 17,
                                  child: Icon(r.icon, size: 18),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: ListTile(
                              title: Text(
                                r.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(r.detail),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    ],
  );
}
