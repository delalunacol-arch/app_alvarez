import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../workspace/forms.dart';
import 'finance.dart';

class Wallet {
  Wallet(this.client, this.uid);
  final SupabaseClient client;
  final String uid;
  String? avatar;
  final today = bogotaToday();
  final tables = <String, List<RowData>>{};
  List<RowData> operator [](String key) => tables[key]!;
  List<RowData> get ledger => this['transactions'];
  String get period => day(today).substring(0, 7);
  String table(String name) =>
      name.startsWith('split_') ? name : 'personal_$name';
  Future<Wallet> load({bool summary = false}) async {
    await Future.wait(
      [
        'transactions',
        'accounts',
        if (!summary) ...[
          'categories',
          'goals',
          'budgets',
          'recurring_payments',
          'debts',
          'ious',
          'preferences',
          'split_expenses',
          'split_shares',
        ],
      ].map((key) async {
        final rows = <RowData>[];
        for (var offset = 0; ; offset += 500) {
          var q = client.from(table(key)).select().eq('user_id', uid);

          final batch = await q.order('id').range(offset, offset + 499);
          rows.addAll(batch);
          if (batch.length < 500) break;
        }
        tables[key] = rows;
      }),
    );
    if (!summary) {
      final profile = await client
          .from('profiles')
          .select('avatar')
          .eq('user_id', uid)
          .limit(1);
      avatar = profile.firstOrNull?['avatar'];
    }
    ledger.sort(
      (a, b) => b['transaction_date'].compareTo(a['transaction_date']),
    );
    return this;
  }

  Future<void> save(String key, RowData values, {RowData? existing}) async {
    final q = client.from(table(key));
    if (existing == null) {
      await q.insert(values);
    } else {
      await q
          .update(values)
          .eq('id', existing['id'])
          .eq('user_id', uid)
          .select('id')
          .single();
    }
  }

  Future<String?> receipt(bool upload) async {
    if (!upload) return null;
    final bytes = await chooseImage();
    if (bytes == null) {
      throw const FormatException('Selecciona una imagen o guarda sin foto.');
    }
    final path = '$uid/${const Uuid().v4()}.jpg';
    await client.storage
        .from('raices-personal')
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(contentType: 'image/jpeg'),
        );
    return path;
  }

  String category(RowData r) =>
      this['categories']
          .where((c) => c['id'] == r['category_id'])
          .firstOrNull?['name'] ??
      'Sin categoría';
  String account(String? id) =>
      this['accounts'].where((a) => a['id'] == id).firstOrNull?['name'] ??
      'Sin cuenta';
  Map<String, String> choices(String key) => {
    for (final r in this[key])
      if (r['archived'] != true) r['name'] as String: r['id'] as String,
  };
  List<RowData> monthly(String key) =>
      ledger.where((r) => r['transaction_date'].startsWith(key)).toList();
  int total(String prefix, String kind) =>
      sumCop(monthly(prefix).where((r) => r['kind'] == kind), 'amount_cop');
  int spending(String id) => sumCop(
    monthly(period)
        .where((r) => r['kind'] == 'gasto' && r['category_id'] == id),
    'amount_cop',
  );
  int get liquid => this['accounts']
      .where((a) => !['Tarjeta', 'Inversión'].contains(a['kind']))
      .fold(0, (n, a) => n + balance(a, ledger));
  int get worth =>
      this['accounts'].fold<int>(0, (n, a) => n + balance(a, ledger)) -
      sumCop(this['debts']) +
      this['ious'].fold<int>(
        0,
        (n, r) => n + (r['kind'] == 'Cobrar' ? 1 : -1) * (r['amount'] as int),
      );
  int get forecast =>
      liquid -
      [
        ...this['recurring_payments'],
        ...this['debts'],
      ].fold<int>(0, (n, r) => n + projectionCost(r, today));
  List<RowData> get budgets =>
      this['budgets'].where((r) => r['period'].startsWith(period)).toList();
  List<RowData> get upcoming => this['recurring_payments']
      .where(
        (r) => parseDate(r['due']).difference(today).inDays <= r['notice_days'],
      )
      .toList();
}
