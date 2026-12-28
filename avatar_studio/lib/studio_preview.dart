// 预览：和 EVA 的轻量动态立绘同一套本地动作——呼吸、轻摆、点按偏头；
// 睁眼/闭眼两张都选了才眨眼，嘴/微笑两张都选了才微笑。不联网、不调用模型。
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class StudioPreview extends StatefulWidget {
  const StudioPreview({
    super.key,
    this.base,
    this.eyes,
    this.eyesClosed,
    this.mouth,
    this.mouthSmile,
  });

  final Uint8List? base;
  final Uint8List? eyes;
  final Uint8List? eyesClosed;
  final Uint8List? mouth;
  final Uint8List? mouthSmile;

  bool get hasBlink => eyes != null && eyesClosed != null;
  bool get hasSmile => mouth != null && mouthSmile != null;

  @override
  State<StudioPreview> createState() => _StudioPreviewState();
}

class _StudioPreviewState extends State<StudioPreview> with SingleTickerProviderStateMixin {
  final math.Random _random = math.Random();
  Ticker? _ticker;
  double _t = 0;
  double _lastFrame = -1;
  double _nextBlink = 3.0;
  double _blinkUntil = -1;
  double _smileUntil = -1;
  double _touchStart = -99;
  double _touchDir = 1;
  double _lastWidth = 128;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    _t = elapsed.inMicroseconds / 1000000.0;
    if (_t - _lastFrame < 0.033) return;
    _lastFrame = _t;
    if (_t >= _nextBlink) {
      _blinkUntil = _t + 0.13;
      _nextBlink = _t + 2.8 + _random.nextDouble() * 3.4;
    }
    if (mounted) setState(() {});
  }

  void _onTapDown(TapDownDetails details) {
    _touchDir = details.localPosition.dx >= _lastWidth / 2 ? 1 : -1;
    _touchStart = _t;
    if (widget.hasBlink) _blinkUntil = _t + 0.14;
    if (widget.hasSmile) _smileUntil = _t + 1.6;
    setState(() {});
  }

  Widget _layer(Uint8List bytes) => Image.memory(
    bytes,
    fit: BoxFit.fill,
    gaplessPlayback: true,
    filterQuality: FilterQuality.medium,
  );

  @override
  Widget build(BuildContext context) {
    final base = widget.base;
    if (base == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('先选一张人物照片', style: TextStyle(color: Colors.white60, fontSize: 12)),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 128.0;
        _lastWidth = width;
        final unit = width / 128.0;
        final t = _t;
        final breath = math.sin(t * 2 * math.pi / 4.0);
        final sway = math.sin(t * 2 * math.pi / 7.2);
        final drift = math.sin(t * 2 * math.pi / 9.4 + 0.7);
        var angle = sway * 0.010;
        var dx = drift * 1.2 * unit;
        var dy = breath * 1.6 * unit;
        var scale = 1.0 + breath * 0.004;
        final touchAge = t - _touchStart;
        if (touchAge >= 0 && touchAge < 0.95) {
          final k = math.sin(math.pi * (touchAge / 0.95));
          angle += _touchDir * k * 0.052;
          dx += _touchDir * k * 2.2 * unit;
        }
        final blinking = t < _blinkUntil && widget.hasBlink;
        final smiling = t < _smileUntil && widget.hasSmile;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _onTapDown,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Transform.translate(
              offset: Offset(dx, dy),
              child: Transform.rotate(
                angle: angle,
                alignment: const Alignment(0, 0.85),
                child: Transform.scale(
                  scale: scale,
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _layer(base),
                        if (widget.eyes != null && !blinking) _layer(widget.eyes!),
                        if (widget.eyesClosed != null && blinking) _layer(widget.eyesClosed!),
                        if (widget.mouth != null && !smiling) _layer(widget.mouth!),
                        if (widget.mouthSmile != null && smiling) _layer(widget.mouthSmile!),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
