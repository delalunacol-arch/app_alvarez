import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SignInPage extends StatefulWidget {
  const SignInPage({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _registering = false;
  bool _working = false;
  String? _status;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_working || !_form.currentState!.validate()) return;
    setState(() {
      _working = true;
      _status = null;
    });
    try {
      if (_registering) {
        final response = await widget.client.auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
        );
        if (mounted && response.session == null) {
          setState(() {
            _status = 'Confirma tu correo y luego inicia sesión.';
            _registering = false;
          });
        }
      } else {
        await widget.client.auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _status = _registering
              ? 'No se pudo crear la cuenta. Revisa el correo y la contraseña.'
              : 'No se pudo iniciar sesión. Revisa tus datos y vuelve a intentar.';
        });
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 388),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: CircleAvatar(
                          radius: 28,
                          backgroundColor: theme.colorScheme.primaryContainer,
                          child: Icon(
                            Icons.spa_outlined,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text('Raíces', style: theme.textTheme.displaySmall),
                      const SizedBox(height: 8),
                      Text(
                        _registering
                            ? 'Crea tu cuenta personal. Para entrar a un hogar necesitas una invitación y la aprobación de su administrador.'
                            : 'Tu bolsillo y tu hogar en un solo lugar.',
                      ),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _email,
                        decoration: const InputDecoration(
                          labelText: 'Correo',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        validator: (value) => (value ?? '').trim().contains('@')
                            ? null
                            : 'Escribe tu correo.',
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _password,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Contraseña',
                          border: OutlineInputBorder(),
                        ),
                        autofillHints: [
                          _registering
                              ? AutofillHints.newPassword
                              : AutofillHints.password,
                        ],
                        validator: (value) {
                          if ((value ?? '').isEmpty) {
                            return 'Escribe tu contraseña.';
                          }
                          if (_registering && value!.length < 8) {
                            return 'Usa al menos ocho caracteres.';
                          }
                          return null;
                        },
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      if (_status != null) ...[
                        const SizedBox(height: 12),
                        Semantics(liveRegion: true, child: Text(_status!)),
                      ],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _working ? null : _submit,
                        child: Text(
                          _working
                              ? 'Verificando…'
                              : (_registering
                                    ? 'Crear cuenta'
                                    : 'Iniciar sesión'),
                        ),
                      ),
                      TextButton(
                        onPressed: _working
                            ? null
                            : () => setState(() {
                                _registering = !_registering;
                                _status = null;
                              }),
                        child: Text(
                          _registering ? 'Ya tengo cuenta' : 'Crear una cuenta',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
