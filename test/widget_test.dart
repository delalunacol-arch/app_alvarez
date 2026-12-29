import 'package:flutter_test/flutter_test.dart';
import 'package:raices/main.dart';

void main() {
  testWidgets('informa qué falta cuando no se configuró Supabase', (
    tester,
  ) async {
    await tester.pumpWidget(const RaicesApp(configured: false));

    expect(
      find.text(
        'Configura la URL y la clave pública de Supabase para abrir Raíces.',
      ),
      findsOneWidget,
    );
  });
}
