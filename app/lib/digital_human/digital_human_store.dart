import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'digital_human_pack.dart';

/// Digital human packs on disk:
/// `getApplicationSupportDirectory()/digital_human/<pack_id>/manifest.json`.
/// User-picked portraits are copied in; nothing goes into the gallery.
class DigitalHumanStore {
  DigitalHumanStore(this.root);

  static const defaultPackId = 'eva-default';
  static const _defaultIdleAsset = 'assets/digital_human/default_idle.jpg';

  final Directory root;

  static Future<DigitalHumanStore> open() async {
    final support = await getApplicationSupportDirectory();
    final directory = Directory('${support.path}/digital_human');
    await directory.create(recursive: true);
    return DigitalHumanStore(directory);
  }

  Future<List<DigitalHumanPack>> listPacks() async {
    final packs = <DigitalHumanPack>[];
    if (!await root.exists()) return packs;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final manifest = File('${entity.path}/manifest.json');
      if (!await manifest.exists()) continue;
      try {
        final raw = jsonDecode(await manifest.readAsString());
        if (raw is Map) {
          final pack = DigitalHumanPack.fromManifestJson(Map<String, dynamic>.from(raw));
          if (pack.id.isNotEmpty) packs.add(pack);
        }
      } catch (_) {
        // A damaged pack is skipped; the other saved characters stay usable.
      }
    }
    packs.sort((a, b) {
      if (a.id == defaultPackId) return -1;
      if (b.id == defaultPackId) return 1;
      return a.name.compareTo(b.name);
    });
    return packs;
  }

  Future<void> ensureDefaultPack() async {
    final directory = Directory('${root.path}/$defaultPackId');
    if (File('${directory.path}/manifest.json').existsSync()) return;
    await directory.create(recursive: true);
    final data = await rootBundle.load(_defaultIdleAsset);
    await File('${directory.path}/idle.jpg').writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
    await writePack(
      DigitalHumanPack(
        id: defaultPackId,
        name: '维洛',
        style: 'realistic',
        persona: '自信张扬、嘴硬心软的 EVA 风格助理。说话直接、带点傲气，但会在关键时刻认真帮忙。',
        idleFile: 'idle.jpg',
        updatedAt: DateTime.now().toIso8601String(),
      ),
    );
  }

  Future<void> writePack(DigitalHumanPack pack) async {
    final directory = pack.directory(root);
    await directory.create(recursive: true);
    final manifest = File('${directory.path}/manifest.json');
    final temp = File('${directory.path}/manifest.json.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(pack.toManifestJson()),
      flush: true,
    );
    await temp.rename(manifest.path);
  }

  Future<DigitalHumanPack> createPackFromImage(XFile image, {String name = '新数字人'}) async {
    final id = 'dh_${DateTime.now().millisecondsSinceEpoch}';
    final directory = Directory('${root.path}/$id');
    await directory.create(recursive: true);
    await File('${directory.path}/idle.jpg').writeAsBytes(await image.readAsBytes(), flush: true);
    final pack = DigitalHumanPack(
      id: id,
      name: name,
      style: 'realistic',
      idleFile: 'idle.jpg',
      updatedAt: DateTime.now().toIso8601String(),
    );
    await writePack(pack);
    return pack;
  }

  Future<DigitalHumanPack> addExpression(
    DigitalHumanPack pack,
    String expression,
    XFile image,
  ) async {
    final directory = pack.directory(root);
    await directory.create(recursive: true);
    final safeName = expression.replaceAll(RegExp(r'[^a-z0-9_]'), '');
    final filename = 'expression_$safeName.jpg';
    await File('${directory.path}/$filename').writeAsBytes(await image.readAsBytes(), flush: true);
    final expressions = Map<String, String>.from(pack.expressions)..[expression] = filename;
    final next = pack.copyWith(
      expressions: expressions,
      version: pack.version + 1,
      updatedAt: DateTime.now().toIso8601String(),
    );
    await writePack(next);
    return next;
  }

  Future<void> deletePack(DigitalHumanPack pack) async {
    final directory = pack.directory(root);
    if (!directory.path.startsWith('${root.path}/')) return;
    if (await directory.exists()) await directory.delete(recursive: true);
  }
}
