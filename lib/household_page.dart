import 'pocket_panel.dart';
import 'workspace/app_shell.dart';
import 'workspace/forms.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'personal/personal.dart';
import 'family_feed.dart';
import 'avatar.dart';
import 'app/backend_status.dart';
import 'features/memberships/access_panel.dart';
import 'features/memberships/profile_dialog.dart';

class HouseholdPage extends StatefulWidget {
  const HouseholdPage({super.key, required this.client, required this.userId});

  final SupabaseClient client;
  final String userId;

  @override
  State<HouseholdPage> createState() => _HouseholdPageState();
}

class _HouseholdPageState extends State<HouseholdPage> {
  late final AppLifecycleListener _lifecycle;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _reload);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _reload();
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  late Future<Map<String, dynamic>?> _membership = _loadMembership();

  Map<String, String> names = {};
  String? chosen;
  int revision = 0;
  late Future<Map<String, dynamic>> profile = _profile();
  late Future<bool> unread = _unread();

  Future<Map<String, dynamic>> _profile() async {
    try {
      return await widget.client
          .from('profiles')
          .select('display_name,avatar')
          .eq('user_id', widget.userId)
          .single()
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      return {};
    }
  }

  Future<bool> _unread() async {
    try {
      return (await widget.client
              .from('notifications')
              .select('id')
              .eq('recipient_id', widget.userId)
              .isFilter('read_at', null)
              .limit(1)
              .timeout(const Duration(seconds: 15)))
          .isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> _loadMembership() async {
    final current = ++revision;
    final memberships = await widget.client
        .from('family_memberships')
        .select('family_id,role,families(name)')
        .eq('user_id', widget.userId)
        .isFilter('revoked_at', null)
        .order('joined_at')
        .timeout(const Duration(seconds: 18));
    final active =
        memberships.where((m) => m['family_id'] == chosen).firstOrNull ??
        memberships.firstOrNull;
    if (current == revision) {
      names = {
        for (final m in memberships)
          m['family_id'] as String: m['families']['name'] as String,
      };
      chosen = active?['family_id'];
    }
    return active;
  }

  void _reload() {
    final updated = _loadMembership();
    setState(() {
      _membership = updated;
      profile = _profile();
      unread = _unread();
    });
  }

  Future<void> _feed({String? familyId}) async {
    final item = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => FamilyFeed(
          client: widget.client,
          userId: widget.userId,
          familyNames: names,
          familyId: familyId,
        ),
      ),
    );
    if (!mounted) return;
    if (item != null && names.containsKey(item['family_id'])) {
      chosen = item['family_id'];
      if (item['kind'] == 'mensaje') {
        await _feed(familyId: chosen);
        return;
      }
    }
    _reload();
  }

  Future<void> _createFamily() async {
    final result = await _askForValue(
      title: 'Crear familia',
      label: 'Nombre de la familia',
      keyboard: TextInputType.name,
    );
    if (result == null || !mounted) return;
    if (result.value.length > 100) {
      _showStatus('Usa hasta 100 caracteres.');
      return;
    }
    try {
      final id = await widget.client
          .rpc<String>(
            'create_family_with_admin',
            params: {'p_name': result.value},
          )
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      chosen = id;
      _reload();
      await _groupCode(id, result.value);
    } on PostgrestException catch (e) {
      _showStatus(
        e.code == '22023'
            ? e.message
            : 'No se pudo crear el grupo. Comprueba tus permisos.',
      );
    } catch (_) {
      _showStatus(
        'No se pudo confirmar el alta. Actualiza el hogar antes de repetir.',
      );
    }
  }

  Future<void> _groupCode(String id, String name, {bool rotate = false}) async {
    try {
      final code = await widget.client
          .rpc<String>(
            'family_code',
            params: {'p_family_id': id, 'p_rotate': rotate},
          )
          .timeout(const Duration(seconds: 18));
      if (!mounted) return;
      final renew = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.key_rounded, size: 44),
              SelectableText(
                code,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                'Comparte este código en privado. Cada persona necesitará tu aprobación para entrar como miembro y consultar la economía familiar.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Renovar código'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copiar'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (ctx.mounted) Navigator.pop(ctx);
                _showStatus('Código copiado.');
              },
            ),
          ],
        ),
      );
      if (renew != true || !mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Renovar el código?'),
          content: Text(
            'El código anterior de $name dejará de funcionar. Las solicitudes enviadas se conservan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Renovar'),
            ),
          ],
        ),
      );
      if (ok == true && mounted) await _groupCode(id, name, rotate: true);
    } catch (_) {
      _showStatus('No pudimos consultar el código de esta familia.');
    }
  }

  Future<void> _useInvitation() async {
    final code = await _askForValue(
      title: 'Solicitar acceso al hogar',
      label: 'Código de invitación',
      keyboard: TextInputType.text,
    );
    if (code == null || !mounted) return;
    try {
      await widget.client.rpc(
        'request_household_access',
        params: {'p_token': code.value},
      );
      if (mounted) {
        _showStatus(
          'Solicitud enviada. El administrador debe aprobar tu ingreso.',
        );
        _reload();
      }
    } on PostgrestException catch (error) {
      _showStatus(
        error.code == 'PGRST202'
            ? 'Falta activar las solicitudes en Supabase. Contacta al administrador.'
            : error.message,
      );
    } catch (_) {
      _showStatus('No se pudo usar la invitación. Intenta de nuevo.');
    }
  }

  Future<void> _issueInvitation(String familyId) async {
    final invite = await _askForValue(
      title: 'Invitar al hogar',
      label: 'Correo del destinatario',
      keyboard: TextInputType.emailAddress,
      needsRole: true,
    );
    if (invite == null || !mounted) return;
    try {
      final code = await widget.client.rpc<String>(
        'issue_household_invitation',
        params: {
          'p_family_id': familyId,
          'p_email': invite.value,
          'p_role': invite.role,
        },
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Código de invitación'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Para ${invite.value}. Vence en 72 horas.'),
              const SizedBox(height: 12),
              SelectableText(code),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                _showStatus('Código copiado.');
              },
              child: const Text('Copiar código'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    } on PostgrestException catch (error) {
      _showStatus(error.message);
    } catch (_) {
      _showStatus('No se pudo crear la invitación. Intenta de nuevo.');
    }
  }

  Future<({String value, String? role})?> _askForValue({
    required String title,
    required String label,
    required TextInputType keyboard,
    bool needsRole = false,
  }) {
    return showDialog<({String value, String? role})>(
      context: context,
      builder: (context) => _InvitationDialog(
        title: title,
        label: label,
        keyboard: keyboard,
        needsRole: needsRole,
      ),
    );
  }

  void _showStatus(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _editProfile() async {
    try {
      if (await editProfile(context, widget.client, widget.userId) && mounted) {
        _reload();
        _showStatus('Perfil guardado.');
      }
    } catch (_) {
      _showStatus('No se pudo acceder al perfil. Intenta de nuevo.');
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.client.auth.signOut();
    } catch (_) {
      _showStatus('No se pudo cerrar la sesión. Intenta de nuevo.');
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _membership,
    builder: (_, s) {
      final m = s.data;
      if (m == null) return _management(context, false);
      final home = HomeData(
        widget.client,
        m['family_id'],
        widget.userId,
        m['families']['name'],
        m['role'],
      );
      return AppShell(
        key: ValueKey('${home.id}:${home.role}'),
        home: home,
        management: _management(context, true),
        profile: profile,
        unread: unread,
        editProfile: _editProfile,
        notices: () => _feed(),
        logout: _signOut,
      );
    },
  );
  Widget _management(BuildContext context, bool embedded) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: embedded
          ? null
          : AppBar(
              title: const Text(
                'Raíces',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.8,
                ),
              ),
              actions: [
                IconButton(
                  tooltip: 'Avisos',
                  onPressed: () => _feed(),
                  icon: FutureBuilder(
                    future: unread,
                    builder: (_, s) => Badge(
                      isLabelVisible: s.data == true,
                      child: const Icon(Icons.notifications_rounded),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Mi perfil',
                  icon: FutureBuilder(
                    future: profile,
                    builder: (_, s) =>
                        FamilyAvatar(code: s.data?['avatar'], size: 34),
                  ),
                  onPressed: _editProfile,
                ),
                IconButton(
                  tooltip: 'Actualizar hogar',
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: 'Cerrar sesión',
                  onPressed: _signOut,
                  icon: const Icon(Icons.logout_rounded),
                ),
              ],
            ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 676),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
            children: [
              FutureBuilder(
                future: profile,
                builder: (_, s) {
                  if (s.data?['avatar'] == null ||
                      s.data?['display_name'] != null) {
                    return const SizedBox.shrink();
                  }
                  return Card(
                    color: theme.colorScheme.tertiaryContainer,
                    child: ListTile(
                      onTap: _editProfile,
                      leading: FamilyAvatar(code: s.data?['avatar']),
                      title: const Text('Crea tu avatar'),
                      subtitle: const Text('Elige tu nombre y tu estilo'),
                      trailing: const Icon(Icons.auto_awesome_rounded),
                    ),
                  );
                },
              ),
              FutureBuilder(
                future: _membership,
                builder: (context, snapshot) {
                  final membership = snapshot.data;
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const LinearProgressIndicator();
                  }
                  if (snapshot.hasError) {
                    return ListTile(
                      title: Text(
                        schemaUnavailable(snapshot.error)
                            ? 'Falta configurar el hogar en Supabase'
                            : 'No se pudo consultar el hogar',
                      ),
                      subtitle: schemaUnavailable(snapshot.error)
                          ? const Text(
                              'El administrador del proyecto debe aplicar las migraciones para activar las solicitudes y los permisos.',
                            )
                          : null,
                      trailing: TextButton(
                        onPressed: _reload,
                        child: const Text('Reintentar'),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (membership == null) ...[
                        FilledButton.icon(
                          onPressed: _createFamily,
                          icon: const Icon(Icons.add_home_outlined),
                          label: const Text('Crear familia'),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (names.length > 1)
                        DropdownButton<String>(
                          isExpanded: true,
                          value: chosen,
                          items: [
                            for (final entry in names.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(
                                  entry.value,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (id) {
                            chosen = id;
                            _reload();
                          },
                        ),
                      Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        color: theme.colorScheme.primaryContainer,
                        child: ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: Color(0xffffd67d),
                            child: Icon(
                              Icons.cottage_rounded,
                              color: Color(0xff553274),
                            ),
                          ),
                          title: Text(
                            membership == null
                                ? 'Unirse a una familia'
                                : (membership['families'] as Map)['name']
                                      as String,
                          ),
                          subtitle: membership == null
                              ? const Text('Pide el código al administrador.')
                              : Text(
                                  roleNames[membership['role']] ?? 'Integrante',
                                ),
                          trailing: membership == null
                              ? TextButton(
                                  onPressed: _useInvitation,
                                  child: const Text('Usar código'),
                                )
                              : membership['role'] == 'admin'
                              ? TextButton(
                                  onPressed: () => _issueInvitation(
                                    membership['family_id'] as String,
                                  ),
                                  child: const Text('Invitar'),
                                )
                              : null,
                        ),
                      ),
                      if (membership != null) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            FilledButton.icon(
                              onPressed: () =>
                                  _feed(familyId: membership['family_id']),
                              icon: const Icon(Icons.forum_rounded),
                              label: const Text('Chat familiar'),
                            ),
                            if (membership['role'] != 'admin')
                              OutlinedButton.icon(
                                onPressed: _createFamily,
                                icon: const Icon(Icons.add_home),
                                label: const Text('Crear familia'),
                              ),
                            if (membership['role'] == 'admin') ...[
                              FilledButton.tonalIcon(
                                onPressed: () => _groupCode(
                                  membership['family_id'],
                                  membership['families']['name'],
                                ),
                                icon: const Icon(Icons.key_rounded),
                                label: const Text('Código familiar'),
                              ),
                              TextButton(
                                onPressed: _useInvitation,
                                child: const Text('Unirse a otra familia'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _createFamily,
                                icon: const Icon(Icons.group_add_rounded),
                                label: const Text('Crear familia'),
                              ),
                            ],
                          ],
                        ),
                      ],
                      if (membership == null || membership['role'] == 'admin')
                        AccessPanel(
                          key: ObjectKey(_membership),
                          client: widget.client,
                          userId: widget.userId,
                          familyId: membership?['family_id'],
                          refresh: _reload,
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 28),
              if (!embedded)
                FutureBuilder(
                  future: _membership,
                  builder: (_, result) => schemaUnavailable(result.error)
                      ? PocketPanel(
                          client: widget.client,
                          userId: widget.userId,
                        )
                      : FilledButton.icon(
                          icon: const Icon(
                            Icons.account_balance_wallet_outlined,
                          ),
                          label: const Text('Menú personal'),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => Scaffold(
                                appBar: AppBar(title: const Text('Personal')),
                                body: Personal(
                                  client: widget.client,
                                  uid: widget.userId,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InvitationDialog extends StatefulWidget {
  const _InvitationDialog({
    required this.title,
    required this.label,
    required this.keyboard,
    required this.needsRole,
  });

  final String title;
  final String label;
  final TextInputType keyboard;
  final bool needsRole;

  @override
  State<_InvitationDialog> createState() => _InvitationDialogState();
}

class _InvitationDialogState extends State<_InvitationDialog> {
  final _form = GlobalKey<FormState>();
  String _value = '';
  String _role = 'familiar_secundario';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              decoration: InputDecoration(labelText: widget.label),
              keyboardType: widget.keyboard,
              autofocus: true,
              onChanged: (value) => _value = value.trim(),
              validator: (_) {
                if (widget.needsRole && !_value.contains('@')) {
                  return 'Escribe el correo.';
                }
                if (!widget.needsRole && _value.isEmpty) {
                  return widget.keyboard == TextInputType.name
                      ? 'Escribe el nombre.'
                      : 'Escribe el código.';
                }
                return null;
              },
            ),
            if (widget.needsRole)
              DropdownButtonFormField<String>(
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Acceso del destinatario',
                ),
                initialValue: _role,
                items: [
                  for (final role in [
                    'familiar_secundario',
                    'familiar_principal',
                  ])
                    DropdownMenuItem(
                      value: role,
                      child: Text(roleNames[role]!),
                    ),
                ],
                onChanged: (value) => _role = value!,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState!.validate()) {
              Navigator.pop(context, (
                value: _value,
                role: widget.needsRole ? _role : null,
              ));
            }
          },
          child: const Text('Continuar'),
        ),
      ],
    );
  }
}
