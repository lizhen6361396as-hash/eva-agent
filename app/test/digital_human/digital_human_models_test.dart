import 'package:dsh_app/digital_human/digital_human_overlay.dart';
import 'package:dsh_app/digital_human/digital_human_pack.dart';
import 'package:dsh_app/digital_human/digital_human_prefs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('prefs default to a closed digital human with idle chatter off', () {
    const prefs = DigitalHumanPrefs();
    expect(prefs.enabled, isFalse);
    expect(prefs.chatEnabled, isFalse);
    expect(prefs.mode, DigitalHumanMode.chat);
    expect(prefs.formFactor, DigitalHumanFormFactor.small);
    expect(prefs.haloPreset, 'bluePurple');
    expect(prefs.summaryEnabled, isTrue);
  });

  test('prefs survive a JSON round trip', () {
    const prefs = DigitalHumanPrefs(
      enabled: true,
      selectedPackId: 'pack-1',
      mode: DigitalHumanMode.command,
      voiceSource: DigitalHumanVoiceSource.cloud,
      cloudUrl: 'wss://example.invalid/dh',
      chatEnabled: true,
      chatIntervalMinutes: 30,
      formFactor: DigitalHumanFormFactor.big,
      haloPreset: 'cyan',
      clickThrough: true,
      voiceId: 'eva_custom',
      voiceSpeed: 1.4,
      summaryThresholdSeconds: 120,
      chatQuietStartHour: 23,
      chatQuietEndHour: 7,
    );
    final restored = DigitalHumanPrefs.fromJson(
      prefs.toJson().map((key, value) => MapEntry(key, value as dynamic)),
    );
    expect(restored.enabled, isTrue);
    expect(restored.selectedPackId, 'pack-1');
    expect(restored.mode, DigitalHumanMode.command);
    expect(restored.voiceSource, DigitalHumanVoiceSource.cloud);
    expect(restored.cloudUrl, 'wss://example.invalid/dh');
    expect(restored.chatEnabled, isTrue);
    expect(restored.chatIntervalMinutes, 30);
    expect(restored.formFactor, DigitalHumanFormFactor.big);
    expect(restored.haloPreset, 'cyan');
    expect(restored.clickThrough, isTrue);
    expect(restored.voiceId, 'eva_custom');
    expect(restored.voiceSpeed, 1.4);
    expect(restored.summaryThresholdSeconds, 120);
    expect(restored.chatQuietStartHour, 23);
    expect(restored.chatQuietEndHour, 7);
  });

  test('prefs reject unknown modes and clamp out-of-range numbers', () {
    final restored = DigitalHumanPrefs.fromJson({
      'mode': 'dance',
      'voiceSource': 'satellite',
      'formFactor': 'giant',
      'voiceSpeed': 9.0,
      'chatIntervalMinutes': 0,
      'summaryThresholdSeconds': 99999,
    });
    expect(restored.mode, DigitalHumanMode.chat);
    expect(restored.voiceSource, DigitalHumanVoiceSource.local);
    expect(restored.formFactor, DigitalHumanFormFactor.small);
    expect(restored.voiceSpeed, 2.0);
    expect(restored.chatIntervalMinutes, 1);
    expect(restored.summaryThresholdSeconds, 3600);
  });

  test('pack manifest round trips outfits, expressions and voice', () {
    const pack = DigitalHumanPack(
      id: 'dh_1',
      name: '维洛',
      style: 'anime',
      persona: '自信直率',
      idleFile: 'idle.jpg',
      expressions: {'happy': 'expression_happy.jpg'},
      outfits: [DigitalHumanOutfit(name: '便服', file: 'outfits/casual.jpg', prompt: '便服')],
      voiceId: 'eva_custom',
      speed: 1.25,
      haloPreset: 'magenta',
      version: 3,
      updatedAt: '2026-12-31T00:00:00.000Z',
    );
    final restored = DigitalHumanPack.fromManifestJson(
      pack.toManifestJson().map((key, value) => MapEntry(key, value as dynamic)),
    );
    expect(restored.id, 'dh_1');
    expect(restored.name, '维洛');
    expect(restored.style, 'anime');
    expect(restored.persona, '自信直率');
    expect(restored.idleFile, 'idle.jpg');
    expect(restored.expressions, {'happy': 'expression_happy.jpg'});
    expect(restored.outfits.single.name, '便服');
    expect(restored.outfits.single.prompt, '便服');
    expect(restored.voiceId, 'eva_custom');
    expect(restored.speed, 1.25);
    expect(restored.haloPreset, 'magenta');
    expect(restored.version, 3);
  });

  test('halo presets keep the blue-purple default and the cyan/magenta alternatives', () {
    expect(digitalHumanHaloPresets.containsKey('bluePurple'), isTrue);
    expect(digitalHumanHaloPresets.containsKey('cyan'), isTrue);
    expect(digitalHumanHaloPresets.containsKey('magenta'), isTrue);
    expect(digitalHumanHaloPresets['bluePurple']!.a, '#5B8CFF');
  });
}
