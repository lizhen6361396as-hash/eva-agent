import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show AgentLiveSession, SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cached_agent_sessions.dart';
import '../../feel/feel.dart';
import '../../state/agent_archive_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../engine/engine_screen.dart';
import '../features/all_features_page.dart';
import '../settings/antigravity_risk_guard_page.dart';
import '../theme/motion.dart';
import '../theme/theme_reveal.dart';
import 'eva_agent_switch_page.dart';
import 'eva_cadillac_cockpit.dart';
import 'eva_memory_page.dart';
import 'eva_nerv_home_light.dart';
import 'eva_single_chat_scope.dart';
import 'eva_switch_fx.dart';
import 'eva_tactical_kit.dart';
import 'eva_theme.dart';

/// Dual-State EVA Home (`画廊态 ARCHIVE v3` ⇄ `座舱态 COCKPIT v5`):
/// - Feeds ONE real metric source (default: real Android BatteryManager level + plugged-in
///   EXTERNAL/INTERNAL power state; tap to cycle Hive task completion % or Core link status)
///   strictly to both Light Gallery tags and Dark Cockpit 7-segment gauge + needle.
class EvaNervHomeScreen extends ConsumerStatefulWidget {
  const EvaNervHomeScreen({
    super.key,
    required this.onOpenDrawer,
    required this.onOpenChats,
    required this.onOpenSearch,
    required this.onOpenHive,
    this.onOpenCores,
  });

  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenChats;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenHive;
  final VoidCallback? onOpenCores;

  @override
  ConsumerState<EvaNervHomeScreen> createState() => _EvaNervHomeScreenState();
}

class _EvaNervHomeScreenState extends ConsumerState<EvaNervHomeScreen> with WidgetsBindingObserver {
  EvaDevicePower _power = EvaDevicePower.unavailable;
  StreamSubscription<EvaDevicePower>? _powerSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshPower());
    // Instant real-time BroadcastReceiver stream for USB plug/unplug (`INTERNAL ⇄ EXTERNAL`)
    try {
      _powerSub = EvaPowerReader.watch().listen(
        _applyPower,
        onError: (_) {},
      );
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshPower());
    }
  }

  @override
  void dispose() {
    unawaited(_powerSub?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _applyPower(EvaDevicePower next) {
    if (!mounted) return;
    if (next.level == null && next.isExternalPower == null) return;
    if (next.level != _power.level ||
        next.isExternalPower != _power.isExternalPower ||
        next.isCharging != _power.isCharging) {
      setState(() => _power = next);
    }
  }

  Future<void> _refreshPower() async {
    final next = await EvaPowerReader.read();
    _applyPower(next);
  }

  void _push(BuildContext context, Widget page) {
    Feel.tick();
    final eva = ref.read(evaUiProvider);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final fx = eva.effectiveEnableMotion && !reduceMotion ? eva.switchFx : EvaSwitchFx.none;
    unawaited(
      Navigator.of(context).push(
        evaSwitchFxRoute(fx: fx, builder: (_) => page),
      ),
    );
  }

  void _toggleVisualState(bool currentlyDark) {
    Feel.tick();
    final next = currentlyDark ? ThemeMode.light : ThemeMode.dark;
    unawaited(ThemeRevealHost.run(context, () => ref.read(settingsProvider.notifier).setThemeMode(next)));
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final connected = ref.watch(activeConnectionProvider).value != null;
    final sessions = ref.watch(sessionsProvider).value ?? const <SessionSummary>[];
    final cachedAgents = ref.watch(evaCachedAgentSessionsProvider).value ?? const <EvaCachedAgentSession>[];
    final liveAgents = TickerMode.valuesOf(context).enabled
        ? (ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[])
        : const <AgentLiveSession>[];
    final knownAgents = ref.watch(knownAgentsProvider);
    final hiveModel = ref.watch(hiveProvider);
    final agentArchive = ref.watch(agentArchiveProvider);

    // Keep in step with the `全部对话` count of `01 终端对话`.
    final totalSingleChats = countEvaActiveSingleChats(
      sessions: sessions,
      liveAgents: liveAgents,
      cachedAgents: cachedAgents,
      hive: hiveModel,
      host: ref.watch(activeHostProvider),
      archive: agentArchive,
    );
    final runningAgy = liveAgents.where((a) => a.backendId == 'acp:agy' && a.status == 'running').length;
    final hivePending = hiveModel.rooms.where((r) => r.question != null).length;
    final coresCount = 1 + knownAgents.length;

    int hiveTotalTasks = 0;
    int hiveDoneTasks = 0;
    for (final room in hiveModel.rooms) {
      hiveTotalTasks += room.view.tasks.length;
      hiveDoneTasks += room.done;
    }
    final double? hiveProgressPercent =
        hiveTotalTasks > 0 ? (hiveDoneTasks * 100.0 / hiveTotalTasks) : null;

    final Widget screen = isDark
        ? EvaCadillacCockpit(
            key: const ValueKey('eva-home-cockpit'),
            eva: eva,
            tokens: tokens,
            connected: connected,
            totalSingleChats: totalSingleChats,
            coresCount: coresCount,
            runningAgy: runningAgy,
            hivePending: hivePending,
            powerState: _power,
            hiveProgressPercent: hiveProgressPercent,
            onCycleGaugeMetric: () => unawaited(ref.read(evaUiProvider.notifier).cycleGaugeMetric()),
            onChangeClockSkin: (skin) => unawaited(
              ref.read(evaUiProvider.notifier).setClockSkin(skin == EvaClockSkin.roe ? 'roe' : 'eoe'),
            ),
            onToggleState: () => _toggleVisualState(true),
            onOpenDrawer: widget.onOpenDrawer,
            onOpenChats: widget.onOpenChats,
            onOpenHive: widget.onOpenHive,
            onOpenCores: widget.onOpenCores ?? () => _push(context, EvaAgentSwitchPage(onOpenDrawer: widget.onOpenDrawer)),
            onOpenEngine: () => _push(context, const EngineScreen()),
            onOpenGuard: () => _push(context, const AntigravityRiskGuardPage()),
            onOpenMemory: () => _push(context, const EvaMemoryPage()),
            onOpenPlugins: () => _push(context, const AllFeaturesPage()),
          )
        : EvaNervArchiveLightHome(
            key: const ValueKey('eva-home-archive'),
            eva: eva,
            tokens: tokens,
            connected: connected,
            totalSingleChats: totalSingleChats,
            coresCount: coresCount,
            runningAgy: runningAgy,
            hivePending: hivePending,
            powerState: _power,
            hiveProgressPercent: hiveProgressPercent,
            onCycleGaugeMetric: () => unawaited(ref.read(evaUiProvider.notifier).cycleGaugeMetric()),
            onToggleState: () => _toggleVisualState(false),
            onOpenDrawer: widget.onOpenDrawer,
            onOpenChats: widget.onOpenChats,
            onOpenSearch: widget.onOpenSearch,
            onOpenHive: widget.onOpenHive,
            onOpenCores: widget.onOpenCores ?? () => _push(context, EvaAgentSwitchPage(onOpenDrawer: widget.onOpenDrawer)),
            onOpenEngine: () => _push(context, const EngineScreen()),
            onOpenGuard: () => _push(context, const AntigravityRiskGuardPage()),
            onOpenMemory: () => _push(context, const EvaMemoryPage()),
            onOpenPlugins: () => _push(context, const AllFeaturesPage()),
          );

    return AnimatedSwitcher(
      duration: ThemeRevealHost.active ? Duration.zero : const Duration(milliseconds: 420),
      switchInCurve: AppMotion.glide,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: screen,
    );
  }
}
