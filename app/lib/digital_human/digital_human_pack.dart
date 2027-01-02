import 'dart:io';

/// One saved outfit: a whole-costume description plus, once generated (P2),
/// the image file in the pack directory.
class DigitalHumanOutfit {
  const DigitalHumanOutfit({required this.name, this.file, this.prompt = ''});

  final String name;
  final String? file;
  final String prompt;

  factory DigitalHumanOutfit.fromJson(Map<String, dynamic> json) => DigitalHumanOutfit(
    name: json['name'] is String ? json['name'] as String : '默认',
    file: json['file'] is String ? json['file'] as String : null,
    prompt: json['prompt'] is String ? json['prompt'] as String : '',
  );

  Map<String, Object?> toJson() => {'name': name, 'file': file, 'prompt': prompt};
}

/// A saved digital human. Lives in
/// `getApplicationSupportDirectory()/digital_human/<id>/manifest.json`; asset
/// paths in the manifest are relative to that pack directory.
class DigitalHumanPack {
  const DigitalHumanPack({
    required this.id,
    required this.name,
    this.style = 'realistic',
    this.persona = '',
    this.idleFile,
    this.expressions = const {},
    this.outfits = const [],
    this.voiceId = 'eva_default',
    this.speed = 1.0,
    this.haloPreset = 'bluePurple',
    this.idleVideo,
    this.mouthBaseVideo,
    this.version = 1,
    this.updatedAt = '',
  });

  final String id;
  final String name;

  /// realistic | anime
  final String style;
  final String persona;
  final String? idleFile;

  /// Expression name (happy / serious / blink / …) to relative file.
  final Map<String, String> expressions;
  final List<DigitalHumanOutfit> outfits;
  final String voiceId;
  final double speed;
  final String haloPreset;

  /// Optional looping idle clip and the lip-sync base clip (P5).
  final String? idleVideo;
  final String? mouthBaseVideo;
  final int version;
  final String updatedAt;

  bool get isAnime => style == 'anime';

  Directory directory(Directory root) => Directory('${root.path}/$id');

  String? idlePath(Directory root) => resolve(root, idleFile);

  String? resolve(Directory root, String? relative) {
    if (relative == null || relative.isEmpty) return null;
    final path = relative.startsWith('/') ? relative : '${directory(root).path}/$relative';
    return File(path).existsSync() ? path : null;
  }

  Map<String, String> expressionPaths(Directory root) {
    final result = <String, String>{};
    for (final entry in expressions.entries) {
      final path = resolve(root, entry.value);
      if (path != null) result[entry.key] = path;
    }
    return result;
  }

  DigitalHumanPack copyWith({
    String? id,
    String? name,
    String? style,
    String? persona,
    Object? idleFile = _unset,
    Map<String, String>? expressions,
    List<DigitalHumanOutfit>? outfits,
    String? voiceId,
    double? speed,
    String? haloPreset,
    Object? idleVideo = _unset,
    Object? mouthBaseVideo = _unset,
    int? version,
    String? updatedAt,
  }) => DigitalHumanPack(
    id: id ?? this.id,
    name: name ?? this.name,
    style: style ?? this.style,
    persona: persona ?? this.persona,
    idleFile: identical(idleFile, _unset) ? this.idleFile : idleFile as String?,
    expressions: expressions ?? this.expressions,
    outfits: outfits ?? this.outfits,
    voiceId: voiceId ?? this.voiceId,
    speed: speed ?? this.speed,
    haloPreset: haloPreset ?? this.haloPreset,
    idleVideo: identical(idleVideo, _unset) ? this.idleVideo : idleVideo as String?,
    mouthBaseVideo: identical(mouthBaseVideo, _unset)
        ? this.mouthBaseVideo
        : mouthBaseVideo as String?,
    version: version ?? this.version,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toManifestJson() => {
    'id': id,
    'name': name,
    'style': style,
    'persona': persona,
    'idle': idleFile,
    'expressions': expressions,
    'outfits': [for (final outfit in outfits) outfit.toJson()],
    'voice': {'id': voiceId, 'speed': speed},
    'halo': {'preset': haloPreset},
    if (idleVideo != null) 'idleVideo': idleVideo,
    if (mouthBaseVideo != null) 'mouthBaseVideo': mouthBaseVideo,
    'version': version,
    'updatedAt': updatedAt,
  };

  factory DigitalHumanPack.fromManifestJson(Map<String, dynamic> json) {
    final expressions = <String, String>{};
    final rawExpressions = json['expressions'];
    if (rawExpressions is Map) {
      rawExpressions.forEach((key, value) {
        if (key is String && value is String && value.isNotEmpty) expressions[key] = value;
      });
    }
    final outfits = <DigitalHumanOutfit>[];
    final rawOutfits = json['outfits'];
    if (rawOutfits is List) {
      for (final item in rawOutfits) {
        if (item is Map) {
          outfits.add(DigitalHumanOutfit.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final voice = json['voice'] is Map
        ? Map<String, dynamic>.from(json['voice'] as Map)
        : const <String, dynamic>{};
    final halo = json['halo'] is Map
        ? Map<String, dynamic>.from(json['halo'] as Map)
        : const <String, dynamic>{};
    return DigitalHumanPack(
      id: json['id'] is String ? json['id'] as String : '',
      name: json['name'] is String && (json['name'] as String).trim().isNotEmpty
          ? json['name'] as String
          : '数字人',
      style: json['style'] == 'anime' ? 'anime' : 'realistic',
      persona: json['persona'] is String ? json['persona'] as String : '',
      idleFile: json['idle'] is String ? json['idle'] as String : null,
      expressions: expressions,
      outfits: outfits,
      voiceId: voice['id'] is String && (voice['id'] as String).isNotEmpty
          ? voice['id'] as String
          : 'eva_default',
      speed: voice['speed'] is num ? (voice['speed'] as num).toDouble() : 1.0,
      haloPreset: halo['preset'] is String ? halo['preset'] as String : 'bluePurple',
      idleVideo: json['idleVideo'] is String ? json['idleVideo'] as String : null,
      mouthBaseVideo: json['mouthBaseVideo'] is String ? json['mouthBaseVideo'] as String : null,
      version: json['version'] is num ? (json['version'] as num).toInt() : 1,
      updatedAt: json['updatedAt'] is String ? json['updatedAt'] as String : '',
    );
  }
}

const Object _unset = Object();
