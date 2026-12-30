import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/household_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
    'Sin las migraciones se explican los pasos y se bloquea el alta',
    (tester) async {
      final api = HouseholdApi(admin: false, missingSchema: true);
      await api.open(tester);
      expect(
        find.text('Falta configurar el hogar en Supabase'),
        findsOneWidget,
      );
      expect(find.text('Usar código'), findsNothing);
      expect(
        find.textContaining('El bolsillo estará disponible'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.add_rounded),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Inicio calcula entradas, aportes y balance sin duplicar aportes',
    (tester) async {
      final api = HouseholdApi(admin: true);
      await api.open(tester, manage: false);
      expect(find.text('COP 140.000'), findsOneWidget);
      expect(find.text('COP 110.000'), findsOneWidget);
      expect(find.text('COP 40.000'), findsWidgets);
      expect(find.text('Crear familia'), findsNothing);
      expect(find.text('El Bosque'), findsNothing);
      expect(find.text('Ver Mapa de Aportes'), findsOneWidget);
      await tester.tap(find.text('Historial').last);
      await tester.pumpAndSettle();
      expect(find.text('Todos'), findsOneWidget);
      expect(find.text('Gasto del hogar · − COP 30.000'), findsOneWidget);
      expect(find.text('Registrar movimiento'), findsNothing);
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      expect(find.text('Sin registros para esta fecha.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('El invitado abre eventos sin consultar economía', (
    tester,
  ) async {
    final api = HouseholdApi(admin: false, guest: true);
    await api.open(tester, manage: false);
    expect(find.text('Crear evento'), findsOneWidget);
    expect(api.ledgerReads, 0);
    expect(find.text('Árbol Familiar'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('El titular puede crear y seleccionar un segundo grupo', (
    tester,
  ) async {
    final api = HouseholdApi(admin: true);
    await api.open(tester);
    await tester.tap(find.text('Crear familia'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Otra familia');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(api.name, 'Otra familia');
    expect(find.text('FICTICIO12345678'), findsOneWidget);
    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();
    expect(find.text('Otra familia'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('El perfil guarda el peinado y nombre elegidos', (tester) async {
    final api = HouseholdApi(admin: false);
    await api.open(tester);
    await tester.tap(find.byTooltip('Mi perfil'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Ana');
    final option = find.bySemanticsLabel('Peinado 5');
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(api.profile, {'display_name': 'Ana', 'avatar': '14340'});
    await tester.pumpWidget(const SizedBox());
  });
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
    expect(find.text('Menú personal'), findsOneWidget);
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
  HouseholdApi({
    required this.admin,
    this.missingSchema = false,
    this.guest = false,
  });
  final bool missingSchema;
  final bool admin, guest;
  int ledgerReads = 0;
  String? name;
  Map<String, dynamic>? profile;
  String? token;
  Map<String, dynamic>? decision;
  Future<void> open(WidgetTester tester, {bool manage = true}) async {
    final client = (await tester.runAsync(
      () => Future.value(
        SupabaseClient(
          'https://test.invalid',
          'public-test',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((request) async {
            if (missingSchema) {
              return http.Response(
                '{"code":"PGRST205","message":"Missing table"}',
                404,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            Object? response;
            switch (request.url.pathSegments.last) {
              case 'profiles':
                response = {
                  'display_name': 'Nina',
                  'avatar': '12340',
                  'user_id': 'cuenta',
                };
                if (request.method == 'PATCH') {
                  profile = jsonDecode(request.body);
                }
              case 'month_backed_up':
                response = false;
              case 'household_movements':
                ledgerReads++;
                response = [
                  for (final k in [
                    ('ingreso', 100000),
                    ('aporte', 40000),
                    ('gasto', 30000),
                  ])
                    {
                      'kind': k.$1,
                      'amount': k.$2,
                      'author': 'persona',
                      'concept': 'Prueba',
                      'day': '2026-12-01',
                      'category': 'Otros',
                      'voided': false,
                    },
                ];
              case 'activities':
              case 'household_purposes':
              case 'event_contributions':
              case 'purpose_contributions':
              case 'family_plans':
              case 'visible_avatars':
              case 'family_alarms':
              case 'notifications':
                response = [];
              case 'create_family_with_admin':
                name = jsonDecode(request.body)['p_name'];
                response = 'segunda';
              case 'family_code':
                response = 'FICTICIO12345678';
              case 'family_memberships':
                response = admin || guest
                    ? [
                        {
                          'family_id': 'casa',
                          'role': guest ? 'familiar_secundario' : 'admin',
                          'families': {'name': 'Hogar A'},
                        },
                        if (name != null)
                          {
                            'family_id': 'segunda',
                            'role': 'admin',
                            'families': {'name': name},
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
              case 'my_streak':
                return http.Response('0', 200);
              case 'household_directory':
              case 'personal_accounts':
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
    if (admin && manage) {
      await tester.tap(find.text('Menú').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Mi hogar'));
      await tester.tap(find.text('Mi hogar'));
      await tester.pumpAndSettle();
    }
  }
}
