import 'package:flutter/material.dart';

/// Small campus skyline for the welcome screen, drawn in the active theme.
class CampusSkyline extends CustomPainter {
  const CampusSkyline(this.ink, this.paper);
  final Color ink, paper;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 280, size.height / 114);
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.65
      ..style = PaintingStyle.stroke
      ..color = ink;
    final fill = Paint();
    void line(double x, double y, double x2, double y2) =>
        canvas.drawLine(Offset(x, y), Offset(x2, y2), pen);
    void rect(double x, double y, double w, double h, double tint) {
      final box = Rect.fromLTWH(x, y, w, h);
      canvas.drawRect(box, fill..color = Color.lerp(paper, ink, tint)!);
      canvas.drawRect(box, pen);
    }

    canvas.drawCircle(
      const Offset(185, 48),
      29,
      fill..color = const Color(0xffffca63),
    );
    pen.color = ink.withValues(alpha: .36);
    for (final x in [35.0, 190.0]) {
      line(x, 40, x + 26, 40);
      line(x + 15, 34, x + 40, 34);
    }
    pen.color = ink;
    line(16, 101, 264, 101);
    line(96, 107, 184, 107);
    for (final x in [55.0, 168.0]) {
      rect(x, 64, 57, 37, .12);
      rect(x - 3, 60, 63, 5, .32);
      for (int j = 0; j < 4; j++) {
        final col = x + 8 + 13 * j;
        rect(col, 73, 4, 8, .65);
        rect(col, 88, 4, 8, .65);
      }
    }
    for (final x in [31.0, 47.0, 233.0, 249.0]) {
      final h = x == 47 || x == 233 ? 40.0 : 25.0;
      final oval = Rect.fromLTWH(x - 8, 94 - h, 16, h);
      canvas.drawOval(oval, fill..color = Color.lerp(paper, ink, .24)!);
      canvas.drawOval(oval, pen);
      line(x, 101, x, 87);
    }
    rect(112, 44, 56, 57, 0);
    rect(108, 42, 64, 6, .18);
    final roof = Path()
      ..moveTo(106, 42)
      ..lineTo(140, 23)
      ..lineTo(174, 42)
      ..close();
    canvas.drawPath(roof, fill..color = Color.lerp(paper, ink, .12)!);
    canvas.drawPath(roof, pen);
    line(140, 23, 140, 6);
    canvas.drawPath(
      Path()
        ..moveTo(140, 6)
        ..lineTo(156, 10)
        ..lineTo(140, 15)
        ..close(),
      fill..color = ink,
    );
    canvas.drawCircle(const Offset(140, 35), 3, pen);
    for (final x in [118.0, 126.0, 154.0, 162.0]) {
      line(x, 54, x, 95);
    }
    canvas.drawPath(
      Path()
        ..moveTo(133, 96)
        ..lineTo(133, 78)
        ..quadraticBezierTo(140, 64, 147, 78)
        ..lineTo(147, 96)
        ..close(),
      fill,
    );
    rect(109, 96, 62, 5, .32);
    for (final x in [73.0, 89.0, 233.0]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, 20)
          ..quadraticBezierTo(x + 3, 20, x + 5, 24)
          ..quadraticBezierTo(x + 7, 20, x + 11, 19),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(CampusSkyline old) => old.ink != ink || old.paper != paper;
}
