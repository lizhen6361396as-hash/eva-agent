// 裁剪：把选中的照片铺满 512×768 画布。单指拖动、双指缩放，完成后导出 PNG。
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class CropPage extends StatefulWidget {
  const CropPage({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> {
  ui.Image? _image;
  Size _imageSize = Size.zero;
  Size _box = Size.zero;
  double _zoom = 1.0;
  Offset _pan = Offset.zero;
  double _startZoom = 1.0;
  Offset _startPan = Offset.zero;
  Offset _startFocal = Offset.zero;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image = frame.image;
        _imageSize = Size(frame.image.width.toDouble(), frame.image.height.toDouble());
      });
    } catch (e) {
      if (mounted) setState(() => _error = '无法读取这张图片：$e');
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  double _coverScale(Size box) {
    final img = _imageSize;
    if (img.isEmpty) return 1;
    return math.max(box.width / img.width, box.height / img.height);
  }

  void _clampPan(Size box) {
    final img = _imageSize;
    final scale = _coverScale(box) * _zoom;
    final dw = img.width * scale;
    final dh = img.height * scale;
    final maxDx = math.max(0.0, (dw - box.width) / 2);
    final maxDy = math.max(0.0, (dh - box.height) / 2);
    _pan = Offset(_pan.dx.clamp(-maxDx, maxDx).toDouble(), _pan.dy.clamp(-maxDy, maxDy).toDouble());
  }

  Future<void> _done() async {
    final image = _image;
    if (image == null || _box.isEmpty) return;
    final box = _box;
    final scale = _coverScale(box) * _zoom;
    final dw = _imageSize.width * scale;
    final dh = _imageSize.height * scale;
    final left = (box.width - dw) / 2 + _pan.dx;
    final top = (box.height - dh) / 2 + _pan.dy;
    final srcW = box.width / scale;
    final srcH = box.height / scale;
    final srcX = (-left / scale).clamp(0.0, math.max(0.0, _imageSize.width - srcW)).toDouble();
    final srcY = (-top / scale).clamp(0.0, math.max(0.0, _imageSize.height - srcH)).toDouble();
    try {
      final png = await _renderPng(image, ui.Rect.fromLTWH(srcX, srcY, srcW, srcH));
      if (mounted) Navigator.of(context).pop(png);
    } catch (e) {
      if (mounted) setState(() => _error = '导出失败：$e');
    }
  }

  Future<Uint8List> _renderPng(ui.Image image, ui.Rect src) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, 512, 768));
    canvas.drawImageRect(
      image,
      src,
      const ui.Rect.fromLTWH(0, 0, 512, 768),
      ui.Paint()
        ..filterQuality = ui.FilterQuality.medium
        ..isAntiAlias = true,
    );
    final picture = recorder.endRecording();
    final out = await picture.toImage(512, 768);
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    out.dispose();
    if (data == null) throw StateError('PNG 编码失败');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('调整位置'),
        actions: [
          TextButton(onPressed: _image == null ? null : _done, child: const Text('完成')),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final box = Size(constraints.maxWidth, constraints.maxHeight);
                      _box = box;
                      final image = _image;
                      if (image == null) {
                        return Center(
                          child: _error == null
                              ? const CircularProgressIndicator(strokeWidth: 2)
                              : Text(_error!, style: theme.textTheme.bodySmall),
                        );
                      }
                      _clampPan(box);
                      final scale = _coverScale(box) * _zoom;
                      final dw = _imageSize.width * scale;
                      final dh = _imageSize.height * scale;
                      final left = (box.width - dw) / 2 + _pan.dx;
                      final top = (box.height - dh) / 2 + _pan.dy;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: (details) {
                          _startZoom = _zoom;
                          _startPan = _pan;
                          _startFocal = details.focalPoint;
                        },
                        onScaleUpdate: (details) {
                          setState(() {
                            _zoom = (_startZoom * details.scale).clamp(1.0, 4.0);
                            _pan = _startPan + (details.focalPoint - _startFocal);
                            _clampPan(box);
                          });
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Stack(
                            children: [
                              Positioned(
                                left: left,
                                top: top,
                                width: dw,
                                height: dh,
                                child: Image.memory(
                                  widget.bytes,
                                  fit: BoxFit.fill,
                                  gaplessPlayback: true,
                                  filterQuality: FilterQuality.medium,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Text(
              '拖动调整位置，双指缩放（最大 4 倍）；点「完成」会导出 512×768 的 PNG。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
