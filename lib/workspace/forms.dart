import '../personal/mascot.dart';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as im;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../retro_sound.dart';

typedef RowData = Map<String, dynamic>;
const categories = [
  'Mercado',
  'Servicios',
  'Transporte',
  'Salud',
  'Hogar',
  'Emergencia',
  'Otros',
];
String day(DateTime t) => t.toIso8601String().substring(0, 10);
String cop(num n) =>
    'COP ${n.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.')}';

class HomeData {
  const HomeData(this.client, this.id, this.uid, this.name, this.role);
  final SupabaseClient client;
  final String id, uid, name, role;
  bool get admin => role == 'admin';
  bool get financial => admin || role == 'familiar_principal';
  Future<List<RowData>> directory() async {
    final people = await client.rpc<List>(
      'household_directory',
      params: {'p_family_id': id},
    );
    if (people.isEmpty) return [];
    final profiles = await client.rpc<List>(
      'visible_avatars',
      params: {'p_ids': people.map((r) => r['user_id']).toList()},
    );
    final codes = {for (final r in profiles) r['user_id']: r['avatar']};
    return [
      for (final r in people) {...r as RowData, 'avatar': codes[r['user_id']]},
    ];
  }

  Future<Map<String, String>> members({bool internal = false}) async {
    final directory = await client.rpc<List>(
      'household_directory',
      params: {'p_family_id': id},
    );
    final result = <String, String>{};
    for (final p in directory) {
      if (internal && p['role'] == 'familiar_secundario') continue;
      final String name = p['display_name'], user = p['user_id'];
      var label = name;
      for (int i = 2; result.containsValue(label); i++) {
        label = '$name ($i)';
      }
      result[user] = label;
    }
    return result;
  }

  Future<List<RowData>> rows(
    String table, {
    String order = 'id',
    String? month,
    String date = 'day',
  }) async {
    final result = <RowData>[];
    for (int offset = 0; ; offset += 500) {
      var query = client.from(table).select().eq('family_id', id);
      if (month != null) {
        final start = DateTime.parse(month);
        query = query
            .gte(date, month)
            .lt(date, day(DateTime(start.year, start.month + 1)));
      }
      final batch = await query
          .order(order)
          .order('id')
          .range(offset, offset + 499);
      result.addAll(batch);
      if (batch.length < 500) return result;
    }
  }
}

class Entry {
  const Entry(
    this.name, {
    this.options,
    this.initial = '',
    this.number = false,
    this.optional = false,
  });
  final String name, initial;
  final List<String>? options;
  final bool number, optional;
}

Future<Map<String, String>?> formValues(
  BuildContext context,
  String title,
  List<Entry> fields,
) async {
  final values = {
    for (final f in fields) f.name: f.options?.firstOrNull ?? f.initial,
  };
  final form = GlobalKey<FormState>();
  return showDialog<Map<String, String>>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final f in fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: f.options != null
                    ? DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: values[f.name],
                        decoration: InputDecoration(labelText: f.name),
                        items: [
                          for (final o in f.options!)
                            DropdownMenuItem(
                              value: o,
                              child: Text(o, overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (v) => values[f.name] = v!,
                      )
                    : TextFormField(
                        initialValue: f.initial,
                        keyboardType: f.number ? TextInputType.number : null,
                        decoration: InputDecoration(labelText: f.name),
                        onChanged: (v) => values[f.name] = v.trim(),
                        validator: (s) => f.optional && (s ?? '').isEmpty
                            ? null
                            : (s ?? '').trim().isEmpty
                            ? 'Completa este campo'
                            : f.number && (int.tryParse(s!) ?? -1) < 0
                            ? 'Escribe un entero positivo'
                            : null,
                      ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) {
              Navigator.pop(ctx, values);
            } else {
              retro.play('error_buzzer');
            }
          },
          child: const Text('Continuar'),
        ),
      ],
    ),
  );
}

Uint8List compressReceipt(Uint8List bytes) {
  var img = im.decodeImage(bytes);
  if (img == null) throw const FormatException('Imagen ilegible');
  img = im.bakeOrientation(img);
  if (img.width > 1280 || img.height > 1280) {
    img = im.copyResize(
      img,
      width: img.width >= img.height ? 1280 : null,
      height: img.height > img.width ? 1280 : null,
    );
  }
  final clean = im.Image.from(img)..exif = im.ExifData();
  for (final q in [77, 67, 57, 48]) {
    final data = im.encodeJpg(clean, quality: q);
    if (data.length <= 122880 || (q == 48 && data.length <= 358400)) {
      return data;
    }
  }
  throw const FormatException(
    'La imagen supera 350 KB. Recorta el comprobante.',
  );
}

Future<Uint8List?> chooseImage() async {
  final file = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1280,
    maxHeight: 1280,
  );
  if (file == null) return null;
  final bytes = await compute(compressReceipt, await file.readAsBytes());
  await retro.play('camera_powerup');
  return bytes;
}

Future<bool> movement(
  BuildContext context,
  HomeData home, {
  bool pocket = false,
  RowData? activity,
}) async {
  final values = await formValues(
    context,
    pocket ? 'Convertir en aporte familiar' : 'Registrar movimiento',
    [
      if (!pocket && activity == null)
        const Entry('Tipo', options: ['gasto', 'aporte', 'ingreso']),
      Entry(
        'Concepto',
        initial:
            activity?['title'] ?? (pocket ? 'Aporte desde mi bolsillo' : ''),
      ),
      const Entry('Monto en COP', number: true),
      if (activity == null) const Entry('Categoría', options: categories),
      const Entry(
        'Soporte',
        options: ['factura_oficial', 'evidencia_alternativa'],
      ),
      const Entry('Nota del soporte alternativo', optional: true),
    ],
  );
  if (values == null) return false;
  final amount = int.parse(values['Monto en COP']!);
  final note = values['Nota del soporte alternativo']!;
  if (amount <= 0 ||
      values['Soporte'] == 'evidencia_alternativa' && note.isEmpty) {
    throw const FormatException('Revisa el monto y la nota del soporte.');
  }
  final bytes = await chooseImage();
  if (bytes == null) return false;
  final id = const Uuid().v4();
  final path = '${home.id}/${home.uid}/$id.jpg';
  await home.client.storage
      .from('raices-evidence')
      .uploadBinary(
        path,
        bytes,
        fileOptions: const FileOptions(contentType: 'image/jpeg'),
      );
  final kind = pocket ? 'aporte' : values['Tipo'] ?? 'gasto';
  await home.client.rpc(
    'record_operation',
    params: {
      'p_id': id,
      'p_family': home.id,
      'p_kind': kind,
      'p_amount': amount,
      'p_category':
          values['Categoría'] ??
          (activity?['kind'] == 'compra' ? 'Mercado' : 'Servicios'),
      'p_concept': values['Concepto'],
      'p_evidence': values['Soporte'],
      'p_note': note,
      'p_pocket': pocket,
      'p_activity': activity?['id'],
    },
  );
  if (context.mounted && kind != 'gasto') celebrate(context);
  await retro.play(kind == 'gasto' ? 'expense_boop' : 'coin_income');
  return true;
}

void showFailure(BuildContext context, Object error) {
  retro.play('error_buzzer');
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        error is FormatException
            ? error.message
            : error is PostgrestException
            ? error.message
            : 'No se pudo completar. Comprueba tu conexión y permisos.',
      ),
    ),
  );
}
