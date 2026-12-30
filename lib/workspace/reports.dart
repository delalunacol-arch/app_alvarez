import 'dart:typed_data';

import 'package:excel/excel.dart' as x;
import 'package:file_saver/file_saver.dart';
import 'package:pdf/widgets.dart' as p;

import 'forms.dart';
import '../retro_sound.dart';

Future<void> exportMonth(
  HomeData home,
  String month,
  String format, {
  String? onlyDay,
}) async {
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
  if (onlyDay != null) {
    ledger.removeWhere((r) => r['day'] != onlyDay);
    events.removeWhere((r) => r['day'] != onlyDay);
  }
  final titles = {
    if (events.isNotEmpty)
      for (final a in await home.rows('activities')) a['id']: a['title'],
  };
  String eventName(RowData r) => titles[r['activity_id']] ?? 'Evento de ayuda';
  final receipts = {for (final r in await home.rows('receipts')) r['id']: r};
  final people = await home.client.rpc<List>(
    'visible_avatars',
    params: {
      'p_ids': {
        for (final r in [...ledger, ...events]) r['author'],
      }.toList(),
    },
  );
  final names = <String, String>{};
  for (final p in people) {
    final String base = p['display_name'] ?? 'Integrante';
    var name = base;
    for (int i = 2; names.containsValue(name); i++) {
      name = '$base ($i)';
    }
    names[p['user_id']] = name;
  }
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
  final byAmount = ranking.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final lines = [...ledger, ...events];
  int photos = 0;
  late Uint8List bytes;
  if (format == 'PDF') {
    final doc = p.Document();
    doc.addPage(
      p.MultiPage(
        maxPages: 1000,
        build: (_) => [
          p.Header(level: 0, text: home.name),
          p.Text(
            onlyDay != null
                ? 'Informe del día · $onlyDay'
                : 'Informe mensual · ${month.substring(0, 7)}',
          ),
          p.Header(level: 1, text: 'Economía del hogar'),
          p.Text(
            'Entradas ${cop(income)}     Gastos ${cop(expense)}     Balance ${cop(income - expense)}',
          ),
          p.Header(level: 1, text: 'Aportes por integrante'),
          for (final e in byAmount) p.Text('${e.key}   ${cop(e.value)}'),
          p.Header(level: 1, text: 'Movimientos'),
          for (final r in ledger)
            p.Text(
              "${r['day']}   ${r['concept']}   ${cop(r['amount'])}   ${r['voided'] ? 'Anulado' : ''}",
            ),
          p.Header(level: 1, text: 'Colaboraciones en eventos'),
          for (final r in events)
            p.Text(
              "${r['day']}   ${eventName(r)}   ${names[r['author']] ?? 'Integrante'}   ${cop(r['amount'])}",
            ),
        ],
      ),
    );
    for (int offset = 0; offset < lines.length; offset += 2) {
      final cards = await Future.wait(
        lines.skip(offset).take(2).map((r) async {
          final receipt = receipts[r['id']];
          if (receipt == null && r['has_receipt'] != false) {
            throw StateError('Falta el registro del soporte');
          }
          final path = receipt?['path'];
          final image = path == null
              ? null
              : p.MemoryImage(
                  await home.client.storage
                      .from('raices-evidence')
                      .download(path),
                );
          if (image != null) photos++;
          return p.Container(
            height: 318,
            padding: const p.EdgeInsets.all(8),
            child: p.Column(
              crossAxisAlignment: p.CrossAxisAlignment.start,
              children: [
                p.Text(
                  "${r['day']} · ${r['concept'] ?? eventName(r)} · ${cop(r['amount'])}",
                  maxLines: 3,
                ),
                p.Text("ID ${r['id']}"),
                p.Text(
                  image == null
                      ? receipt == null
                            ? 'Sin comprobante adjunto'
                            : "Purgada el ${receipt['purged_at']}"
                      : 'Disponible · sin purgar',
                ),
                if (image != null)
                  p.Expanded(
                    child: p.Center(
                      child: p.Image(image, fit: p.BoxFit.contain),
                    ),
                  ),
              ],
            ),
          );
        }),
      );
      doc.addPage(
        p.Page(
          build: (_) => p.Column(
            children: [
              p.Header(level: 1, text: 'Anexo de evidencias'),
              ...cards,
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

    row('Resumen', [
      onlyDay == null ? 'Mes' : 'Día',
      'Entradas',
      'Gastos',
      'Balance',
    ], header: true);
    row('Resumen', [
      onlyDay ?? month,
      income,
      expense,
      x.FormulaCellValue('B2-C2'),
    ]);
    row('Resumen', ['Integrante', 'Aportes COP'], header: true);
    for (final e in byAmount) {
      row('Resumen', [e.key, e.value]);
    }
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
        eventName(r),
        names[r['author']],
        r['amount'],
      ]);
    }
    for (final r in lines) {
      final rec = receipts[r['id']];
      row('Evidencias', [
        r['id'],
        rec?['evidence_type'],
        r['has_receipt'] == false
            ? 'Sin comprobante adjunto'
            : rec?['path'] == null
            ? 'Purgada'
            : 'Disponible',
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
    name:
        'Raices-${home.id.substring(0, 8)}-${onlyDay ?? month.substring(0, 7)}',
    bytes: bytes,
    fileExtension: format.toLowerCase(),
    mimeType: MimeType.custom,
    customMimeType: format == 'PDF'
        ? 'application/pdf'
        : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  );
  if (delivered == null) return;
  await home.client.rpc(
    onlyDay == null ? 'confirm_archive' : 'confirm_day_archive',
    params: {
      'p_family': home.id,
      if (onlyDay == null) 'p_month': month else 'p_day': onlyDay,
      'p_format': format,
      'p_images': photos,
      'p_revision': revision,
    },
  );
  await retro.play('export_save');
}
