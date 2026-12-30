import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class Streak extends StatefulWidget {
  const Streak(this.client, {super.key});
  final SupabaseClient client;
  @override
  State<Streak> createState() => _StreakState();
}

class _StreakState extends State<Streak> {
  late final count = widget.client.rpc<int>('my_streak');
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: count,
    builder: (_, s) => s.data == null
        ? const SizedBox.shrink()
        : Chip(
            avatar: const Icon(
              Icons.local_fire_department,
              color: Color(0xffc67d4b),
              size: 18,
            ),
            label: Text("Racha · ${s.data} ${s.data == 1 ? 'día' : 'días'}"),
          ),
  );
}

class PixelMascot extends CustomPainter {
  const PixelMascot();
  @override
  void paint(Canvas c, Size size) {
    const pixels = [
      '   gg   gg   ',
      '   ggg ggg   ',
      '     ggg     ',
      '      g      ',
      '   ggggggg   ',
      '  gmmmmmmmg  ',
      ' gmmbmmmbmmg ',
      ' gmmpmmmpmmg ',
      ' gmmmbbbmmmg ',
      '  gmmmmmmmg  ',
      '   ggggggg   ',
      '  gg     gg  ',
    ];
    const colors = {
      'g': Color(0xff28583e),
      'm': Color(0xff99d882),
      'b': Color(0xff152f25),
      'p': Color(0xffed946a),
    };
    final step = size.width / 13;
    final brush = Paint()..isAntiAlias = false;
    for (var y = 0; y < pixels.length; y++) {
      for (var x = 0; x < pixels[y].length; x++) {
        final color = colors[pixels[y][x]];
        if (color != null) {
          c.drawRect(
            Rect.fromLTWH(step * x, step * y, step, step),
            brush..color = color,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(PixelMascot oldDelegate) => false;
}

class Tip extends StatelessWidget {
  const Tip(this.message, {super.key, this.onTap});
  final String message;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const CustomPaint(size: Size.square(43), painter: PixelMascot()),
    title: Text(message),
    onTap:
        onTap ??
        () => ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Registrar pequeños gastos también cuenta para tu racha.',
            ),
          ),
        ),
  );
}

void celebrate(BuildContext context, {bool goal = false}) {
  if (!context.mounted || MediaQuery.disableAnimationsOf(context)) return;
  late final OverlayEntry overlay;
  overlay = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 850),
          onEnd: () {
            if (overlay.mounted) overlay.remove();
          },
          builder: (_, t, _) => CustomPaint(painter: _Rain(t, goal)),
        ),
      ),
    ),
  );
  Overlay.of(context).insert(overlay);
}

class _Rain extends CustomPainter {
  const _Rain(this.progress, this.goal);
  final double progress;
  final bool goal;
  @override
  void paint(Canvas c, Size s) {
    final random = math.Random(98);
    final brush = Paint();
    for (var i = 0; i < 33; i++) {
      final x = random.nextDouble() * s.width,
          y = (progress * 1.4 - random.nextDouble() * .35) * s.height;
      brush.color =
          (goal
                  ? [
                      Colors.teal,
                      Colors.orange,
                      Colors.pink,
                      Colors.lightGreen,
                    ][i % 4]
                  : Colors.amber)
              .withValues(alpha: 1 - progress * progress);
      if (goal) {
        c.drawRect(Rect.fromLTWH(x, y, 6, 11), brush);
      } else {
        c.drawCircle(Offset(x, y), 7, brush);
        c.drawCircle(
          Offset(x, y),
          4,
          brush..color = Colors.yellow.withValues(alpha: 1 - progress),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Rain oldDelegate) => progress != oldDelegate.progress;
}
