import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/workspace/forms.dart';
import 'package:raices/workspace/pixel.dart';
import 'package:raices/workspace/tree.dart';
import 'package:raices/personal/personal.dart';
import 'package:raices/personal/finance.dart';
import 'package:raices/retro_sound.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('Verificar el mapa, el árbol y los conceptos en 392 px', (
    tester,
  ) async {
    retro.enabled = false;
    addTearDown(() {
      retro.enabled = true;
    });
    await tester.binding.setSurfaceSize(const Size(392, 854));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final members = <RowData>[
      for (final (i, n) in ['Carmen', 'Rafael', 'Alicia', 'Joel'].indexed)
        {
          'user_id': 'u$i',
          'role': 'familiar_principal',
          'display_name': n,
          'avatar': ['13103', '30022', '22414', '41331'][i],
        },
    ];
    final date = day(bogotaToday());
    final client = (await tester.runAsync(
      () async => SupabaseClient(
        'https://test.invalid',
        'demo',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((r) async {
          final name = r.url.pathSegments.last;
          final data = switch (name) {
            'household_directory' || 'visible_avatars' => members,
            'household_movements' => [
              for (final (i, n) in [480000, 320000, 240000, 160000].indexed)
                {
                  'author': 'u$i',
                  'kind': 'aporte',
                  'amount': n,
                  'voided': false,
                },
            ],
            'personal_accounts' => [
              {
                'id': 'ef',
                'opening': 1650000,
                'kind': 'Efectivo',
                'name': 'Efectivo',
              },
            ],
            'personal_categories' => [
              for (final (i, n) in ['Café', 'Mercado', 'Transporte'].indexed)
                {
                  'id': 'cat$i',
                  'icon': n,
                  'name': n,
                  'archived': false,
                  'color': ['Ocre', 'Bosque', 'Lago'][i],
                },
            ],
            'personal_budgets' => [
              for (final (i, n) in [60000, 450000, 120000].indexed)
                {'category_id': 'cat$i', 'period': date, 'amount': n},
            ],
            'personal_transactions' => [
              for (final (i, n) in [48000, 230000, 142000].indexed)
                {
                  'id': 't$i',
                  'account_id': 'ef',
                  'category_id': 'cat$i',
                  'amount_cop': n,
                  'transaction_date': date,
                  'kind': 'gasto',
                },
            ],
            'profiles' => [members.first],
            'my_streak' => 4,
            _ => [],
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
    addTearDown(client.dispose);
    final home = HomeData(client, 'casa', 'u0', 'Familia de prueba', 'admin');

    Future<void> show(String title, Widget w) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            colorSchemeSeed: const Color(0xff2d5a43),
          ),
          home: Scaffold(
            appBar: AppBar(
              title: Text(title),
              actions: const [
                Padding(padding: EdgeInsets.all(12), child: Text('Demo')),
              ],
            ),
            body: w,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show('Mapa de Aportes', ContributionMap(home));
    expect(find.text('1. Carmen'), findsOneWidget);
    expect(find.text('COP 1.200.000'), findsOneWidget);
    await show('Árbol Familiar', FamilyTree(home: home, go: (_) {}));
    expect(find.text('Joel'), findsOneWidget);
    await show('Personal', Personal(client: client, uid: 'u0'));
    expect(find.text('COP 1.230.000'), findsNWidgets(2));
    await tester.tap(find.text('Tu Bosque'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ajustado'), findsOneWidget);
    expect(find.textContaining('Superado'), findsOneWidget);
    await tester.tap(find.text('Nuevo concepto'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('Gasolina'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });
}
