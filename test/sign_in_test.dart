import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/main.dart';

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
  for (final signup in [true, false]) {
    testWidgets(
      signup
          ? 'Registro directo con nombre y contraseña'
          : 'Acceso con contraseña existente',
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
                case 'signup':
                case 'token':
                  final payload = jsonDecode(req.body);
                  expect(payload['email'], email);
                  expect(payload['password'], 'prueba-local-1');
                  if (signup) expect(payload['data']['display_name'], 'Ana');
                  result = {
                    'user': user,
                    'access_token': 'test.eyJleHAiOjQxMDI0NDQ4MDB9.test',
                    'refresh_token': 'demo',
                    'token_type': 'bearer',
                    'expires_in': 3600,
                  };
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

        if (signup) {
          await tester.tap(find.text('Registrarse'));
          await tester.pumpAndSettle();
          await tester.enterText(find.byKey(const ValueKey('name')), 'Ana');
        }
        await tester.enterText(find.byKey(const ValueKey('email')), email);
        await tester.enterText(
          find.byKey(const ValueKey('password')),
          'prueba-local-1',
        );
        await tester.ensureVisible(
          find.text(signup ? 'Registrarse' : 'Iniciar sesión'),
        );
        await tester.tap(find.text(signup ? 'Registrarse' : 'Iniciar sesión'));
        await tester.pumpAndSettle();
        expect(hits.first, signup ? 'signup' : 'token');
        expect(hits, isNot(contains('otp')));
        expect(find.text('Crear familia'), findsOneWidget);
        expect(find.text('Usar código'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
