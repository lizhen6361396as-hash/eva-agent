// 开屏动画的在线资源目录：远端 manifest JSON → 可下载/可内置的资源条目。
//
// 远端源按顺序尝试（GitHub raw → jsDelivr），都拿不到或拿到空目录时退回
// `assets/eva/eva_splash_catalog.json` 的离线副本。两者 schema 相同：
//   {"version":1, "items":[{"id","title","description"?,"kind"?,"preview"?,
//    "asset"?,"urls":["https://…", …],"bytes"?,"sha256"?}]}
// `asset` 是打进 App 的内置资源（assets/ 开头），`urls` 是 https 下载源（多个镜像按序重试）。
// 下载的字节上限与 `LaunchImport` 一致（图片/动图 8 MB，视频 30 MB），哈希可选。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:http/http.dart' as http;

import '../launch/custom_launch.dart';

const evaSplashManifestVersion = 1;
const evaSplashManifestMaxBytes = 256 * 1024;
const evaSplashCatalogAsset = 'assets/eva/eva_splash_catalog.json';

/// 编译期覆盖：`--dart-define=EVA_SPLASH_FEED=https://…/eva-splash.json`。
const _feedDefine = String.fromEnvironment('EVA_SPLASH_FEED');

/// 在线目录的远端源，按顺序尝试。
List<Uri> evaSplashFeedUris() => [
  if (_feedDefine.isNotEmpty) ?_httpsUri(_feedDefine),
  Uri.parse('https://raw.githubusercontent.com/lizhen6361396as-hash/eva-agent/main/eva-splash.json'),
  Uri.parse('https://cdn.jsdelivr.net/gh/lizhen6361396as-hash/eva-agent@main/eva-splash.json'),
];

Uri? _httpsUri(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  return uri;
}

/// What the resource is; shown as a badge and used to pick a file-size hint.
enum EvaSplashKind {
  image('静态图片'),
  animation('动图'),
  video('视频');

  const EvaSplashKind(this.label);

  final String label;

  static EvaSplashKind? byName(Object? value) => switch (value) {
    'image' => image,
    'animation' => animation,
    'video' => video,
    _ => null,
  };
}

/// One selectable splash screen: a bundled animation or a file downloaded from [urls].
class EvaSplashResource {
  const EvaSplashResource({
    required this.id,
    required this.title,
    required this.urls,
    this.description = '',
    this.kind = EvaSplashKind.animation,
    this.preview,
    this.assetPath,
    this.bytes,
    this.sha256,
  });

  final String id;
  final String title;
  final String description;
  final EvaSplashKind kind;

  /// A bundled asset (`assets/…`) or an https preview URL; null falls back to [assetPath].
  final String? preview;

  /// Bundled media (`assets/…`); when set the resource is applied without the network.
  final String? assetPath;

  /// https download sources, tried in order.
  final List<Uri> urls;

  final int? bytes;
  final String? sha256;

  bool get builtIn => assetPath != null;

  /// Preview for [Image.asset] / [Image.network]; null when there is nothing to show.
  String? get previewSource => preview ?? assetPath;

  String? get sizeLabel => switch (bytes) {
    final b? when b >= 1024 * 1024 => '${(b / (1024 * 1024)).toStringAsFixed(1)} MB',
    final b? when b >= 1024 => '${(b / 1024).round()} KB',
    final b? => '$b B',
    _ => null,
  };
}

/// The gallery manifest as received is untrusted input: invalid entries are skipped,
/// only https URLs are accepted, and an unusable document throws [FormatException].
List<EvaSplashResource> parseEvaSplashManifest(String body) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } catch (_) {
    throw const FormatException('开屏资源目录不是有效的 JSON');
  }
  if (raw is! Map || raw['version'] != evaSplashManifestVersion) {
    throw const FormatException('开屏资源目录版本不受支持');
  }
  final items = raw['items'];
  if (items is! List) throw const FormatException('开屏资源目录缺少 items');
  final seen = <String>{};
  final resources = <EvaSplashResource>[];
  for (final item in items) {
    if (item is! Map) continue;
    final id = item['id'];
    final title = item['title'];
    if (id is! String || !RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$').hasMatch(id) || !seen.add(id)) continue;
    if (title is! String || title.trim().isEmpty || title.runes.length > 48) continue;
    final rawAsset = item['asset'];
    final asset =
        rawAsset is String && rawAsset.startsWith('assets/') && rawAsset.length <= 200 && !rawAsset.contains('..')
        ? rawAsset
        : null;
    final rawUrls = item['urls'];
    final urls = <Uri>[];
    if (rawUrls is List) {
      for (final entry in rawUrls) {
        final uri = entry is String ? _httpsUri(entry) : null;
        if (uri != null && !urls.contains(uri)) urls.add(uri);
      }
    }
    if (asset == null && urls.isEmpty) {
      seen.remove(id);
      continue;
    }
    final description = item['description'];
    final kind = EvaSplashKind.byName(item['kind']) ?? EvaSplashKind.animation;
    final rawPreview = item['preview'];
    final preview =
        rawPreview is String &&
            rawPreview.isNotEmpty &&
            (rawPreview.startsWith('assets/')
                ? rawPreview.length <= 200 && !rawPreview.contains('..')
                : _httpsUri(rawPreview) != null)
        ? rawPreview
        : null;
    final bytes = item['bytes'];
    final sha = item['sha256'];
    resources.add(
      EvaSplashResource(
        id: id,
        title: title.trim(),
        description: description is String ? description.trim() : '',
        kind: kind,
        preview: preview,
        assetPath: asset,
        urls: List.unmodifiable(urls),
        bytes: bytes is int && bytes > 0 && bytes <= CustomLaunch.maxVideoBytes ? bytes : null,
        sha256: sha is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(sha) ? sha : null,
      ),
    );
    if (resources.length >= 40) break;
  }
  return resources;
}

/// Loads the gallery: remote feeds first, then the bundled offline copy.
class EvaSplashCatalog {
  EvaSplashCatalog({http.Client Function()? clientFactory, List<Uri>? feeds, AssetBundle? bundle})
    : _clientFactory = clientFactory ?? http.Client.new,
      _feeds = feeds ?? evaSplashFeedUris(),
      _bundle = bundle ?? rootBundle;

  final http.Client Function() _clientFactory;
  final List<Uri> _feeds;
  final AssetBundle _bundle;

  Future<List<EvaSplashResource>> load() async {
    for (final feed in _feeds) {
      try {
        final resources = await _fetch(feed);
        if (resources.isNotEmpty) return resources;
      } catch (_) {
        // Try the next mirror; the bundled copy is the last resort.
      }
    }
    return parseEvaSplashManifest(await _bundle.loadString(evaSplashCatalogAsset));
  }

  Future<List<EvaSplashResource>> _fetch(Uri feed) async {
    final client = _clientFactory();
    try {
      final request = http.Request('GET', feed)..headers['Accept'] = 'application/json';
      final response = await client.send(request).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return const [];
      final body = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(const Duration(seconds: 20))) {
        if (body.length + chunk.length > evaSplashManifestMaxBytes) return const [];
        body.add(chunk);
      }
      return parseEvaSplashManifest(utf8.decode(body.takeBytes()));
    } finally {
      client.close();
    }
  }
}

/// Why a resource download did not produce a local file.
class EvaSplashDownloadException implements Exception {
  const EvaSplashDownloadException(this.code);

  /// `tooLarge` · `missing` · `http` · `empty` · `size` · `hash` · `network`.
  final String code;

  @override
  String toString() => 'EvaSplashDownloadException($code)';
}

/// Downloads [resource] into a temporary file under [directory], verifying its
/// byte limit, optional size and optional SHA-256. Mirrors are tried in order.
/// The caller owns the returned file and must delete it after importing.
Future<File> downloadEvaSplashResource({
  required EvaSplashResource resource,
  required Directory directory,
  void Function(int received, int? total)? onProgress,
  http.Client Function()? clientFactory,
}) async {
  if (resource.urls.isEmpty) throw const EvaSplashDownloadException('missing');
  await directory.create(recursive: true);
  var failure = 'network';
  for (final uri in resource.urls) {
    final client = (clientFactory ?? http.Client.new)();
    File? temp;
    var keep = false;
    try {
      final request = http.Request('GET', uri)..headers['User-Agent'] = 'eva-agent-splash';
      final response = await client.send(request).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        failure = 'http';
        continue;
      }
      temp = File('${directory.path}/splash-download-${DateTime.now().microsecondsSinceEpoch}');
      final total = response.contentLength;
      if (total != null && total > CustomLaunch.maxVideoBytes) {
        throw const EvaSplashDownloadException('tooLarge');
      }
      var received = 0;
      final sink = temp.openWrite();
      try {
        await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
          received += chunk.length;
          if (received > CustomLaunch.maxVideoBytes) {
            throw const EvaSplashDownloadException('tooLarge');
          }
          sink.add(chunk);
          onProgress?.call(received, total);
        }
      } finally {
        await sink.close();
      }
      if (received == 0) {
        failure = 'empty';
        continue;
      }
      if (resource.bytes != null && received != resource.bytes) {
        failure = 'size';
        continue;
      }
      if (resource.sha256 != null) {
        final digest = await crypto.sha256.bind(temp.openRead()).first;
        if (digest.toString() != resource.sha256) {
          failure = 'hash';
          continue;
        }
      }
      keep = true;
      return temp;
    } on EvaSplashDownloadException catch (error) {
      if (error.code == 'tooLarge') rethrow;
      failure = error.code;
    } catch (_) {
      failure = 'network';
    } finally {
      client.close();
      if (!keep && temp != null) {
        try {
          if (temp.existsSync()) temp.deleteSync();
        } catch (_) {
          // A stale temporary file is harmless; the import never reads it.
        }
      }
    }
  }
  throw EvaSplashDownloadException(failure);
}
