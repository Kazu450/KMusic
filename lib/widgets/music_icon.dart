import 'package:flutter/material.dart';

enum MusicSymbol { home, search, library, rewind }

class MusicIcon extends StatelessWidget {
  const MusicIcon(this.symbol, {super.key, this.selected = false, this.color});
  final MusicSymbol symbol;
  final bool selected;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return SizedBox.square(
      dimension: theme.size ?? 24,
      child: CustomPaint(
        painter: _MusicPainter(
          symbol,
          selected,
          color ?? theme.color ?? Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _MusicPainter extends CustomPainter {
  const _MusicPainter(this.symbol, this.selected, this.color);
  final MusicSymbol symbol;
  final bool selected;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = selected ? 2.35 : 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final solid = Paint()..color = color;
    switch (symbol) {
      case MusicSymbol.home:
        final house = Path()
          ..moveTo(2.5, 10.7)
          ..quadraticBezierTo(2.5, 9.3, 3.7, 8.3)
          ..lineTo(10.2, 3.1)
          ..quadraticBezierTo(12, 1.6, 13.8, 3.1)
          ..lineTo(20.3, 8.3)
          ..quadraticBezierTo(21.5, 9.3, 21.5, 10.7)
          ..lineTo(21.5, 18)
          ..quadraticBezierTo(21.5, 21.5, 18, 21.5)
          ..lineTo(6, 21.5)
          ..quadraticBezierTo(2.5, 21.5, 2.5, 18)
          ..close();
        final play = Path()
          ..moveTo(9.8, 9.2)
          ..lineTo(16.1, 13.2)
          ..lineTo(9.8, 17.2)
          ..close();
        if (selected) {
          house
            ..fillType = PathFillType.evenOdd
            ..addPath(play, Offset.zero);
          canvas.drawPath(house, solid);
        } else {
          canvas.drawPath(house, line);
          canvas.drawPath(play, solid);
        }
      case MusicSymbol.search:
        canvas.drawCircle(const Offset(10.4, 10.4), 8.2, line);
        canvas.drawLine(
          const Offset(16.4, 16.4),
          const Offset(21.7, 21.7),
          line,
        );
        line.strokeWidth = selected ? 2.2 : 1.7;
        for (final (x, h) in const [(7.1, 1.4), (10.4, 3.7), (13.7, 2.1)]) {
          canvas.drawLine(Offset(x, 10.4 - h), Offset(x, 10.4 + h), line);
        }
      case MusicSymbol.library:
        canvas.drawLine(const Offset(2, 4), const Offset(2, 20), line);
        canvas.drawLine(const Offset(5.6, 4), const Offset(5.6, 20), line);
        final sleeve = Path()
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTRB(9, 3, 22, 21),
              const Radius.circular(2.4),
            ),
          );
        const center = Offset(15.5, 12);
        if (selected) {
          sleeve
            ..fillType = PathFillType.evenOdd
            ..addOval(Rect.fromCircle(center: center, radius: 4.6));
          canvas.drawPath(sleeve, solid);
          canvas.drawCircle(center, 1.45, solid);
        } else {
          canvas.drawPath(sleeve, line);
          canvas.drawCircle(center, 3.6, line);
        }
      case MusicSymbol.rewind:
        canvas.drawArc(
          const Rect.fromLTWH(2.4, 2.4, 19.2, 19.2),
          2.95,
          -5.78,
          false,
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(2.4, 3.5)
            ..lineTo(2.4, 9)
            ..lineTo(7.9, 9),
          line,
        );
        for (final x in const [11.7, 17.2]) {
          canvas.drawPath(
            Path()
              ..moveTo(x, 8.8)
              ..lineTo(x - 5.3, 12.5)
              ..lineTo(x, 16.2)
              ..close(),
            solid,
          );
        }
    }
  }

  @override
  bool shouldRepaint(_MusicPainter old) =>
      old.symbol != symbol || old.selected != selected || old.color != color;
}
