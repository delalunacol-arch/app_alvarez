import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class NewPasswordPage extends StatefulWidget {
  const NewPasswordPage({super.key, required this.client, this.onSaved});
  final Future<void> Function()? onSaved;
  final SupabaseClient client;
  @override
  State<NewPasswordPage> createState() => _NewPasswordPageState();
}

class _NewPasswordPageState extends State<NewPasswordPage> {
  final password = TextEditingController();
  final form = GlobalKey<FormState>();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.client.auth
          .updateUser(UserAttributes(password: password.text))
          .timeout(const Duration(seconds: 22));
      await widget.onSaved?.call();
      if (messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Contraseña actualizada.')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is AuthException && e.code == 'same_password'
              ? 'Elige una contraseña distinta de la anterior.'
              : 'No fue posible cambiar la contraseña. Prueba otra clave o solicita un nuevo enlace.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.verified_rounded,
                      size: 72,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    Text(
                      'Correo verificado',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      widget.client.auth.currentSession?.user.email ?? '',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Nueva contraseña',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 24),
                    TextFormField(
                      controller: password,
                      obscureText: true,
                      autofillHints: const [AutofillHints.newPassword],
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: 'Contraseña nueva',
                      ),
                      validator: (value) => (value?.length ?? 0) < 8
                          ? 'Usa al menos ocho caracteres.'
                          : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      obscureText: true,
                      autofillHints: const [AutofillHints.newPassword],
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: 'Repetir contraseña',
                      ),
                      validator: (value) => value != password.text
                          ? 'Las contraseñas deben coincidir.'
                          : null,
                    ),
                    if (error != null) Text(error!),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: busy ? null : save,
                      child: const Text('Guardar contraseña'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => widget.client.auth.signOut(
                              scope: SignOutScope.local,
                            ),
                      child: const Text('Cancelar y cerrar sesión'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
