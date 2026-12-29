import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pocket_panel.dart';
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

  Future<Map<String, dynamic>?> _loadMembership() async {
    return widget.client
        .from('family_memberships')
        .select('family_id,role,families(name)')
        .eq('user_id', widget.userId)
        .isFilter('revoked_at', null)
        .maybeSingle();
  }

  void _reload() {
    final updated = _loadMembership();
    setState(() {
      _membership = updated;
    });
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

  Future<void> _signOut() async {
    try {
      await widget.client.auth.signOut();
    } catch (_) {
      _showStatus('No se pudo cerrar la sesión. Intenta de nuevo.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Raíces'),
        actions: [
          IconButton(
            tooltip: 'Mi perfil',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: () async {
              try {
                if (await editProfile(context, widget.client, widget.userId) &&
                    mounted) {
                  _reload();
                }
              } catch (_) {
                _showStatus('No se pudo acceder al perfil. Intenta de nuevo.');
              }
            },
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
                future: _membership,
                builder: (context, snapshot) {
                  final membership = snapshot.data;
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const LinearProgressIndicator();
                  }
                  if (snapshot.hasError) {
                    return ListTile(
                      title: const Text('No se pudo consultar el hogar'),
                      trailing: TextButton(
                        onPressed: _reload,
                        child: const Text('Reintentar'),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                        color: theme.colorScheme.primaryContainer,
                        child: ListTile(
                          leading: const Icon(Icons.home_outlined),
                          title: Text(
                            membership == null
                                ? 'Invitación al hogar'
                                : (membership['families'] as Map)['name']
                                      as String,
                          ),
                          subtitle: membership == null
                              ? null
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
              PocketPanel(client: widget.client, userId: widget.userId),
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
                  return 'Escribe el código.';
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
