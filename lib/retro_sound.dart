import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final retro = RetroSoundService();

class RetroSoundService extends ChangeNotifier {
  late final _fx = AudioPlayer(), _alarm = AudioPlayer();
  SharedPreferences? prefs;
  bool enabled = true, alarmsOnly = false;
  double volume = .45;
  ThemeMode theme = ThemeMode.system;
  void initialize(SharedPreferences values) {
    prefs = values;
    enabled = values.getBool('retro.enabled') ?? true;
    alarmsOnly = values.getBool('retro.only') ?? false;
    volume = values.getDouble('retro.volume') ?? .45;
    theme = ThemeMode.values.byName(values.getString('appearance') ?? 'system');
  }

  Future<void> configure({
    bool? sound,
    bool? only,
    double? level,
    ThemeMode? appearance,
  }) async {
    enabled = sound ?? enabled;
    alarmsOnly = only ?? alarmsOnly;
    volume = level ?? volume;
    theme = appearance ?? theme;
    notifyListeners();
    if (!enabled || volume == 0) {
      await stop();
      try {
        await _fx.stop();
      } catch (_) {}
    }
    if (prefs != null) {
      await prefs!.setBool('retro.enabled', enabled);
      await prefs!.setBool('retro.only', alarmsOnly);
      await prefs!.setDouble('retro.volume', volume);
      await prefs!.setString('appearance', theme.name);
    }
    try {
      await _alarm.setVolume(volume);
    } catch (_) {}
  }

  Future<void> play(String key, {bool loop = false}) async {
    final isAlarm = key.startsWith('alarm_');
    if (!enabled || volume == 0 || (!isAlarm && alarmsOnly)) return;
    final player = isAlarm ? _alarm : _fx;
    try {
      if (isAlarm || key == 'coin_income' || key == 'expense_boop') {
        unawaited(HapticFeedback.mediumImpact());
      }
      await player.setReleaseMode(loop ? ReleaseMode.loop : ReleaseMode.stop);
      await player.play(AssetSource('sounds/$key.wav'), volume: volume);
    } catch (_) {
      /* Audio availability depends on the browser's interaction policy. */
    }
  }

  Future<void> stop() async {
    try {
      await _alarm.stop();
    } catch (_) {}
  }
}

class SoundPanel extends StatelessWidget {
  const SoundPanel({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: retro,
    builder: (_, _) => Column(
      children: [
        SwitchListTile(
          title: const Text('Sonidos 8-bit'),
          value: retro.enabled,
          onChanged: (v) => retro.configure(sound: v),
        ),
        SwitchListTile(
          title: const Text('Solo alarmas'),
          value: retro.alarmsOnly,
          onChanged: (v) => retro.configure(only: v),
        ),
        ListTile(
          title: const Text('Volumen'),
          subtitle: Slider(
            value: retro.volume,
            onChanged: (v) => retro.configure(level: v),
          ),
        ),
        FilledButton.tonalIcon(
          onPressed: () =>
              retro.play(retro.alarmsOnly ? 'alarm_soft' : 'coin_income'),
          icon: const Icon(Icons.volume_up),
          label: const Text('Probar sonidos'),
        ),
        ListTile(
          title: const Text('Apariencia'),
          trailing: DropdownButton(
            value: retro.theme,
            items: const [
              DropdownMenuItem(value: ThemeMode.system, child: Text('Sistema')),
              DropdownMenuItem(value: ThemeMode.light, child: Text('Claro')),
              DropdownMenuItem(value: ThemeMode.dark, child: Text('Oscuro')),
            ],
            onChanged: (v) => retro.configure(appearance: v),
          ),
        ),
      ],
    ),
  );
}
