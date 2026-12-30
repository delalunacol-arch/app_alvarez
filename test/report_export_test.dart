import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:excel/excel.dart';
import 'package:image/image.dart' as im;
// The native save dialog is the single mocked platform boundary in this test.
// ignore: implementation_imports
import 'package:file_saver/src/messages.g.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:raices/workspace/forms.dart';
import 'package:raices/workspace/reports.dart';
import 'package:raices/retro_sound.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('La compresión conserva proporciones y respeta el techo', () {
    final bytes = compressReceipt(
      im.encodePng(im.Image(width: 1800, height: 900)),
    );
    final result = im.decodeJpg(bytes)!;
    expect([result.width, result.height], [1280, 640]);
    expect(bytes.length, lessThanOrEqualTo(358400));
  });
  for (final format in ['PDF', 'XLSX']) {
    for (final daily in [true, false]) {
      test(
        'Exportar $format diario=$daily entrega un archivo legible antes de archivar la revisión',
        () async {
          const family = '00000000-0000-4000-8000-000000000001';
          Uint8List? saved;
          retro.enabled = false;
          const channel = BasicMessageChannel<Object?>(
            'dev.flutter.pigeon.file_saver.FileSaverHostApi.saveAs',
            FileSaverHostApi.pigeonChannelCodec,
          );
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockDecodedMessageHandler<Object?>(channel, (
            request,
          ) async {
            saved = ((request as List).first as SaveRequest).bytes;
            return ['informe'];
          });
          addTearDown(() {
            messenger.setMockDecodedMessageHandler<Object?>(channel, null);
            retro.enabled = true;
          });
          var archived = false;
          final client = SupabaseClient(
            'https://test.invalid',
            'public-test',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
            httpClient: MockClient((request) async {
              final name = request.url.pathSegments.last;
              if (name == 'sample.jpg') {
                return http.Response.bytes(
                  im.encodeJpg(im.Image(width: 32, height: 24)),
                  200,
                  request: request,
                  headers: {'content-type': 'image/jpeg'},
                );
              }
              final Object? data = switch (name) {
                'report_revision' => 1,
                'household_movements' => [
                  {
                    'id': 'one',
                    'author': 'member',
                    'concept': 'Mercado',
                    'category': 'Mercado',
                    'kind': 'gasto',
                    'day': '2026-12-12',
                    'voided': false,
                    'amount': 30000,
                  },
                  {
                    'id': 'three',
                    'kind': 'aporte',
                    'author': 'member',
                    'concept': 'Ahorro',
                    'day': '2026-12-12',
                    'amount': 50000,
                    'voided': false,
                    'category': 'Otros',
                  },
                ],
                'activities' => [
                  {'id': 'event', 'title': 'Viaje'},
                ],
                'event_contributions' => [
                  {
                    'id': 'two',
                    'activity_id': 'event',
                    'author': 'member',
                    'day': '2026-12-12',
                    'amount': 7000,
                  },
                ],
                'receipts' => [
                  {'id': 'two', 'path': null, 'purged_at': '2026-12-28'},
                  {'id': 'three', 'path': null, 'purged_at': '2026-12-28'},
                  {
                    'id': 'one',
                    'path': 'sample.jpg',
                    'evidence_type': 'factura_oficial',
                  },
                ],
                'visible_avatars' => [
                  {'user_id': 'member', 'display_name': 'Nina'},
                ],
                'confirm_archive' => null,
                _ => [],
              };
              if (name == (daily ? 'confirm_day_archive' : 'confirm_archive')) {
                expect(saved, isNotNull);
                expect(
                  jsonDecode(request.body)['p_images'],
                  format == 'PDF' ? 1 : 0,
                );
                archived = true;
              }
              return http.Response(
                jsonEncode(data),
                200,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }),
          );
          addTearDown(client.dispose);
          await exportMonth(
            HomeData(client, family, 'owner', 'Familia de prueba', 'admin'),
            '2026-12-01',
            format,
            onlyDay: daily ? '2026-12-12' : null,
          );
          expect(archived, isTrue);
          if (format == 'PDF') {
            expect(ascii.decode(saved!.take(5).toList()), '%PDF-');
          } else {
            final book = Excel.decodeBytes(saved!);
            expect(
              book.tables.keys,
              containsAll([
                'Resumen',
                'Movimientos',
                'Evidencias',
                'Eventos_Ayuda',
              ]),
            );
            expect(book['Eventos_Ayuda'].rows[1][1]!.value.toString(), 'Viaje');
            expect(book['Resumen'].rows[3][1]!.value, IntCellValue(50000));
            expect(book['Movimientos'].rows[1][4]!.value, IntCellValue(30000));
          }
        },
      );
    }
  }
}
