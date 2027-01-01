import 'package:material_ui/material_ui.dart';

import 'style.dart';

// Adapted from https://github.com/tabler/tabler-icons/tree/main/icons/outline
// MIT License
//
// Copyright (c) 2020-2026 Paweł Kuna
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
enum Mark {
  camera,
  history,
  home,
  user,
  back,
  next,
  down,
  up,
  play,
  pause,
  adjustments,
}

class Glyph extends StatelessWidget {
  final Mark mark;
  final double size;
  const Glyph(this.mark, {this.size = 22, super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _GlyphPainter(mark, IconTheme.of(context).color ?? ink),
  );
}

class _GlyphPainter extends CustomPainter {
  final Mark mark;
  final Color color;
  _GlyphPainter(this.mark, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.8;
    final path = Path();
    switch (mark) {
      case Mark.camera:
        path
          ..moveTo(5, 7)
          ..lineTo(6, 7)
          ..quadraticBezierTo(8, 7, 8, 5)
          ..quadraticBezierTo(8, 4, 9, 4)
          ..lineTo(15, 4)
          ..quadraticBezierTo(16, 4, 16, 5)
          ..quadraticBezierTo(16, 7, 18, 7)
          ..lineTo(19, 7)
          ..quadraticBezierTo(21, 7, 21, 9)
          ..lineTo(21, 18)
          ..quadraticBezierTo(21, 20, 19, 20)
          ..lineTo(5, 20)
          ..quadraticBezierTo(3, 20, 3, 18)
          ..lineTo(3, 9)
          ..quadraticBezierTo(3, 7, 5, 7);
        canvas.drawCircle(const Offset(12, 13), 3, pen);
      case Mark.history:
        path
          ..moveTo(12, 7)
          ..lineTo(12, 12)
          ..lineTo(15, 15)
          ..moveTo(13, 20.94)
          ..relativeArcToPoint(
            const Offset(-4.087, -.49),
            radius: const Radius.circular(9),
            largeArc: true,
            clockwise: false,
          )
          ..moveTo(4, 21)
          ..lineTo(9, 21)
          ..lineTo(9, 16);
      case Mark.home:
        path
          ..moveTo(5, 12)
          ..lineTo(3, 12)
          ..lineTo(12, 3)
          ..lineTo(21, 12)
          ..lineTo(19, 12)
          ..moveTo(5, 12)
          ..lineTo(5, 19)
          ..quadraticBezierTo(5, 21, 7, 21)
          ..lineTo(17, 21)
          ..quadraticBezierTo(19, 21, 19, 19)
          ..lineTo(19, 12)
          ..moveTo(9, 21)
          ..lineTo(9, 15)
          ..quadraticBezierTo(9, 13, 11, 13)
          ..lineTo(13, 13)
          ..quadraticBezierTo(15, 13, 15, 15)
          ..lineTo(15, 21);
      case Mark.user:
        canvas.drawCircle(const Offset(12, 7), 4, pen);
        path
          ..moveTo(6, 21)
          ..lineTo(6, 19)
          ..quadraticBezierTo(6, 15, 10, 15)
          ..lineTo(14, 15)
          ..quadraticBezierTo(18, 15, 18, 19)
          ..lineTo(18, 21);
      case Mark.play:
        path
          ..moveTo(7, 4)
          ..lineTo(7, 20)
          ..lineTo(20, 12)
          ..close();
      case Mark.pause:
        for (final x in const [6.0, 14.0]) {
          path.addRRect(
            RRect.fromLTRBR(x, 5, x + 4, 19, const Radius.circular(1)),
          );
        }
      case Mark.adjustments:
        for (final p in const [Offset(14, 6), Offset(8, 12), Offset(17, 18)]) {
          canvas.drawCircle(p, 2, pen);
          path
            ..moveTo(4, p.dy)
            ..lineTo(p.dx - 2, p.dy)
            ..moveTo(p.dx + 2, p.dy)
            ..lineTo(20, p.dy);
        }
      case Mark.back:
        path
          ..moveTo(19, 12)
          ..lineTo(5, 12)
          ..lineTo(11, 6)
          ..moveTo(5, 12)
          ..lineTo(11, 18);
      case Mark.next:
        path
          ..moveTo(9, 6)
          ..lineTo(15, 12)
          ..lineTo(9, 18);
      case Mark.down:
        path
          ..moveTo(6, 9)
          ..lineTo(12, 15)
          ..lineTo(18, 9);
      case Mark.up:
        path
          ..moveTo(6, 15)
          ..lineTo(12, 9)
          ..lineTo(18, 15);
    }
    canvas.drawPath(path, pen);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.mark != mark || old.color != color;
}

/// The app bar's back button, without Material icons.
class Back extends StatelessWidget {
  const Back({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Volver',
    onPressed: () => Navigator.maybePop(context),
    icon: const Glyph(Mark.back),
  );
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key});

  @override
  Widget build(BuildContext context) => Text(
    'Zagreus',
    style: heading.copyWith(fontSize: 32, fontWeight: FontWeight.w500),
  );
}
