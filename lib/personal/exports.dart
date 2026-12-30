import 'dart:typed_data';

import 'package:excel/excel.dart' as x;
import 'package:file_saver/file_saver.dart';
import 'package:pdf/widgets.dart' as p;

import '../workspace/forms.dart';
import '../retro_sound.dart';
import 'wallet.dart';

Future<void> exportWallet(Wallet wallet, String prefix, String format) async {
  final rows = wallet.monthly(prefix);
  final income = wallet.total(prefix, 'ingreso'),
      spent = wallet.total(prefix, 'gasto');
  late Uint8List bytes;
  if (format == 'PDF') {
    final doc = p.Document();
    doc.addPage(
      p.MultiPage(
        maxPages: 1000,
        build: (_) => [
          p.Header(level: 0, text: 'Mis finanzas · $prefix'),
          p.Text(
            'Ingresos ${cop(income)}   Gastos ${cop(spent)}   Balance ${cop(income - spent)}',
          ),
          p.SizedBox(height: 16),
          for (final r in rows)
            p.Padding(
              padding: const p.EdgeInsets.only(bottom: 6),
              child: p.Text(
                "${r['transaction_date']} · ${r['kind']} · ${r['concept']} · ${wallet.category(r)} · ${wallet.account(r['account_id'])} · ${cop(r['amount_cop'])}",
              ),
            ),
        ],
      ),
    );
    bytes = await doc.save();
  } else {
    final book = x.Excel.createExcel();
    book.rename('Sheet1', 'Resumen');
    book['Resumen'].appendRow(
      [
        'Periodo',
        'Ingresos',
        'Gastos',
        'Balance',
      ].map(x.TextCellValue.new).toList(),
    );
    book['Resumen'].appendRow([
      x.TextCellValue(prefix),
      x.IntCellValue(income),
      x.IntCellValue(spent),
      x.FormulaCellValue('B2-C2'),
    ]);
    final sheet = book['Movimientos'];
    sheet.appendRow(
      [
        'Fecha',
        'Tipo',
        'Concepto',
        'Cuenta',
        'Destino',
        'Categoría',
        'COP',
        'Notas',
        'Referencia',
      ].map(x.TextCellValue.new).toList(),
    );
    for (var i = 0; i < 9; i++) {
      sheet.setColumnWidth(i, 22);
    }
    for (final r in rows) {
      sheet.appendRow([
        x.DateCellValue.fromDateTime(DateTime.parse(r['transaction_date'])),
        x.TextCellValue(r['kind']),
        x.TextCellValue(r['concept']),
        x.TextCellValue(wallet.account(r['account_id'])),
        x.TextCellValue(
          r['destination_account_id'] == null
              ? ''
              : wallet.account(r['destination_account_id']),
        ),
        x.TextCellValue(wallet.category(r)),
        x.IntCellValue(r['amount_cop']),
        x.TextCellValue(r['notes'] ?? ''),
        x.TextCellValue(r['transfer_reference'] ?? ''),
      ]);
    }
    bytes = Uint8List.fromList(book.encode()!);
  }
  final path = await FileSaver.instance.saveAs(
    name: 'Personal-$prefix',
    bytes: bytes,
    fileExtension: format.toLowerCase(),
    mimeType: MimeType.custom,
    customMimeType: format == 'PDF'
        ? 'application/pdf'
        : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  );
  if (path != null) await retro.play('export_save');
}
