import 'package:flutter/material.dart';

const appName = 'KMusic';

class AppWordmark extends StatelessWidget {
  const AppWordmark({
    super.key,
    this.style,
    this.prefix = '',
    this.suffix = '',
    this.maxLines,
    this.overflow,
  });
  final TextStyle? style;
  final String prefix, suffix;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final text = DefaultTextStyle.of(context).style.merge(style);
    final em = text.fontSize ?? 14;
    final ink = text.color ?? Theme.of(context).colorScheme.onSurface;
    return Semantics(
      label: '$prefix$appName$suffix',
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          children: [
            if (prefix.isNotEmpty) TextSpan(text: prefix),
            WidgetSpan(
              alignment: PlaceholderAlignment.aboveBaseline,
              baseline: TextBaseline.alphabetic,
              child: CustomPaint(
                size: Size(em * 1.05, em * .72),
                painter: _KMark(ink),
              ),
            ),
            const TextSpan(text: '\u2060Music'),
            if (suffix.isNotEmpty) TextSpan(text: suffix),
          ],
        ),
        style: style,
        maxLines: maxLines,
        overflow: overflow,
      ),
    );
  }
}

// Same paths as Android's ic_notification_kmusic. Align the K arms to
// the cap height and let the note descend just below the baseline.
class _KMark extends CustomPainter {
  const _KMark(this.color);
  final Color color;
  static final _path = Path()
    ..moveTo(7.1, 4.4)
    ..lineTo(10.6, 4.4)
    ..lineTo(10.6, 14.5)
    ..cubicTo(10.6, 17.4, 7.7, 20.2, 4.5, 20.2)
    ..cubicTo(2.6, 20.2, 1.7, 19.3, 1.7, 17.9)
    ..cubicTo(1.7, 15.6, 4.2, 13.3, 6.4, 13.3)
    ..cubicTo(6.7, 13.3, 6.9, 13.4, 7.1, 13.5)
    ..close()
    ..moveTo(11.8, 9.6)
    ..lineTo(17.3, 4.4)
    ..lineTo(22.2, 4.4)
    ..lineTo(15.2, 11.2)
    ..lineTo(22.3, 19)
    ..lineTo(17.5, 19)
    ..lineTo(11.8, 13.1)
    ..close();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.height / 14.6);
    canvas.translate(-1.7, -4.4);
    canvas.drawPath(_path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KMark old) => old.color != color;
}
