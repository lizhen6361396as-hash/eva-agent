import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Clock skin preset: EOE (sharp hex-bevel amber) or ROE (rounded shoulder crimson).
enum EvaClockSkin { eoe, roe }

EvaClockSkin parseEvaClockSkin(String? raw) =>
    (raw ?? '').trim().toLowerCase() == 'roe' ? EvaClockSkin.roe : EvaClockSkin.eoe;

/// Real device battery & umbilical cable power state (never fabricated).
class EvaDevicePower {
  const EvaDevicePower({
    this.level,
    this.isExternalPower,
    this.isCharging = false,
  });

  final int? level;
  final bool? isExternalPower;
  final bool isCharging;

  static const EvaDevicePower unavailable = EvaDevicePower();
}

/// Reads real Android battery % and plugged-in power state via `dsh/app` MethodChannel
/// AND subscribes to real-time `dsh/battery` EventChannel (`ACTION_BATTERY_CHANGED` /
/// `ACTION_POWER_CONNECTED` / `ACTION_POWER_DISCONNECTED`) for instant <100ms INTERNAL/EXTERNAL flip.
class EvaPowerReader {
  EvaPowerReader._();

  static const _channel = MethodChannel('dsh/app');
  static const _events = EventChannel('dsh/battery');

  static EvaDevicePower _parseMap(Map<dynamic, dynamic> res) {
    final rawLevel = res['level'];
    final int? level = rawLevel is num ? rawLevel.round().clamp(0, 100) : null;
    final bool? plugged = res['isPlugged'] is bool ? res['isPlugged'] as bool : null;
    final bool charging = res['isCharging'] == true;
    return EvaDevicePower(
      level: level,
      isExternalPower: plugged ?? (charging ? true : null),
      isCharging: charging,
    );
  }

  static Stream<EvaDevicePower> watch() {
    return _events.receiveBroadcastStream().map((event) {
      if (event is Map) return _parseMap(event);
      return EvaDevicePower.unavailable;
    });
  }

  static Future<EvaDevicePower> read() async {
    try {
      final res = await _channel.invokeMethod<dynamic>('getBatteryStatus');
      if (res is Map) return _parseMap(res);
    } catch (_) {}

    try {
      final capFile = File('/sys/class/power_supply/battery/capacity');
      if (await capFile.exists()) {
        final level = int.tryParse((await capFile.readAsString()).trim())?.clamp(0, 100);
        bool? external;
        bool charging = false;
        final stFile = File('/sys/class/power_supply/battery/status');
        if (await stFile.exists()) {
          final st = (await stFile.readAsString()).trim().toLowerCase();
          charging = st == 'charging';
          if (st == 'charging' || st == 'full') {
            external = true;
          } else if (st == 'discharging' || st == 'not charging') {
            external = false;
          }
        }
        return EvaDevicePower(level: level, isExternalPower: external, isCharging: charging);
      }
    } catch (_) {}

    return EvaDevicePower.unavailable;
  }
}

/// 45° precision chamfered polygon path (EVA NERV mechanical bezel), with optional left slant.
Path buildEvaChamferPath(
  Size size, {
  double tl = 0,
  double tr = 0,
  double br = 0,
  double bl = 0,
  double leftSlant = 0,
}) {
  final w = size.width;
  final h = size.height;
  final maxC = math.min(w, h) * 0.48;
  final cTl = tl.clamp(0.0, maxC);
  final cTr = tr.clamp(0.0, maxC);
  final cBr = br.clamp(0.0, maxC);
  final cBl = bl.clamp(0.0, maxC);
  final sl = leftSlant.clamp(0.0, w * 0.25);
  if (sl > 0.5) {
    return Path()
      ..moveTo(sl + cTl * 0.4, 0)
      ..lineTo(w - cTr, 0)
      ..lineTo(w, cTr)
      ..lineTo(w, h - cBr)
      ..lineTo(w - cBr, h)
      ..lineTo(cBl * 0.4, h)
      ..lineTo(0, h - cBl * 0.4)
      ..lineTo(sl, cTl * 0.4)
      ..close();
  }
  return Path()
    ..moveTo(cTl, 0)
    ..lineTo(w - cTr, 0)
    ..lineTo(w, cTr)
    ..lineTo(w, h - cBr)
    ..lineTo(w - cBr, h)
    ..lineTo(cBl, h)
    ..lineTo(0, h - cBl)
    ..lineTo(0, cTl)
    ..close();
}

class EvaChamferClipper extends CustomClipper<Path> {
  const EvaChamferClipper({
    this.tl = 10,
    this.tr = 10,
    this.br = 10,
    this.bl = 10,
    this.leftSlant = 0,
  });

  const EvaChamferClipper.all(double cut)
      : tl = cut,
        tr = cut,
        br = cut,
        bl = cut,
        leftSlant = 0;

  final double tl;
  final double tr;
  final double br;
  final double bl;
  final double leftSlant;

  @override
  Path getClip(Size size) =>
      buildEvaChamferPath(size, tl: tl, tr: tr, br: br, bl: bl, leftSlant: leftSlant);

  @override
  bool shouldReclip(covariant EvaChamferClipper old) =>
      old.tl != tl ||
      old.tr != tr ||
      old.br != br ||
      old.bl != bl ||
      old.leftSlant != leftSlant;
}

class _EvaChamferBorderPainter extends CustomPainter {
  const _EvaChamferBorderPainter({
    required this.tl,
    required this.tr,
    required this.br,
    required this.bl,
    this.leftSlant = 0,
    this.borderColor,
    this.borderGradient,
    this.borderWidth = 1.0,
    this.topHighlight,
    this.innerBevelColor,
    this.bottomLipColor,
    this.sheenColor,
    this.shadows,
  });

  final double tl;
  final double tr;
  final double br;
  final double bl;
  final double leftSlant;
  final Color? borderColor;
  final Gradient? borderGradient;
  final double borderWidth;
  final Color? topHighlight;
  final Color? innerBevelColor;
  final Color? bottomLipColor;
  final Color? sheenColor;
  final List<BoxShadow>? shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final path = buildEvaChamferPath(size, tl: tl, tr: tr, br: br, bl: bl, leftSlant: leftSlant);
    if (shadows != null) {
      for (final s in shadows!) {
        final p = Paint()
          ..color = s.color
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, s.blurRadius * 0.65);
        canvas.save();
        canvas.translate(s.offset.dx, s.offset.dy);
        canvas.drawPath(path, p);
        canvas.restore();
      }
    }
    // Simulated 3D machined thickness lip underneath the keycap
    if (bottomLipColor != null) {
      canvas.save();
      canvas.translate(0, 2.2);
      canvas.drawPath(path, Paint()..color = bottomLipColor!);
      canvas.restore();
    }
    // Diagonal brushed-metal / glazed-ceramic sheen across face
    if (sheenColor != null) {
      canvas.save();
      canvas.clipPath(path);
      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-0.85, -1.0),
          end: const Alignment(0.75, 1.0),
          colors: [
            Colors.transparent,
            sheenColor!.withValues(alpha: sheenColor!.a * 0.45),
            sheenColor!,
            Colors.transparent,
          ],
          stops: const [0.0, 0.24, 0.40, 0.72],
        ).createShader(Offset.zero & size);
      canvas.drawRect(Offset.zero & size, sheenPaint);
      canvas.restore();
    }
    if (innerBevelColor != null) {
      canvas.save();
      const inset = 2.4;
      if (size.width > inset * 2 + 6 && size.height > inset * 2 + 6) {
        canvas.translate(inset, inset);
        final innerPath = buildEvaChamferPath(
          Size(size.width - inset * 2, size.height - inset * 2),
          tl: math.max(0, tl - 1.8),
          tr: math.max(0, tr - 1.8),
          br: math.max(0, br - 1.8),
          bl: math.max(0, bl - 1.8),
          leftSlant: leftSlant,
        );
        canvas.drawPath(
          innerPath,
          Paint()
            ..color = innerBevelColor!
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.85,
        );
      }
      canvas.restore();
    }
    if ((borderColor != null || borderGradient != null) && borderWidth > 0) {
      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth;
      if (borderGradient != null) {
        strokePaint.shader = borderGradient!.createShader(Offset.zero & size);
      } else {
        strokePaint.color = borderColor!;
      }
      canvas.drawPath(path, strokePaint);
    }
    if (topHighlight != null) {
      final x0 = leftSlant > 0.5 ? leftSlant + tl * 0.4 + 2 : tl + 2;
      final x1 = size.width - tr - 2;
      if (x1 > x0) {
        canvas.drawLine(
          Offset(x0, 1.0),
          Offset(x1, 1.0),
          Paint()
            ..shader = LinearGradient(
              colors: [
                topHighlight!.withValues(alpha: topHighlight!.a * 0.22),
                topHighlight!,
                topHighlight!.withValues(alpha: topHighlight!.a * 0.22),
              ],
            ).createShader(Rect.fromLTRB(x0, 0, x1, 2))
            ..strokeWidth = 1.2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EvaChamferBorderPainter old) =>
      old.tl != tl ||
      old.tr != tr ||
      old.br != br ||
      old.bl != bl ||
      old.leftSlant != leftSlant ||
      old.borderColor != borderColor ||
      old.borderGradient != borderGradient ||
      old.borderWidth != borderWidth ||
      old.topHighlight != topHighlight ||
      old.innerBevelColor != innerBevelColor ||
      old.bottomLipColor != bottomLipColor ||
      old.sheenColor != sheenColor;
}

/// Sculpted 45° CNC-machined hardware surface used across EVA homepage keys and dock
/// (supports 3D bottom thickness lip, brushed sheen, specular bevel rims, and recessed inner chamfers).
class EvaChamferBox extends StatelessWidget {
  const EvaChamferBox({
    super.key,
    required this.child,
    this.color,
    this.gradient,
    this.borderColor,
    this.borderGradient,
    this.borderWidth = 1.0,
    this.topHighlight,
    this.innerBevelColor,
    this.bottomLipColor,
    this.sheenColor,
    this.shadows,
    this.padding,
    this.tl = 10,
    this.tr = 10,
    this.br = 10,
    this.bl = 10,
    this.leftSlant = 0,
  });

  const EvaChamferBox.all({
    super.key,
    required this.child,
    this.color,
    this.gradient,
    required double cut,
    this.borderColor,
    this.borderGradient,
    this.borderWidth = 1.0,
    this.topHighlight,
    this.innerBevelColor,
    this.bottomLipColor,
    this.sheenColor,
    this.shadows,
    this.padding,
  })  : tl = cut,
        tr = cut,
        br = cut,
        bl = cut,
        leftSlant = 0;

  final Widget child;
  final Color? color;
  final Gradient? gradient;
  final Color? borderColor;
  final Gradient? borderGradient;
  final double borderWidth;
  final Color? topHighlight;
  final Color? innerBevelColor;
  final Color? bottomLipColor;
  final Color? sheenColor;
  final List<BoxShadow>? shadows;
  final EdgeInsetsGeometry? padding;
  final double tl;
  final double tr;
  final double br;
  final double bl;
  final double leftSlant;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _EvaChamferBorderPainter(
        tl: tl,
        tr: tr,
        br: br,
        bl: bl,
        leftSlant: leftSlant,
        bottomLipColor: bottomLipColor,
        shadows: shadows,
      ),
      foregroundPainter: _EvaChamferBorderPainter(
        tl: tl,
        tr: tr,
        br: br,
        bl: bl,
        leftSlant: leftSlant,
        borderColor: borderColor,
        borderGradient: borderGradient,
        borderWidth: borderWidth,
        topHighlight: topHighlight,
        innerBevelColor: innerBevelColor,
        sheenColor: sheenColor,
      ),
      child: ClipPath(
        clipper: EvaChamferClipper(tl: tl, tr: tr, br: br, bl: bl, leftSlant: leftSlant),
        child: Container(
          decoration: BoxDecoration(
            color: gradient == null ? color : null,
            gradient: gradient,
          ),
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

/// 45° slanted entry-plug glowing crimson energy edge bar (matches velon-02-dark-cockpit-v5.png).
class EvaSlantedEnergyBar extends StatelessWidget {
  const EvaSlantedEnergyBar({
    super.key,
    required this.color,
    this.width = 20,
    this.height = 42,
  });

  final Color color;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(painter: _EvaSlantedBarPainter(color: color)),
    );
  }
}

class _EvaSlantedBarPainter extends CustomPainter {
  const _EvaSlantedBarPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final slant = size.width * 0.56;
    const barW = 8.5;
    final path = Path()
      ..moveTo(slant, 0)
      ..lineTo(slant + barW, 0)
      ..lineTo(barW, size.height)
      ..lineTo(0, size.height)
      ..close();
    // Wide plasma spill into titanium housing
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.36)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    // Tight inner crimson-orange bloom
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFFF3A1F).withValues(alpha: 0.72)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
    );
    // Glowing molten plasma core gradient
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFFFF7A6B),
            color,
            const Color(0xFFD40C20),
          ],
        ).createShader(Offset.zero & size),
    );
    // Crisp incandescent inner specular filament
    canvas.drawLine(
      Offset(slant + 2.2, 2),
      Offset(2.2, size.height - 2),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.78)
        ..strokeWidth = 1.4,
    );
  }

  @override
  bool shouldRepaint(covariant _EvaSlantedBarPainter old) => old.color != color;
}

/// Razor-sharp geometric EVA vector chevron (`>` or `>>`) matching velon-01/02 1:1
/// (replaces rounded Material icons with crisp mitered aerospace cockpit geometry).
class EvaSharpChevron extends StatelessWidget {
  const EvaSharpChevron({
    super.key,
    required this.color,
    this.size = 18,
    this.strokeWidth = 2.1,
    this.doubleChevron = false,
    this.glow = false,
  });

  final Color color;
  final double size;
  final double strokeWidth;
  final bool doubleChevron;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: doubleChevron ? size * 1.18 : size * 0.72,
      height: size,
      child: CustomPaint(
        painter: _EvaSharpChevronPainter(
          color: color,
          strokeWidth: strokeWidth,
          doubleChevron: doubleChevron,
          glow: glow,
        ),
      ),
    );
  }
}

class _EvaSharpChevronPainter extends CustomPainter {
  const _EvaSharpChevronPainter({
    required this.color,
    required this.strokeWidth,
    required this.doubleChevron,
    required this.glow,
  });

  final Color color;
  final double strokeWidth;
  final bool doubleChevron;
  final bool glow;

  void _drawOne(Canvas canvas, double ox, double w, double h, Paint p) {
    final path = Path()
      ..moveTo(ox, h * 0.14)
      ..lineTo(ox + w, h * 0.50)
      ..lineTo(ox, h * 0.86);
    canvas.drawPath(path, p);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cw = doubleChevron ? size.width * 0.44 : size.width * 0.76;
    final offsets = doubleChevron ? [1.5, size.width * 0.44] : [size.width * 0.12];
    if (glow) {
      final gp = Paint()
        ..color = color.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth + 2.6
        ..strokeCap = StrokeCap.square
        ..strokeJoin = StrokeJoin.miter
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5);
      for (final ox in offsets) {
        _drawOne(canvas, ox, cw, size.height, gp);
      }
    }
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    for (final ox in offsets) {
      _drawOne(canvas, ox, cw, size.height, p);
    }
  }

  @override
  bool shouldRepaint(covariant _EvaSharpChevronPainter old) =>
      old.color != color ||
      old.strokeWidth != strokeWidth ||
      old.doubleChevron != doubleChevron ||
      old.glow != glow;
}

/// Precision laser-etched micro-tick ruler along bottom of 02/03 tactical keys.
class EvaMicroTickStrip extends StatelessWidget {
  const EvaMicroTickStrip({
    super.key,
    required this.color,
    this.count = 10,
    this.height = 4.2,
  });

  final Color color;
  final int count;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: count * 6.8,
      height: height,
      child: CustomPaint(painter: _EvaMicroTickPainter(color: color, count: count)),
    );
  }
}

class _EvaMicroTickPainter extends CustomPainter {
  const _EvaMicroTickPainter({required this.color, required this.count});

  final Color color;
  final int count;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (int i = 0; i < count; i++) {
      final x = i * 6.4;
      final fade = 1.0 - (i / (count + 2.0)) * 0.55;
      p.color = color.withValues(alpha: (color.a * fade).clamp(0.0, 1.0));
      final path = Path()
        ..moveTo(x + 2.2, 0)
        ..lineTo(x + 4.4, 0)
        ..lineTo(x + 2.2, size.height)
        ..lineTo(x, size.height)
        ..close();
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _EvaMicroTickPainter old) => old.color != color || old.count != count;
}

/// Sleek header action pill (`[1.6dp icon] label`) replacing legacy single-char circles & duplicate '+'.
class EvaHeaderActionPill extends StatelessWidget {
  const EvaHeaderActionPill({
    super.key,
    required this.isDark,
    required this.icon,
    required this.label,
    this.dotColor,
    required this.onTap,
  });

  final bool isDark;
  final IconData icon;
  final String label;
  final Color? dotColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? const Color(0xFFF3F4F6) : const Color(0xFF17191E);
    final bg = isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFFFFEFA);
    final border = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFF17191E).withValues(alpha: 0.12);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 34, minWidth: 48),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border, width: 0.9),
            boxShadow: isDark
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, size: 15.5, color: fg),
                  if (dotColor != null)
                    Positioned(
                      right: -2.5,
                      top: -2,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 1:1 pixel-measured EVA 2K master render (`velon-02`) 7-segment vector display:
/// exact `w/h = 0.550`, `t/h = 0.141` flush-mitered trapezoids, tight `0.020*h` seams,
/// compact `'1'`, molten vertical luminance gradient, and restrained OLED bloom.
class EvaSevenSegmentText extends StatelessWidget {
  const EvaSevenSegmentText({
    super.key,
    required this.text,
    required this.digitHeight,
    this.skin = EvaClockSkin.eoe,
    this.overrideLitColor,
    this.glowScale = 1.0,
    this.showGhostSegments = false,
    this.semanticsLabel,
  });

  final String text;
  final double digitHeight;
  final EvaClockSkin skin;
  final Color? overrideLitColor;
  final double glowScale;
  final bool showGhostSegments;
  final String? semanticsLabel;

  double _measureWidth() {
    final h = digitHeight;
    final dw = h * 0.550;
    final t = h * 0.141;
    final gapCh = h * 0.145;
    double x = 0;
    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == ':') {
        x += t * 0.90 * 1.35 + (i < text.length - 1 ? gapCh : 0);
      } else if (ch == '.') {
        x += t * 0.92 * 1.25 + (i < text.length - 1 ? gapCh * 0.5 : 0);
      } else if (ch == ' ') {
        x += h * 0.24;
      } else if (ch == '%') {
        x += h * 0.44;
      } else {
        // Uniform tabular digit cell width for every numeral (0-9, including '1')
        // so consecutive '11' never crowd together and every digit shares identical spacing.
        x += dw + (i < text.length - 1 ? gapCh : 0);
      }
    }
    return math.max(8.0, x);
  }

  List<Color> _gradientColors(Color base) {
    if (overrideLitColor != null) {
      if (base.r > 0.85 && base.g > 0.75) {
        return const [Color(0xFFFFF8E0), Color(0xFFFFD486), Color(0xFFFF9834)];
      }
      return [
        Color.lerp(base, Colors.white, 0.34)!,
        base,
        Color.lerp(base, Colors.black, 0.16)!,
      ];
    }
    if (skin == EvaClockSkin.roe) {
      return const [Color(0xFFFF8A9B), Color(0xFFFF2345), Color(0xFFD40828)];
    }
    return const [Color(0xFFFFE06C), Color(0xFFFFA014), Color(0xFFFF6C00)];
  }

  @override
  Widget build(BuildContext context) {
    final base = overrideLitColor ??
        (skin == EvaClockSkin.roe ? const Color(0xFFFF2345) : const Color(0xFFFFA014));
    final gradColors = _gradientColors(base);
    final glowColor = overrideLitColor != null && base.r > 0.85 && base.g > 0.75
        ? const Color(0xFFFFB248)
        : base;
    return Semantics(
      label: semanticsLabel ?? text,
      child: RepaintBoundary(
        child: SizedBox(
          width: _measureWidth(),
          height: digitHeight,
          child: CustomPaint(
            painter: _EvaMasterSevenSegPainter(
              text: text,
              gradColors: gradColors,
              glowColor: glowColor,
              glowScale: glowScale,
            ),
          ),
        ),
      ),
    );
  }
}

class _EvaMasterSevenSegPainter extends CustomPainter {
  const _EvaMasterSevenSegPainter({
    required this.text,
    required this.gradColors,
    required this.glowColor,
    required this.glowScale,
  });

  final String text;
  final List<Color> gradColors;
  final Color glowColor;
  final double glowScale;

  static const Map<String, int> _masks = {
    '0': 1 | 2 | 4 | 8 | 16 | 32,
    '1': 2 | 4,
    '2': 1 | 2 | 64 | 16 | 8,
    '3': 1 | 2 | 64 | 4 | 8,
    '4': 32 | 64 | 2 | 4,
    '5': 1 | 32 | 64 | 4 | 8,
    '6': 1 | 32 | 64 | 4 | 8 | 16,
    '7': 1 | 2 | 4,
    '8': 1 | 2 | 4 | 8 | 16 | 32 | 64,
    '9': 1 | 2 | 4 | 8 | 32 | 64,
    '-': 64,
    '—': 64,
  };

  Path _poly(List<Offset> pts) {
    final p = Path()..moveTo(pts[0].dx, pts[0].dy);
    for (int i = 1; i < pts.length; i++) {
      p.lineTo(pts[i].dx, pts[i].dy);
    }
    return p..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final dw = h * 0.550;
    final t = h * 0.141;
    final g = h * 0.020;
    final oc = h * 0.036;
    final ic = t * 0.45;
    final gapCh = h * 0.145;
    final mid = h * 0.5;
    final combined = Path();
    double x = 0;

    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == ':') {
        final dot = t * 0.90;
        final cw = dot * 1.35;
        final cx = x + cw * 0.5;
        combined.addRect(Rect.fromCenter(center: Offset(cx, h * 0.30), width: dot, height: dot));
        combined.addRect(Rect.fromCenter(center: Offset(cx, h * 0.70), width: dot, height: dot));
        x += cw + gapCh;
      } else if (ch == '.') {
        final dot = t * 0.92;
        final cw = dot * 1.25;
        final cx = x + cw * 0.5;
        combined.addRect(Rect.fromLTWH(cx - dot * 0.5, h - dot, dot, dot));
        x += cw + gapCh * 0.5;
      } else if (ch == ' ') {
        x += h * 0.24;
      } else if (ch == '%') {
        final tp = TextPainter(
          text: TextSpan(
            text: '%',
            style: TextStyle(
              fontFamily: 'Oxanium',
              fontWeight: FontWeight.w700,
              fontSize: h * 0.52,
              height: 1.0,
              color: gradColors[1],
              shadows: glowScale > 0
                  ? [
                      Shadow(
                        color: glowColor.withValues(alpha: (0.45 * glowScale).clamp(0.0, 0.7)),
                        blurRadius: 5.0 * glowScale,
                      ),
                    ]
                  : null,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + 2, h - tp.height + 1));
        x += h * 0.44;
      } else if (ch == '1') {
        // Centered inside the uniform tabular digit cell `dw` so '11', '08:11', '91%'
        // share identical center-to-center pitch and symmetric spacing without crowding.
        final rx = x + (dw + t) * 0.5;
        combined.addPath(
          _poly([
            Offset(rx - t, oc),
            Offset(rx - oc, 0),
            Offset(rx, oc),
            Offset(rx, mid - g - ic * 0.5),
            Offset(rx - t * 0.5, mid - g),
            Offset(rx - t, mid - g - ic * 0.7),
          ]),
          Offset.zero,
        );
        combined.addPath(
          _poly([
            Offset(rx - t, mid + g + ic * 0.7),
            Offset(rx - t * 0.5, mid + g),
            Offset(rx, mid + g + ic * 0.5),
            Offset(rx, h - oc),
            Offset(rx - oc, h),
            Offset(rx - t, h - oc),
          ]),
          Offset.zero,
        );
        x += dw + gapCh;
      } else {
        final mk = _masks[ch] ?? 0;
        final ox = x;
        final w = dw;
        if ((mk & 1) != 0) {
          combined.addPath(
            _poly([
              Offset(ox + oc + g * 0.45, 0),
              Offset(ox + w - oc - g * 0.45, 0),
              Offset(ox + w - t * 0.72 - g * 0.45, t),
              Offset(ox + t * 0.72 + g * 0.45, t),
            ]),
            Offset.zero,
          );
        }
        if ((mk & 8) != 0) {
          combined.addPath(
            _poly([
              Offset(ox + t * 0.72 + g * 0.45, h - t),
              Offset(ox + w - t * 0.72 - g * 0.45, h - t),
              Offset(ox + w - oc - g * 0.45, h),
              Offset(ox + oc + g * 0.45, h),
            ]),
            Offset.zero,
          );
        }
        if ((mk & 32) != 0) {
          combined.addPath(
            _poly([
              Offset(ox, oc + g * 0.45),
              Offset(ox + t, t * 0.78 + g * 0.45),
              Offset(ox + t, mid - t * 0.5 - g * 0.5),
              Offset(ox + t * 0.45, mid - g * 0.65),
              Offset(ox, mid - t * 0.22 - g * 0.65),
            ]),
            Offset.zero,
          );
        }
        if ((mk & 2) != 0) {
          combined.addPath(
            _poly([
              Offset(ox + w, oc + g * 0.45),
              Offset(ox + w, mid - t * 0.22 - g * 0.65),
              Offset(ox + w - t * 0.45, mid - g * 0.65),
              Offset(ox + w - t, mid - t * 0.5 - g * 0.5),
              Offset(ox + w - t, t * 0.78 + g * 0.45),
            ]),
            Offset.zero,
          );
        }
        if ((mk & 16) != 0) {
          combined.addPath(
            _poly([
              Offset(ox, mid + t * 0.22 + g * 0.65),
              Offset(ox + t * 0.45, mid + g * 0.65),
              Offset(ox + t, mid + t * 0.5 + g * 0.5),
              Offset(ox + t, h - t * 0.78 - g * 0.45),
              Offset(ox, h - oc - g * 0.45),
            ]),
            Offset.zero,
          );
        }
        if ((mk & 4) != 0) {
          combined.addPath(
            _poly([
              Offset(ox + w, mid + t * 0.22 + g * 0.65),
              Offset(ox + w, h - oc - g * 0.45),
              Offset(ox + w - t, h - t * 0.78 - g * 0.45),
              Offset(ox + w - t, mid + t * 0.5 + g * 0.5),
              Offset(ox + w - t * 0.45, mid + g * 0.65),
            ]),
            Offset.zero,
          );
        }
        if ((mk & 64) != 0) {
          final ht = t * 0.49;
          combined.addPath(
            _poly([
              Offset(ox + t * 0.42 + g, mid),
              Offset(ox + t * 0.95 + g * 0.8, mid - ht),
              Offset(ox + w - t * 0.95 - g * 0.8, mid - ht),
              Offset(ox + w - t * 0.42 - g, mid),
              Offset(ox + w - t * 0.95 - g * 0.8, mid + ht),
              Offset(ox + t * 0.95 + g * 0.8, mid + ht),
            ]),
            Offset.zero,
          );
        }
        x += w + gapCh;
      }
    }

    if (glowScale > 0) {
      canvas.drawPath(
        combined,
        Paint()
          ..color = glowColor.withValues(alpha: (0.28 * glowScale).clamp(0.0, 0.50))
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 7.5 * glowScale),
      );
      canvas.drawPath(
        combined,
        Paint()
          ..color = glowColor.withValues(alpha: (0.44 * glowScale).clamp(0.0, 0.68))
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2.2 * glowScale),
      );
    }

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: gradColors,
        stops: const [0.0, 0.52, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, size.width, h));
    canvas.drawPath(combined, fillPaint);
  }

  @override
  bool shouldRepaint(covariant _EvaMasterSevenSegPainter old) =>
      old.text != text ||
      old.glowColor != glowColor ||
      old.glowScale != glowScale ||
      old.gradColors != gradColors;
}

/// Dark cockpit borderless OLED Activity Limit 24H clock strip (1:1 faithful to velon-02-dark-cockpit-v5.png).
class EvaActivityClockStrip extends StatefulWidget {
  const EvaActivityClockStrip({
    super.key,
    required this.skin,
    required this.isExternalPower,
    required this.onTapExpand,
  });

  final EvaClockSkin skin;
  final bool? isExternalPower;
  final VoidCallback onTapExpand;

  @override
  State<EvaActivityClockStrip> createState() => _EvaActivityClockStripState();
}

class _EvaActivityClockStripState extends State<EvaActivityClockStrip> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final isRoe = widget.skin == EvaClockSkin.roe;
    final accent = isRoe ? const Color(0xFFFF2345) : const Color(0xFFFFA81B);
    final tickColor = isRoe ? Colors.white.withValues(alpha: 0.78) : const Color(0xFF7DD3FC);
    final externalOn = widget.isExternalPower == true;
    final hm = '${_two(_now.hour)}:${_two(_now.minute)}';
    final ss = _two(_now.second);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTapExpand();
      },
      child: Container(
        decoration: isRoe
            ? BoxDecoration(
                color: const Color(0xFF151331).withValues(alpha: 0.76),
                borderRadius: BorderRadius.circular(8),
              )
            : null,
        child: CustomPaint(
          painter: _EvaClockShoulderPainter(accent: accent, tickColor: tickColor),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 0, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  flex: 72,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 12, bottom: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '活動限界',
                              style: TextStyle(
                                fontFamily: 'EvaMatisse',
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.0,
                                color: isRoe ? Colors.white.withValues(alpha: 0.92) : accent,
                              ),
                            ),
                            Text(
                              '  /  24H',
                              style: TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: (isRoe ? Colors.white : accent).withValues(alpha: 0.76),
                              ),
                            ),
                          ],
                        ),
                      ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.bottomLeft,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            EvaSevenSegmentText(
                              text: hm,
                              digitHeight: 54,
                              skin: widget.skin,
                              glowScale: 1.0,
                              semanticsLabel: '当前时间 $hm$ss',
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 10, bottom: 1),
                              child: EvaSevenSegmentText(
                                text: ss,
                                digitHeight: 41,
                                skin: widget.skin,
                                glowScale: 0.92,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 28,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _PowerStatusCell(zh: '内部', en: 'INTERNAL', active: !externalOn, skin: widget.skin),
                      const SizedBox(height: 5),
                      _PowerStatusCell(zh: '外部', en: 'EXTERNAL', active: externalOn, skin: widget.skin),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EvaClockShoulderPainter extends CustomPainter {
  const _EvaClockShoulderPainter({required this.accent, required this.tickColor});

  final Color accent;
  final Color tickColor;

  @override
  void paint(Canvas canvas, Size size) {
    final shoulder = Path()
      ..moveTo(0, 28)
      ..lineTo(14, 3)
      ..lineTo(19, 3)
      ..lineTo(5, 28)
      ..close();
    canvas.drawPath(shoulder, Paint()..color = accent.withValues(alpha: 0.92));

    final linePaint = Paint()
      ..shader = LinearGradient(
        colors: [
          accent.withValues(alpha: 0.85),
          accent.withValues(alpha: 0.28),
          accent.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.56, 1.0],
      ).createShader(Rect.fromLTWH(16, 0, size.width * 0.66, 8))
      ..strokeWidth = 1.3
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(16, 3.8), Offset(size.width * 0.68, 3.8), linePaint);

    final tickPaint = Paint()
      ..color = tickColor.withValues(alpha: 0.82)
      ..strokeWidth = 1.15;
    for (final rx in [size.width * 0.34, size.width * 0.56]) {
      canvas.drawLine(Offset(rx, 1.5), Offset(rx, 6.8), tickPaint);
      canvas.drawLine(Offset(rx + 3.2, 1.5), Offset(rx + 3.2, 6.8), tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _EvaClockShoulderPainter old) =>
      old.accent != accent || old.tickColor != tickColor;
}

class _PowerStatusCell extends StatelessWidget {
  const _PowerStatusCell({
    required this.zh,
    required this.en,
    required this.active,
    required this.skin,
  });

  final String zh;
  final String en;
  final bool active;
  final EvaClockSkin skin;

  @override
  Widget build(BuildContext context) {
    final isRoe = skin == EvaClockSkin.roe;
    final litBorder = isRoe
        ? const Color(0xFFDCEEFF).withValues(alpha: 0.85)
        : const Color(0xFFFFA81B).withValues(alpha: 0.80);
    final dimBorder = Colors.white.withValues(alpha: 0.08);
    final bg = active
        ? (isRoe
            ? const Color(0xFFDCEEFF).withValues(alpha: 0.94)
            : const Color(0xFFFFA81B).withValues(alpha: 0.14))
        : Colors.transparent;
    final fg = active
        ? (isRoe ? const Color(0xFFFF2345) : const Color(0xFFFFB32B))
        : Colors.white.withValues(alpha: 0.16);

    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: active ? litBorder : dimBorder, width: active ? 1.4 : 0.8),
        borderRadius: BorderRadius.circular(2.5),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  zh,
                  style: TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 18.5,
                    fontWeight: FontWeight.w900,
                    height: 0.95,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 1.5),
                Text(
                  en,
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 7.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.35,
                    color: fg.withValues(alpha: active ? 0.92 : 0.72),
                  ),
                ),
              ],
            ),
          ),
          if (active)
            SizedBox(
              width: 19,
              height: double.infinity,
              child: CustomPaint(
                painter: _HazardEndStripPainter(
                  stripeColor: isRoe ? const Color(0xFFFF2345) : const Color(0xFFE02418),
                  bgColor: isRoe ? const Color(0xFF151331) : const Color(0xFF06080C),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HazardEndStripPainter extends CustomPainter {
  const _HazardEndStripPainter({required this.stripeColor, required this.bgColor});

  final Color stripeColor;
  final Color bgColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = bgColor);
    final p = Paint()..color = stripeColor;
    const w = 4.6;
    for (double y = -size.width; y < size.height + size.width; y += w * 2) {
      final path = Path()
        ..moveTo(0, y + size.width * 0.72)
        ..lineTo(size.width, y)
        ..lineTo(size.width, y + w)
        ..lineTo(0, y + size.width * 0.72 + w)
        ..close();
      canvas.drawPath(path, p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HazardEndStripPainter old) =>
      old.stripeColor != stripeColor || old.bgColor != bgColor;
}

/// Expanded ~3.2:1 EVA Activity Limit clock modal supporting 24H real-time & 5:00:00 countdown
/// plus live EOE / ROE skin switching.
class EvaClockExpandedSheet extends StatefulWidget {
  const EvaClockExpandedSheet({
    super.key,
    required this.initialSkin,
    required this.isExternalPower,
    required this.onSkinChanged,
  });

  final EvaClockSkin initialSkin;
  final bool? isExternalPower;
  final ValueChanged<EvaClockSkin> onSkinChanged;

  @override
  State<EvaClockExpandedSheet> createState() => _EvaClockExpandedSheetState();
}

class _EvaClockExpandedSheetState extends State<EvaClockExpandedSheet> {
  late EvaClockSkin _skin;
  bool _countdownMode = false;
  bool _running = false;
  int _remainingMs = 5 * 60 * 1000;
  DateTime _now = DateTime.now();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _skin = widget.initialSkin;
    _tick = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted) return;
      if (_countdownMode) {
        if (_running && _remainingMs > 0) {
          setState(() => _remainingMs = math.max(0, _remainingMs - 50));
          if (_remainingMs == 0) _running = false;
        }
      } else {
        final now = DateTime.now();
        if (now.second != _now.second) setState(() => _now = now);
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final isRoe = _skin == EvaClockSkin.roe;
    final accent = isRoe ? const Color(0xFFFF2345) : const Color(0xFFFFA81B);
    final externalOn = widget.isExternalPower == true;

    String mainDigits;
    String tailDigits;
    String subtitle;
    if (_countdownMode) {
      final totalSec = _remainingMs ~/ 1000;
      mainDigits = '${totalSec ~/ 60}:${_two(totalSec % 60)}';
      tailDigits = ':${_two((_remainingMs % 1000) ~/ 10)}';
      subtitle = 'ACTIVE TIME REMAINING';
    } else {
      mainDigits = '${_two(_now.hour)}:${_two(_now.minute)}';
      tailDigits = ':${_two(_now.second)}';
      subtitle = '24H REALTIME';
    }

    return Container(
      decoration: BoxDecoration(
        color: isRoe ? const Color(0xFF151331) : const Color(0xFF06080C),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: accent.withValues(alpha: 0.35), width: 1)),
      ),
      padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.paddingOf(context).bottom + 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          AspectRatio(
            aspectRatio: 3.15,
            child: CustomPaint(
              painter: _EvaClockShoulderPainter(
                accent: accent,
                tickColor: isRoe ? Colors.white.withValues(alpha: 0.85) : const Color(0xFF7DD3FC),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 4, 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      flex: 72,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 8, bottom: 4),
                            child: Text(
                              '活動限界  /  $subtitle',
                              style: TextStyle(
                                fontFamily: 'EvaMatisse',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                                color: (isRoe ? Colors.white : accent).withValues(alpha: 0.88),
                              ),
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.bottomLeft,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                EvaSevenSegmentText(text: mainDigits, digitHeight: 58, skin: _skin, glowScale: 1.0),
                                Padding(
                                  padding: const EdgeInsets.only(left: 3, bottom: 1),
                                  child: EvaSevenSegmentText(text: tailDigits, digitHeight: 36, skin: _skin, glowScale: 0.9),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 28,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          _PowerStatusCell(zh: '内部', en: 'INTERNAL', active: !externalOn, skin: _skin),
                          const SizedBox(height: 5),
                          _PowerStatusCell(zh: '外部', en: 'EXTERNAL', active: externalOn, skin: _skin),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              _chip('EOE 锐切琥珀', _skin == EvaClockSkin.eoe, const Color(0xFFFFB32B), () {
                setState(() => _skin = EvaClockSkin.eoe);
                widget.onSkinChanged(EvaClockSkin.eoe);
              }),
              const SizedBox(width: 8),
              _chip('ROE 新剧场朱红', _skin == EvaClockSkin.roe, const Color(0xFFFF2345), () {
                setState(() => _skin = EvaClockSkin.roe);
                widget.onSkinChanged(EvaClockSkin.roe);
              }),
              const Spacer(),
              _chip(_countdownMode ? '切回 24H' : '5:00 倒计时', _countdownMode, Colors.white, () {
                setState(() {
                  _countdownMode = !_countdownMode;
                  _running = false;
                });
              }),
            ],
          ),
          if (_countdownMode) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: const Color(0xFF06080C)),
                    onPressed: () => setState(() => _running = !_running),
                    child: Text(_running ? '暂停' : '开始倒计时'),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                  ),
                  onPressed: () => setState(() {
                    _running = false;
                    _remainingMs = 5 * 60 * 1000;
                  }),
                  child: const Text('重置 5:00'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, Color color, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? color.withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.14),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: selected ? color : Colors.white70),
        ),
      ),
    );
  }
}
