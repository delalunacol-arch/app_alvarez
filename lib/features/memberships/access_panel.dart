import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/backend_status.dart';

const roleNames = {
  'admin': 'Administrador del hogar',
  'familiar_principal': 'Miembro de la familia',
  'familiar_secundario': 'Invitado externo',
};

class AccessPanel extends StatefulWidget {
  const AccessPanel({
    super.key,
    required this.client,
    required this.userId,
    required this.refresh,
    this.familyId,
  });
  final SupabaseClient client;
  final String userId;
  final String? familyId;
  final VoidCallback refresh;

  @override
  State<AccessPanel> createState() => _AccessPanelState();
}

class _AccessPanelState extends State<AccessPanel> {
  bool busy = false;
  bool get admin => widget.familyId != null;
  late final data = _load();
  Future<PostgrestList>? audit;

  Future<(PostgrestList, PostgrestList)> _load() async {
    final query = widget.client
        .from('membership_requests')
        .select('id,email,role,status,requested_at');
    if (!admin) {
      final own = await query
          .eq('user_id', widget.userId)
          .order('requested_at', ascending: false)
          .limit(1);
      return (own, <Map<String, dynamic>>[]);
    }
    final requests = await query
        .eq('family_id', widget.familyId!)
        .eq('status', 'pendiente')
        .order('requested_at', ascending: true);
    final members = await widget.client.rpc<PostgrestList>(
      'household_directory',
      params: {'p_family_id': widget.familyId},
    );
    return (requests, members);
  }

  Future<void> _confirm(
    String title,
    String details,
    String action,
    Future<void> Function() save,
  ) async {
    if (busy) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(details),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Volver'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted || busy) return;
    setState(() => busy = true);
    String message;
    try {
      await save();
      message = 'Cambio guardado.';
    } on PostgrestException catch (e) {
      message = e.message;
    } catch (_) {
      message =
          'No se pudo confirmar el cambio. Actualiza para comprobar el estado.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
    widget.refresh();
  }

  String _impact(String role) => role == 'familiar_secundario'
      ? 'Podrá participar en actividades compartidas, sin acceso a la economía del hogar.'
      : role == 'admin'
      ? 'Podrá administrar el hogar, autorizar personas y gestionar su economía.'
      : 'Podrá consultar la economía del hogar y registrar movimientos familiares.';

  void _resolve(PostgrestMap row, String decision, String label) {
    _confirm(
      '$label solicitud',
      decision == 'aprobada'
          ? '${row['email']} · ${roleNames[row['role']]}\n\n${_impact(row['role'])}'
          : '${row['email']} quedará sin acceso. Podrá volver a solicitarlo con un código válido.',
      'Confirmar',
      () async {
        await widget.client.rpc(
          'decide_membership_request',
          params: {'p_request_id': row['id'], 'p_decision': decision},
        );
      },
    );
  }

  void _change(PostgrestMap member, String selected) {
    final role = selected == 'remove' ? null : selected;
    _confirm(
      role == null ? 'Retirar del hogar' : 'Cambiar rol',
      '${member['display_name']}\n\n${role == null ? "Perderá el acceso familiar y conservará su bolsillo personal." : "${roleNames[role]}. ${_impact(role)}"}',
      'Confirmar',
      () async {
        await widget.client.rpc(
          'set_household_member_role',
          params: {
            'p_family_id': widget.familyId,
            'p_user_id': member['user_id'],
            'p_new_role': role,
          },
        );
      },
    );
  }

  Widget _own(PostgrestList rows) {
    final row = rows.firstOrNull;
    final status = row?['status'];
    final text = switch (status) {
      'pendiente' => 'Solicitud pendiente',
      'rechazada' => 'Solicitud rechazada',
      'cancelada' => 'Solicitud cancelada',
      _ => 'Tu cuenta es personal',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              status == 'pendiente'
                  ? 'El administrador debe aprobar tu acceso como ${roleNames[row!['role']]}. Mientras tanto puedes usar tu bolsillo.'
                  : 'Pide al administrador el código familiar o una invitación para tu correo. Al usarlo enviarás una solicitud de acceso al hogar.',
            ),
            if (status == 'pendiente')
              TextButton(
                onPressed: busy
                    ? null
                    : () => _resolve(row!, 'cancelada', 'Cancelar'),
                child: const Text('Cancelar solicitud'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder(
      future: data,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ListTile(
            title: Text(
              schemaUnavailable(snapshot.error)
                  ? 'Falta activar las solicitudes en Supabase.'
                  : 'No se pudieron cargar las solicitudes.',
            ),
            trailing: TextButton(
              onPressed: widget.refresh,
              child: const Text('Reintentar'),
            ),
          );
        }
        if (!snapshot.hasData) return const LinearProgressIndicator();
        final (requests, members) = snapshot.requireData;
        if (!admin) return _own(requests);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 18),
            Text(
              'Solicitudes de ingreso · ${requests.length}',
              style: theme.textTheme.titleLarge,
            ),
            if (busy) const LinearProgressIndicator(),
            if (requests.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('No hay solicitudes pendientes.'),
              ),
            for (final row in requests)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(row['email'], style: theme.textTheme.titleMedium),
                      Text(roleNames[row['role']]!),
                      Text(
                        'Recibida el ${(row['requested_at'] as String).split('T').first.split('-').reversed.join('/')}',
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: busy
                                ? null
                                : () => _resolve(row, 'aprobada', 'Aprobar'),
                            child: const Text('Aprobar'),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => _resolve(row, 'rechazada', 'Rechazar'),
                            child: const Text('Rechazar'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ExpansionTile(
              title: Text('Integrantes · ${members.length}'),
              children: [
                for (final member in members)
                  ListTile(
                    title: Text(member['display_name']),
                    subtitle: Text(roleNames[member['role']]!),
                    trailing: member['role'] == 'admin'
                        ? const Icon(Icons.verified_user_outlined)
                        : PopupMenuButton<String>(
                            enabled: !busy,
                            tooltip: 'Gestionar integrante',
                            onSelected: (choice) => _change(member, choice),
                            itemBuilder: (_) => [
                              for (final entry in roleNames.entries)
                                if (entry.key != 'admin' &&
                                    entry.key != member['role'])
                                  PopupMenuItem(
                                    value: entry.key,
                                    child: Text(entry.value),
                                  ),
                              const PopupMenuItem(
                                value: 'remove',
                                child: Text('Retirar del hogar'),
                              ),
                            ],
                          ),
                  ),
              ],
            ),
            ExpansionTile(
              title: const Text('Historial de acceso'),
              onExpansionChanged: (expanded) {
                if (expanded) {
                  setState(() {
                    audit = widget.client
                        .from('membership_audit')
                        .select(
                          'user_id,actor_id,old_role,new_role,occurred_at',
                        )
                        .eq('family_id', widget.familyId!)
                        .order('occurred_at')
                        .limit(50);
                  });
                }
              },
              children: [
                FutureBuilder(
                  future: audit,
                  builder: (context, snap) {
                    if (snap.hasError) {
                      return const Text('No se pudo cargar el historial.');
                    }
                    if (!snap.hasData) return const LinearProgressIndicator();
                    String name(String id) =>
                        members
                            .where((m) => m['user_id'] == id)
                            .firstOrNull?['display_name'] ??
                        id;
                    return Column(
                      children: [
                        if (snap.requireData.isEmpty)
                          const Text('Sin cambios registrados.'),
                        for (final change in snap.requireData)
                          ListTile(
                            title: Text(name(change['user_id'])),
                            subtitle: Text(
                              '${roleNames[change['old_role']] ?? "Sin acceso"} → ${roleNames[change['new_role']] ?? "Sin acceso"}\n'
                              '${change['occurred_at'].toString().split("T").first} · ${name(change['actor_id'])}',
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
