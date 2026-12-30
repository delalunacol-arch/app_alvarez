import 'dart:typed_data';

import 'package:excel/excel.dart' as x;
import 'package:file_saver/file_saver.dart';
import 'package:pdf/widgets.dart' as p;

import 'forms.dart';
import '../retro_sound.dart';

Future<void> exportMonth(HomeData home, String month, String format) async {
  if (!home.admin) throw StateError('Acceso reservado');
  final revision = await home.client.rpc<int>(
    'report_revision',
    params: {'p_family': home.id, 'p_month': month},
  );
  final ledger = await home.rows(
    'household_movements',
    month: month,
    order: 'day',
  );
  final events = await home.rows(
    'event_contributions',
    month: month,
    order: 'day',
  );
  final receipts = {for (final r in await home.rows('receipts')) r['id']: r};
  final people = await home.client.rpc<List>(
    'visible_avatars',
    params: {
      'p_ids': {
        for (final r in [...ledger, ...events]) r['author'],
      }.toList(),
    },
  );
  final names = {for (final p in people) p['user_id']: p['display_name']};
  final active = ledger.where((r) => r['voided'] == false);
  int total(Iterable<RowData> rows) =>
      rows.fold(0, (n, r) => n + (r['amount'] as int));
  final income = total(active.where((r) => r['kind'] != 'gasto')),
      expense = total(active.where((r) => r['kind'] == 'gasto'));
  final ranking = <String, int>{};
  for (final r in active.where((r) => r['kind'] == 'aporte')) {
    final name = names[r['author']] ?? 'Integrante';
    ranking[name] = (ranking[name] ?? 0) + r['amount'] as int;
  }
  final lines = [...ledger, ...events];
  int photos = 0;
  late Uint8List bytes;
  if (format == 'PDF') {
    final doc = p.Document();
    doc.addPage(
      p.MultiPage(
        build: (_) => [
          p.Header(level: 0, text: home.name),
          p.Text('Informe mensual · ${month.substring(0, 7)}'),
          p.Header(level: 1, text: 'Economía del hogar'),
          p.Text(
            'Entradas ${cop(income)}     Gastos ${cop(expense)}     Balance ${cop(income - expense)}',
          ),
          p.Header(level: 1, text: 'Aportes por integrante'),
          for (final e in ranking.entries) p.Text('${e.key}   ${cop(e.value)}'),
          p.Header(level: 1, text: 'Movimientos'),
          for (final r in ledger)
            p.Text(
              "${r['day']}   ${r['concept']}   ${cop(r['amount'])}   ${r['voided'] ? 'Anulado' : ''}",
            ),
          p.Header(level: 1, text: 'Colaboraciones en eventos'),
          for (final r in events)
            p.Text(
              "${r['day']}   ${names[r['author']] ?? 'Integrante'}   ${cop(r['amount'])}",
            ),
        ],
      ),
    );
    for (final r in lines) {
      final receipt = receipts[r['id']];
      if (receipt == null) throw StateError('Falta el registro del soporte');
      final path = receipt['path'];
      final image = path == null
          ? null
          : p.MemoryImage(
              await home.client.storage.from('raices-evidence').download(path),
            );
      if (image != null) photos++;
      doc.addPage(
        p.Page(
          build: (_) => p.Column(
            crossAxisAlignment: p.CrossAxisAlignment.start,
            children: [
              p.Header(level: 1, text: 'Anexo de evidencias'),
              p.Text(
                "${r['day']} · ${r['concept'] ?? 'Colaboración'} · ${cop(r['amount'])}",
              ),
              p.Text(r['id']),
              p.SizedBox(height: 16),
              if (image != null)
                p.Expanded(child: p.Image(image, fit: p.BoxFit.contain))
              else
                p.Text("Purgada el ${receipt['purged_at']}"),
            ],
          ),
        ),
      );
    }
    bytes = await doc.save();
  } else {
    final book = x.Excel.createExcel();
    book.rename('Sheet1', 'Resumen');
    void row(String sheet, List<Object?> values, {bool header = false}) {
      final target = book[sheet];
      final index = target.maxRows;
      target.appendRow(
        values
            .map(
              (v) => v is x.CellValue
                  ? v
                  : v is int
                  ? x.IntCellValue(v)
                  : x.TextCellValue(v?.toString() ?? ''),
            )
            .toList(),
      );
      if (header) {
        for (var i = 0; i < values.length; i++) {
          target
              .cell(
                x.CellIndex.indexByColumnRow(columnIndex: i, rowIndex: index),
              )
              .cellStyle = x.CellStyle(
            bold: true,
            backgroundColorHex: x.ExcelColor.fromHexString('#DCECE1'),
          );
          target.setColumnWidth(i, 23);
        }
      }
    }

    row('Resumen', ['Mes', 'Entradas', 'Gastos', 'Balance'], header: true);
    row('Resumen', [month, income, expense, x.FormulaCellValue('B2-C2')]);
    row('Movimientos', [
      'Fecha',
      'Concepto',
      'Tipo',
      'Categoría',
      'COP',
      'Estado',
    ], header: true);
    row('Eventos_Ayuda', ['Fecha', 'Evento', 'Autor', 'COP'], header: true);
    row('Evidencias', ['ID', 'Tipo', 'Estado'], header: true);
    for (final r in ledger) {
      row('Movimientos', [
        x.DateCellValue.fromDateTime(DateTime.parse(r['day'])),
        r['concept'],
        r['kind'],
        r['category'],
        r['amount'],
        r['voided'] ? 'Anulado' : 'Activo',
      ]);
    }
    for (final r in events) {
      row('Eventos_Ayuda', [
        x.DateCellValue.fromDateTime(DateTime.parse(r['day'])),
        r['activity_id'],
        names[r['author']],
        r['amount'],
      ]);
    }
    for (final r in lines) {
      final rec = receipts[r['id']];
      row('Evidencias', [
        r['id'],
        rec?['evidence_type'],
        rec?['path'] == null ? 'Purgada' : 'Disponible',
      ]);
    }
    bytes = Uint8List.fromList(book.encode()!);
  }
  if (await home.client.rpc<int>(
        'report_revision',
        params: {'p_family': home.id, 'p_month': month},
      ) !=
      revision) {
    throw const FormatException(
      'Los movimientos cambiaron. Vuelve a exportar.',
    );
  }
  final delivered = await FileSaver.instance.saveAs(
    name: 'Raices-${home.id.substring(0, 8)}-$month',
    bytes: bytes,
    fileExtension: format.toLowerCase(),
    mimeType: MimeType.custom,
    customMimeType: format == 'PDF'
        ? 'application/pdf'
        : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  );
  if (delivered == null) return;
  await home.client.rpc(
    'confirm_archive',
    params: {
      'p_family': home.id,
      'p_month': month,
      'p_format': format,
      'p_images': photos,
      'p_revision': revision,
    },
  );
  await retro.play('export_save');
}
