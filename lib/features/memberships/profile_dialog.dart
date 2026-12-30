import '../../personal/mascot.dart';
import '../../avatar.dart';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool> editProfile(
  BuildContext context,
  SupabaseClient client,
  String uid,
) async {
  final profile = await client
      .from('profiles')
      .select('display_name,avatar')
      .eq('user_id', uid)
      .single();
  if (!context.mounted) return false;
  String name = profile['display_name'] ?? '';
  var avatar = FamilyAvatar.valid(profile['avatar']);
  final form = GlobalKey<FormState>();
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        scrollable: true,
        title: const Text('Mi perfil'),
        content: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Streak(client),
              Text(client.auth.currentUser?.email ?? ''),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: name,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Nombre en el hogar',
                  helperText: 'Visible para los integrantes',
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Escribe tu nombre.' : null,
                onChanged: (v) => name = v.trim(),
              ),
              AvatarPicker(
                value: avatar,
                onChanged: (v) => refresh(() => avatar = v),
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
              if (form.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
  if (saved != true) return false;
  await client
      .from('profiles')
      .update({'display_name': name, 'avatar': avatar})
      .eq('user_id', uid)
      .select('user_id')
      .single();
  return true;
}
