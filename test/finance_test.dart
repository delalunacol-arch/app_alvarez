import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/personal/finance.dart';
import 'package:raices/personal/personal.dart';
import 'package:raices/personal/wallet.dart';
import 'package:raices/workspace/forms.dart';
import 'package:raices/workspace/alarms.dart';
import 'package:raices/retro_sound.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('Transferir conserva el patrimonio y no suma ingresos ni gastos', () {
    final w = Wallet(SupabaseClient('https://test.invalid', 'test'), 'ana');
    addTearDown(w.client.dispose);
    w.tables.addAll({
      'accounts': [
        {'id': 'a', 'opening': 1000, 'kind': 'Banco'},
        {'id': 'b', 'opening': 0, 'kind': 'Billetera'},
        {'id': 'c', 'opening': -250, 'kind': 'Tarjeta'},
      ],
      'debts': [
        {'amount': 100},
      ],
      'ious': [
        {'kind': 'Cobrar', 'amount': 50},
      ],
      'transactions': [
        {
          'account_id': 'a',
          'destination_account_id': 'b',
          'kind': 'transferencia',
          'amount_cop': 330,
          'transaction_date': day(w.today),
        },
      ],
    });
    expect(balance(w['accounts'].first, w.ledger), 670);
    expect(balance(w['accounts'][1], w.ledger), 330);
    expect(w.worth, 700);
    expect(w.liquid, 1000);
    expect(w.total(w.period, 'ingreso'), 0);
    expect(w.total(w.period, 'gasto'), 0);
  });
  test('Deuda, meta y proyección respetan el fin de mes', () {
    final today = DateTime(2026, 12, 1);
    final debt = {
      'rate': 2,
      'amount': 100000,
      'installment': 12000,
      'due': '2026-12-31',
    };
    expect(
      amortize(debt, 20000)!.interest,
      lessThan(amortize(debt, 0)!.interest),
    );
    expect(amortize({...debt, 'installment': 500}, 0), isNull);
    expect(
      monthlyNeed({'amount': 101, 'saved': 10, 'due': '2027-01-05'}, today),
      46,
    );
    expect(projectionCost(debt, today), 12000);
    expect(
      projectionCost({
        'frequency': 'Semanal',
        'amount': 100,
        'due': '2026-12-03',
      }, today),
      500,
    );
    expect(projectionCost({...debt, 'due': '2027-01-01'}, today), 0);
  });
  test('Liquidación neta, porcentajes y residuos de COP', () {
    expect(distribute(100, 'Iguales', 'A,B,C'), {'A': 34, 'B': 33, 'C': 33});
    expect(distribute(5000, 'Porcentaje', 'A=80,B=20')['B'], 1000);
    expect(
      () => distribute(5000, 'Exacto', 'A=40,B=10'),
      throwsFormatException,
    );
    expect(
      simplify(
        [
          {'id': 1, 'payer': 'A'},
          {'id': 2, 'payer': 'B'},
        ],
        [
          {'expense_id': 1, 'person': 'B', 'amount': 60, 'paid': false},
          {'expense_id': 2, 'person': 'A', 'amount': 10, 'paid': false},
        ],
      ),
      [(from: 'B', to: 'A', amount: 50)],
    );
  });
  test('Extractos con formatos colombianos y fechas inválidas', () {
    final rows = csvRows(
      'Fecha;Concepto;Monto\n31/12/2026;"Café; leche";-12.000,00',
    );
    expect(rows.last[1], 'Café; leche');
    expect(parseCop(rows.last.last), -12000);
    expect(day(parseDate(rows.last.first)), '2026-12-31');
    expect(() => parseDate('31/02/2026'), throwsFormatException);
    expect(() => parseCop('2,15'), throwsFormatException);
    expect(csvRows('dia,texto,valor\n2026-12-10,"a,b",500').last[1], 'a,b');
  });
  testWidgets(
    'Personal guarda un ingreso, vuelve a cargar y consulta el historial',
    (tester) async {
      retro.enabled = false;
      final ledger = <RowData>[];
      final client = (await tester.runAsync(
        () async => SupabaseClient(
          'https://test.invalid',
          'test',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((r) async {
            final name = r.url.pathSegments.last;
            if (r.method == 'POST' && name == 'personal_transactions') {
              ledger.add({...jsonDecode(r.body) as RowData, 'id': 'venta'});
              return http.Response('', 201, request: r);
            }
            if (name == 'personal_transactions' &&
                ['PATCH', 'DELETE'].contains(r.method)) {
              expect(r.url.queryParameters['user_id'], 'eq.ana');
              if (r.method == 'PATCH') {
                ledger.single.addAll(jsonDecode(r.body));
              } else {
                ledger.clear();
              }
              return http.Response(
                '{"id":"venta"}',
                200,
                request: r,
                headers: {'content-type': 'application/json'},
              );
            }
            final data = switch (name) {
              'my_streak' => ledger.isEmpty ? 0 : 1,
              'personal_transactions' => ledger,
              'personal_accounts' => [
                {
                  'id': 'a',
                  'name': 'Efectivo',
                  'opening': 0,
                  'kind': 'Efectivo',
                },
              ],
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
      addTearDown(() async {
        retro.enabled = true;
        await client.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Personal(client: client, uid: 'ana'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ingreso'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.enterText(find.byType(TextFormField).first, 'Ventas');
      await tester.enterText(find.byType(TextFormField).at(1), '65000');
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(ledger.single['account_id'], 'a');
      expect(ledger.single['kind'], 'ingreso');
      expect(find.text('COP 65.000'), findsNWidgets(2));
      await tester.tap(find.text('Menú personal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mis movimientos'));
      await tester.pumpAndSettle();
      expect(find.text('Ventas'), findsOneWidget);
      await tester.tap(find.text('Ventas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.enterText(find.byType(TextFormField).first, 'Ventas mayo');
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(ledger.single['concept'], 'Ventas mayo');
      await tester.tap(find.text('Ventas mayo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Confirmar eliminación'));
      await tester.pumpAndSettle();
      expect(ledger, isEmpty);
    },
  );
  testWidgets('No se ofrece enviar una alarma sin destinatarios', (
    tester,
  ) async {
    final client = (await tester.runAsync(
      () async => SupabaseClient(
        'https://test.invalid',
        'test',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient(
          (r) async => http.Response(
            '[]',
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
    ))!;
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => sendAlarm(
                ctx,
                HomeData(client, 'f', 'a', 'Familia', 'admin'),
              ),
              child: const Text('Avisar'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Avisar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('otro integrante activo'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
