// 把 512×768 的画布 PNG 和可选的成对眼嘴图层，打成 EVA 可直接导入的立绘 ZIP。
// 限制与 EVA 导入器一致：ZIP ≤ 16 MiB、解压后文件合计 ≤ 32 MiB。
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';

const int kRigWidth = 512;
const int kRigHeight = 768;
const int kRigZipLimit = 16 * 1024 * 1024;
const int kRigTotalLimit = 32 * 1024 * 1024;

class RigBundleResult {
  const RigBundleResult({required this.bytes, required this.layers, this.skipped = const []});

  final Uint8List bytes;
  final List<String> layers;
  final List<String> skipped;
}

/// 解码任意图片并画到 512×768 的透明画布上，输出 PNG（图层保留透明通道）。
Future<Uint8List> toCanvasPng(Uint8List raw) async {
  final codec = await ui.instantiateImageCodec(raw);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, 512, 768));
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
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
  } finally {
    image.dispose();
  }
}

Future<RigBundleResult> buildRigZip({
  required Uint8List bodyPng,
  required String name,
  Uint8List? eyes,
  Uint8List? eyesClosed,
  Uint8List? mouth,
  Uint8List? mouthSmile,
}) async {
  final skipped = <String>[];
  final blink = eyes != null && eyesClosed != null;
  final smile = mouth != null && mouthSmile != null;
  if ((eyes != null) != (eyesClosed != null)) {
    skipped.add('眨眼图层不成对，已跳过（需要「睁眼区」和「闭眼」两张）');
  }
  if ((mouth != null) != (mouthSmile != null)) {
    skipped.add('微笑图层不成对，已跳过（需要「嘴」和「微笑」两张）');
  }
  final archive = Archive();
  var total = 0;

  Future<void> addPng(String fileName, Uint8List raw) async {
    final png = await toCanvasPng(raw);
    total += png.length;
    if (total > kRigTotalLimit) throw StateError('素材合计超过 32 MB 上限');
    archive.add(ArchiveFile.bytes(fileName, png));
  }

  await addPng('body.png', bodyPng);
  if (blink) {
    await addPng('eyes.png', eyes);
    await addPng('eyes_closed.png', eyesClosed);
  }
  if (smile) {
    await addPng('mouth.png', mouth);
    await addPng('mouth_smile.png', mouthSmile);
  }

  final layers = <Map<String, Object>>[
    {'id': 'body', 'src': 'body.png', 'z': 0},
    if (blink) ...<Map<String, Object>>[
      {'id': 'eyes', 'src': 'eyes.png', 'z': 1},
      {'id': 'eyes_closed', 'src': 'eyes_closed.png', 'z': 2},
    ],
    if (smile) ...<Map<String, Object>>[
      {'id': 'mouth', 'src': 'mouth.png', 'z': 3},
      {'id': 'mouth_smile', 'src': 'mouth_smile.png', 'z': 4},
    ],
  ];
  final trimmed = name.trim();
  final rig = <String, Object>{
    'name': trimmed.isEmpty ? '我的立绘' : trimmed,
    'width': kRigWidth,
    'height': kRigHeight,
    'layers': layers,
  };
  final rigBytes = utf8.encode(jsonEncode(rig));
  total += rigBytes.length;
  if (total > kRigTotalLimit) throw StateError('素材合计超过 32 MB 上限');
  archive.add(ArchiveFile.bytes('rig.json', rigBytes));

  final zip = Uint8List.fromList(ZipEncoder().encode(archive));
  if (zip.length > kRigZipLimit) throw StateError('ZIP 超过 16 MB 上限');
  return RigBundleResult(
    bytes: zip,
    layers: layers.map((layer) => layer['id'] as String).toList(growable: false),
    skipped: skipped,
  );
}
