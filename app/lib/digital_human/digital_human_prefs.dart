import 'package:flutter/foundation.dart';

/// The digital human's mode switch: 闲聊, or 语音下命令 to drive the current session.
enum DigitalHumanMode { chat, command }

/// 小窗 (half body) or 大卡 (bigger card with the control strip).
enum DigitalHumanFormFactor { small, big }

/// Local fallback (existing offline ASR + host model + system TTS) or the cloud
/// speech-to-speech service. Only the preference is stored in P1.
enum DigitalHumanVoiceSource { local, cloud }

const Object _unset = Object();

@immutable
class DigitalHumanPrefs {
  const DigitalHumanPrefs({
    this.enabled = false,
    this.selectedPackId,
    this.mode = DigitalHumanMode.chat,
    this.voiceSource = DigitalHumanVoiceSource.local,
    this.cloudUrl = '',
    this.chatEnabled = false,
    this.chatIntervalMinutes = 15,
    this.formFactor = DigitalHumanFormFactor.small,
    this.haloPreset = 'bluePurple',
    this.clickThrough = false,
    this.expression = 'neutral',
    this.voiceId = 'eva_default',
    this.voiceSpeed = 1.0,
    this.summaryEnabled = true,
    this.summaryThresholdSeconds = 60,
    this.chatQuietStartHour,
    this.chatQuietEndHour,
  });

  static const storageKey = 'digital_human_prefs';

  final bool enabled;
  final String? selectedPackId;
  final DigitalHumanMode mode;
  final DigitalHumanVoiceSource voiceSource;
  final String cloudUrl;

  /// Default off: idle chatter only when the user turns it on.
  final bool chatEnabled;
  final int chatIntervalMinutes;
  final DigitalHumanFormFactor formFactor;
  final String haloPreset;
  final bool clickThrough;
  final String expression;
  final String voiceId;
  final double voiceSpeed;

  /// Long-task summaries (P4). The threshold classifies a turn as "long".
  final bool summaryEnabled;
  final int summaryThresholdSeconds;
  final int? chatQuietStartHour;
  final int? chatQuietEndHour;

  String get modeWire => mode == DigitalHumanMode.command ? 'command' : 'chat';
  String get formFactorWire => formFactor == DigitalHumanFormFactor.big ? 'big' : 'small';
  String get voiceSourceWire => voiceSource == DigitalHumanVoiceSource.cloud ? 'cloud' : 'local';

  DigitalHumanPrefs copyWith({
    bool? enabled,
    Object? selectedPackId = _unset,
    DigitalHumanMode? mode,
    DigitalHumanVoiceSource? voiceSource,
    String? cloudUrl,
    bool? chatEnabled,
    int? chatIntervalMinutes,
    DigitalHumanFormFactor? formFactor,
    String? haloPreset,
    bool? clickThrough,
    String? expression,
    String? voiceId,
    double? voiceSpeed,
    bool? summaryEnabled,
    int? summaryThresholdSeconds,
    Object? chatQuietStartHour = _unset,
    Object? chatQuietEndHour = _unset,
  }) => DigitalHumanPrefs(
    enabled: enabled ?? this.enabled,
    selectedPackId: identical(selectedPackId, _unset)
        ? this.selectedPackId
        : selectedPackId as String?,
    mode: mode ?? this.mode,
    voiceSource: voiceSource ?? this.voiceSource,
    cloudUrl: cloudUrl ?? this.cloudUrl,
    chatEnabled: chatEnabled ?? this.chatEnabled,
    chatIntervalMinutes: chatIntervalMinutes ?? this.chatIntervalMinutes,
    formFactor: formFactor ?? this.formFactor,
    haloPreset: haloPreset ?? this.haloPreset,
    clickThrough: clickThrough ?? this.clickThrough,
    expression: expression ?? this.expression,
    voiceId: voiceId ?? this.voiceId,
    voiceSpeed: voiceSpeed ?? this.voiceSpeed,
    summaryEnabled: summaryEnabled ?? this.summaryEnabled,
    summaryThresholdSeconds: summaryThresholdSeconds ?? this.summaryThresholdSeconds,
    chatQuietStartHour: identical(chatQuietStartHour, _unset)
        ? this.chatQuietStartHour
        : chatQuietStartHour as int?,
    chatQuietEndHour: identical(chatQuietEndHour, _unset)
        ? this.chatQuietEndHour
        : chatQuietEndHour as int?,
  );

  factory DigitalHumanPrefs.fromJson(Map<String, dynamic> json) {
    T enumOf<T extends Enum>(List<T> values, Object? raw, T fallback) {
      if (raw is String) {
        for (final value in values) {
          if (value.name == raw) return value;
        }
      }
      return fallback;
    }

    int clampInt(Object? raw, int fallback, int min, int max) {
      if (raw is num) return raw.toInt().clamp(min, max).toInt();
      return fallback;
    }

    double clampDouble(Object? raw, double fallback, double min, double max) {
      if (raw is num) return raw.toDouble().clamp(min, max).toDouble();
      return fallback;
    }

    int? optionalHour(Object? raw) {
      if (raw is num) {
        final value = raw.toInt();
        if (value >= 0 && value <= 23) return value;
      }
      return null;
    }

    return DigitalHumanPrefs(
      enabled: json['enabled'] == true,
      selectedPackId: json['selectedPackId'] is String
          ? json['selectedPackId'] as String
          : null,
      mode: enumOf(DigitalHumanMode.values, json['mode'], DigitalHumanMode.chat),
      voiceSource: enumOf(
        DigitalHumanVoiceSource.values,
        json['voiceSource'],
        DigitalHumanVoiceSource.local,
      ),
      cloudUrl: json['cloudUrl'] is String ? json['cloudUrl'] as String : '',
      chatEnabled: json['chatEnabled'] == true,
      chatIntervalMinutes: clampInt(json['chatIntervalMinutes'], 15, 1, 1440),
      formFactor: enumOf(
        DigitalHumanFormFactor.values,
        json['formFactor'],
        DigitalHumanFormFactor.small,
      ),
      haloPreset: json['haloPreset'] is String ? json['haloPreset'] as String : 'bluePurple',
      clickThrough: json['clickThrough'] == true,
      expression: json['expression'] is String ? json['expression'] as String : 'neutral',
      voiceId: json['voiceId'] is String && (json['voiceId'] as String).isNotEmpty
          ? json['voiceId'] as String
          : 'eva_default',
      voiceSpeed: clampDouble(json['voiceSpeed'], 1.0, 0.5, 2.0),
      summaryEnabled: json['summaryEnabled'] != false,
      summaryThresholdSeconds: clampInt(json['summaryThresholdSeconds'], 60, 5, 3600),
      chatQuietStartHour: optionalHour(json['chatQuietStartHour']),
      chatQuietEndHour: optionalHour(json['chatQuietEndHour']),
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'selectedPackId': selectedPackId,
    'mode': modeWire,
    'voiceSource': voiceSourceWire,
    'cloudUrl': cloudUrl,
    'chatEnabled': chatEnabled,
    'chatIntervalMinutes': chatIntervalMinutes,
    'formFactor': formFactorWire,
    'haloPreset': haloPreset,
    'clickThrough': clickThrough,
    'expression': expression,
    'voiceId': voiceId,
    'voiceSpeed': voiceSpeed,
    'summaryEnabled': summaryEnabled,
    'summaryThresholdSeconds': summaryThresholdSeconds,
    'chatQuietStartHour': chatQuietStartHour,
    'chatQuietEndHour': chatQuietEndHour,
  };
}
