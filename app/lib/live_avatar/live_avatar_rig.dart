// 轻量动态立绘：只认本地的分层素材。默认是内置单图（呼吸/轻摆/点按偏头），
// 导入包含 rig.json 的分层包后，layers 里出现 eyes_closed / mouth_smile 即可眨眼/微笑。
import 'dart:convert';
import 'dart:io';

class LiveAvatarLayer {
  const LiveAvatarLayer({required this.id, required this.src, this.z = 0});

  final String id;

  /// 内置素材时是 asset 路径；导入素材时是 rig 目录下的相对文件名。
  final String src;
  final int z;

  factory LiveAvatarLayer.fromJson(Map<String, dynamic> json) =>
      LiveAvatarLayer(
        id: '${json['id'] ?? ''}',
        src: '${json['src'] ?? ''}',
        z: (json['z'] as num?)?.toInt() ?? 0,
      );
}

class LiveAvatarRig {
  const LiveAvatarRig({
    required this.name,
    required this.width,
    required this.height,
    required this.layers,
    this.dir,
  });

  final String name;
  final int width;
  final int height;
  final List<LiveAvatarLayer> layers;

  /// 空 = App 内置单图。
  final Directory? dir;

  bool get hasBlink => layers.any(
    (l) => l.id == 'eyes_closed' && layers.any((o) => o.id == 'eyes'),
  );
  bool get hasSmile =>
      layers.any((l) => l.id == 'mouth_smile' || l.id == 'mouth_smile_1');

  static const LiveAvatarRig builtIn = LiveAvatarRig(
    name: '维罗',
    width: 512,
    height: 768,
    layers: [LiveAvatarLayer(id: 'body', src: 'assets/live_avatar/velon.jpg')],
  );

  static Future<LiveAvatarRig> loadFromDirectory(Directory dir) async {
    final file = File('${dir.path}/rig.json');
    if (!await file.exists()) {
      throw const FormatException('缺少 rig.json');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) {
      throw const FormatException('rig.json 不是 JSON 对象');
    }
    final rig = LiveAvatarRig.fromJson(
      Map<String, dynamic>.from(decoded),
      dir: dir,
    );
    if (rig.layers.isEmpty) {
      throw const FormatException('rig.json 里没有图层');
    }
    for (final layer in rig.layers) {
      if (layer.src.isEmpty) {
        throw const FormatException('图层缺少 src');
      }
      if (!await File('${dir.path}/${layer.src}').exists()) {
        throw FormatException('缺少图层文件：${layer.src}');
      }
    }
    return rig;
  }

  factory LiveAvatarRig.fromJson(Map<String, dynamic> json, {Directory? dir}) {
    final layers = <LiveAvatarLayer>[];
    final rawLayers = json['layers'];
    if (rawLayers is List) {
      for (final item in rawLayers) {
        if (item is Map) {
          final layer = LiveAvatarLayer.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (layer.id.isNotEmpty && layer.src.isNotEmpty) layers.add(layer);
        }
      }
    }
    layers.sort((a, b) => a.z.compareTo(b.z));
    return LiveAvatarRig(
      name: '${json['name'] ?? '维罗'}',
      width: ((json['width'] as num?) ?? 512).toInt().clamp(64, 2048),
      height: ((json['height'] as num?) ?? 768).toInt().clamp(64, 2048),
      layers: List.unmodifiable(layers),
      dir: dir,
    );
  }
}
