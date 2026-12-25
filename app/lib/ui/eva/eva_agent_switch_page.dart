import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show AgentLiveSession, SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cached_agent_sessions.dart';
import '../../feel/feel.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/eva_ui_state.dart';
import '../../state/sessions_state.dart';
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../remote/agent_sign_in_page.dart';
import '../remote/agents_page.dart';
import 'eva_console_widgets.dart';
import 'eva_inbox_tab.dart';
import 'eva_liquid_glass.dart';
import 'eva_tactical_kit.dart';
import 'eva_theme.dart';

/// Screen 06 (`02 作戰核心 · AGENT SWITCH` · 1:1 velon-08a-core-light / 08b-core-dark):
/// Dedicated independent Agent workspace switcher. Selecting DSH/DeepSeek, Antigravity,
/// Claude Code, Codex CLI, or OpenCode enters that Agent's dedicated session space.
class EvaAgentSwitchPage extends ConsumerWidget {
  const EvaAgentSwitchPage({super.key, this.onOpenDrawer, this.embedded = false});

  final VoidCallback? onOpenDrawer;
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final connected = ref.watch(activeConnectionProvider).value != null;
    final activeBackend = ref.watch(activeAgentBackendProvider);
    final knownAgents = ref.watch(knownAgentsProvider);
    final dshSessions = ref.watch(sessionsProvider).value?.where((s) => s.parentSessionId == null).toList() ??
        const <SessionSummary>[];
    final cachedAgents = ref.watch(evaCachedAgentSessionsProvider).value ?? const <EvaCachedAgentSession>[];
    final liveAgents = ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[];
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    int countForAgent(String backendId) {
      final liveIds = liveAgents.where((a) => a.backendId == backendId).map((a) => a.sessionId).toSet();
      final cachedExtra = cachedAgents
          .where((c) => c.backendId == backendId && !liveIds.contains(c.session.id))
          .length;
      return liveIds.length + cachedExtra;
    }

    void enterDshSpace() {
      Feel.tick();
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (ctx) => _DedicatedAgentSpacePage(
              title: 'DSH 專屬空間',
              agentFilterId: 'dsh',
              onOpenDrawer: onOpenDrawer,
            ),
          ),
        ),
      );
    }

    void newDshChat() {
      Feel.tick();
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      ref.read(currentSessionProvider.notifier).select(null);
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (ctx) => ChatScreen(
              back: (label: '作战核心', onTap: () => Navigator.of(ctx).maybePop()),
            ),
          ),
        ),
      );
    }

    void enterExternalSpace(KnownAgent agent) {
      Feel.tick();
      if (agent.signInMissing) {
        unawaited(Navigator.of(context).push(AgentSignInPage.route(agent.id, choose: true)));
        return;
      }
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(agent.id));
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (ctx) => _DedicatedAgentSpacePage(
              title: '${agent.label} 空間',
              agentFilterId: agent.id,
              onOpenDrawer: onOpenDrawer,
            ),
          ),
        ),
      );
    }

    void newExternalChat(KnownAgent agent) {
      Feel.tick();
      if (agent.signInMissing) {
        unawaited(Navigator.of(context).push(AgentSignInPage.route(agent.id, choose: true)));
        return;
      }
      unawaited(ref.read(agentBackendChoiceProvider.notifier).select(agent.id));
      unawaited(ref.read(agentChatProvider.notifier).newChat());
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (ctx) => AgentChatScreen(
              back: (label: agent.label, onTap: () => Navigator.of(ctx).maybePop()),
            ),
          ),
        ),
      );
    }

    final cardFill = isDark ? const Color(0xFF0D1118) : const Color(0xFFFFFEFA);
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFF17191E).withValues(alpha: 0.08);

    final content = ColoredBox(
      color: tokens.canvasBg,
      child: Column(
        children: [
          // 02 作戰核心 Header (1:1 velon-08a-core-light / velon-08b-core-dark)
          Container(
            padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 0),
            color: tokens.canvasBg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (!embedded) ...[
                      Material(
                        color: cardFill,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: cardBorder, width: 0.9),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => Navigator.of(context).maybePop(),
                          child: SizedBox(
                            width: 36,
                            height: 36,
                            child: Icon(Icons.arrow_back_ios_new_rounded, size: 15, color: tokens.textPrimary),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Text(
                      '02',
                      style: TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: 38,
                        fontWeight: FontWeight.w900,
                        height: 0.96,
                        letterSpacing: -1.0,
                        color: tokens.accentPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Container(
                        width: 1.0,
                        height: 24,
                        color: tokens.accentPrimary.withValues(alpha: 0.55),
                      ),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              '作戰核心',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'EvaMatisse',
                                fontSize: 22.5,
                                fontWeight: FontWeight.w900,
                                color: tokens.textPrimary,
                                height: 1.04,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          EvaHazardStripe(
                            width: 24,
                            height: 10,
                            color: tokens.accentPrimary.withValues(alpha: isDark ? 0.85 : 0.30),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    EvaHeaderActionPill(
                      isDark: isDark,
                      icon: Icons.settings_outlined,
                      label: '设置',
                      onTap: () {
                        Feel.tick();
                        unawaited(
                          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AgentsPage())),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '选择要进入的独立 Agent 作战界面（各自独立会话与设置）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.0, color: tokens.textSecondary),
                ),
                const SizedBox(height: 10),
                Container(
                  height: 1.1,
                  color: tokens.accentPrimary.withValues(alpha: isDark ? 0.72 : 0.55),
                ),
              ],
            ),
          ),

          Expanded(
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              padding: EdgeInsets.fromLTRB(16, 14, 16, embedded ? 24 : bottomPad + 24),
              children: [
                if (!connected)
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: tokens.semanticWarning.withValues(alpha: isDark ? 0.14 : 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: tokens.semanticWarning.withValues(alpha: 0.40), width: 0.9),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.power_settings_new_rounded, size: 18, color: tokens.semanticWarning),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '本机核心未启动，启动后自动发现全部已安装 Agent 空间',
                            style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
                          ),
                        ),
                        TextButton(
                          onPressed: () => unawaited(
                            EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false)),
                          ),
                          child: const Text('启动'),
                        ),
                      ],
                    ),
                  ),

                // 1) Primary Built-in DSH / DeepSeek Space
                _AgentSpaceCard(
                  tokens: tokens,
                  cardFill: cardFill,
                  cardBorder: cardBorder,
                  kind: 'deepseek',
                  title: 'DSH · DeepSeek 主界面',
                  subtitle: '内置全功能主核心 · 透明记忆 · 手机技能与模型渠道',
                  statusText: connected ? '运行中' : '待启动',
                  statusColor: connected ? tokens.semanticSuccess : tokens.semanticWarning,
                  sessionCount: dshSessions.length,
                  selected: activeBackend == null,
                  onEnterSpace: enterDshSpace,
                  onNewChat: newDshChat,
                ),
                const SizedBox(height: 12),

                // 2) Live Discovered External Agents (Antigravity, Claude Code, Codex, OpenCode...)
                for (final agent in knownAgents) ...[
                  _AgentSpaceCard(
                    tokens: tokens,
                    cardFill: cardFill,
                    cardBorder: cardBorder,
                    kind: agent.id,
                    title: '${agent.label} 专属界面',
                    subtitle: agent.signInMissing
                        ? '需要登录账号后方可进入 ${agent.label} 独立空间'
                        : (agent.id == 'acp:agy'
                              ? '独立 ACP 对话空间 · Clash 强门禁 · 单聊上限 2 路'
                              : '直连本机 ${agent.label} 独立会话与工具链'),
                    statusText: agent.signInMissing
                        ? '需登录'
                        : (agent.id == 'acp:agy' ? '受保护' : '就绪'),
                    statusColor: agent.signInMissing
                        ? tokens.semanticWarning
                        : (agent.id == 'acp:agy' ? tokens.accentPrimary : tokens.semanticWarning),
                    sessionCount: countForAgent(agent.id),
                    selected: activeBackend == agent.id,
                    onEnterSpace: () => enterExternalSpace(agent),
                    onNewChat: () => newExternalChat(agent),
                  ),
                  const SizedBox(height: 12),
                ],

                if (knownAgents.isEmpty && connected)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: cardFill,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: cardBorder, width: 0.9),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '尚未检测到其他外部 Agent',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: tokens.textPrimary),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '可在「管理外部 Agent 后端」中查看 Antigravity、Claude Code、Codex 或 OpenCode 的接入状态。',
                          style: TextStyle(fontSize: 12.2, color: tokens.textSecondary),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    if (embedded) return content;
    return Scaffold(backgroundColor: tokens.canvasBg, body: content);
  }
}

class _AgentSpaceCard extends StatelessWidget {
  const _AgentSpaceCard({
    required this.tokens,
    required this.cardFill,
    required this.cardBorder,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.statusText,
    required this.statusColor,
    required this.sessionCount,
    required this.selected,
    required this.onEnterSpace,
    required this.onNewChat,
  });

  final EvaThemeTokens tokens;
  final Color cardFill;
  final Color cardBorder;
  final String kind;
  final String title;
  final String subtitle;
  final String statusText;
  final Color statusColor;
  final int sessionCount;
  final bool selected;
  final VoidCallback onEnterSpace;
  final VoidCallback onNewChat;

  @override
  Widget build(BuildContext context) {
    final activeBorder = selected
        ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.72 : 0.65)
        : cardBorder;
    return Container(
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: activeBorder,
          width: selected ? 1.15 : 0.9,
        ),
        boxShadow: tokens.isDark
            ? (selected
                ? [
                    BoxShadow(
                      color: tokens.accentPrimary.withValues(alpha: 0.14),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null)
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.035),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onEnterSpace,
          onLongPress: onNewChat,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 14, 15, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: tokens.isDark ? const Color(0xFF141924) : const Color(0xFFF3EFE6),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: cardBorder, width: 0.7),
                      ),
                      child: Center(
                        child: EvaModelBrandIcon(kind: kind, size: 30, showBg: false, isDark: tokens.isDark),
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              if (selected) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: tokens.accentPrimary,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    '当前默认',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.2, color: tokens.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 11),
                Container(
                  height: 0.7,
                  color: tokens.isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : const Color(0xFF17191E).withValues(alpha: 0.07),
                ),
                const SizedBox(height: 9),
                Row(
                  children: [
                    Container(
                      width: 7.5,
                      height: 7.5,
                      decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '$sessionCount 条会话 · $statusText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: onNewChat,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        child: Text(
                          '新对话',
                          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: tokens.textMuted),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '进入界面',
                          style: TextStyle(
                            fontSize: 12.8,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.chevron_right_rounded, size: 17, color: tokens.textPrimary),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dedicated per-Agent single-chat workspace reached from `02 作戰核心`.
class _DedicatedAgentSpacePage extends StatelessWidget {
  const _DedicatedAgentSpacePage({
    required this.title,
    required this.agentFilterId,
    this.onOpenDrawer,
  });

  final String title;
  final String agentFilterId;
  final VoidCallback? onOpenDrawer;

  @override
  Widget build(BuildContext context) {
    final tokens = EvaThemeTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvasBg,
      body: EvaInboxTab(
        onOpenDrawer: onOpenDrawer ?? () => Navigator.of(context).maybePop(),
        showHomeBack: true,
        onBackToHome: () => Navigator.of(context).maybePop(),
        agentFilterId: agentFilterId,
        customHeaderTitle: title,
      ),
    );
  }
}
