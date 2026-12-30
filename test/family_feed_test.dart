import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:raices/avatar.dart';
import 'package:raices/family_feed.dart';

void main() {
  testWidgets('El mensaje y el aviso representan a la misma persona', (
    tester,
  ) async {
    final shared = {
      'profile': {'display_name': 'Ana', 'avatar': '43210'},
      'created_at': '2026-12-12T18:20:00Z',
    };
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              FamilyEntry(
                mine: false,
                row: {...shared, 'body': '¿Nos vemos el sábado?'},
              ),
              FamilyEntry(
                mine: false,
                row: {...shared, 'kind': 'mensaje'},
                family: 'Familia de prueba',
                onTap: () => opened = true,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('¿Nos vemos el sábado?'), findsOneWidget);
    expect(find.textContaining('Familia de prueba'), findsOneWidget);
    expect(
      tester
          .widgetList<FamilyAvatar>(find.byType(FamilyAvatar))
          .map((e) => e.code),
      ['43210', '43210'],
    );
    await tester.tap(find.text('Ana envió un mensaje'));
    expect(opened, isTrue);
  });
}
