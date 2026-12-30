import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/main.dart';
import 'package:raices/sign_in_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Storage extends GotrueAsyncStorage {
  final data = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => data[key];
  @override
  Future<void> setItem({required String key, required String value}) async {
    data[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    data.remove(key);
  }
}

void main() {
  testWidgets(
    'Un solo correo, enlace PKCE, verificación y contraseña antes del hogar',
    (tester) async {
      const email = 'persona@raices.test';
      final user = {
        'id': 'cuenta',
        'email': email,
        'email_confirmed_at': '2026-01-15T10:00:00Z',
        'aud': 'authenticated',
        'app_metadata': {},
        'created_at': '2026-01-15T10:00:00Z',
      };
      final hits = <String>[];
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = (await tester.runAsync(
        () async => SupabaseClient(
          'https://test.invalid',
          'public-test',
          authOptions: AuthClientOptions(
            autoRefreshToken: false,
            pkceAsyncStorage: _Storage(),
          ),
          httpClient: MockClient((req) async {
            final endpoint = req.url.pathSegments.last;
            hits.add(endpoint);
            Object result = [];
            switch (endpoint) {
              case 'otp':
                final json = jsonDecode(req.body);
                expect(json['email'], email);
                expect(json['create_user'], true);
                expect(json['code_challenge_method'], 's256');
                expect(json['password'], isNull);
                expect(
                  req.url.queryParameters['redirect_to'],
                  'co.proyectoshogar.raices://auth/callback',
                );
                result = {};
              case 'token':
                expect(jsonDecode(req.body)['auth_code'], 'ficticio');
                result = {
                  'user': user,
                  'access_token': 'test.eyJleHAiOjQxMDI0NDQ4MDB9.test',
                  'refresh_token': 'demo',
                  'token_type': 'bearer',
                  'expires_in': 3600,
                };
              case 'user':
                expect(jsonDecode(req.body)['password'], 'prueba-local-1');
                result = user;
              case 'profiles':
                result = {'display_name': 'Ana', 'avatar': '12001'};
            }
            return http.Response(
              jsonEncode(result),
              200,
              request: req,
              headers: {'Content-Type': 'application/json'},
            );
          }),
        ),
      ))!;
      addTearDown(client.dispose);
      Widget app() => ProviderScope(
        overrides: [
          clientProvider.overrideWithValue(client),
          preferencesProvider.overrideWithValue(prefs),
        ],
        child: const RaicesApp(),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsOneWidget);
      await tester.tap(find.text('Verificar correo'));
      await tester.pumpAndSettle();
      expect(find.text('Escribe un correo válido.'), findsOneWidget);
      expect(hits, isEmpty);
      await tester.enterText(find.byType(TextFormField), email);
      await tester.tap(find.text('Verificar correo'));
      await tester.pumpAndSettle();
      expect(hits, ['otp']);
      expect(find.text('Revisa tu correo'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await client.auth.getSessionFromUrl(
        Uri.parse('co.proyectoshogar.raices://auth/callback?code=ficticio'),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Correo verificado'), findsOneWidget);
      expect(hits, ['otp', 'token']);
      await tester.enterText(
        find.byType(TextFormField).first,
        'prueba-local-1',
      );
      await tester.enterText(find.byType(TextFormField).last, 'prueba-local-2');
      await tester.tap(find.text('Guardar contraseña'));
      await tester.pumpAndSettle();
      expect(find.text('Las contraseñas deben coincidir.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, 'prueba-local-1');
      await tester.ensureVisible(find.text('Guardar contraseña'));
      await tester.tap(find.text('Guardar contraseña'));
      await tester.pumpAndSettle();
      expect(hits.take(3), ['otp', 'token', 'user']);
      expect(prefs.getString(pendingEmailKey), isNull);
      expect(find.text('Usar código'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('Cuenta existente y correo restringido tienen salidas claras', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final client = (await tester.runAsync(
      () async => SupabaseClient(
        'https://test.invalid',
        'public-test',
        authOptions: AuthClientOptions(
          autoRefreshToken: false,
          pkceAsyncStorage: _Storage(),
        ),
        httpClient: MockClient(
          (req) async => http.Response(
            '{"code":403,"error_code":"email_address_not_authorized","msg":"unauthorized"}',
            403,
            request: req,
            headers: {'Content-Type': 'application/json'},
          ),
        ),
      ),
    ))!;
    addTearDown(client.dispose);
    await tester.pumpWidget(MaterialApp(home: SignInPage(client: client)));
    await tester.enterText(find.byType(TextFormField), 'ana@raices.test');
    await tester.tap(find.text('Verificar correo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SMTP'), findsOneWidget);
    await tester.ensureVisible(find.text('Ya tengo contraseña'));
    await tester.tap(find.text('Ya tengo contraseña'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(2));
    await tester.tap(find.byTooltip('Mostrar contraseña'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Ocultar contraseña'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
