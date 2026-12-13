import 'dart:ui' as ui;

import 'package:flutter/material.dart';

enum QuickActionKind { addCustomer, addDebt, addAmount, scanCustomerCode }

/// Small layered vector artwork. No bitmap fetch, model, or animation is
/// needed; the bevels and highlights are painted once at logical icon size.
class QuickActionSculpture extends StatelessWidget {
  const QuickActionSculpture({
    super.key,
    required this.action,
    required this.highlight,
    required this.depth,
  });

  final QuickActionKind action;
  final Color highlight;
  final Color depth;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: 34,
          child: CustomPaint(
            painter: _SculpturePainter(action, highlight, depth),
          ),
        ),
      );
}

class _SculpturePainter extends CustomPainter {
  const _SculpturePainter(this.action, this.highlight, this.depth);
  final QuickActionKind action;
  final Color highlight;
  final Color depth;

  static const enamel = Color(0xFFF7FCFF);
  static const enamelEdge = Color(0xFFB7CCE8);

  void _volume(Canvas c, Path shape, Color top, Color bottom) {
    final bounds = shape.getBounds();
    c.drawPath(
      shape.shift(const Offset(0, 1.7)),
      Paint()
        ..color = depth.withValues(alpha: .34)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.35),
    );
    c.drawPath(
      shape,
      Paint()
        ..shader = ui.Gradient.linear(
          bounds.topLeft,
          bounds.bottomRight,
          [Color.lerp(top, Colors.white, .19)!, top, bottom],
          const [0, .34, 1],
        ),
    );
    c.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .55
        ..color = Colors.white.withValues(alpha: .42),
    );
  }

  Path _round(double x, double y, double w, double h, double r) =>
      Path()..addRRect(RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r)));

  Path _disk(double x, double y, double radius) =>
      Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: radius));

  Paint _line(Color color, [double width = 1.6]) => Paint()
    ..color = color
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = width
    ..style = PaintingStyle.stroke;

  void _plus(Canvas c, Offset center) {
    _volume(c, _disk(center.dx, center.dy, 6.0), highlight, depth);
    c.drawLine(center.translate(-2.4, 0), center.translate(2.4, 0),
        _line(Colors.white, 1.7));
    c.drawLine(center.translate(0, -2.4), center.translate(0, 2.4),
        _line(Colors.white, 1.7));
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 36, size.height / 36);
    switch (action) {
      case QuickActionKind.addCustomer:
        _volume(
          canvas,
          Path()
            ..moveTo(3, 27)
            ..cubicTo(3, 18, 6, 15, 14, 15)
            ..cubicTo(21, 15, 24, 20, 24, 27)
            ..cubicTo(24, 32, 3, 32, 3, 27)
            ..close(),
          highlight,
          depth,
        );
        _volume(canvas, _disk(13.5, 10, 6.3), enamel, enamelEdge);
        _plus(canvas, const Offset(27, 25));
      case QuickActionKind.scanCustomerCode:
        _volume(canvas, _round(6, 7, 24, 22, 4), enamel, enamelEdge);
        final frame = Path()
          ..moveTo(3, 12)
          ..lineTo(3, 7)
          ..quadraticBezierTo(3, 4, 6, 4)
          ..lineTo(12, 4)
          ..moveTo(24, 4)
          ..lineTo(30, 4)
          ..quadraticBezierTo(33, 4, 33, 7)
          ..lineTo(33, 12)
          ..moveTo(3, 24)
          ..lineTo(3, 29)
          ..quadraticBezierTo(3, 32, 6, 32)
          ..lineTo(12, 32)
          ..moveTo(24, 32)
          ..lineTo(30, 32)
          ..quadraticBezierTo(33, 32, 33, 29)
          ..lineTo(33, 24);
        canvas.drawPath(frame.shift(const Offset(0, 1.3)), _line(depth, 2.6));
        canvas.drawPath(frame, _line(highlight, 2.55));
        for (final (x, width) in [
          (10.0, 1.6),
          (14.0, 2.6),
          (18.0, 1.4),
          (22.0, 2.4),
          (26.0, 1.4)
        ]) {
          canvas.drawLine(Offset(x, 12), Offset(x, 24), _line(depth, width));
        }
      case QuickActionKind.addDebt:
        _volume(
          canvas,
          Path()
            ..moveTo(8, 4)
            ..lineTo(25, 4)
            ..quadraticBezierTo(28, 4, 28, 9)
            ..lineTo(24, 9)
            ..lineTo(24, 32)
            ..lineTo(20, 29)
            ..lineTo(16, 32)
            ..lineTo(12, 29)
            ..lineTo(7, 32)
            ..lineTo(7, 8)
            ..quadraticBezierTo(7, 4, 8, 4)
            ..close(),
          enamel,
          enamelEdge,
        );
        for (final y in [11.0, 16.0, 21.0]) {
          canvas.drawLine(Offset(11, y), Offset(19, y), _line(depth));
        }
        _plus(canvas, const Offset(27, 26));
      case QuickActionKind.addAmount:
        _volume(canvas, _round(7, 15, 21, 10, 3), enamel, enamelEdge);
        _volume(canvas, _round(4, 18, 26, 13, 4), highlight, depth);
        _volume(canvas, _round(20, 21, 12, 7, 2.6), enamel, enamelEdge);
        canvas.drawCircle(const Offset(24, 24.5), 1.25, Paint()..color = depth);
        final arrow = Path()
          ..moveTo(15, 3)
          ..lineTo(20, 3)
          ..lineTo(20, 10)
          ..lineTo(24, 10)
          ..lineTo(17.5, 16)
          ..lineTo(11, 10)
          ..lineTo(15, 10)
          ..close();
        _volume(canvas, arrow, highlight, depth);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SculpturePainter oldDelegate) =>
      action != oldDelegate.action ||
      highlight != oldDelegate.highlight ||
      depth != oldDelegate.depth;
}
