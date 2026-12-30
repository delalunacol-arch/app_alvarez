import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:uuid/uuid.dart';

import '../workspace/forms.dart';
import 'finance.dart';

class StatementImport extends StatefulWidget {
  const StatementImport({
    super.key,
    required this.accounts,
    required this.ledger,
  });
  final List<RowData> accounts, ledger;
  @override
  State<StatementImport> createState() => _ImportState();
}

class _ImportState extends State<StatementImport> {
  final input = TextEditingController();
  List<List<String>> rows = [];
  final columns = [0, 1, 2];
  late String account = widget.accounts.first['id'];
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void parse() {
    try {
      rows = csvRows(input.text);
      columns.setAll(0, [0, 1, 2]);
      error = null;
    } catch (e) {
      rows = [];
      error = e.toString();
    }
    setState(() {});
  }

  Future<void> pick() async {
    try {
      final file = await FilePicker.pickFile();
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      input.text = utf8.decode(bytes);
      parse();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'No se pudo leer el CSV. Prueba con texto UTF-8.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final used = widget.ledger.map(fingerprint).toSet();
    final preview = <RowData>[];
    var skipped = 0, bad = 0;
    for (final r in rows.skip(1)) {
      try {
        final amount = parseCop(r[columns[2]]);
        final concept = r[columns[1]];
        if (concept.isEmpty ||
            concept.length > 160 ||
            columns.toSet().length != 3) {
          throw const FormatException();
        }
        final item = <String, dynamic>{
          'account_id': account,
          'transaction_date': day(parseDate(r[columns[0]])),
          'concept': concept,
          'amount_cop': amount.abs(),
          'kind': amount > 0 ? 'ingreso' : 'gasto',
        };
        final key = fingerprint(item);
        if (!used.add(key)) {
          skipped++;
          continue;
        }
        item['operation_id'] = const Uuid().v5(Namespace.url.value, key);
        preview.add(item);
      } catch (_) {
        bad++;
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Importar extracto')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          OutlinedButton.icon(
            onPressed: pick,
            icon: const Icon(Icons.upload_file),
            label: const Text('Seleccionar CSV'),
          ),
          TextField(
            controller: input,
            onChanged: (_) => setState(() => rows = []),
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              labelText: 'O pega el extracto con encabezados',
              hintText: 'Fecha;Concepto;Monto\n2026-12-01;Mercado;-45000',
            ),
          ),
          FilledButton(onPressed: parse, child: const Text('Vista previa')),
          if (error != null) Text(error!),
          if (rows.isNotEmpty) ...[
            DropdownButtonFormField<String>(
              initialValue: account,
              decoration: const InputDecoration(labelText: 'Cuenta'),
              items: [
                for (final a in widget.accounts)
                  DropdownMenuItem(
                    value: a['id'] as String,
                    child: Text(a['name']),
                  ),
              ],
              onChanged: (v) => setState(() => account = v!),
            ),
            for (var i = 0; i < 3; i++)
              DropdownButtonFormField<int>(
                key: ValueKey((rows, i)),
                initialValue: columns[i],
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: ['Fecha', 'Concepto', 'Monto'][i],
                ),
                items: [
                  for (var j = 0; j < rows.first.length; j++)
                    DropdownMenuItem(value: j, child: Text(rows.first[j])),
                ],
                onChanged: (v) => setState(() => columns[i] = v!),
              ),
            Text('$skipped duplicados omitidos · $bad filas inválidas'),
            for (final r in preview.take(20))
              ListTile(
                title: Text(r['concept']),
                subtitle: Text("${r['transaction_date']} · ${r['kind']}"),
                trailing: Text(cop(r['amount_cop'])),
              ),
            if (preview.length > 20)
              const Text('Se muestran las primeras 20 filas válidas.'),
            FilledButton(
              onPressed: preview.isEmpty
                  ? null
                  : () => Navigator.pop(context, preview),
              child: Text('Importar ${preview.length} movimientos'),
            ),
          ],
        ],
      ),
    );
  }
}
