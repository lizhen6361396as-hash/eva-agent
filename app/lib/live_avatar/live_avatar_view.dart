// 轻量 Live2D 风格动态立绘的绘制层：只靠本地时钟和本地图片，
// 没有网络、没有模型、没有视频解码。单图模式做呼吸、轻摆、点按偏头；
// 有分层素材（eyes/eyes_closed、mouth/mouth_smile）时才有眨眼和微笑。
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'live_avatar_rig.dart';

enum LiveAvatarMood { idle, listening, thinking, speaking, happy }

class LiveAvatarView extends StatefulWidget {
  const LiveAvatarView({
    super.key,
    required this.rig,
    this.mood = LiveAvatarMood.idle,
    this.smile = false,
    this.animate = true,
  });

  final LiveAvatarRig rig;
  final LiveAvatarMood mood;

  /// 对话出现开心内容时置 true：保持约 2 秒后自动回落。
  final bool smile;
  final bool animate;

  @override
  State<LiveAvatarView> createState() => _LiveAvatarViewState();
}

class _LiveAvatarViewState extends State<LiveAvatarView>
    with SingleTickerProviderStateMixin {
  final math.Random _random = math.Random();
  Ticker? _ticker;
  double _t = 0;
  double _lastFrame = -1;
  double _nextBlink = 3.0;
  double _blinkUntil = -1;
  double _smileUntil = -1;
  double _touchStart = -99;
  double _touchDir = 1;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _ticker = createTicker(_onTick)..start();
    }
  }

  @override
  void didUpdateWidget(covariant LiveAvatarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.smile && !oldWidget.smile) {
      _smileUntil = _t + 2.0;
    }
    if (widget.animate != oldWidget.animate) {
      if (widget.animate) {
        _ticker ??= createTicker(_onTick);
        _ticker!.start();
      } else {
        _ticker?.stop();
      }
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    _t = elapsed.inMicroseconds / 1000000.0;
    // 约 30fps：小窗口不需要满帧，省电也省重绘。
    if (_t - _lastFrame < 0.033) return;
    _lastFrame = _t;
    if (_t >= _nextBlink) {
      _blinkUntil = _t + 0.13;
      _nextBlink = _t + 2.8 + _random.nextDouble() * 3.4;
    }
    if (mounted) setState(() {});
  }

  void _onTapDown(TapDownDetails details) {
    final width = context.size?.width ?? 1;
    _touchDir = details.localPosition.dx >= width / 2 ? 1 : -1;
    _touchStart = _t;
    if (widget.rig.hasBlink) _blinkUntil = _t + 0.14;
    if (widget.rig.hasSmile) _smileUntil = _t + 1.6;
    setState(() {});
  }

  ImageProvider<Object> _provider(LiveAvatarRig rig, String src) {
    final dir = rig.dir;
    if (dir == null) return AssetImage(src);
    return FileImage(File('${dir.path}/$src'));
  }

  @override
  Widget build(BuildContext context) {
    final rig = widget.rig;
    return LayoutBuilder(
      builder: (context, constraints) {
        final layoutWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 128.0;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final cacheWidth = (layoutWidth * dpr).round().clamp(64, 1024);
        final cacheHeight = (cacheWidth * rig.height / rig.width).round().clamp(
          64,
          1536,
        );
        final unit = layoutWidth / 128.0;
        final t = _t;

        final breath = math.sin(t * 2 * math.pi / 4.0);
        final sway = math.sin(t * 2 * math.pi / 7.2);
        final drift = math.sin(t * 2 * math.pi / 9.4 + 0.7);
        var angle = sway * 0.010;
        var dx = drift * 1.2 * unit;
        var dy = breath * 1.6 * unit;
        var scale = 1.0 + breath * 0.004;
        switch (widget.mood) {
          case LiveAvatarMood.idle:
            break;
          case LiveAvatarMood.listening:
            angle += 0.014;
            dy -= 0.6 * unit;
            break;
          case LiveAvatarMood.thinking:
            angle -= 0.010;
            dy -= 0.4 * unit;
            break;
          case LiveAvatarMood.speaking:
            angle += math.sin(t * 2 * math.pi / 3.6) * 0.006;
            break;
          case LiveAvatarMood.happy:
            scale += 0.006;
            dy -= (0.8 + math.sin(t * 2 * math.pi / 2.4) * 0.6) * unit;
            break;
        }
        final touchAge = t - _touchStart;
        if (touchAge >= 0 && touchAge < 0.95) {
          final k = math.sin(math.pi * (touchAge / 0.95));
          angle += _touchDir * k * 0.052;
          dx += _touchDir * k * 2.2 * unit;
        }

        final blinking = t < _blinkUntil && rig.hasBlink;
        final smiling = t < _smileUntil && rig.hasSmile;
        final layers = <Widget>[];
        for (final layer in rig.layers) {
          if (layer.id == 'eyes' && blinking) continue;
          if (layer.id == 'eyes_closed' && !blinking) continue;
          if (layer.id == 'mouth' && smiling) continue;
          if (layer.id.startsWith('mouth_smile') && !smiling) continue;
          layers.add(
            Image(
              image: ResizeImage(
                _provider(rig, layer.src),
                width: cacheWidth,
                height: cacheHeight,
              ),
              fit: BoxFit.fill,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (context, error, stackTrace) =>
                  const SizedBox.shrink(),
            ),
          );
        }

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
                    aspectRatio: rig.width / rig.height,
                    child: Stack(fit: StackFit.expand, children: layers),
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
