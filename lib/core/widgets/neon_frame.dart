import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motion.dart';

/// A card edge that glows: a thin sweep of [colors] that slowly travels round
/// the border, with a soft blurred copy behind it as the glow. Under reduced
/// motion the sweep holds still. Lives in core because it is the one
/// deliberate gradient outside glass (design_guard scans feature code only).
class NeonFrame extends StatefulWidget {
  const NeonFrame({
    super.key,
    required this.child,
    required this.colors,
    required this.fill,
    this.radius = 28,
    this.stroke = 1.5,
    this.glow = 14,
    this.period = const Duration(seconds: 6),
  });

  final Widget child;
  final List<Color> colors;
  final Color fill;
  final double radius, stroke, glow;
  final Duration period;

  @override
  State<NeonFrame> createState() => _NeonFrameState();
}

class _NeonFrameState extends State<NeonFrame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: widget.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _NeonPainter(
          spin: _spin,
          colors: widget.colors,
          fill: widget.fill,
          radius: widget.radius,
          stroke: widget.stroke,
          glow: widget.glow,
        ),
        child: Padding(
          padding: EdgeInsets.all(widget.stroke),
          child: widget.child,
        ),
      ),
    );
  }
}

class _NeonPainter extends CustomPainter {
  _NeonPainter({
    required this.spin,
    required this.colors,
    required this.fill,
    required this.radius,
    required this.stroke,
    required this.glow,
  }) : super(repaint: spin);

  final Animation<double> spin;
  final List<Color> colors;
  final Color fill;
  final double radius, stroke, glow;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(stroke / 2),
      Radius.circular(radius),
    );
    final shader = SweepGradient(
      colors: [...colors, colors.first],
      transform: GradientRotation(spin.value * 2 * math.pi),
    ).createShader(rect);

    // Glow first, under the card.
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke * 3
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, glow / 2),
    );
    canvas.drawRRect(rrect, Paint()..color = fill);
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_NeonPainter old) =>
      old.fill != fill || old.colors != colors;
}
