// 轻量动态立绘的客户端偏好：默认开启，素材路径为空时用内置单图。
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_avatar_rig.dart';

class LiveAvatarSettings {
  const LiveAvatarSettings({this.enabled = true, this.rigPath = ''});

  final bool enabled;

  /// 导入素材的目录（含 rig.json）；空 = 内置单图。
  final String rigPath;

  LiveAvatarSettings copyWith({bool? enabled, String? rigPath}) =>
      LiveAvatarSettings(
        enabled: enabled ?? this.enabled,
        rigPath: rigPath ?? this.rigPath,
      );
}

class LiveAvatarSettingsController extends AsyncNotifier<LiveAvatarSettings> {
  static const _enabledKey = 'live_avatar.enabled';
  static const _rigPathKey = 'live_avatar.rig_path';

  @override
  Future<LiveAvatarSettings> build() async {
    final prefs = await SharedPreferences.getInstance();
    return LiveAvatarSettings(
      enabled: prefs.getBool(_enabledKey) ?? true,
      rigPath: prefs.getString(_rigPathKey) ?? '',
    );
  }

  Future<void> save(LiveAvatarSettings next) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, next.enabled);
    await prefs.setString(_rigPathKey, next.rigPath);
    if (ref.mounted) state = AsyncData(next);
  }

  Future<void> setEnabled(bool enabled) async {
    final current = state.value;
    final LiveAvatarSettings base =
        current ?? await ref.read(liveAvatarSettingsProvider.future);
    await save(base.copyWith(enabled: enabled));
  }

  Future<void> setRigPath(String path) async {
    final current = state.value;
    final LiveAvatarSettings base =
        current ?? await ref.read(liveAvatarSettingsProvider.future);
    await save(base.copyWith(rigPath: path));
  }
}

final liveAvatarSettingsProvider =
    AsyncNotifierProvider<LiveAvatarSettingsController, LiveAvatarSettings>(
      LiveAvatarSettingsController.new,
    );

/// rigPath 为空 → 内置单图；否则读导入目录里的 rig.json。
final liveAvatarRigProvider = FutureProvider.family<LiveAvatarRig, String>((
  ref,
  String path,
) async {
  if (path.isEmpty) return LiveAvatarRig.builtIn;
  return LiveAvatarRig.loadFromDirectory(Directory(path));
});
