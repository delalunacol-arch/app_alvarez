import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'avatar.dart';

const _actions = {
  'alarma': 'envió una alarma',
  'evento': 'colaboró en un evento',
  'mensaje': 'envió un mensaje',
  'solicitud': 'solicitó entrar a la familia',
  'aprobada': 'aprobó tu solicitud',
  'rechazada': 'rechazó tu solicitud',
};

class FamilyFeed extends StatefulWidget {
  const FamilyFeed({
    super.key,
    required this.client,
    required this.userId,
    this.familyId,
    this.embedded = false,
    this.names = const {},
    this.familyNames = const {},
  });
  final SupabaseClient client;
  final String userId;
  final bool embedded;
  final String? familyId;
  final Map<String, String> names, familyNames;
  @override
  State<FamilyFeed> createState() => _FamilyFeedState();
}

class _FamilyFeedState extends State<FamilyFeed> {
  final input = TextEditingController();
  bool get chat => widget.familyId != null;
  bool sending = false;
  late Stream<List<Map<String, dynamic>>> stream = load();
  late final AppLifecycleListener lifecycle;
  late final StreamSubscription<AuthState> auth;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: reload);
    auth = widget.client.auth.onAuthStateChange.listen((event) {
      if (mounted && event.event == AuthChangeEvent.signedOut) {
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    }, onError: (_) {});
  }

  @override
  void dispose() {
    auth.cancel();
    lifecycle.dispose();
    input.dispose();
    super.dispose();
  }

  void reload() => setState(() => stream = load());
  Stream<List<Map<String, dynamic>>> load() {
    return widget.client
        .from(chat ? 'chat_messages' : 'notifications')
        .stream(primaryKey: ['id'])
        .eq(
          chat ? 'family_id' : 'recipient_id',
          widget.familyId ?? widget.userId,
        )
        .order('created_at', ascending: false)
        .limit(60)
        .asyncMap((rows) async {
          if (rows.isEmpty) return rows;
          final ids = rows.map((r) => r['sender_id']).toSet().toList();
          final people = await widget.client
              .rpc<List>('visible_avatars', params: {'p_ids': ids})
              .timeout(const Duration(seconds: 15));
          final profiles = {for (final p in people) p['user_id']: p};
          return [
            for (final row in rows)
              {
                ...row,
                'profile':
                    profiles[row['sender_id']] ??
                    {'display_name': widget.names[row['sender_id']]},
              },
          ];
        });
  }

  void failure() {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos guardar el cambio. Revisa tu conexión y tu acceso.',
          ),
        ),
      );
    }
  }

  Future<void> send() async {
    final body = input.text.trim();
    if (sending || body.isEmpty) return;
    setState(() => sending = true);
    try {
      await widget.client
          .from('chat_messages')
          .insert({'family_id': widget.familyId, 'body': body})
          .timeout(const Duration(seconds: 18));
      if (mounted) {
        input.clear();
        reload();
      }
    } catch (_) {
      failure();
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> markRead(List<Map<String, dynamic>> rows) async {
    final ids = rows
        .where((r) => r['read_at'] == null)
        .map((r) => r['id'] as String)
        .toList();
    if (ids.isEmpty) return;
    try {
      await widget.client
          .from('notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('recipient_id', widget.userId)
          .inFilter('id', ids)
          .timeout(const Duration(seconds: 18));
      if (mounted) reload();
    } catch (_) {
      failure();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.embedded
        ? null
        : AppBar(
            title: Text(chat ? 'Chat familiar' : 'Avisos'),
            actions: [
              IconButton(
                onPressed: reload,
                tooltip: 'Actualizar',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            children: [
              if (chat)
                Text(
                  widget.familyNames[widget.familyId] ?? '',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              Expanded(
                child: StreamBuilder(
                  stream: stream,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: TextButton(
                          onPressed: reload,
                          child: const Text('No se pudo cargar. Reintentar'),
                        ),
                      );
                    }
                    final rows = snapshot.data;
                    if (rows == null) {
                      return const Center(child: LinearProgressIndicator());
                    }
                    if (rows.isEmpty) {
                      return Center(
                        child: Text(
                          chat ? '¡Envía el primer saludo!' : 'Estás al día',
                        ),
                      );
                    }
                    return Column(
                      children: [
                        if (!chat && rows.any((r) => r['read_at'] == null))
                          TextButton.icon(
                            icon: const Icon(Icons.done_all_rounded),
                            label: const Text('Marcar visibles como leídos'),
                            onPressed: () => markRead(rows),
                          ),
                        Expanded(
                          child: ListView.builder(
                            reverse: chat,
                            padding: const EdgeInsets.all(14),
                            itemCount: rows.length,
                            itemBuilder: (context, i) {
                              final row = rows[i];
                              return FamilyEntry(
                                row: row,
                                mine: row['sender_id'] == widget.userId,
                                family: widget.familyNames[row['family_id']],
                                onTap: chat
                                    ? null
                                    : () async {
                                        await markRead([row]);
                                        if (context.mounted) {
                                          Navigator.pop(context, row);
                                        }
                                      },
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (chat)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: input,
                          enabled: !sending,
                          minLines: 1,
                          maxLines: 4,
                          maxLength: 1500,
                          decoration: const InputDecoration(
                            hintText: 'Escribe un mensaje…',
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: sending ? null : send,
                        tooltip: 'Enviar',
                        icon: const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class FamilyEntry extends StatelessWidget {
  const FamilyEntry({
    super.key,
    required this.row,
    required this.mine,
    this.family,
    this.onTap,
  });
  final Map<String, dynamic> row;
  final String? family;
  final bool mine;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final profile = row['profile'];
    final name = mine ? 'Tú' : profile?['display_name'] ?? 'Integrante';
    final kind = row['kind'];
    final at = DateTime.parse(row['created_at']).toLocal();
    final clock = TimeOfDay.fromDateTime(at).format(context);
    final stamp = '${at.day}/${at.month} · $clock';
    final avatar = FamilyAvatar(code: profile?['avatar']);
    if (kind != null) {
      return Card(
        child: ListTile(
          onTap: onTap,
          leading: avatar,
          title: Text(row['message'] ?? '$name ${_actions[kind]}'),
          subtitle: Text([?family, stamp].join(' · ')),
          trailing: row['read_at'] == null
              ? Icon(Icons.circle, size: 12, color: colors.primary)
              : null,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        textDirection: mine ? TextDirection.rtl : TextDirection.ltr,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          avatar,
          const SizedBox(width: 9),
          Flexible(
            child: Container(
              margin: const EdgeInsetsDirectional.only(end: 18),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(21),
                color: mine
                    ? colors.primaryContainer
                    : colors.surfaceContainerHigh,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: colors.primary,
                    ),
                  ),
                  SelectableText(row['body']),
                  const SizedBox(height: 5),
                  Text(stamp, style: Theme.of(context).textTheme.labelSmall),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
