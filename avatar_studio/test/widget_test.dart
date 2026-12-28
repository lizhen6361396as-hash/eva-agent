import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:eva_avatar_studio/main.dart';
import 'package:eva_avatar_studio/rig_bundle.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Uint8List> _samplePng() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 8, 8), ui.Paint()..color = const ui.Color(0xFFAA5533));
  final picture = recorder.endRecording();
  final image = await picture.toImage(8, 8);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  testWidgets('打开立绘工坊显示标题', (tester) async {
    await tester.pumpWidget(const AvatarStudioApp());
    expect(find.text('EVA 立绘工坊'), findsOneWidget);
    expect(find.text('选择人物照片'), findsOneWidget);
  });

  test('导出 ZIP 含 rig.json 与 512x768 的 body.png', () async {
    final png = await _samplePng();
    final result = await buildRigZip(bodyPng: png, name: '测试');
    final archive = ZipDecoder().decodeBytes(result.bytes);
    final names = archive.files.map((file) => file.name).toSet();
    expect(names, containsAll(<String>['rig.json', 'body.png']));
    final rig = jsonDecode(utf8.decode(archive.findFile('rig.json')!.content as List<int>)) as Map<String, dynamic>;
    expect(rig['name'], '测试');
    expect(rig['width'], 512);
    expect(rig['height'], 768);
    expect((rig['layers'] as List).length, 1);
    expect(result.layers, <String>['body']);
  });
}
