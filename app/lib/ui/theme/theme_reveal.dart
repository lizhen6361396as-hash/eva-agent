import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'motion.dart';

/// 换深浅色时从手指处揭开新配色(灵动档)。
///
/// 只在切换那一下拍一张整屏截图(GPU 纹理,不读回内存),之后每帧只画这张图加一个
/// 圆形裁切,结束就释放;平时只多一个 [RepaintBoundary]。
class ThemeRevealHost extends StatefulWidget {
  const ThemeRevealHost({super.key, required this.child});

  final Widget child;

  /// 揭开过程中:`MaterialApp` 不再交叉淡变配色,下面的新配色一步到位。
  static bool get active => _ThemeRevealHostState._active;

  static bool presentIn(BuildContext context) =>
      context.findAncestorStateOfType<_ThemeRevealHostState>() != null;

  /// 跑 [change](改主题的操作,要等它改完);只要未开启减少动画且深浅真的变了时带粒子揭开动画。
  static Future<void> run(BuildContext context, Future<void> Function() change) async {
    final host = context.findAncestorStateOfType<_ThemeRevealHostState>();
    if (host == null || AppMotion.reduced(context)) {
      await change();
      return;
    }
    await host._reveal(change);
  }

  @override
  State<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends State<ThemeRevealHost> with SingleTickerProviderStateMixin {
  static bool _active = false;
  static const _duration = Duration(milliseconds: 720);
  static const _curve = Cubic(0.4, 0, 0.2, 1);

  /// 改动之后最多等这么多帧看新配色出来:设置经 Riverpod 传到 `MaterialApp` 要隔帧,
  /// 不止一帧。按帧数算,不按时间:正是重建慢的时候才要多等。
  static const _maxWaitFrames = 8;

  final _boundary = GlobalKey();
  late final AnimationController _progress = AnimationController(vsync: this, duration: _duration);
  late final Animation<double> _hole = CurvedAnimation(parent: _progress, curve: _curve);

  ui.Image? _image;
  double _pixelRatio = 1;
  Offset? _lastDown;

  /// 动效开始时（切换前）的深浅，决定粒子用深底冷白还是浅底墨蓝。
  bool _fromDark = true;

  /// 最新一次切换。连着点时,旧的那次看到自己不是最新就不再收尾。
  int _run = 0;

  @override
  void dispose() {
    _active = false;
    _image?.dispose();
    _progress.dispose();
    super.dispose();
  }

  Future<void> _reveal(Future<void> Function() change) async {
    final run = ++_run;
    final before = Theme.of(context).brightness;
    _fromDark = before == Brightness.dark;
    // 等当前这帧画完:截图要拿到按下之后的画面,而且渲染对象不能还脏着。
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final ui.Image image;
    try {
      // 边界包着遮罩:上一次揭开到一半时再切换,截到的就是屏幕上的样子,不跳。
      image = (_boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImageSync(pixelRatio: ratio);
    } catch (_) {
      // 截不到图只是没有动画。
      await change();
      return;
    }
    final replaced = _image;
    _active = true;
    _pixelRatio = ratio;
    // 先归零:停在上一次的 1 上,遮罩就是全透明的,新配色会在动画开始前露出来闪一下。
    _progress.value = 0;
    setState(() => _image = image);
    WidgetsBinding.instance.addPostFrameCallback((_) => replaced?.dispose());
    try {
      await change();
    } catch (_) {
      // Nothing to reveal, and the screenshot must not stay over the app.
      if (mounted && run == _run) {
        _active = false;
        setState(() => _image = null);
        WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
      }
      rethrow;
    }
    // 新配色画出来之前,盖着的旧画面和屏幕上的一模一样。
    var frames = 0;
    while (mounted && run == _run && Theme.of(context).brightness == before && frames++ < _maxWaitFrames) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted || run != _run) return;
    // 同样的深浅(浅色 → 跟随系统且系统是浅色)没什么可揭开的。
    if (Theme.of(context).brightness != before) {
      // 等新配色这一帧画完再走,重建再慢也不吞动画的开头。
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || run != _run) return;
      try {
        await _progress.forward(from: 0).orCancel;
      } on TickerCanceled {
        // 又切换了一次,或者页面没了:都由下面判断。
      }
    }
    if (!mounted || run != _run) return;
    _active = false;
    setState(() => _image = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) => _lastDown = event.position,
      child: RepaintBoundary(
        key: _boundary,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (image != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(
                        painter: _RevealPainter(image: image, pixelRatio: _pixelRatio, center: _lastDown, progress: _hole),
                      ),
                      // 揭开前沿带出的粒子：旧配色在这一圈崩解、四散，再让新配色露出来。
                      CustomPaint(
                        painter: _DissolveParticlesPainter(
                          progress: _hole,
                          center: _lastDown,
                          fromDark: _fromDark,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 画旧画面,挖掉一个越来越大的圆。
class _RevealPainter extends CustomPainter {
  _RevealPainter({required this.image, required this.pixelRatio, required this.center, required this.progress})
    : super(repaint: progress);

  final ui.Image image;
  final double pixelRatio;
  final Offset? center;
  final Animation<double> progress;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final origin = center ?? rect.center;
    final reach = [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ].map((corner) => (corner - origin).distance).reduce(math.max);
    final hole = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect)
      ..addOval(Rect.fromCircle(center: origin, radius: reach * progress.value));
    canvas
      ..save()
      ..clipPath(hole)
      ..scale(1 / pixelRatio)
      ..drawImage(image, Offset.zero, Paint())
      ..restore();
  }

  @override
  bool shouldRepaint(_RevealPainter old) => old.image != image || old.center != center;
}

/// 沿揭开的圆前沿散开的粒子：每个粒子等到前沿扫过时才「碎掉」，
/// 向外飞一点、拐个弯、变小淡出，配上一条细的能量环，像科幻界面的相位切换。
class _DissolveParticlesPainter extends CustomPainter {
  _DissolveParticlesPainter({required this.progress, required this.center, required this.fromDark})
    : super(repaint: progress);

  final Animation<double> progress;
  final Offset? center;
  final bool fromDark;

  /// 粒子数：再多会影响中端机每帧的绘制预算。
  static const _count = 260;

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.value;
    if (p <= 0 || p >= 1) return;
    final rect = Offset.zero & size;
    final origin = center ?? rect.center;
    final reach = [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ].map((corner) => (corner - origin).distance).reduce(math.max);
    if (reach <= 0 || size.isEmpty) return;

    // 同一个起点、同一次切换内每帧的粒子都要一致：按起点定种子，不按时间。
    final rnd = math.Random(origin.dx.round() * 31 + origin.dy.round() * 17 + 7);
    final spark = fromDark ? const Color(0xFF9FD8FF) : const Color(0xFFE03A2E);
    final hot = fromDark ? const Color(0xFFFFFFFF) : const Color(0xFFFFB32B);
    final front = reach * p;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = spark.withValues(alpha: ((1 - p) * 0.62).clamp(0.0, 1.0).toDouble());
    canvas.drawCircle(origin, front, ring);
    final glowRing = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.0
      ..color = spark.withValues(alpha: ((1 - p) * 0.18).clamp(0.0, 1.0).toDouble());
    canvas.drawCircle(origin, front, glowRing);
    final trail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < _count; i++) {
      final pos = Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
      final delta = pos - origin;
      final dist = delta.distance;
      final sweep = (dist / reach) * 0.86 + rnd.nextDouble() * 0.10;
      final life = ((p - sweep) / 0.28).clamp(0.0, 1.0);
      // 每个粒子都取随机数，别因为 skip 让后面的随机序列错位。
      final speed = 28 + rnd.nextDouble() * 92;
      final curl = (rnd.nextDouble() - 0.5) * 46;
      final radius = 1.2 + rnd.nextDouble() * 2.5;
      final glow = rnd.nextDouble();
      if (life <= 0 || life >= 1) continue;
      final dir = dist < 0.5 ? const Offset(1, 0) : delta / dist;
      final tangent = Offset(-dir.dy, dir.dx);
      final ease = 1 - math.pow(1 - life, 2).toDouble();
      final at = pos + dir * (speed * ease) + tangent * (curl * ease);
      final alpha = (1 - life) * (1 - life) * (0.50 + glow * 0.50);
      final color = (glow < 0.35 ? hot : spark).withValues(alpha: alpha.clamp(0.0, 1.0).toDouble());
      canvas.drawCircle(at, radius * (1 - life * 0.55), Paint()..color = color);
      if (i % 7 == 0) {
        trail
          ..strokeWidth = radius * 1.25
          ..color = color.withValues(alpha: (alpha * 0.62).clamp(0.0, 1.0).toDouble());
        canvas.drawLine(at, at - dir * (8 + ease * 30), trail);
      }
    }
  }

  @override
  bool shouldRepaint(_DissolveParticlesPainter old) =>
      old.progress != progress || old.center != center || old.fromDark != fromDark;
}
