import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart' show EvaSwitchFx;
import '../theme/motion.dart' show AppMotion;

/// Duration of each premium page-switch effect.
Duration evaSwitchFxDuration(EvaSwitchFx fx) => switch (fx) {
  EvaSwitchFx.depth => const Duration(milliseconds: 460),
  EvaSwitchFx.sharedAxis => const Duration(milliseconds: 420),
  EvaSwitchFx.atField => const Duration(milliseconds: 460),
  EvaSwitchFx.glitch => const Duration(milliseconds: 280),
  EvaSwitchFx.none => const Duration(milliseconds: 1),
};

/// Applies [fx] to [child] at progress [t] (0 → 1).
Widget evaApplySwitchFx(
  EvaSwitchFx fx,
  double t,
  Widget child, {
  Color accent = const Color(0xFFCB190F),
  bool leaving = false,
  bool allowBlur = true,
}) {
  final raw = t.clamp(0.0, 1.0);
  if (fx == EvaSwitchFx.none) return child;
  final e = AppMotion.glide.transform(raw);
  return switch (fx) {
    EvaSwitchFx.depth => _evaDepthFx(e, child, leaving: leaving, allowBlur: allowBlur),
    EvaSwitchFx.sharedAxis => _evaSharedAxisFx(e, child, leaving: leaving),
    EvaSwitchFx.atField => _evaAtFieldFx(raw, child, accent: accent, leaving: leaving),
    EvaSwitchFx.glitch => leaving
        ? Opacity(opacity: raw, child: child)
        : _EvaGlitchFx(t: raw, accent: accent, child: child),
    EvaSwitchFx.none => child,
  };
}

/// 景深推进：旧页轻微后退淡出，新页由近及远落位（缩放 + 位移 + 可选景深虚化）。
Widget _evaDepthFx(double e, Widget child, {required bool leaving, required bool allowBlur}) {
  final double scale;
  final double dy;
  final double opacity;
  if (leaving) {
    scale = 0.94 + 0.06 * e;
    dy = 10 * (1 - e);
    opacity = e;
  } else {
    scale = 1 + 0.055 * (1 - e);
    dy = -12 * (1 - e);
    opacity = e;
  }
  Widget out = Transform.translate(
    offset: Offset(0, dy),
    child: Transform.scale(scale: scale, child: child),
  );
  if (opacity < 0.999) out = Opacity(opacity: opacity.clamp(0.0, 1.0), child: out);
  if (allowBlur) {
    final sigma = (leaving ? 4.0 : 6.0) * (1 - e);
    if (sigma > 0.25) {
      out = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: out,
      );
    }
  }
  return out;
}

/// 同轴滑移：Material 3 风格共享轴 X 转场，旧页左移淡出、新页右移淡入。
Widget _evaSharedAxisFx(double e, Widget child, {required bool leaving}) {
  if (leaving) {
    return Opacity(
      opacity: e,
      child: FractionalTranslation(translation: Offset(-0.12 * (1 - e), 0), child: child),
    );
  }
  return Opacity(
    opacity: e,
    child: FractionalTranslation(translation: Offset(0.16 * (1 - e), 0), child: child),
  );
}

/// AT 力场展开：新页面从屏幕中心以圆形力场扩散揭示，边缘带一圈高光。
Widget _evaAtFieldFx(double t, Widget child, {required Color accent, required bool leaving}) {
  if (leaving) {
    return Opacity(
      opacity: (1 - t).clamp(0.0, 1.0),
      child: Transform.scale(scale: 0.97 + 0.03 * t, child: child),
    );
  }
  if (t >= 0.999) return child;
  return Stack(
    fit: StackFit.passthrough,
    children: [
      ClipPath(clipper: _EvaBloomClipper(t), child: child),
      Positioned.fill(
        child: IgnorePointer(child: CustomPaint(painter: _EvaBloomRingPainter(t: t, accent: accent))),
      ),
    ],
  );
}

class _EvaBloomClipper extends CustomClipper<Path> {
  const _EvaBloomClipper(this.t);

  final double t;

  static double _radius(Size size, double t) {
    final maxR = math.sqrt(size.width * size.width + size.height * size.height) / 2;
    return maxR * 1.04 * Curves.easeInOutCubic.transform(t.clamp(0.0, 1.0));
  }

  @override
  Path getClip(Size size) {
    if (t >= 0.999) return Path()..addRect(Offset.zero & size);
    return Path()..addOval(Rect.fromCircle(center: size.center(Offset.zero), radius: _radius(size, t)));
  }

  @override
  bool shouldReclip(covariant _EvaBloomClipper oldClipper) => oldClipper.t != t;
}

class _EvaBloomRingPainter extends CustomPainter {
  const _EvaBloomRingPainter({required this.t, required this.accent});

  final double t;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (t >= 0.999 || t <= 0.001) return;
    final r = _EvaBloomClipper._radius(size, t);
    final fade = (1 - t).clamp(0.0, 1.0);
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = accent.withValues(alpha: 0.65 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = Colors.white.withValues(alpha: 0.65 * fade),
    );
  }

  @override
  bool shouldRepaint(covariant _EvaBloomRingPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.accent != accent;
}

/// Transition builder for [AnimatedSwitcher] / [PageRouteBuilder].
Widget evaBuildSwitchFx(
  BuildContext context,
  EvaSwitchFx fx,
  Widget child,
  Animation<double> animation, {
  Color accent = const Color(0xFFCB190F),
}) {
  if (fx == EvaSwitchFx.none) return child;
  final allowBlur = AppMotion.progressiveBlur(context);
  return AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, c) {
      final leaving = animation.status == AnimationStatus.reverse;
      return evaApplySwitchFx(fx, animation.value, c!, accent: accent, leaving: leaving, allowBlur: allowBlur);
    },
  );
}

/// A page route whose enter/exit uses the selected EVA switch effect.
PageRoute<void> evaSwitchFxRoute({
  required EvaSwitchFx fx,
  required WidgetBuilder builder,
  Color accent = const Color(0xFFCB190F),
}) {
  final d = evaSwitchFxDuration(fx);
  return PageRouteBuilder<void>(
    transitionDuration: d,
    reverseTransitionDuration: d,
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) =>
        evaBuildSwitchFx(context, fx, child, animation, accent: accent),
  );
}

/// Replays the switch effect whenever [active] turns true (used for tab pages
/// kept alive by an [IndexedStack]).
class EvaSwitchFxReveal extends StatefulWidget {
  const EvaSwitchFxReveal({
    super.key,
    required this.fx,
    required this.active,
    required this.child,
    this.accent = const Color(0xFFCB190F),
  });

  final EvaSwitchFx fx;
  final bool active;
  final Widget child;
  final Color accent;

  @override
  State<EvaSwitchFxReveal> createState() => _EvaSwitchFxRevealState();
}

class _EvaSwitchFxRevealState extends State<EvaSwitchFxReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: evaSwitchFxDuration(widget.fx), value: 1.0);
  }

  @override
  void didUpdateWidget(covariant EvaSwitchFxReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _c.duration = evaSwitchFxDuration(widget.fx);
    if (widget.active && (!oldWidget.active || oldWidget.fx != widget.fx)) {
      if (widget.fx == EvaSwitchFx.none) {
        _c.value = 1.0;
      } else {
        _c.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allowBlur = AppMotion.progressiveBlur(context);
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) =>
          evaApplySwitchFx(widget.fx, _c.value, child!, accent: widget.accent, allowBlur: allowBlur),
    );
  }
}

class _EvaGlitchFx extends StatelessWidget {
  const _EvaGlitchFx({required this.t, required this.accent, required this.child});

  final double t;
  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final e = Curves.easeOutCubic.transform(t);
    final k = 1 - t;
    if (k <= 0.001) return child;
    final jitter = (math.sin(t * 95) * 2.4 + math.sin(t * 41) * 1.6) * k;
    return Opacity(
      opacity: (0.35 + 0.65 * e).clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(jitter, 0),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            child,
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _EvaGlitchBarsPainter(t: t, accent: accent)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EvaGlitchBarsPainter extends CustomPainter {
  const _EvaGlitchBarsPainter({required this.t, required this.accent});

  final double t;
  final Color accent;

  static double _rand(int n) {
    final x = math.sin(n * 12.9898 + 4.1414) * 43758.5453;
    return x - x.floorToDouble();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frame = (t * 9).floor();
    final k = (1 - t).clamp(0.0, 1.0);
    for (var i = 0; i < 5; i++) {
      final r = _rand(frame * 13 + i * 5 + 1);
      if (r > 0.72) continue;
      final y = _rand(frame * 7 + i * 3 + 2) * size.height;
      final h = 1.5 + _rand(frame * 5 + i * 11 + 3) * size.height * 0.025;
      final color = i.isEven
          ? const Color(0xFFFFFFFF).withValues(alpha: 0.16 * k)
          : accent.withValues(alpha: 0.20 * k);
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, h), Paint()..color = color);
    }
    if (t < 0.6) {
      final y = (t / 0.6) * size.height;
      canvas.drawRect(
        Rect.fromLTWH(0, y, size.width, 1.2),
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.35 * (1 - t / 0.6)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EvaGlitchBarsPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.accent != accent;
}
