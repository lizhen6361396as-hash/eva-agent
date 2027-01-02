import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_navigator.dart';
import '../secrets/secure_storage.dart';
import '../ui/digital_human/digital_human_page.dart';
import 'digital_human_overlay.dart';
import 'digital_human_pack.dart';
import 'digital_human_prefs.dart';
import 'digital_human_store.dart';

@immutable
class DigitalHumanState {
  const DigitalHumanState({
    required this.prefs,
    required this.packs,
    required this.overlay,
    this.selected,
  });

  final DigitalHumanPrefs prefs;
  final List<DigitalHumanPack> packs;
  final DigitalHumanOverlayStatus overlay;
  final DigitalHumanPack? selected;

  DigitalHumanState copyWith({
    DigitalHumanPrefs? prefs,
    List<DigitalHumanPack>? packs,
    DigitalHumanOverlayStatus? overlay,
    DigitalHumanPack? selected,
  }) => DigitalHumanState(
    prefs: prefs ?? this.prefs,
    packs: packs ?? this.packs,
    overlay: overlay ?? this.overlay,
    selected: selected ?? this.selected,
  );
}

/// Owns the saved packs (support directory), the overlay preferences and the
/// native digital human window. Restored once when the app starts; the overlay
/// itself keeps the screen/keyguard/battery rules.
class DigitalHumanController extends AsyncNotifier<DigitalHumanState> with WidgetsBindingObserver {
  static const _cloudTokenKey = 'digital_human.cloud_token';

  DigitalHumanStore? _store;

  @override
  Future<DigitalHumanState> build() async {
    WidgetsBinding.instance.addObserver(this);
    final channel = ref.read(digitalHumanOverlayChannelProvider);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      channel.setHandler(null);
    });
    final store = await DigitalHumanStore.open();
    _store = store;
    await store.ensureDefaultPack();
    final packs = await store.listPacks();
    var prefs = await _readPrefs();
    var selected = _find(packs, prefs.selectedPackId) ?? (packs.isEmpty ? null : packs.first);
    if (selected != null && prefs.selectedPackId != selected.id) {
      prefs = prefs.copyWith(selectedPackId: selected.id);
      await _writePrefs(prefs);
    }
    channel.setHandler(_onNativeCall);
    final overlay = await channel.status();
    return DigitalHumanState(prefs: prefs, packs: packs, overlay: overlay, selected: selected);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  Future<Object?> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'status':
        final args = call.arguments;
        if (args is Map) await _applyNativeStatus(DigitalHumanOverlayStatus.fromMap(args));
        return null;
      case 'onAction':
        final args = call.arguments;
        final action = args is Map && args['action'] is String ? args['action'] as String : '';
        await _handleAction(action);
        return null;
      default:
        return null;
    }
  }

  Future<void> _applyNativeStatus(DigitalHumanOverlayStatus status) async {
    final current = state.value;
    if (current == null) return;
    var prefs = current.prefs;
    if (!status.enabled && prefs.enabled && status.native) {
      prefs = prefs.copyWith(enabled: false);
      await _writePrefs(prefs);
    }
    if (ref.mounted) state = AsyncData(current.copyWith(overlay: status, prefs: prefs));
  }

  Future<void> _handleAction(String action) async {
    final current = state.value;
    if (current == null) return;
    switch (action) {
      case 'settings':
        final navigator = appNavigatorKey.currentState;
        if (navigator != null) {
          await navigator.push(
            MaterialPageRoute<void>(builder: (_) => const DigitalHumanPage()),
          );
        }
      case 'menu':
        await setFormFactor(DigitalHumanFormFactor.big);
      case 'small':
        await setFormFactor(DigitalHumanFormFactor.small);
      case 'hide':
        await setEnabled(false);
      case 'mode':
        await setMode(
          current.prefs.mode == DigitalHumanMode.chat
              ? DigitalHumanMode.command
              : DigitalHumanMode.chat,
        );
    }
  }

  /// Shows the overlay when the saved preference says on; called after the
  /// controller finishes loading at app start.
  Future<void> restore() async {
    final current = state.value;
    if (current == null) return;
    if (current.prefs.enabled) {
      await _syncOverlay();
    } else {
      await refresh();
    }
  }

  /// Picks up a permission granted (or revoked) in system settings.
  Future<void> refresh() async {
    final current = state.value;
    if (current == null) return;
    final channel = ref.read(digitalHumanOverlayChannelProvider);
    final status = await channel.status();
    if (!ref.mounted) return;
    final now = state.value ?? current;
    final pack = now.selected;
    if (now.prefs.enabled && pack != null && status.usable && !status.showing) {
      final shown = await channel.show(_spec(pack, now.prefs));
      if (ref.mounted) state = AsyncData(now.copyWith(overlay: shown));
      return;
    }
    state = AsyncData(now.copyWith(overlay: status));
  }

  /// Turns the window on or off. Without the overlay permission the preference
  /// is still saved as on and the system permission page opens; [refresh] shows
  /// the window once the user comes back with the permission granted.
  Future<bool> setEnabled(bool enabled) async {
    final current = state.value;
    if (current == null) return false;
    final channel = ref.read(digitalHumanOverlayChannelProvider);
    if (enabled) {
      if (current.selected == null) return false;
      if (!current.overlay.usable) {
        final next = current.prefs.copyWith(enabled: true);
        await _writePrefs(next);
        if (ref.mounted) state = AsyncData(current.copyWith(prefs: next));
        await channel.requestPermission();
        return true;
      }
    }
    final next = current.prefs.copyWith(enabled: enabled);
    await _writePrefs(next);
    if (ref.mounted) state = AsyncData(current.copyWith(prefs: next));
    await _syncOverlay();
    return true;
  }

  Future<void> requestPermission() async {
    await ref.read(digitalHumanOverlayChannelProvider).requestPermission();
  }

  Future<void> setFormFactor(DigitalHumanFormFactor value) async {
    await savePrefs((state.value?.prefs ?? const DigitalHumanPrefs()).copyWith(formFactor: value));
  }

  Future<void> setMode(DigitalHumanMode value) async {
    await savePrefs((state.value?.prefs ?? const DigitalHumanPrefs()).copyWith(mode: value));
  }

  Future<void> savePrefs(DigitalHumanPrefs next) async {
    await _writePrefs(next);
    if (!ref.mounted) return;
    final current = state.value;
    if (current == null) return;
    state = AsyncData(current.copyWith(prefs: next));
    await _syncOverlay();
  }

  Future<void> selectPack(String id) async {
    final current = state.value;
    if (current == null) return;
    final pack = _find(current.packs, id);
    if (pack == null) return;
    final prefs = current.prefs.copyWith(selectedPackId: id);
    await _writePrefs(prefs);
    if (ref.mounted) state = AsyncData(current.copyWith(prefs: prefs, selected: pack));
    await _syncOverlay();
  }

  Future<void> savePack(DigitalHumanPack pack) async {
    final current = state.value;
    final store = _store;
    if (current == null || store == null) return;
    final next = pack.copyWith(
      name: pack.name.trim().isEmpty ? '数字人' : pack.name.trim(),
      voiceId: pack.voiceId.trim().isEmpty ? 'eva_default' : pack.voiceId.trim(),
      speed: pack.speed.clamp(0.5, 2.0).toDouble(),
      version: pack.version + 1,
      updatedAt: DateTime.now().toIso8601String(),
    );
    await store.writePack(next);
    final packs = await store.listPacks();
    final selectedId = current.prefs.selectedPackId;
    final selected = selectedId == next.id
        ? next
        : _find(packs, selectedId) ?? (packs.isEmpty ? null : packs.first);
    var prefs = current.prefs;
    if (selected != null && prefs.selectedPackId != selected.id) {
      prefs = prefs.copyWith(selectedPackId: selected.id);
      await _writePrefs(prefs);
    }
    if (ref.mounted) {
      state = AsyncData(current.copyWith(packs: packs, selected: selected, prefs: prefs));
    }
    await _syncOverlay();
  }

  Future<bool> importFromGallery() async {
    final current = state.value;
    final store = _store;
    if (current == null || store == null) return false;
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      imageQuality: 92,
    );
    if (picked == null) return false;
    final pack = await store.createPackFromImage(picked);
    final packs = await store.listPacks();
    final prefs = current.prefs.copyWith(selectedPackId: pack.id);
    await _writePrefs(prefs);
    if (ref.mounted) {
      state = AsyncData(current.copyWith(packs: packs, selected: pack, prefs: prefs));
    }
    await _syncOverlay();
    return true;
  }

  Future<bool> importExpression(String packId, String expression) async {
    final current = state.value;
    final store = _store;
    if (current == null || store == null) return false;
    final pack = _find(current.packs, packId);
    if (pack == null) return false;
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      imageQuality: 92,
    );
    if (picked == null) return false;
    final next = await store.addExpression(pack, expression, picked);
    await savePack(next);
    return true;
  }

  Future<void> removeExpression(String packId, String expression) async {
    final current = state.value;
    final store = _store;
    if (current == null || store == null) return;
    final pack = _find(current.packs, packId);
    final relative = pack?.expressions[expression];
    if (pack == null || relative == null) return;
    final file = File('${pack.directory(store.root).path}/$relative');
    if (await file.exists()) await file.delete();
    final expressions = Map<String, String>.from(pack.expressions)..remove(expression);
    await savePack(pack.copyWith(expressions: expressions));
  }

  Future<bool> deletePack(String id) async {
    final current = state.value;
    final store = _store;
    if (current == null || store == null) return false;
    if (current.packs.length <= 1) return false;
    final pack = _find(current.packs, id);
    if (pack == null) return false;
    await store.deletePack(pack);
    final packs = await store.listPacks();
    var prefs = current.prefs;
    var selected = current.selected?.id == id ? null : current.selected;
    selected ??= packs.isEmpty ? null : packs.first;
    if (selected != null && prefs.selectedPackId != selected.id) {
      prefs = prefs.copyWith(selectedPackId: selected.id);
      await _writePrefs(prefs);
    }
    if (selected == null && prefs.enabled) {
      prefs = prefs.copyWith(enabled: false);
      await _writePrefs(prefs);
    }
    if (!ref.mounted) return true;
    state = AsyncData(current.copyWith(packs: packs, selected: selected, prefs: prefs));
    await _syncOverlay();
    return true;
  }

  Future<String> readCloudToken() async {
    try {
      return await const AppSecureStorage().read(key: _cloudTokenKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> writeCloudToken(String token) async {
    try {
      await const AppSecureStorage().write(
        key: _cloudTokenKey,
        value: token.trim().isEmpty ? null : token.trim(),
      );
    } catch (_) {
      // Secure storage unavailable: the URL still saves, the token stays empty.
    }
  }

  Future<void> _syncOverlay() async {
    final current = state.value;
    final store = _store;
    if (current == null || store == null) return;
    final channel = ref.read(digitalHumanOverlayChannelProvider);
    final pack = current.selected;
    final DigitalHumanOverlayStatus status;
    if (current.prefs.enabled && pack != null) {
      status = await channel.show(_spec(pack, current.prefs));
    } else {
      status = await channel.hide();
    }
    if (!ref.mounted) return;
    final now = state.value ?? current;
    var prefs = now.prefs;
    if (prefs.enabled && status.native && !status.enabled) {
      prefs = prefs.copyWith(enabled: false);
      await _writePrefs(prefs);
    }
    if (ref.mounted) state = AsyncData(now.copyWith(overlay: status, prefs: prefs));
  }

  Map<String, Object?> _spec(DigitalHumanPack pack, DigitalHumanPrefs prefs) {
    final halo =
        digitalHumanHaloPresets[prefs.haloPreset] ?? digitalHumanHaloPresets['bluePurple']!;
    final root = _store!.root;
    return {
      'packId': pack.id,
      'name': pack.name,
      'style': pack.style,
      'persona': pack.persona,
      'imagePath': pack.idlePath(root),
      'expressions': pack.expressionPaths(root),
      'formFactor': prefs.formFactorWire,
      'haloA': halo.a,
      'haloB': halo.b,
      'clickThrough': prefs.clickThrough,
      'mode': prefs.modeWire,
      'state': 'idle',
      'expression': prefs.expression,
      'voiceSource': prefs.voiceSourceWire,
      'version': pack.version,
    };
  }

  DigitalHumanPack? _find(List<DigitalHumanPack> packs, String? id) {
    if (id == null) return null;
    for (final pack in packs) {
      if (pack.id == id) return pack;
    }
    return null;
  }

  Future<DigitalHumanPrefs> _readPrefs() async {
    final store = await SharedPreferences.getInstance();
    final raw = store.getString(DigitalHumanPrefs.storageKey);
    if (raw == null || raw.isEmpty) return const DigitalHumanPrefs();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return DigitalHumanPrefs.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // Fall through to defaults for a corrupted prefs blob.
    }
    return const DigitalHumanPrefs();
  }

  Future<void> _writePrefs(DigitalHumanPrefs prefs) async {
    final store = await SharedPreferences.getInstance();
    await store.setString(DigitalHumanPrefs.storageKey, jsonEncode(prefs.toJson()));
  }
}

final digitalHumanControllerProvider =
    AsyncNotifierProvider<DigitalHumanController, DigitalHumanState>(
      DigitalHumanController.new,
    );
