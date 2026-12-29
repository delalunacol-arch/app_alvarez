import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool> editProfile(
  BuildContext context,
  SupabaseClient client,
  String uid,
) async {
  final profile = await client
      .from('profiles')
      .select('display_name')
      .eq('user_id', uid)
      .single();
  if (!context.mounted) return false;
  String name = profile['display_name'] ?? '';
  final form = GlobalKey<FormState>();
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Mi perfil'),
      content: Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
  );
  if (saved != true) return false;
  await client
      .from('profiles')
      .update({'display_name': name})
      .eq('user_id', uid)
      .select('user_id')
      .single();
  return true;
}
