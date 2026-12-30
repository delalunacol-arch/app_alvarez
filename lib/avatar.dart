import 'package:material_ui/material_ui.dart';

/// Piel, peinado, color del pelo, expresión y fondo.
class FamilyAvatar extends StatelessWidget {
  const FamilyAvatar({super.key, this.code, this.size = 44});
  final String? code;
  final double size;
  static const standard = '12001';
  static String valid(String? value) =>
      RegExp(r'^[0-4]{5}$').hasMatch(value ?? '') ? value! : standard;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _Portrait(valid(code)));
}

class _Portrait extends CustomPainter {
  _Portrait(this.code);
  final String code;
  @override
  void paint(Canvas canvas, Size size) {
    final v = code.split('').map(int.parse).toList();
    final skin = const [
      0xffffdebc,
      0xfff6ba88,
      0xffdb8f55,
      0xffac623b,
      0xff75422e,
    ][v[0]];
    final hair = const [
      0xff30233c,
      0xff733c32,
      0xfff29f44,
      0xff8d55cd,
      0xffd83f78,
    ][v[2]];
    final bg = const [
      0xffffc7da,
      0xff9defd6,
      0xffffdc83,
      0xffc6beff,
      0xffa7daff,
    ][v[4]];
    final shirt = const [
      0xffc52863,
      0xff027d73,
      0xffe46229,
      0xff6442c0,
      0xff2867c9,
    ][v[4]];
    const ink = 0xff291d32;
    final paint = Paint()..strokeCap = StrokeCap.round;
    void oval(double x, double y, double w, double h, int color) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: w, height: h),
        paint
          ..style = PaintingStyle.fill
          ..color = Color(color),
      );
    }

    void arc(
      double x,
      double y,
      double width,
      double height,
      int color, [
      double stroke = 2.6,
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(x - width, y)
          ..quadraticBezierTo(x, y + height, x + width, y),
        paint
          ..color = Color(color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
    }

    canvas.save();
    canvas.scale(size.width / 100);
    canvas.clipPath(
      Path()..addOval(const Rect.fromLTWH(0, 0, 100, 100)),
      doAntiAlias: true,
    );
    oval(50, 50, 102, 102, bg);
    oval(45, 25, 93, 82, 0x36ffffff);
    final style = v[1];
    if (style == 3) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(16, 17, 68, 71),
          const Radius.circular(27),
        ),
        paint..color = Color(hair),
      );
    } else if (style == 4) {
      for (final x in [23.0, 77.0]) {
        oval(x, 22, 30, 29, hair);
      }
    }
    if (style != 0) oval(50, 43, 66, 64, hair);
    oval(50, 103, 69, 47, shirt);
    oval(50, 81, 21, 17, 0xafffffff);
    oval(50, 78, 16, 18, skin);
    for (final x in [21.0, 79.0]) {
      oval(x, 56, 13, 15, skin);
    }
    oval(50, 51, 58, 60, skin);
    if (style == 1 || style == 4) {
      oval(39, 29, 40, 20, hair);
      oval(65, 29, 26, 24, hair);
    } else if (style == 2) {
      for (final p in const [
        Offset(25, 35),
        Offset(34, 25),
        Offset(48, 22),
        Offset(62, 23),
        Offset(74, 32),
      ]) {
        oval(p.dx, p.dy, 23, 22, hair);
      }
    } else if (style == 3) {
      canvas.drawPath(
        Path()
          ..moveTo(19, 50)
          ..quadraticBezierTo(40, 45, 55, 29)
          ..quadraticBezierTo(64, 42, 80, 45)
          ..quadraticBezierTo(78, 14, 45, 15)
          ..quadraticBezierTo(18, 16, 19, 50),
        paint..color = Color(hair),
      );
    }
    if (style != 0) oval(37, 22, 12, 4, 0x37ffffff);
    for (final x in [38.0, 62.0]) {
      oval(x < 50 ? 32 : 68, 63, 10, 5, 0x70f56873);
      arc(x, 46, 4, -2, ink, 1.8);
      if (v[3] == 2 || (v[3] == 3 && x > 50)) {
        arc(x, 55, 4, -6, ink);
      } else {
        oval(x, 54, 6, 8, ink);
        oval(x - 1, 52, 2, 2, 0xffffffff);
      }
      if (v[3] == 1) {
        canvas.drawCircle(
          Offset(x, 54),
          10,
          paint
            ..color = const Color(ink)
            ..strokeWidth = 2.2
            ..style = PaintingStyle.stroke,
        );
      }
    }
    if (v[3] == 1) arc(50, 53, 2, -2, ink);
    if (v[3] == 4) {
      oval(50, 67, 8, 9, ink);
    } else {
      arc(50, 66, 5, 6, ink);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Portrait oldDelegate) => oldDelegate.code != code;
}

class AvatarPicker extends StatelessWidget {
  const AvatarPicker({super.key, required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    const labels = [
      'Piel',
      'Peinado',
      'Color del pelo',
      'Expresión',
      'Fondo y ropa',
    ];
    return Column(
      children: [
        FamilyAvatar(code: value, size: 92),
        for (var i = 0; i < 5; i++) ...[
          const SizedBox(height: 8),
          Text(labels[i], style: Theme.of(context).textTheme.labelLarge),
          Row(
            children: [
              for (var j = 0; j < 5; j++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final next = value.replaceRange(i, i + 1, '$j');
                      return Semantics(
                        selected: next == value,
                        button: true,
                        label: '${labels[i]} ${j + 1}',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(24),
                          onTap: () => onChanged(next),
                          child: Container(
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: next == value
                                  ? Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                      width: 2.5,
                                    )
                                  : null,
                            ),
                            child: FittedBox(
                              child: FamilyAvatar(code: next, size: 37),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
