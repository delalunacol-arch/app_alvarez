import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../avatar.dart';
import '../personal/finance.dart';
import '../personal/mascot.dart';
import '../personal/wallet.dart';
import '../retro_sound.dart';
import 'forms.dart';

Future<String?> uploadCover(HomeData home, String bucket, {String? id}) async {
  final bytes = await chooseImage();
  if (bytes == null) return null;
  final path = '${home.id}/${home.uid}/${id ?? const Uuid().v4()}.jpg';
  await home.client.storage
      .from(bucket)
      .uploadBinary(
        path,
        bytes,
        fileOptions: const FileOptions(contentType: 'image/jpeg'),
      );
  return path;
}

Future<void> contribute(
  BuildContext context,
  HomeData home,
  RowData row, {
  required bool event,
}) async {
  final w = await Wallet(home.client, home.uid).load(summary: true);
  if (!context.mounted) return;
  final options = {
    for (final a in w['accounts'])
      "${a['name']} · ${cop(balance(a, w.ledger))}": a['id'],
  };
  if (options.isEmpty) {
    throw const FormatException('Agrega una cuenta en Personal.');
  }
  final values = await formValues(context, 'Aportar a ${row['title']}', [
    const Entry('Monto COP', number: true),
    Entry('Descontar de', options: options.keys.toList()),
    if (event)
      const Entry('Comprobante', options: ['Sin foto', 'Adjuntar imagen']),
  ]);
  if (values == null) return;
  final amount = int.parse(values['Monto COP']!);
  if (amount <= 0) {
    throw const FormatException('Escribe un monto mayor que cero.');
  }
  final id = const Uuid().v4();
  final withPhoto = values['Comprobante'] == 'Adjuntar imagen';
  if (withPhoto && await uploadCover(home, 'raices-evidence', id: id) == null) {
    return;
  }
  final completed = await home.client.rpc<bool>(
    event ? 'contribute_to_event' : 'contribute_to_purpose',
    params: {
      'p_id': id,
      if (event) 'p_event': row['id'] else 'p_purpose': row['id'],
      'p_account': options[values['Descontar de']],
      'p_amount': amount,
      if (event) 'p_receipt': withPhoto,
    },
  );
  retro.play(completed ? 'event_victory' : 'coin_income');
  if (context.mounted) {
    celebrate(context, goal: completed);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          completed
              ? '¡Meta cumplida!'
              : 'Aportaste ${cop(amount)} desde tu cuenta.',
        ),
      ),
    );
  }
}

class ProjectCard extends StatefulWidget {
  const ProjectCard({
    super.key,
    required this.home,
    required this.row,
    required this.owner,
    required this.event,
    required this.onPaid,
  });
  final HomeData home;
  final RowData row;
  final RowData? owner;
  final bool event;
  final VoidCallback onPaid;
  @override
  State<ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends State<ProjectCard> {
  bool busy = false;
  RowData get row => widget.row;
  bool get event => widget.event;
  String? get path => event ? row['photo'] : row['image_path'];
  late final image = widget.home.client.storage
      .from(event ? 'raices-events' : 'raices-purposes')
      .createSignedUrl(path!, 3600);
  Future<void> give() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await contribute(context, widget.home, row, event: event);
      if (mounted) widget.onPaid();
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final int collected = event ? row['collected'] : row['collected_cop'],
        target = event ? row['target'] : row['budget_cop'];
    final done = event ? row['done'] == true : row['status'] == 'cumplido';
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: FamilyAvatar(code: widget.owner?['avatar']),
            title: Text(widget.owner?['display_name'] ?? 'Integrante'),
            subtitle: Text("Hasta ${event ? row['due'] : row['target_date']}"),
          ),
          if (path != null)
            FutureBuilder(
              future: image,
              builder: (_, s) => s.hasData
                  ? Image.network(
                      s.data!,
                      fit: BoxFit.cover,
                      height: 194,
                      errorBuilder: (_, _, _) =>
                          const Text('Imagen no disponible'),
                    )
                  : s.hasError
                  ? const Text('Imagen no disponible')
                  : const LinearProgressIndicator(),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  row['title'],
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if ((row['description'] ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(row['description']),
                  ),
                const SizedBox(height: 14),
                Text(
                  target == 0
                      ? '${cop(collected)} recaudados'
                      : '${cop(collected)} de ${cop(target)}',
                  style: TextStyle(
                    color: scheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (target > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(
                      value: (collected / target).clamp(0, 1),
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                if (event) Reactions(widget.home, row['id']),
                const SizedBox(height: 12),
                if (done)
                  const Text('¡Meta cumplida!', textAlign: TextAlign.center)
                else
                  FilledButton.icon(
                    onPressed: busy ? null : give,
                    icon: const Icon(Icons.volunteer_activism),
                    label: Text(busy ? 'Procesando…' : 'Aportar'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const reactions = {
  'like': ('👍', 'Me gusta'),
  'love': ('❤️', 'Me encanta'),
  'support': ('🤗', 'Te apoyo'),
  'strong': ('💪', 'Fuerza'),
  'sad': ('😢', 'Me entristece'),
};

class Reactions extends StatefulWidget {
  const Reactions(this.home, this.id, {super.key});
  final HomeData home;
  final String id;
  @override
  State<Reactions> createState() => _ReactionsState();
}

class _ReactionsState extends State<Reactions> {
  late final table = widget.home.client.from('event_reactions');
  late var stream = watch();
  Stream<List<RowData>> watch() => table
      .stream(primaryKey: ['event_id', 'user_id'])
      .eq('event_id', widget.id);
  bool busy = false;
  Future<void> toggle(String key, bool selected) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (selected) {
        await table
            .delete()
            .eq('event_id', widget.id)
            .eq('user_id', widget.home.uid);
      } else {
        await table.upsert({
          'event_id': widget.id,
          'user_id': widget.home.uid,
          'reaction': key,
        }, onConflict: 'event_id,user_id');
      }
      if (mounted) setState(() => stream = watch());
    } catch (e) {
      if (mounted) showFailure(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: stream,
    builder: (_, s) {
      if (s.hasError) {
        return TextButton(
          onPressed: () => setState(() => stream = watch()),
          child: const Text('Recargar reacciones'),
        );
      }
      final items = s.data ?? [];
      return Wrap(
        spacing: 4,
        children: [
          for (final e in reactions.entries)
            Builder(
              builder: (ctx) {
                final group = items.where((r) => r['reaction'] == e.key);
                final selected = group.any(
                  (r) => r['user_id'] == widget.home.uid,
                );
                return Tooltip(
                  message: e.value.$2,
                  child: FilterChip(
                    selected: selected,
                    showCheckmark: false,
                    label: Text('${e.value.$1} ${group.length}'),
                    padding: EdgeInsets.zero,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                    onSelected: busy || !s.hasData
                        ? null
                        : (_) => toggle(e.key, selected),
                  ),
                );
              },
            ),
        ],
      );
    },
  );
}
