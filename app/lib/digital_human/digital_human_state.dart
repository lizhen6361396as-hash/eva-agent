// EVA 真人数字人：客户端偏好（服务地址 / API Key / 开关），持久化到 SharedPreferences。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DigitalHumanSettings {
  const DigitalHumanSettings({
    this.baseUrl = 'http://127.0.0.1:8765',
    this.apiKey = '',
    this.enabled = false,
    this.voiceId = 'eva_default',
    this.speed = 1.0,
  });

  final String baseUrl;
  final String apiKey;
  final bool enabled;
  final String voiceId;
  final double speed;

  DigitalHumanSettings copyWith({String? baseUrl, String? apiKey, bool? enabled, String? voiceId, double? speed}) =>
      DigitalHumanSettings(
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        enabled: enabled ?? this.enabled,
        voiceId: voiceId ?? this.voiceId,
        speed: speed ?? this.speed,
      );
}

String normalizeDigitalHumanBaseUrl(String value) {
  var v = value.trim();
  if (v.isEmpty) v = 'http://127.0.0.1:8765';
  if (!v.startsWith('http://') && !v.startsWith('https://')) v = 'http://$v';
  while (v.endsWith('/')) {
    v = v.substring(0, v.length - 1);
  }
  return v;
}

class DigitalHumanSettingsController extends AsyncNotifier<DigitalHumanSettings> {
  static const _baseUrlKey = 'digital_human.base_url';
  static const _apiKeyKey = 'digital_human.api_key';
  static const _enabledKey = 'digital_human.enabled';
  static const _voiceIdKey = 'digital_human.voice_id';
  static const _speedKey = 'digital_human.speed';

  @override
  Future<DigitalHumanSettings> build() async {
    final prefs = await SharedPreferences.getInstance();
    return DigitalHumanSettings(
      baseUrl: normalizeDigitalHumanBaseUrl(prefs.getString(_baseUrlKey) ?? 'http://127.0.0.1:8765'),
      apiKey: prefs.getString(_apiKeyKey) ?? '',
      enabled: prefs.getBool(_enabledKey) ?? false,
      voiceId: prefs.getString(_voiceIdKey) ?? 'eva_default',
      speed: prefs.getDouble(_speedKey) ?? 1.0,
    );
  }

  Future<void> save(DigitalHumanSettings next) async {
    final normalized = next.copyWith(
      baseUrl: normalizeDigitalHumanBaseUrl(next.baseUrl),
      voiceId: next.voiceId.trim().isEmpty ? 'eva_default' : next.voiceId.trim(),
      speed: next.speed.clamp(0.5, 2.0).toDouble(),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_baseUrlKey, normalized.baseUrl);
    await prefs.setString(_apiKeyKey, normalized.apiKey);
    await prefs.setBool(_enabledKey, normalized.enabled);
    await prefs.setString(_voiceIdKey, normalized.voiceId);
    await prefs.setDouble(_speedKey, normalized.speed);
    if (ref.mounted) state = AsyncData(normalized);
  }

  Future<void> setEnabled(bool enabled) async {
    final current = state.value;
    final settings = current != null ? current : await ref.read(digitalHumanSettingsProvider.future);
    await save(settings.copyWith(enabled: enabled));
  }
}

final digitalHumanSettingsProvider = AsyncNotifierProvider<DigitalHumanSettingsController, DigitalHumanSettings>(
  DigitalHumanSettingsController.new,
);
