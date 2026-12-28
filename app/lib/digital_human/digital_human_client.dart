// EVA 真人数字人：HTTP 客户端（dart:io，不新增第三方依赖）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'digital_human_state.dart' show normalizeDigitalHumanBaseUrl;

class DigitalHumanCue {
  const DigitalHumanCue({required this.start, required this.end, required this.text});

  factory DigitalHumanCue.fromJson(Map<String, dynamic> json) => DigitalHumanCue(
    start: ((json['start_s'] as num?) ?? 0).toDouble(),
    end: ((json['end_s'] as num?) ?? 0).toDouble(),
    text: '${json['text'] ?? ''}',
  );

  final double start;
  final double end;
  final String text;
}

class DigitalHumanTask {
  DigitalHumanTask.fromJson(Map<String, dynamic> raw)
    : taskId = '${raw['task_id'] ?? ''}',
      status = '${raw['status'] ?? ''}',
      progress = ((raw['progress'] as num?) ?? 0).toDouble(),
      videoUrl = raw['video_url'] is String ? raw['video_url'] as String : null,
      audioUrl = raw['audio_url'] is String ? raw['audio_url'] as String : null,
      subtitleUrl = raw['subtitle_url'] is String ? raw['subtitle_url'] as String : null,
      duration = (raw['duration'] as num?)?.toDouble(),
      directive = raw['directive'] is Map ? Map<String, dynamic>.from(raw['directive'] as Map) : null,
      subtitles = (raw['subtitles'] is List ? raw['subtitles'] as List : const [])
          .whereType<Map>()
          .map((e) => DigitalHumanCue.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
      error = _errorText(raw['error']),
      cacheHit = raw['cache_hit'] == true;

  final String taskId;
  final String status;
  final double progress;
  final String? videoUrl;
  final String? audioUrl;
  final String? subtitleUrl;
  final double? duration;
  final Map<String, dynamic>? directive;
  final List<DigitalHumanCue> subtitles;
  final String? error;
  final bool cacheHit;

  bool get isTerminal => status == 'COMPLETED' || status == 'FAILED' || status == 'CANCELLED';
  String get text => '${directive?['text'] ?? ''}';
  String get emotion => '${directive?['emotion'] ?? 'neutral'}';

  static String? _errorText(Object? raw) {
    if (raw == null) return null;
    if (raw is String) return raw;
    if (raw is Map) {
      final message = raw['message'];
      if (message is String && message.isNotEmpty) return message;
      return jsonEncode(raw);
    }
    return '$raw';
  }
}

class DigitalHumanAsset {
  const DigitalHumanAsset({required this.role, required this.kind, required this.name, required this.url});

  factory DigitalHumanAsset.fromJson(Map<String, dynamic> json) => DigitalHumanAsset(
    role: '${json['role'] ?? ''}',
    kind: '${json['kind'] ?? ''}',
    name: '${json['name'] ?? ''}',
    url: '${json['url'] ?? ''}',
  );

  final String role;
  final String kind;
  final String name;
  final String url;
}

class DigitalHumanClient {
  DigitalHumanClient({
    required String baseUrl,
    this.apiKey = '',
    this.timeout = const Duration(seconds: 20),
  }) : baseUrl = normalizeDigitalHumanBaseUrl(baseUrl);

  final String baseUrl;
  final String apiKey;
  final Duration timeout;

  Uri resolve(String pathOrUrl) {
    if (pathOrUrl.startsWith('http://') || pathOrUrl.startsWith('https://')) return Uri.parse(pathOrUrl);
    final path = pathOrUrl.startsWith('/') ? pathOrUrl : '/$pathOrUrl';
    return Uri.parse('$baseUrl$path');
  }

  void _authorize(HttpClientRequest request) {
    if (apiKey.isNotEmpty) request.headers.set('X-API-Key', apiKey);
  }

  String _errorMessage(int statusCode, String body) {
    if (body.isEmpty) return 'HTTP $statusCode';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is String) return 'HTTP $statusCode：$detail';
        if (detail is Map && detail['message'] is String) return 'HTTP $statusCode：${detail['message']}';
        final error = decoded['error'];
        if (error is Map && error['message'] is String) return 'HTTP $statusCode：${error['message']}';
      }
    } catch (_) {
      // 非 JSON 错误体：原样截断显示
    }
    return 'HTTP $statusCode：${body.length > 160 ? body.substring(0, 160) : body}';
  }

  Future<Map<String, dynamic>> _sendJson(String method, String path, [Map<String, dynamic>? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    final uri = resolve(path);
    try {
      final request = await client.openUrl(method, uri).timeout(timeout);
      _authorize(request);
      if (body != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(_errorMessage(response.statusCode, text), uri: uri);
      }
      if (text.isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(text);
      if (decoded is! Map) throw const FormatException('数字人服务返回的不是 JSON 对象');
      return Map<String, dynamic>.from(decoded);
    } finally {
      client.close(force: true);
    }
  }

  Future<DigitalHumanTask> render({
    required String text,
    String? emotion,
    String? expression,
    String? action,
    String? voiceId,
    double? speed,
    String? sessionId,
    String? messageId,
    String renderMode = 'pre_render',
  }) async {
    final raw = await _sendJson('POST', '/api/avatar/render', {
      'text': text.trim(),
      if (emotion != null) 'emotion': emotion,
      if (expression != null) 'expression': expression,
      if (action != null) 'action': action,
      if (voiceId != null) 'voice_id': voiceId,
      if (speed != null) 'speed': speed,
      if (sessionId != null) 'session_id': sessionId,
      if (messageId != null) 'message_id': messageId,
      'render_mode': renderMode,
    });
    return DigitalHumanTask.fromJson(raw);
  }

  Future<DigitalHumanTask> preview({String? text}) async {
    final raw = await _sendJson('POST', '/api/avatar/preview', {if (text != null) 'text': text});
    return DigitalHumanTask.fromJson(raw);
  }

  Future<DigitalHumanTask> getTask(String taskId) async =>
      DigitalHumanTask.fromJson(await _sendJson('GET', '/api/avatar/task/$taskId'));

  Future<DigitalHumanTask> cancel(String taskId) async =>
      DigitalHumanTask.fromJson(await _sendJson('DELETE', '/api/avatar/task/$taskId'));

  Future<DigitalHumanTask> retry(String taskId) async =>
      DigitalHumanTask.fromJson(await _sendJson('POST', '/api/avatar/task/$taskId/retry'));

  Future<List<DigitalHumanAsset>> assets() async {
    final raw = await _sendJson('GET', '/api/avatar/assets');
    final list = raw['assets'];
    if (list is! List) return const [];
    return list.whereType<Map>().map((e) => DigitalHumanAsset.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<Map<String, dynamic>> health() => _sendJson('GET', '/api/avatar/health');

  Future<File> download(String pathOrUrl, String localPath) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    final uri = resolve(pathOrUrl);
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      _authorize(request);
      final response = await request.close().timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) {
        final body = await utf8.decoder.bind(response).join().timeout(timeout);
        throw HttpException(_errorMessage(response.statusCode, body), uri: uri);
      }
      final file = File(localPath);
      await file.parent.create(recursive: true);
      final tmp = File('$localPath.tmp');
      final sink = tmp.openWrite();
      try {
        await sink.addStream(response.timeout(const Duration(seconds: 60)));
      } finally {
        await sink.close();
      }
      await tmp.rename(localPath);
      return file;
    } finally {
      client.close(force: true);
    }
  }
}
