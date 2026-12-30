import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../avatar.dart';
import '../personal/finance.dart';
import 'forms.dart';

const levels = ['Semilla', 'Brote', 'Aprendiz', 'Guardián', 'Roble Titán'];
const milestones = [0, 100000, 500000, 2000000, 5000000];
int powerLevel(int amount) =>
    milestones.lastIndexWhere((x) => x <= math.max(0, amount));

/// Cuadrícula de 48 × 48. Comparte el código de cinco rasgos de FamilyAvatar.
class PixelHero extends CustomPainter {
  const PixelHero(this.code, {this.rank = 0, this.level = 0});
  final String? code;
  final int rank, level;
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.clipRect(Offset.zero & size);
    c.scale(size.width / 48, size.height / 48);
    final paint = Paint()..isAntiAlias = false;
    void block(int x, int y, int w, int h, int rgb) {
      c.drawRect(
        Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
        paint..color = Color(rgb),
      );
    }

    const ink = 0xff272335, gold = 0xffffcf56, light = 0xfffff6ca;
    final v = FamilyAvatar.valid(code).split('').map(int.parse).toList();
    final skin = [
      0xffffdebc,
      0xfff6ba88,
      0xffdb8f55,
      0xffac623b,
      0xff75422e,
    ][v[0]];
    final hair = [
      0xff30233c,
      0xff733c32,
      0xfff29f44,
      0xff8d55cd,
      0xffd83f78,
    ][v[2]];
    final shirt = [
      0xffc52863,
      0xff027d73,
      0xffe46229,
      0xff6442c0,
      0xff2867c9,
    ][v[4]];
    block(0, 0, 48, 48, 0xffb7e8e5);
    block(0, 16, 48, 17, 0xffd4f1dc);
    block(2, 9, 12, 2, light);
    block(5, 7, 5, 2, light);
    block(35, 5, 10, 2, light);
    for (final x in [0, 7, 42, 47]) {
      for (int i = 0; i < 5; i++) {
        block(x - i, 17 + (x % 4) + i * 3, i * 2 + 1, 18, 0xff76ad91);
      }
    }
    block(0, 32, 48, 10, 0xff509873);
    block(0, 38, 48, 10, 0xff9fc956);
    block(0, 44, 48, 4, 0xff427952);
    block(0, 46, 48, 2, 0xff315846);
    for (final x in [3, 7, 38, 44]) {
      block(x, 39 + x % 3, 1, 3, 0xff426f4a);
      block(x - 1, 38 + x % 3, 3, 1, x.isOdd ? gold : light);
    }
    block(13, 42, 22, 2, 0xff467353);
    if (rank == 0) {
      for (int i = 0; i <= level; i++) {
        final r = 10 + i * 2;
        for (int j = 0; j < 18; j++) {
          final x = (24 + math.cos(j * .36) * r).round(),
              y = (28 + math.sin(j * .36) * r).round();
          block(x, y, 2, 2, i.isEven ? gold : light);
        }
      }
      for (int i = 0; i <= level; i++) {
        block(21 - level * 2 + i * 4, 4, 3, 3, gold);
        block(22 - level * 2 + i * 4, 3, 1, 5, light);
      }
    } else if (rank == 1) {
      for (int i = 0; i < 5; i++) {
        block(23 - i, 1 + i * 2, 2 + i * 2, 2, 0xff4a5460);
        block(24 - i, 1 + i * 2, i + 1, 2, 0xfff1d592);
      }
      block(19, 9, 10, 7, 0xff556069);
      block(20, 9, 5, 7, 0xffc9cabb);
      block(22, 9, 2, 7, light);
      block(16, 15, 16, 3, 0xff738184);
      block(15, 17, 18, 2, ink);
      block(16, 15, 16, 1, gold);
    } else if (rank == 2) {
      block(15, 10, 18, 8, ink);
      block(18, 7, 12, 12, ink);
      block(17, 10, 14, 7, 0xff708090);
      block(19, 8, 10, 6, 0xffb5c0bd);
      block(19, 10, 5, 2, light);
      block(21, 8, 4, 2, light);
    } else {
      block(9, 14, 30, 5, ink);
      block(10, 15, 28, 3, 0xffad633e);
      block(12, 15, 20, 1, 0xffe59b57);
      block(35, 15, 3, 3, 0xffffcf84);
      block(36, 16, 1, 1, 0xff874936);
      block(30, 11, 2, 4, 0xff935037);
      block(31, 10, 5, 2, 0xff407546);
    }
    for (final x in [18, 25]) {
      block(x, 39, 5, 4, ink);
      block(x, 39, 5, 2, 0xff4a5377);
    }
    block(17, 31, 14, 9, ink);
    block(18, 32, 12, 7, shirt);
    block(23, 35, 2, 2, light);
    for (final left in [true, false]) {
      final x = left ? 13 : 31;
      if (rank > 0) {
        block(x, 18, 4, 17, ink);
        block(x + 1, 19, 2, 14, skin);
        block(x, 32, 4, 4, shirt);
      } else {
        block(left ? x - level : x, 29, 4 + level, 8, ink);
        block(left ? x - level + 1 : x + 1, 30, 2 + level, 6, skin);
        block(x, 26, 3, 5, skin);
      }
    }
    block(17, 21, 14, 11, ink);
    block(19, 30, 10, 4, ink);
    block(18, 22, 12, 9, skin);
    block(20, 30, 8, 3, skin);
    if (v[1] > 0) {
      block(17, 20, 14, 4, hair);
      block(19, 19, 10, 2, hair);
      block(17, 23, 2, 3, hair);
    }
    if (v[1] == 2) {
      block(26, 23, 4, 2, hair);
      block(29, 24, 2, 4, hair);
    }
    if (v[1] == 3) {
      for (final x in [16, 21, 26]) {
        block(x, 19, 6, 5, hair);
      }
    }
    if (v[1] == 4) {
      block(16, 22, 3, 9, hair);
      block(29, 22, 3, 9, hair);
    }
    for (final x in [20, 26]) {
      block(x, 26, 2, v[3] == 1 ? 1 : 2, ink);
      if (v[3] == 2) {
        block(x - 1, 25, 4, 1, ink);
        block(x - 1, 28, 4, 1, ink);
      }
    }
    block(22, 30, 4, 1, ink);
    if (v[3] != 3) {
      block(21, 29, 1, 1, ink);
      block(26, 29, 1, 1, ink);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(PixelHero old) =>
      code != old.code || level != old.level || rank != old.rank;
}

typedef Standing = ({String id, String name, String? avatar, int amount});
List<Standing> standings(List<RowData> members, List<RowData> rows) {
  final sums = <String, int>{};
  for (final row in rows) {
    if (row['voided'] == true ||
        row['kind'] != null && row['kind'] != 'aporte') {
      continue;
    }
    final String id = row['author'];
    sums[id] = (sums[id] ?? 0) + (row['amount'] as int);
  }
  final result = <Standing>[
    for (final m in members)
      if (m['role'] != 'familiar_secundario')
        (
          id: m['user_id'] as String,
          name: m['display_name'] as String,
          avatar: m['avatar'] as String?,
          amount: sums[m['user_id']] ?? 0,
        ),
  ];
  result.sort((a, b) {
    final d = b.amount.compareTo(a.amount);
    return d == 0 ? a.id.compareTo(b.id) : d;
  });
  return result;
}

class ContributionMap extends StatefulWidget {
  const ContributionMap(this.home, {super.key});
  final HomeData home;
  @override
  State<ContributionMap> createState() => _ContributionMapState();
}

class _ContributionMapState extends State<ContributionMap> {
  DateTime month = bogotaToday();
  late var data = load();
  Future<List<Standing>> load() async {
    final home = widget.home;
    if (!home.financial) throw StateError('Acceso restringido');
    final period = day(DateTime(month.year, month.month));
    final members = await home.directory();
    return standings(members, [
      ...await home.rows('household_movements', month: period),
      ...await home.rows('purpose_contributions', month: period),
    ]);
  }

  void change(int by) => setState(() {
    month = DateTime(month.year, month.month + by);
    data = load();
  });
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            tooltip: 'Mes anterior',
            onPressed: () => change(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          Text(
            '${month.month} / ${month.year}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          IconButton(
            tooltip: 'Mes siguiente',
            onPressed: () => change(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      FutureBuilder(
        future: data,
        builder: (ctx, s) {
          if (s.hasError) {
            return TextButton(
              onPressed: () => change(0),
              child: const Text('Reintentar cargar aportes'),
            );
          }
          if (s.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final people = s.data!;
          final total = people.fold<int>(0, (n, p) => n + p.amount);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(cop(total), style: Theme.of(ctx).textTheme.headlineMedium),
              Text(
                total == 0
                    ? 'Todavía no hay aportes este mes.'
                    : 'Fondo común y propósitos · integrantes internos activos',
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (_, box) {
                  final count = box.maxWidth >= 630
                      ? 3
                      : box.maxWidth < 280
                      ? 1
                      : 2;
                  return Wrap(
                    children: [
                      for (final (i, p) in people.indexed)
                        SizedBox(
                          width: box.maxWidth / count,
                          child: Card(
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                Semantics(
                                  label: i == 0
                                      ? 'Monumento'
                                      : i == 1
                                      ? 'Piedra'
                                      : 'Tronco',
                                  child: AspectRatio(
                                    aspectRatio: 1,
                                    child: CustomPaint(
                                      painter: PixelHero(p.avatar, rank: i + 1),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Column(
                                    children: [
                                      Text(
                                        '${i + 1}. ${p.name}',
                                        style: Theme.of(ctx)
                                            .textTheme
                                            .titleMedium,
                                        textAlign: TextAlign.center,
                                      ),
                                      Text(
                                        cop(p.amount),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Text(
                                        '${(total == 0 ? 0 : 100 * p.amount / total).toStringAsFixed(1).replaceAll('.', ',')} %',
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    ],
  );
}
