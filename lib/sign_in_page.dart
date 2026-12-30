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

enum _Step { email, sent, password }

class SignInPage extends StatefulWidget {
  const SignInPage({
    super.key,
    required this.client,
    this.pending,
    this.linkError,
  });
  final SupabaseClient client;
  final String? pending;
  final Object? linkError;
  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final form = GlobalKey<FormState>();
  late final email = TextEditingController(text: widget.pending);
  final password = TextEditingController();
  final otp = TextEditingController();
  late _Step step = widget.pending == null ? _Step.email : _Step.sent;
  bool working = false, hidden = true;
  String? status;
  Timer? timer;
  int seconds = 0;
  late Object? linkError = widget.linkError;

  @override
  void didUpdateWidget(SignInPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.linkError != widget.linkError) linkError = widget.linkError;
  }

  @override
  void dispose() {
    timer?.cancel();
    email.dispose();
    password.dispose();
    otp.dispose();
    super.dispose();
  }

  void change(_Step next) {
    setState(() {
      status = null;
      linkError = null;
      step = next;
      password.clear();
      otp.clear();
      hidden = true;
    });
  }

  void startCooldown() {
    timer?.cancel();
    seconds = 60;
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => seconds--);
      if (seconds == 0) t.cancel();
    });
  }

  Future<void> submit({bool verify = false, bool send = false}) async {
    if (working || (!send && !form.currentState!.validate())) return;
    final address = email.text.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(address)) {
      setState(() => status = 'Escribe un correo válido.');
      return;
    }
    if (verify && otp.text.trim().isEmpty) {
      setState(() => status = 'Escribe el código que recibiste.');
      return;
    }
    setState(() {
      working = true;
      status = null;
      linkError = null;
    });
    const wait = Duration(seconds: 22);
    try {
      final auth = widget.client.auth;
      final prefs = await SharedPreferences.getInstance();
      if (verify) {
        await auth
            .verifyOTP(
              email: address,
              token: otp.text.trim(),
              type: OtpType.email,
            )
            .timeout(wait);
      } else if (step == _Step.password && !send) {
        final old = prefs.getString(pendingEmailKey);
        await prefs.remove(pendingEmailKey);
        try {
          await auth
              .signInWithPassword(email: address, password: password.text)
              .timeout(wait);
        } catch (_) {
          if (old != null) await prefs.setString(pendingEmailKey, old);
          rethrow;
        }
      } else {
        if (seconds > 0) {
          setState(() => status = 'Espera $seconds s para pedir otro enlace.');
          return;
        }
        await prefs.setString(pendingEmailKey, address);
        try {
          await auth
              .signInWithOtp(
                email: address,
                shouldCreateUser: true,
                emailRedirectTo: kIsWeb
                    ? Uri.base.resolve('.').toString()
                    : 'co.proyectoshogar.raices://auth/callback',
              )
              .timeout(wait);
        } on AuthException {
          if (step != _Step.sent) await prefs.remove(pendingEmailKey);
          rethrow;
        }
        if (mounted) {
          startCooldown();
          change(_Step.sent);
        }
      }
    } catch (e) {
      if (mounted) setState(() => status = accessError(e));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final sent = step == _Step.sent;
    final login = step == _Step.password;
    final error =
        status ?? (linkError == null ? null : accessError(linkError!));
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [
                    Color(0xff123736),
                    Color(0xff151e2c),
                    Color(0xff302644),
                  ]
                : const [
                    Color(0xffbdf7e5),
                    Color(0xfffff7e8),
                    Color(0xffe4d6ff),
                  ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  children: [
                    const SizedBox(
                      width: 214,
                      height: 96,
                      child: Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          Positioned(
                            left: 0,
                            bottom: 0,
                            child: FamilyAvatar(code: '33113', size: 73),
                          ),
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: FamilyAvatar(code: '21222', size: 73),
                          ),
                          Positioned(
                            top: 0,
                            child: FamilyAvatar(code: '14300', size: 93),
                          ),
                          Positioned(
                            top: 0,
                            left: 33,
                            child: Icon(
                              Icons.auto_awesome_rounded,
                              color: Color(0xffee9a24),
                            ),
                          ),
                          Positioned(
                            top: 1,
                            right: 30,
                            child: Icon(
                              Icons.favorite_rounded,
                              color: Color(0xffef5681),
                              size: 19,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      'Raíces',
                      style: theme.textTheme.displayMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        letterSpacing: -2,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Material(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(30),
                      elevation: 8,
                      shadowColor: const Color(0x40583295),
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Form(
                          key: form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                sent
                                    ? 'Revisa tu correo'
                                    : login
                                    ? '¡Hola de nuevo!'
                                    : 'Tu familia, más cerca',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                sent
                                    ? 'Abre el último enlace enviado a ${email.text.trim()} en este teléfono para verificarte y elegir una contraseña.'
                                    : login
                                    ? 'Entra con tu contraseña de Raíces.'
                                    : 'Te enviaremos un enlace para verificar tu correo y elegir tu contraseña.',
                              ),
                              const SizedBox(height: 18),
                              if (!sent)
                                TextFormField(
                                  key: const ValueKey('email'),
                                  controller: email,
                                  enabled: !working,
                                  keyboardType: TextInputType.emailAddress,
                                  autofillHints: const [AutofillHints.email],
                                  autocorrect: false,
                                  decoration: const InputDecoration(
                                    labelText: 'Correo',
                                    prefixIcon: Icon(
                                      Icons.alternate_email_rounded,
                                    ),
                                  ),
                                  onFieldSubmitted: login
                                      ? null
                                      : (_) => submit(),
                                ),
                              if (login) ...[
                                const SizedBox(height: 14),
                                TextFormField(
                                  controller: password,
                                  obscureText: hidden,
                                  enabled: !working,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  autofillHints: const [AutofillHints.password],
                                  validator: (v) => v == null || v.isEmpty
                                      ? 'Escribe tu contraseña.'
                                      : null,
                                  decoration: InputDecoration(
                                    labelText: 'Contraseña',
                                    prefixIcon: const Icon(Icons.lock_rounded),
                                    suffixIcon: IconButton(
                                      tooltip: hidden
                                          ? 'Mostrar contraseña'
                                          : 'Ocultar contraseña',
                                      onPressed: () =>
                                          setState(() => hidden = !hidden),
                                      icon: Icon(
                                        hidden
                                            ? Icons.visibility_rounded
                                            : Icons.visibility_off_rounded,
                                      ),
                                    ),
                                  ),
                                  onFieldSubmitted: (_) => submit(),
                                ),
                              ],
                              if (sent)
                                ExpansionTile(
                                  tilePadding: EdgeInsets.zero,
                                  title: const Text(
                                    'Recibí un código numérico',
                                  ),
                                  children: [
                                    TextFormField(
                                      controller: otp,
                                      keyboardType: TextInputType.number,
                                      autofillHints: const [
                                        AutofillHints.oneTimeCode,
                                      ],
                                      decoration: const InputDecoration(
                                        labelText: 'Código del correo',
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: working
                                          ? null
                                          : () => submit(verify: true),
                                      child: const Text('Verificar código'),
                                    ),
                                  ],
                                ),
                              if (error != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Text(
                                    error,
                                    style: TextStyle(
                                      color: theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 18),
                              FilledButton.icon(
                                onPressed: working || (sent && seconds > 0)
                                    ? null
                                    : () => submit(),
                                icon: Icon(
                                  login
                                      ? Icons.login_rounded
                                      : Icons.mark_email_unread_rounded,
                                ),
                                label: Text(
                                  working
                                      ? 'Un momento…'
                                      : login
                                      ? 'Iniciar sesión'
                                      : sent
                                      ? (seconds > 0
                                            ? 'Reenviar en $seconds s'
                                            : 'Reenviar enlace')
                                      : 'Verificar correo',
                                ),
                              ),
                              if (login)
                                TextButton(
                                  onPressed: working
                                      ? null
                                      : () => submit(send: true),
                                  child: const Text('Olvidé mi contraseña'),
                                ),
                              if (!login)
                                TextButton(
                                  onPressed: working
                                      ? null
                                      : () => change(_Step.password),
                                  child: const Text('Ya tengo contraseña'),
                                ),
                              if (sent || login)
                                TextButton(
                                  onPressed: working
                                      ? null
                                      : () => change(_Step.email),
                                  child: const Text('Volver al correo'),
                                ),
                            ],
                          ),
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
