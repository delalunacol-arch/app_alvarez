import 'package:material_ui/material_ui.dart';

import '../avatar.dart';
import '../personal/finance.dart';
import 'forms.dart';
import 'dashboard.dart';
import 'fund.dart';
import 'contributions.dart';

class FamilyTree extends StatefulWidget {
  const FamilyTree({super.key, required this.home, required this.go});
  final HomeData home;
  final ValueChanged<String> go;
  @override
  State<FamilyTree> createState() => _FamilyTreeState();
}

class _FamilyTreeState extends State<FamilyTree> {
  HomeData get home => widget.home;
  late var directory = home.directory();
  late var purposes = watch();
  Stream<List<RowData>> watch() => home.client
      .from('household_purposes')
      .stream(primaryKey: ['id'])
      .eq('family_id', home.id)
      .order('target_date', ascending: true);
  String view = 'Propósitos';
  bool busy = false;
  Future<void> create() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final values = await formValues(context, 'Nuevo propósito', [
        const Entry('Título'),
        const Entry('Descripción', optional: true),
        const Entry('Presupuesto COP', number: true),
        const Entry('Portada', options: ['Sin foto', 'Elegir foto']),
      ]);
      if (values == null || !mounted) return;
      final budget = int.parse(values['Presupuesto COP']!);
      if (budget < 1) {
        throw const FormatException(
          'La meta necesita un presupuesto positivo.',
        );
      }
      final now = bogotaToday();
      final due = await showDatePicker(
        context: context,
        firstDate: now,
        lastDate: DateTime(2200),
        initialDate: now,
        helpText: 'Fecha objetivo',
      );
      if (due == null) return;
      String? path;
      if (values['Portada'] == 'Elegir foto') {
        path = await uploadCover(home, 'raices-purposes');
        if (path == null) return;
      }
      await home.client.from('household_purposes').insert({
        'family_id': home.id,
        'title': values['Título'],
        'description': values['Descripción'],
        'budget_cop': budget,
        'image_path': path,
        'target_date': day(due),
      });
      if (mounted) setState(() => purposes = watch());
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!home.financial) return const SizedBox.shrink();
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final tab in ['Propósitos', 'Fondo común', 'Gestión'])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: ChoiceChip(
                    showCheckmark: false,
                    selected: view == tab,
                    onSelected: (_) => setState(() => view = tab),
                    label: Text(tab),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: switch (view) {
            'Fondo común' => CommonFund(home),
            'Gestión' => DashboardScreen(home: home, view: view, go: widget.go),
            _ => FutureBuilder(
              future: directory,
              builder: (_, s) {
                if (s.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () =>
                          setState(() => directory = home.directory()),
                      child: const Text('Reintentar cargar integrantes'),
                    ),
                  );
                }
                if (!s.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final members = s.data!;
                return StreamBuilder(
                  stream: purposes,
                  builder: (_, snap) {
                    final rows = snap.data ?? [];
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(10, 12, 10, 30),
                      children: [
                        TreePortrait(members),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: busy ? null : create,
                          icon: const Icon(Icons.add),
                          label: const Text('Nuevo propósito'),
                        ),
                        TextButton.icon(
                          onPressed: () => widget.go('Mapa de Aportes'),
                          icon: const Icon(Icons.map_outlined),
                          label: const Text('Ver Mapa de Aportes'),
                        ),
                        if (snap.hasError)
                          TextButton(
                            onPressed: () => setState(() => purposes = watch()),
                            child: const Text('Reintentar cargar propósitos'),
                          )
                        else if (!snap.hasData)
                          const LinearProgressIndicator()
                        else if (rows.isEmpty)
                          const ListTile(
                            title: Text('¿Qué quieren lograr juntos?'),
                            subtitle: Text(
                              'Los aportes a propósitos se reservan por separado del fondo común.',
                            ),
                          ),
                        for (final row in rows)
                          ProjectCard(
                            key: ValueKey(row['id']),
                            home: home,
                            row: row,
                            event: false,
                            owner: members
                                .where((m) => m['user_id'] == row['creator_id'])
                                .firstOrNull,
                            onPaid: () {
                              if (mounted) setState(() => purposes = watch());
                            },
                          ),
                      ],
                    );
                  },
                );
              },
            ),
          },
        ),
      ],
    );
  }
}

class TreePortrait extends StatelessWidget {
  const TreePortrait(this.members, {super.key});
  final List<RowData> members;
  @override
  Widget build(BuildContext context) {
    final rows = (members.length / 2).ceil();
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: CustomPaint(
        painter: _TreePainter(rows),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 16, 10, 54),
          child: Column(
            children: [
              for (int i = 0; i < rows; i++)
                SizedBox(
                  height: 110,
                  child: Row(
                    children: [
                      for (int j = 0; j < 2; j++)
                        Expanded(
                          child: 2 * i + j >= members.length
                              ? const SizedBox.shrink()
                              : Builder(
                                  builder: (_) {
                                    final m = members[2 * i + j];
                                    return Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        CircleAvatar(
                                          radius: 29,
                                          backgroundColor: const Color(
                                            0xfffff9da,
                                          ),
                                          child: FamilyAvatar(
                                            code: m['avatar'],
                                            size: 52,
                                          ),
                                        ),
                                        Container(
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xff133c31),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Tooltip(
                                            message: m['display_name'],
                                            child: Text(
                                              m['display_name'],
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TreePainter extends CustomPainter {
  const _TreePainter(this.rows);
  final int rows;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width,
        h = size.height,
        c = w / 2,
        p = Paint()..color = const Color(0xffd7efe3);
    canvas.drawRect(Offset.zero & size, p);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(c, h), width: w * 1.6, height: 65),
      p..color = const Color(0xff84ba78),
    );
    for (int i = 0; i < rows; i++) {
      final y = 68.0 + 110 * i;
      for (final sign in [-1, 1]) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(c + sign * w * .19, y),
            width: w * .60,
            height: 130,
          ),
          p..color = const Color(0xff479266),
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(c + sign * w * .21, y - 10),
            width: w * .50,
            height: 96,
          ),
          p..color = const Color(0xff84be75),
        );
      }
    }
    canvas.drawPath(
      Path()
        ..moveTo(c - 38, h - 12)
        ..quadraticBezierTo(c - 9, h - 30, c - 6, 34)
        ..lineTo(c + 6, 34)
        ..quadraticBezierTo(c + 9, h - 30, c + 38, h - 12)
        ..close(),
      p..color = const Color(0xff805039),
    );
    p
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < rows; i++) {
      final y = 90.0 + 110 * i;
      for (final sign in [-1, 1]) {
        canvas.drawPath(
          Path()
            ..moveTo(c, y + 38)
            ..quadraticBezierTo(
              c + w * .09 * sign,
              y,
              c + w * .32 * sign,
              y - 5,
            ),
          p,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TreePainter old) => rows != old.rows;
}
