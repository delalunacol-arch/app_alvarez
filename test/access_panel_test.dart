import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/household_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  for (final approve in [true, false]) {
    testWidgets(
      'El administrador confirma antes de ${approve ? "aprobar" : "rechazar"}',
      (tester) async {
        final api = HouseholdApi(admin: true);
        await api.open(tester);
        expect(find.text('Solicitudes de ingreso · 1'), findsOneWidget);
        expect(find.text('persona@raices.test'), findsOneWidget);
        await tester.tap(find.text(approve ? 'Aprobar' : 'Rechazar'));
        await tester.pumpAndSettle();
        expect(api.decision, isNull);
        if (approve) {
          expect(find.textContaining('economía del hogar'), findsOneWidget);
        }
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();
        expect(api.decision, {
          'p_request_id': 'solicitud',
          'p_decision': approve ? 'aprobada' : 'rechazada',
        });
        expect(find.text('No hay solicitudes pendientes.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('El código envía una solicitud y no abre el hogar', (
    tester,
  ) async {
    final api = HouseholdApi(admin: false);
    await api.open(tester);
    expect(find.text('Tu cuenta es personal'), findsOneWidget);
    await tester.tap(find.text('Usar código'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'mi-codigo');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(api.token, 'mi-codigo');
    expect(find.text('Solicitud pendiente'), findsOneWidget);
    expect(find.text('Aprobar'), findsNothing);
    expect(find.text('Bolsillo personal'), findsOneWidget);
    await tester.tap(find.text('Cancelar solicitud'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar'));
    await tester.pumpAndSettle();
    expect(api.decision?['p_decision'], 'cancelada');
    expect(find.text('Solicitud cancelada'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

class HouseholdApi {
  HouseholdApi({required this.admin});
  final bool admin;
  String? token;
  Map<String, dynamic>? decision;
  Future<void> open(WidgetTester tester) async {
    final client = (await tester.runAsync(
      () => Future.value(
        SupabaseClient(
          'https://test.invalid',
          'public-test',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((request) async {
            Object? response;
            switch (request.url.pathSegments.last) {
              case 'family_memberships':
                response = admin
                    ? [
                        {
                          'family_id': 'casa',
                          'role': 'admin',
                          'families': {'name': 'Hogar A'},
                        },
                      ]
                    : [];
              case 'membership_requests':
                response = (admin && decision == null || token != null)
                    ? [
                        {
                          'id': 'solicitud',
                          'email': 'persona@raices.test',
                          'role': 'familiar_principal',
                          'requested_at': '2026-12-29T15:00:00Z',
                          'status': decision?['p_decision'] ?? 'pendiente',
                        },
                      ]
                    : [];
              case 'request_household_access':
                token = jsonDecode(request.body)['p_token'];
                response = 'casa';
              case 'decide_membership_request':
                decision = jsonDecode(request.body);
                return http.Response('', 204, request: request);
              case 'household_directory':
              case 'personal_transactions':
                response = [];
              default:
                throw StateError(request.url.path);
            }
            return http.Response(
              jsonEncode(response),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      ),
    ))!;
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: HouseholdPage(client: client, userId: 'cuenta'),
      ),
    );
    await tester.pumpAndSettle();
  }
}
