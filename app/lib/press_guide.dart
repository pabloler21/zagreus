import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'style.dart';

/// A short, silent demonstration. No camera or model runs on the home screen.
class PressGuide extends StatefulWidget {
  const PressGuide({super.key});
  @override
  State<PressGuide> createState() => _PressGuideState();
}

class _PressGuideState extends State<PressGuide>
    with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4400),
  );
  bool? reduced;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled == reduced) return;
    reduced = disabled;
    if (disabled) {
      motion.value = 0;
    } else {
      motion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Semantics(
      label: 'Ejemplo de press de hombros de frente',
      image: true,
      child: CustomPaint(
        painter: _Press(motion),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

class _Press extends CustomPainter {
  final Animation<double> motion;
  _Press(this.motion) : super(repaint: motion);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final stroke = Paint()
      ..color = muted
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    for (final x in [-1, 1]) {
      for (final y in [-1, 1]) {
        final corner =
            center + Offset(x * (center.dx - 1), y * (center.dy - 1));
        canvas.drawPath(
          Path()
            ..moveTo(corner.dx - 18 * x, corner.dy)
            ..lineTo(corner.dx, corner.dy)
            ..lineTo(corner.dx, corner.dy - 18 * y),
          stroke,
        );
      }
    }
    canvas.translate(center.dx, center.dy);
    final scale = math.min(size.width / 310, size.height / 236);
    canvas.scale(scale);
    final fill = Paint();
    final t = (1 - math.cos(4 * math.pi * motion.value)) / 2;
    final light = Paint()..color = ink;
    final bone = Paint()
      ..strokeWidth = 1.6
      ..color = ink;
    // A fading field of squares echoes the brand's halftone.
    for (int row = -16; row <= 16; row++) {
      for (int col = -20; col <= 20; col++) {
        final d = 1 - (col * col / 420 + row * row / 265);
        if (d > 0) {
          final dot = 2.8 * d;
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(col * 7.0, row * 7.0),
              width: dot,
              height: dot,
            ),
            fill..color = line,
          );
        }
      }
    }
    // Solve a front view with constant bone lengths throughout the lift.
    final shoulder = Offset(38, 15 - 5 * t);
    final wrist = Offset(93 - 51 * t, -39 - 60 * t);
    final axis = wrist - shoulder;
    final mid = (wrist + shoulder) / 2;
    final elbow =
        mid +
        Offset(-axis.dy, axis.dx) /
            axis.distance *
            math.sqrt(56 * 56 - axis.distanceSquared / 4);
    final body = Path()
      ..moveTo(-27, 102)
      ..lineTo(-34, 63)
      ..lineTo(-48, 25)
      ..quadraticBezierTo(-50, 9, -34, 5)
      ..lineTo(-13, -3)
      ..lineTo(-10, -19)
      ..lineTo(10, -19)
      ..lineTo(13, -3)
      ..lineTo(34, 5)
      ..quadraticBezierTo(50, 9, 48, 25)
      ..lineTo(34, 63)
      ..lineTo(27, 102)
      ..close();
    canvas.drawPath(body, fill..color = surface);
    canvas.drawPath(
      body,
      stroke
        ..color = muted
        ..strokeWidth = 1.2,
    );
    final face = Path()
      ..moveTo(-19, -37)
      ..cubicTo(-21, -70, 21, -70, 19, -37)
      ..lineTo(15, -20)
      ..quadraticBezierTo(0, 2, -15, -20)
      ..close();
    canvas.drawPath(face, fill..color = surface);
    canvas.drawPath(face, stroke);
    canvas.drawLine(Offset(-shoulder.dx, shoulder.dy), shoulder, bone);
    for (final direction in [-1.0, 1.0]) {
      canvas.save();
      canvas.scale(direction, 1);
      final hip = const Offset(24, 94);
      canvas.drawLine(shoulder, hip, bone..strokeWidth = 1.6);
      canvas.drawLine(hip, const Offset(0, 94), bone);
      for (final (a, b) in [(shoulder, elbow), (elbow, wrist)]) {
        canvas.drawLine(
          a,
          b,
          stroke
            ..color = line
            ..strokeWidth = 23
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(a, b, bone..strokeWidth = 2.2);
      }
      for (final p in [hip, shoulder, elbow, wrist]) {
        canvas.drawRect(Rect.fromCenter(center: p, width: 7, height: 7), light);
      }
      canvas.translate(wrist.dx, wrist.dy - 4);
      canvas.drawLine(
        const Offset(-24, 0),
        const Offset(24, 0),
        bone..strokeWidth = 3,
      );
      for (final offset in [-1.0, 1.0]) {
        for (final (dx, h) in [(14, 24.0), (22, 16.0)]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(offset * dx, 0),
                width: 6,
                height: h,
              ),
              const Radius.circular(1.5),
            ),
            light,
          );
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Press old) => motion != old.motion;
}
