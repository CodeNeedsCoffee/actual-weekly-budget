import 'dart:math';

import 'package:flutter/material.dart';

import '../data/format.dart';
import '../data/models.dart';
import '../theme.dart';

/// Checking over the coming days: solid when pay arrives on time, dashed when it does not.
/// The bills under it carry the same numbers, so the chart only has to show the shape.
class PathChart extends StatelessWidget {
  const PathChart({super.key, required this.fc, required this.label});
  final Forecast fc;
  final String label;

  @override
  Widget build(BuildContext context) {
    final two = fc.path.any((d) => d.balanceWith != d.balanceWithout);
    final small = context.text.bodyMedium!.copyWith(fontSize: 14, color: context.scheme.onSurface);
    Widget key(String name, Color c, bool dashed) => Row(mainAxisSize: MainAxisSize.min, children: [
          CustomPaint(size: const Size(24, 3), painter: _KeyLine(c, dashed)),
          const SizedBox(width: 8),
          Flexible(child: Text(name, style: small)),
        ]);
    return Semantics(
      label: 'Chart of Checking over the next two weeks. $label',
      child: ExcludeSemantics(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (two)
            Wrap(spacing: 20, runSpacing: 4, children: [
              key('Paid on time', context.scheme.primary, false),
              key('Paid late', context.tones.careful, true),
            ]),
          const SizedBox(height: 6),
          SizedBox(
            height: 132 + MediaQuery.textScalerOf(context).scale(18),
            width: double.infinity,
            child: CustomPaint(
              painter: _PathPainter(
                fc: fc,
                two: two,
                good: context.scheme.primary,
                careful: context.tones.careful,
                line: context.scheme.outlineVariant,
                surface: context.scheme.surface,
                text: small,
                muted: small.copyWith(color: context.scheme.onSurfaceVariant),
                scaler: MediaQuery.textScalerOf(context),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

void _stroke(Canvas canvas, Path path, Color color, {required bool dashed}) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = dashed ? StrokeCap.butt : StrokeCap.round;
  if (!dashed) return canvas.drawPath(path, paint);
  for (final m in path.computeMetrics()) {
    for (var d = 0.0; d < m.length; d += 11) {
      canvas.drawPath(m.extractPath(d, min(d + 7, m.length)), paint);
    }
  }
}

class _KeyLine extends CustomPainter {
  _KeyLine(this.color, this.dashed);
  final Color color;
  final bool dashed;
  @override
  void paint(Canvas canvas, Size size) =>
      _stroke(canvas, Path()..moveTo(0, size.height / 2)..lineTo(size.width, size.height / 2), color, dashed: dashed);
  @override
  bool shouldRepaint(_KeyLine old) => old.color != color;
}

class _PathPainter extends CustomPainter {
  _PathPainter({required this.fc, required this.two, required this.good, required this.careful, required this.line, required this.surface, required this.text, required this.muted, required this.scaler});
  final Forecast fc;
  final bool two;
  final Color good, careful, line, surface;
  final TextStyle text, muted;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    if (fc.path.length < 2) return;
    final values = [0, fc.buffer, for (final d in fc.path) ...[d.balanceWith, d.balanceWithout]];
    final top = values.reduce(max).toDouble(), bottom = values.reduce(min).toDouble();
    TextPainter words(String s, TextStyle style) =>
        TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout(maxWidth: size.width);
    final from = words('Today', muted);
    final plotTop = 8.0, plotBottom = size.height - from.height - 8;
    double x(int i) => 7 + i / (fc.path.length - 1) * (size.width - 14);
    double y(num v) => plotBottom - (v - bottom) / max(1, top - bottom) * (plotBottom - plotTop);

    canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)), Paint()..color = line..strokeWidth = 1);
    // Money moves on a day and then stays there, so the line steps rather than slopes.
    Path steps(int Function(ForecastDay) v) {
      final p = Path()..moveTo(x(0), y(v(fc.path[0])));
      for (var i = 1; i < fc.path.length; i++) {
        p
          ..lineTo(x(i), y(v(fc.path[i - 1])))
          ..lineTo(x(i), y(v(fc.path[i])));
      }
      return p;
    }

    if (two) _stroke(canvas, steps((d) => d.balanceWithout), careful, dashed: true);
    _stroke(canvas, steps((d) => d.balanceWith), good, dashed: false);

    // The lowest point is the one number worth reading off the chart.
    final low = max(0, fc.path.indexWhere((d) => d.balanceWithout == fc.lowAmount));
    final dot = Offset(x(low), y(fc.lowAmount));
    canvas
      ..drawCircle(dot, 8, Paint()..color = surface)
      ..drawCircle(dot, 6, Paint()..color = two ? careful : good);
    final amount = words(fc.lowAmount < 0 ? '-${dollarsUp(fc.lowAmount)}' : dollars(fc.lowAmount), text.copyWith(fontWeight: FontWeight.w700));
    final left = dot.dx - amount.width - 12 >= 0 ? dot.dx - amount.width - 12 : dot.dx + 12;
    final box = Offset(left, (dot.dy - amount.height / 2).clamp(0, plotBottom - amount.height + 4).toDouble());
    canvas.drawRRect(RRect.fromRectAndRadius(box & amount.size, const Radius.circular(4)).inflate(2), Paint()..color = surface.withValues(alpha: .85));
    amount.paint(canvas, box);

    from.paint(canvas, Offset(0, size.height - from.height));
    final end = words(monthDay(DateTime.parse(fc.path.last.date)), muted);
    end.paint(canvas, Offset(size.width - end.width, size.height - end.height));
    if (low > 0) {
      final day = words(monthDay(DateTime.parse(fc.path[low].date)), muted);
      final dx = (dot.dx - day.width / 2).clamp(0, size.width - day.width).toDouble();
      if (dx > from.width + 8 && dx + day.width < size.width - end.width - 8) day.paint(canvas, Offset(dx, size.height - day.height));
    }
  }

  @override
  bool shouldRepaint(_PathPainter old) => old.fc != fc || old.good != good || old.scaler != scaler;
}
