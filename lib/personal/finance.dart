import 'dart:math' as math;

import 'package:csv/csv.dart';

import '../workspace/forms.dart';

DateTime bogotaToday() {
  final now = DateTime.now().toUtc().subtract(const Duration(hours: 5));
  return DateTime(now.year, now.month, now.day);
}

DateTime parseDate(String value) {
  final p = value.trim().split(RegExp('[-/]'));
  if (p.length != 3) {
    throw const FormatException('Fecha inválida. Usa AAAA-MM-DD o DD/MM/AAAA.');
  }
  final parts = (p.first.length == 4 ? p : p.reversed).map(int.parse).toList();
  final date = DateTime(parts[0], parts[1], parts[2]);
  if (date.year < 1900 ||
      date.year > 2200 ||
      date.month != parts[1] ||
      date.day != parts[2]) {
    throw const FormatException('Fecha fuera del calendario.');
  }
  return date;
}

int sumCop(Iterable<RowData> data, [String key = 'amount']) =>
    data.fold<int>(0, (total, r) => total + (r[key] as int));
int balance(RowData account, Iterable<RowData> ledger) {
  var result = account['opening'] as int;
  for (final r in ledger) {
    final value = r['amount_cop'] as int;
    if (account['id'] == r['account_id']) {
      result += r['kind'] == 'ingreso' ? value : -value;
    }
    if (account['id'] == r['destination_account_id']) result += value;
  }
  return result;
}

int monthlyNeed(RowData goal, DateTime today) {
  final due = parseDate(goal['due']);
  final months = math.max(
    1,
    (due.year - today.year) * 12 + due.month - today.month + 1,
  );
  return math.max(0, ((goal['amount'] - goal['saved']) / months).ceil() as int);
}

int projectionCost(RowData row, DateTime today) {
  var due = parseDate(row['due']);
  final end = DateTime(today.year, today.month + 1);
  if (!due.isBefore(end)) return 0;
  if (row.containsKey('installment')) {
    return math.min<int>(row['amount'], row['installment']);
  }
  var times = 0;
  while (due.isBefore(end)) {
    times++;
    due = switch (row['frequency']) {
      'Semanal' => due.add(const Duration(days: 7)),
      'Quincenal' => due.add(const Duration(days: 15)),
      'Anual' => DateTime(
        due.year + 1,
        due.month,
        math.min(due.day, DateTime(due.year + 1, due.month + 1, 0).day),
      ),
      _ => DateTime(
        due.year,
        due.month + 1,
        math.min(due.day, DateTime(due.year, due.month + 2, 0).day),
      ),
    };
  }
  return times * (row['amount'] as int);
}

({int months, int interest})? amortize(RowData debt, int extra) {
  final rate = (debt['rate'] as num) / 100;
  final monthly = debt['rate_kind'] == 'E.A.'
      ? math.pow(1 + rate, 1 / 12) - 1
      : rate;
  var remaining = (debt['amount'] as int) - extra;
  var interest = 0, months = 0;
  while (remaining > 0 && months < 1200) {
    final fee = (remaining * monthly).round();
    final principal = (debt['installment'] as int) - fee;
    if (principal <= 0) return null;
    interest += fee;
    months++;
    remaining -= principal;
  }
  return remaining <= 0 ? (months: months, interest: interest) : null;
}

Map<String, int> distribute(int amount, String mode, String input) {
  final entries = <String, int>{};
  for (final raw in input.split(',')) {
    final parts = raw.trim().split('=');
    final name = parts.first.trim();
    final value = mode == 'Iguales' ? 1 : int.tryParse(parts.last.trim());
    if (name.isEmpty ||
        entries.containsKey(name) ||
        value == null ||
        value < 0) {
      throw const FormatException(
        'Revisa los nombres y las cantidades del reparto.',
      );
    }
    entries[name] = value;
  }
  final total = entries.values.fold<int>(0, (a, b) => a + b);
  if (entries.length < 2 ||
      total == 0 ||
      (mode == 'Porcentaje' && total != 100) ||
      (mode == 'Exacto' && total != amount)) {
    throw const FormatException(
      'Usa al menos dos personas y completa el total o el 100 %.',
    );
  }
  var left = amount;
  for (final key in entries.keys) {
    final part =
        BigInt.from(amount) * BigInt.from(entries[key]!) ~/ BigInt.from(total);
    entries[key] = part.toInt();
    left -= part.toInt();
  }
  for (final key in entries.keys.take(left)) {
    entries[key] = entries[key]! + 1;
  }
  return entries;
}

List<({String from, String to, int amount})> simplify(
  List<RowData> expenses,
  List<RowData> shares,
) {
  final net = <String, int>{};
  for (final s in shares.where((s) => s['paid'] == false)) {
    final payer = expenses
        .where((e) => e['id'] == s['expense_id'])
        .firstOrNull?['payer'];
    if (payer == null) continue;
    final amount = s['amount'] as int;
    net[payer] = (net[payer] ?? 0) + amount;
    net[s['person']] = (net[s['person']] ?? 0) - amount;
  }
  final result = <({String from, String to, int amount})>[];
  for (final from in net.keys.where((k) => net[k]! < 0)) {
    for (final to in net.keys.where((k) => net[k]! > 0)) {
      final amount = math.min(-net[from]!, net[to]!);
      result.add((from: from, to: to, amount: amount));
      net[from] = net[from]! + amount;
      net[to] = net[to]! - amount;
      if (net[from] == 0) break;
    }
  }
  return result;
}

List<List<String>> csvRows(String input) {
  final text = input.trim().replaceFirst('\uFEFF', '');
  if (text.isEmpty) {
    throw const FormatException('Selecciona o pega un extracto.');
  }
  final rows =
      Csv(fieldDelimiter: text.split('\n').first.contains(';') ? ';' : ',')
          .decode(text)
          .map((r) => r.map((v) => v.toString().trim()).toList())
          .toList();
  if (rows.length < 2 || rows.first.length < 3) {
    throw const FormatException(
      'Incluye encabezados y al menos una fila con fecha, concepto y monto.',
    );
  }
  return rows;
}

int parseCop(String raw) {
  var n = raw.trim().replaceAll(RegExp(r'COP|\s|\$'), '');
  if (RegExp(r'^[+-]?\d{1,3}([.,]\d{3})+([.,]00)?$').hasMatch(n)) {
    n = n.replaceFirst(RegExp(r'[.,]00$'), '').replaceAll(RegExp('[.,]'), '');
  } else {
    n = n.replaceFirst(RegExp(r'[.,]00$'), '');
  }
  final value = int.tryParse(n);
  if (value == null || value == 0 || value.abs() > 9007199254740991) {
    throw const FormatException('Usa montos en COP enteros distintos de cero.');
  }
  return value;
}

String fingerprint(RowData r) => [
  r['account_id'],
  r['transaction_date'],
  r['concept'].toString().trim().toLowerCase(),
  r['kind'],
  r['amount_cop'],
].join('|');
