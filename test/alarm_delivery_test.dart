import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:raices/workspace/alarms.dart';
import 'package:raices/workspace/forms.dart';
import 'package:raices/retro_sound.dart';

void main() {
  testWidgets(
    'Una entrega importante se superpone al contenido hasta responder',
    (tester) async {
      var attended = false;
      String? reply;
      final client = (await tester.runAsync(
        () async => SupabaseClient(
          'https://test.invalid',
          'public-test',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((req) async {
            final Object? data = switch (req.url.pathSegments.last) {
              'family_alarms' => [
                {
                  'id': 'alarma',
                  'family_id': 'casa',
                  'urgency': 'importante',
                  'sender_id': 'otro',
                  'scheduled_for': '2025-01-01T01:00:00Z',
                  'created_at': '2025-01-01T01:00:00Z',
                  'status': 'activa',
                  'title': 'Timbre familiar',
                  'message': '¿Puedes venir?',
                  'sound_key': 'alarm_important',
                },
              ],
              'alarm_recipients' =>
                attended
                    ? []
                    : [
                        {'alarm_id': 'alarma'},
                      ],
              _ => null,
            };
            if (req.url.path.endsWith('/answer_alarm')) {
              attended = true;
              reply = jsonDecode(req.body)['p_reply'];
            }
            return http.Response(
              jsonEncode(data),
              200,
              request: req,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      ))!;
      retro.enabled = false;
      addTearDown(() async {
        retro.enabled = true;
        await client.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: AlarmCenter(
              home: HomeData(
                client,
                'casa',
                'yo',
                'Casa',
                'familiar_principal',
              ),
              chat: () {},
              builder: (_, _) => const Scaffold(body: Text('Inicio')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Timbre familiar'), findsOneWidget);
      await tester.tap(find.text('Voy en camino'));
      await tester.pumpAndSettle();
      expect(reply, 'Voy en camino');
      expect(find.text('Timbre familiar'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
