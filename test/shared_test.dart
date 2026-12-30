import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/workspace/forms.dart';
import 'package:raices/workspace/pixel.dart';
import 'package:raices/workspace/tree.dart';
import 'package:raices/workspace/timeline.dart';
import 'package:raices/workspace/contributions.dart';
import 'package:raices/personal/personal.dart';
import 'package:raices/retro_sound.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'Los empates se ordenan por ID, excluyendo gastos, anulaciones e invitados',
    () {
      final result = standings(
        [
          for (final id in ['b', 'c', 'a', 'd'])
            {
              'user_id': id,
              'display_name': 'Ana',
              'role': id == 'd' ? 'familiar_secundario' : 'familiar_principal',
            },
        ],
        [
          {'author': 'a', 'kind': 'aporte', 'amount': 10000},
          {'author': 'b', 'kind': 'aporte', 'amount': 10000},
          {'author': 'a', 'kind': 'gasto', 'amount': 30000},
          {'author': 'c', 'kind': 'aporte', 'amount': 60000, 'voided': true},
          {'author': 'c', 'purpose_id': 'p', 'amount': 20000},
        ],
      );
      expect(result.map((r) => r.id), ['c', 'a', 'b']);
      expect(result.map((r) => r.amount), [20000, 10000, 10000]);
    },
  );
  test('Tu Bosque usa los límites inclusivos y los niveles privados', () {
    expect(budgetMood(74, 100), BudgetMood.comfortable);
    expect(budgetMood(75, 100), BudgetMood.tight);
    expect(budgetMood(100, 100), BudgetMood.tight);
    expect(budgetMood(101, 100), BudgetMood.exceeded);
    expect(powerLevel(-10), 0);
    expect(powerLevel(5000000), 4);
  });
  test(
    'El historial reconoce aportes enviados y recibidos sin contar dos veces',
    () {
      const date = '2026-12-30';
      final rows = historyItems(
        'yo',
        [
          {
            'operation_id': 'x',
            'linked_kind': 'evento',
            'kind': 'gasto',
            'transaction_date': date,
            'amount_cop': 1000,
            'concept': 'Apoyo',
          },
          {
            'operation_id': 'y',
            'kind': 'ingreso',
            'transaction_date': '2026-12-29',
            'amount_cop': 2000,
            'concept': 'Ventas',
          },
        ],
        [],
        [
          {
            'id': 'x',
            'author': 'yo',
            'amount': 1000,
            'activity_id': 'uno',
            'day': date,
          },
          {
            'id': 'z',
            'author': 'luz',
            'amount': 7000,
            'activity_id': 'dos',
            'day': date,
          },
        ],
        [],
        {
          'uno': {'title': 'Fiesta', 'creator': 'luz'},
          'dos': {'title': 'Viaje', 'creator': 'yo'},
        },
        {'luz': 'Luz'},
      );
      expect(rows, hasLength(3));
      expect(rows.last.title, contains('+ COP 2.000'));
      expect(
        rows.map((e) => e.title),
        containsAll(['♥ Evento: Fiesta', '★ Luz te aportó COP 7.000']),
      );
    },
  );
  testWidgets('Árbol y personajes se dibujan en una pantalla de 320 píxeles', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TreePortrait([
                for (final n in [
                  'Ana',
                  'Luis',
                  'Salomé',
                  'Nombre muy largo para su rama',
                  'Noa',
                ])
                  {'display_name': n, 'avatar': '43210'},
              ]),
              Row(
                children: [
                  for (int i = 1; i <= 3; i++)
                    CustomPaint(
                      size: const Size.square(100),
                      painter: PixelHero('13420', rank: i),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Noa'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final event in [true, false]) {
    testWidgets(
      'Aportar descuenta de la cuenta escogida · ${event ? 'evento' : 'propósito'}',
      (tester) async {
        retro.enabled = false;
        RowData? sent;
        final client = (await tester.runAsync(
          () async => SupabaseClient(
            'https://test.invalid',
            'test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
            httpClient: MockClient((r) async {
              final endpoint = r.url.pathSegments.last;
              if (endpoint ==
                  (event ? 'contribute_to_event' : 'contribute_to_purpose')) {
                sent = jsonDecode(r.body);
              }
              final data = switch (endpoint) {
                'personal_accounts' => [
                  {
                    'id': 'a',
                    'name': 'Banco',
                    'opening': 20000,
                    'kind': 'Banco',
                  },
                ],
                'personal_transactions' => [],
                _ => true,
              };
              return http.Response(
                jsonEncode(data),
                200,
                request: r,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
        ))!;
        addTearDown(() async {
          retro.enabled = true;
          await client.dispose();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => contribute(
                    ctx,
                    HomeData(client, 'casa', 'yo', 'Familia', 'admin'),
                    {'id': 'meta', 'title': 'Viaje'},
                    event: event,
                  ),
                  child: const Text('Aportar'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Aportar'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), '12000');
        await tester.tap(find.text('Continuar'));
        await tester.pumpAndSettle();
        expect(sent?['p_account'], 'a');
        expect(sent?['p_amount'], 12000);
        expect(sent?[event ? 'p_event' : 'p_purpose'], 'meta');
        expect(find.text('¡Meta cumplida!'), findsOneWidget);
      },
    );
  }
}
