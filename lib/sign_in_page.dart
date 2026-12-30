import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'avatar.dart';

const pendingEmailKey = 'raices.pendingEmail';

bool needsPassword(String? email, String? pending, AuthChangeEvent? event) =>
    event == AuthChangeEvent.passwordRecovery ||
    (email != null && email.toLowerCase() == pending?.toLowerCase());

String accessError(Object error) {
  if (error is TimeoutException) {
    return 'El servidor tardó demasiado. Revisa tu conexión y vuelve a intentar.';
  }
  if (error is! AuthException) {
    return 'No se pudo conectar con Raíces. Revisa tu conexión.';
  }
  return switch (error.code) {
    'email_address_not_authorized' => 'El servicio de correo solo permite destinatarios del equipo. Pide al administrador que configure SMTP.',
    'over_email_send_rate_limit' || 'over_request_rate_limit' => 'Se alcanzó el límite de envíos. Usa el último correo o inténtalo más tarde.',
    'user_already_exists' || 'email_exists' =>
      'Ya tienes cuenta. Inicia sesión o recupera la contraseña.',
    'weak_password' => 'Elige una contraseña más segura.',
    'invalid_credentials' => 'El correo o la contraseña no coinciden. Puedes pedir un enlace para cambiarla.',
    'email_not_confirmed' => 'Pide un enlace para confirmar tu correo.',
    'otp_expired' ||
    'bad_code_verifier' ||
    'flow_state_expired' ||
    'flow_state_not_found' => 'El enlace venció o se abrió en otro dispositivo. Pide uno nuevo y ábrelo en este teléfono.',
    'signup_disabled' || 'otp_disabled' =>
      'El administrador debe activar el registro por correo en Supabase.',
    'email_address_invalid' ||
    'validation_failed' => 'Revisa que la dirección de correo esté completa.',
    _ =>
      error.statusCode == '429'
          ? 'Demasiados intentos. Espera antes de volver a intentar.'
          : 'No se pudo verificar el acceso. Solicita otro enlace o usa tu contraseña.',
  };
}

class SignInPage extends StatefulWidget {
  const SignInPage({super.key, required this.client, this.linkError});
  final SupabaseClient client;
  final Object? linkError;
  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final name = TextEditingController(),
      email = TextEditingController(),
      password = TextEditingController();
  bool registering = false, busy = false, hidden = true;
  String? message;
  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit({bool recover = false}) async {
    if (busy) return;
    final address = email.text.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(address)) {
      setState(() => message = 'Escribe un correo válido.');
      return;
    }
    if (!recover &&
        registering &&
        (name.text.trim().isEmpty || password.text.length < 8)) {
      setState(
        () => message = 'Escribe tu nombre y usa al menos ocho caracteres para la contraseña.',
      );
      return;
    }
    if (!recover && password.text.isEmpty) {
      setState(() => message = 'Escribe tu contraseña.');
      return;
    }
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final auth = widget.client.auth;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(pendingEmailKey);
      const timeout = Duration(seconds: 22);
      final redirect = kIsWeb
          ? Uri.base.resolve('.').toString()
          : 'co.proyectoshogar.raices://auth/callback';
      if (recover) {
        await auth
            .resetPasswordForEmail(address, redirectTo: redirect)
            .timeout(timeout);
        await prefs.setString(pendingEmailKey, address);
        message = 'Abre el enlace de recuperación en este dispositivo.';
      } else if (registering) {
        final response = await auth
            .signUp(
              email: address,
              password: password.text,
              data: {'display_name': name.text.trim()},
              emailRedirectTo: redirect,
            )
            .timeout(timeout);
        if (response.session == null) {
          message = 'Revisa tu correo o inicia sesión si ya tienes cuenta.';
        }
      } else {
        await auth
            .signInWithPassword(email: address, password: password.text)
            .timeout(timeout);
      }
    } catch (e) {
      message = accessError(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [c.primaryContainer, c.surface, c.tertiaryContainer],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 425),
                child: Column(
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FamilyAvatar(code: '33113', size: 62),
                        FamilyAvatar(code: '14300', size: 88),
                        FamilyAvatar(code: '21222', size: 62),
                      ],
                    ),
                    Text(
                      'Raíces',
                      style: theme.textTheme.displayMedium?.copyWith(
                        color: c.primary,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -2,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Material(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(28),
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              registering
                                  ? 'Crea tu cuenta'
                                  : 'Bienvenido a casa',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (registering) ...[
                              const SizedBox(height: 16),
                              TextFormField(
                                key: const ValueKey('name'),
                                controller: name,
                                maxLength: 80,
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(
                                  labelText: 'Nombre',
                                  counterText: '',
                                  prefixIcon: Icon(Icons.face),
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            TextFormField(
                              key: const ValueKey('email'),
                              enabled: !busy,
                              controller: email,
                              keyboardType: TextInputType.emailAddress,
                              autofillHints: const [AutofillHints.email],
                              decoration: const InputDecoration(
                                labelText: 'Correo',
                                prefixIcon: Icon(Icons.alternate_email),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              key: const ValueKey('password'),
                              enabled: !busy,
                              controller: password,
                              obscureText: hidden,
                              enableSuggestions: false,
                              autocorrect: false,
                              onFieldSubmitted: (_) => submit(),
                              autofillHints: [
                                registering
                                    ? AutofillHints.newPassword
                                    : AutofillHints.password,
                              ],
                              decoration: InputDecoration(
                                labelText: 'Contraseña',
                                prefixIcon: const Icon(Icons.lock_outline),
                                suffixIcon: IconButton(
                                  tooltip: hidden
                                      ? 'Mostrar contraseña'
                                      : 'Ocultar contraseña',
                                  onPressed: () =>
                                      setState(() => hidden = !hidden),
                                  icon: Icon(
                                    hidden
                                        ? Icons.visibility
                                        : Icons.visibility_off,
                                  ),
                                ),
                              ),
                            ),
                            if (message != null || widget.linkError != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Text(
                                  message ?? accessError(widget.linkError!),
                                ),
                              ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: busy ? null : () => submit(),
                              child: Text(
                                busy
                                    ? 'Un momento…'
                                    : registering
                                    ? 'Registrarse'
                                    : 'Iniciar sesión',
                              ),
                            ),
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => setState(() {
                                      registering = !registering;
                                      message = null;
                                      password.clear();
                                      hidden = true;
                                    }),
                              child: Text(
                                registering ? 'Ya tengo cuenta' : 'Registrarse',
                              ),
                            ),
                            if (!registering)
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => submit(recover: true),
                                child: const Text('Olvidé mi contraseña'),
                              ),
                          ],
                        ),
                      ),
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
