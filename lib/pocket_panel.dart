import 'retro_sound.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'app/backend_status.dart';

class PocketPanel extends StatefulWidget {
  const PocketPanel({super.key, required this.client, required this.userId});

  final SupabaseClient client;
  final String userId;

  @override
  State<PocketPanel> createState() => _PocketPanelState();
}

class _PocketPanelState extends State<PocketPanel> {
  late Future<PostgrestList> _movements = _readMovements();

  Future<PostgrestList> _readMovements() async {
    return widget.client
        .from('personal_transactions')
        .select('id, kind, amount_cop, concept, transaction_date')
        .eq('user_id', widget.userId)
        .order('transaction_date')
        .order('created_at')
        .limit(50);
  }

  void _reload() {
    final updated = _readMovements();
    setState(() {
      _movements = updated;
    });
  }

  Future<void> _addMovement() async {
    final added = await showDialog<bool>(
      context: context,
      builder: (context) => _AddMovementDialog(client: widget.client),
    );
    if (added == true && mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Bolsillo personal',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            IconButton(
              tooltip: 'Actualizar bolsillo',
              onPressed: _reload,
              icon: const Icon(Icons.refresh_rounded),
            ),
            FutureBuilder(
              future: _movements,
              builder: (context, snapshot) => IconButton.filled(
                tooltip: 'Registrar movimiento',
                onPressed: snapshot.hasData ? _addMovement : null,
                icon: const Icon(Icons.add_rounded),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        FutureBuilder(
          future: _movements,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return ListTile(
                title: Text(
                  schemaUnavailable(snapshot.error)
                      ? 'El bolsillo estará disponible cuando se configure Supabase.'
                      : 'No se pudieron consultar tus movimientos.',
                ),
                trailing: TextButton(
                  onPressed: _reload,
                  child: const Text('Reintentar'),
                ),
              );
            }
            final movements = snapshot.data ?? [];
            if (movements.isEmpty) {
              return const Card(
                child: ListTile(
                  leading: Icon(Icons.account_balance_wallet_outlined),
                  title: Text('Registra tu primer ingreso o gasto.'),
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (movements.length == 50)
                  const Text('Últimos 50 movimientos'),
                for (final movement in movements)
                  ListTile(
                    leading: Icon(
                      movement['kind'] == 'ingreso'
                          ? Icons.south_west_rounded
                          : Icons.north_east_rounded,
                      color: movement['kind'] == 'ingreso'
                          ? const Color(0xff5e8c61)
                          : const Color(0xffc67d4b),
                    ),
                    title: Text(movement['concept'] as String),
                    subtitle: Text(
                      '${movement['kind'] == 'ingreso' ? 'Ingreso' : 'Gasto'} · '
                      '${(movement['transaction_date'] as String).split('-').reversed.join('/')}',
                    ),
                    trailing: Text(
                      'COP ${_formatCop(movement['amount_cop'] as int)}',
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

String _formatCop(int value) {
  return value.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
}

class _AddMovementDialog extends StatefulWidget {
  const _AddMovementDialog({required this.client});

  final SupabaseClient client;

  @override
  State<_AddMovementDialog> createState() => _AddMovementDialogState();
}

class _AddMovementDialogState extends State<_AddMovementDialog> {
  final _form = GlobalKey<FormState>();
  final _operationId = const Uuid().v4();
  String _kind = 'gasto';
  String _concept = '';
  int? _amount;
  bool _working = false;
  String? _error;

  Future<void> _save() async {
    if (_working || !_form.currentState!.validate()) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final saved = await widget.client
          .from('personal_transactions')
          .insert({
            'operation_id': _operationId,
            'kind': _kind,
            'concept': _concept,
            'amount_cop': _amount,
          })
          .select('id,operation_id')
          .single();
      retro.play(_kind == 'ingreso' ? 'coin_income' : 'expense_boop');
      if (saved['operation_id'] != _operationId) {
        throw StateError('No se confirmó el registro');
      }
      if (mounted) Navigator.pop(context, true);
    } on PostgrestException catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error.code == '23505'
            ? 'La operación ya existe. Cierra el formulario y actualiza el bolsillo.'
            : schemaUnavailable(error)
            ? 'Falta activar el bolsillo en Supabase.'
            : 'No se pudo guardar el movimiento. Revisa tus datos y tu sesión.',
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo guardar. Vuelve a intentar.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Registrar movimiento'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                decoration: const InputDecoration(labelText: 'Tipo'),
                initialValue: _kind,
                items: const [
                  DropdownMenuItem(value: 'ingreso', child: Text('Ingreso')),
                  DropdownMenuItem(value: 'gasto', child: Text('Gasto')),
                ],
                onChanged: _working ? null : (value) => _kind = value!,
              ),
              TextFormField(
                decoration: const InputDecoration(labelText: 'Concepto'),
                maxLength: 160,
                enabled: !_working,
                onChanged: (value) => _concept = value.trim(),
                validator: (_) =>
                    _concept.isEmpty ? 'Escribe un concepto.' : null,
              ),
              TextFormField(
                decoration: const InputDecoration(labelText: 'Monto en COP'),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                enabled: !_working,
                onChanged: (value) => _amount = int.tryParse(value),
                validator: (_) =>
                    (_amount ?? 0) < 1 || _amount! > 9007199254740991
                    ? 'Escribe un monto válido mayor que cero.'
                    : null,
              ),
              if (_error != null)
                Semantics(liveRegion: true, child: Text(_error!)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _working ? null : _save,
          child: Text(_working ? 'Guardando…' : 'Guardar'),
        ),
      ],
    );
  }
}
