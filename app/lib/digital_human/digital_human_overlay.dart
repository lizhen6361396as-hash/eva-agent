import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The Dart side of the out-of-app digital human (MethodChannel
/// `eva/digital_human_overlay`; native: android/.../digitalhuman/). The
/// controller pushes a complete spec on every change; the overlay keeps only
/// its window position and screen/battery visibility rules.
///
/// Calls tolerate a missing native side (widget tests, desktop).

enum DigitalHumanPermission { granted, denied, blocked }

class DigitalHumanHaloStyle {
  const DigitalHumanHaloStyle({required this.label, required this.a, required this.b});

  final String label;
  final String a;
  final String b;
}

/// 科幻蓝紫霓虹为主，另有同色系的青蓝与紫粉。
const digitalHumanHaloPresets = <String, DigitalHumanHaloStyle>{
  'bluePurple': DigitalHumanHaloStyle(label: '蓝紫霓虹', a: '#5B8CFF', b: '#B44DFF'),
  'cyan': DigitalHumanHaloStyle(label: '青蓝霓虹', a: '#22D3EE', b: '#3B82F6'),
  'magenta': DigitalHumanHaloStyle(label: '紫粉霓虹', a: '#A855F7', b: '#F472B6'),
};

class DigitalHumanOverlayStatus {
  const DigitalHumanOverlayStatus({
    this.native = true,
    this.enabled = false,
    this.showing = false,
    this.canDraw = false,
    this.permission = DigitalHumanPermission.denied,
    this.sdk = 0,
    this.manufacturer = '',
    this.error,
  });

  /// No native side (desktop, widget tests).
  const DigitalHumanOverlayStatus.unavailable() : this(native: false);

  final bool native;
  final bool enabled;
  final bool showing;
  final bool canDraw;
  final DigitalHumanPermission permission;
  final int sdk;
  final String manufacturer;
  final String? error;

  bool get usable => permission == DigitalHumanPermission.granted;

  factory DigitalHumanOverlayStatus.fromMap(Map<Object?, Object?> m) =>
      DigitalHumanOverlayStatus(
        native: m['native'] != false,
        enabled: m['enabled'] == true,
        showing: m['showing'] == true,
        canDraw: m['canDraw'] == true,
        permission: switch (m['permission']) {
          'granted' => DigitalHumanPermission.granted,
          'blocked' => DigitalHumanPermission.blocked,
          _ => DigitalHumanPermission.denied,
        },
        sdk: (m['sdk'] as num?)?.toInt() ?? 0,
        manufacturer: m['manufacturer'] is String ? m['manufacturer'] as String : '',
        error: m['error'] is String ? m['error'] as String : null,
      );

  String get permissionLabel => switch (permission) {
    DigitalHumanPermission.granted => '已授权',
    DigitalHumanPermission.blocked => '被系统拦截',
    DigitalHumanPermission.denied => '未授权',
  };
}

class DigitalHumanOverlayChannel {
  const DigitalHumanOverlayChannel([this.channel = const MethodChannel('eva/digital_human_overlay')]);

  final MethodChannel channel;

  Future<DigitalHumanOverlayStatus> status() =>
      _guard(() => channel.invokeMethod<Object?>('status'));

  Future<bool> requestPermission() async {
    try {
      return await channel.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<DigitalHumanOverlayStatus> show(Map<String, Object?> spec) =>
      _guard(() => channel.invokeMethod<Object?>('show', spec));

  Future<DigitalHumanOverlayStatus> hide() =>
      _guard(() => channel.invokeMethod<Object?>('hide'));

  void setHandler(Future<Object?> Function(MethodCall call)? handler) {
    channel.setMethodCallHandler(handler);
  }

  Future<DigitalHumanOverlayStatus> _guard(Future<Object?> Function() call) async {
    try {
      final raw = await call();
      if (raw is Map) return DigitalHumanOverlayStatus.fromMap(raw);
      return const DigitalHumanOverlayStatus.unavailable();
    } on MissingPluginException {
      return const DigitalHumanOverlayStatus.unavailable();
    } on PlatformException catch (e) {
      return DigitalHumanOverlayStatus(native: true, error: e.message ?? e.code);
    }
  }
}

final digitalHumanOverlayChannelProvider = Provider<DigitalHumanOverlayChannel>(
  (ref) => const DigitalHumanOverlayChannel(),
);
