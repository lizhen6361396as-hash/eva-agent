import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cached_agent_sessions.dart';
import '../../feel/feel.dart';
import '../../runtime/runtime_bridge.dart' show RuntimePhase;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../state/agent_archive_state.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/agent_transcript_cache.dart';
import '../../state/app_notes.dart' show withoutAppNotes;
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart';
import '../../state/session_attention_state.dart';
import '../../state/sessions_state.dart';
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../chat/media/media_format.dart' show chatTitleShown;
import '../common/brief_notice.dart';
import 'eva_combat_cores_sheet.dart';
import 'eva_inbox_widgets.dart';
import 'eva_theme.dart';

/// Unified All-Combat-Core 1v1 Single-Chat List (`01 终端对话`) matching Phone 3 of
/// `eva-true-nerv-design-system.jpg`.
/// - Strictly isolates 1v1 chats from `NERV 指挥部` (ZERO Hive rooms ever appear here).
/// - Merges DSH/DeepSeek + live external Combat Cores + passively cached dormant agent history
///   chronologically with small 26dp official Combat Core icons.
/// - ZERO hardcoded top row of unconfigured agents.
class EvaInboxTab extends ConsumerStatefulWidget {
  const EvaInboxTab({
    super.key,
    required this.onOpenDrawer,
    this.showHomeBack = false,
    this.onBackToHome,
    this.initialSearchOpen = false,
    this.agentFilterId,
    this.customHeaderTitle,
  });

  final VoidCallback onOpenDrawer;
  final bool showHomeBack;
  final VoidCallback? onBackToHome;
  final bool initialSearchOpen;

  /// Optional dedicated-Agent filter (`null` = all unified single chats, `'dsh'` = DSH/DeepSeek only,
  /// or an external backend id such as `'acp:agy'`).
  final String? agentFilterId;

  /// Optional EVA Traditional header override when viewing a dedicated Agent space.
  final String? customHeaderTitle;

  @override
  ConsumerState<EvaInboxTab> createState() => _EvaInboxTabState();
}

class _EvaInboxTabState extends ConsumerState<EvaInboxTab> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  bool _searchOpen = false;
  String _query = '';
  bool _manageMode = false;
  bool _showArchived = false;
  final Set<String> _selectedKeys = {};

  @override
  void initState() {
    super.initState();
    _searchOpen = widget.initialSearchOpen;
    _searchCtrl.addListener(() {
      final next = _searchCtrl.text.trim().toLowerCase();
      if (next != _query) setState(() => _query = next);
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant EvaInboxTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.initialSearchOpen && widget.initialSearchOpen && !_searchOpen) {
      setState(() => _searchOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openDshChat(String? sessionId) {
    Feel.tick();
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
    ref.read(currentSessionProvider.notifier).select(sessionId);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (ctx) => ChatScreen(
            back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  void _openExternalAgent(String backendId, {bool newChat = false, AgentSessionSummary? resumeSummary}) {
    Feel.tick();
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(backendId));
    if (resumeSummary != null) {
      unawaited(ref.read(agentChatProvider.notifier).resume(resumeSummary));
    } else if (newChat) {
      unawaited(ref.read(agentChatProvider.notifier).newChat());
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (ctx) => AgentChatScreen(
            back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  Future<void> _archiveEntries(List<EvaInboxEntry> targets, {required bool unarchive}) async {
    if (targets.isEmpty) return;
    int ok = 0;
    int failed = 0;
    final sessionsCtrl = ref.read(sessionsProvider.notifier);
    final agentArchCtrl = ref.read(agentArchiveProvider.notifier);
    for (final e in targets) {
      try {
        if (e.dshSessionId != null) {
          if (unarchive) {
            await sessionsCtrl.unarchive(e.dshSessionId!);
          } else {
            await sessionsCtrl.archive(e.dshSessionId!);
          }
        } else {
          if (unarchive) {
            await agentArchCtrl.restore(e.key);
          } else {
            await agentArchCtrl.archive(e.key);
          }
        }
        ok++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    setState(() {
      _manageMode = false;
      _selectedKeys.clear();
    });
    if (ok > 0) {
      showBriefNotice(context, unarchive ? '已恢复 $ok 条对话' : '已归档 $ok 条对话');
    } else if (failed > 0) {
      showBriefNotice(context, unarchive ? '恢复失败，请确认本机核心已连接' : '归档失败，请确认本机核心已连接');
    }
  }

  Future<void> _deleteEntries(List<EvaInboxEntry> targets) async {
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(targets.length == 1 ? '删除对话' : '删除选中的 ${targets.length} 条对话'),
        content: Text(
          targets.length == 1
              ? '确定彻底删除「${targets.single.title}」？此操作不可撤销。'
              : '确定彻底删除选中的 ${targets.length} 条对话？此操作不可撤销。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    int deleted = 0;
    int archivedFallback = 0;
    int failed = 0;
    final conn = ref.read(activeConnectionProvider).value;
    final sessionsCtrl = ref.read(sessionsProvider.notifier);
    final agentArchCtrl = ref.read(agentArchiveProvider.notifier);
    final currentId = ref.read(currentSessionProvider);

    for (final e in targets) {
      if (e.dshSessionId != null) {
        final sid = e.dshSessionId!;
        if (conn == null) {
          failed++;
          continue;
        }
        try {
          await conn.client.deleteSessionPermanently(sid);
          sessionsCtrl.confirmDeleted(sid);
          if (currentId == sid) {
            ref.read(currentSessionProvider.notifier).select(null);
          }
          deleted++;
        } catch (_) {
          // If the host build does not support hard delete or session was busy, fall back cleanly to archive.
          try {
            await sessionsCtrl.archive(sid);
            if (currentId == sid) {
              ref.read(currentSessionProvider.notifier).select(null);
            }
            archivedFallback++;
          } catch (_) {
            failed++;
          }
        }
      } else {
        try {
          await agentArchCtrl.deleteForever(e.key);
          if (e.agentBackendId != null && e.agentSessionId != null) {
            final host = ref.read(activeHostProvider);
            await removeEvaAgentSession(
              host: host,
              backendId: e.agentBackendId!,
              sessionId: e.agentSessionId!,
            );
            ref.read(agentTranscriptCacheProvider).drop(
              '${host.kind.name}.${host.id}',
              '${e.agentBackendId!}/${e.agentSessionId!}',
            );
            ref.read(evaAgentHistoryVersionProvider.notifier).bump();
          }
          deleted++;
        } catch (_) {
          failed++;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _manageMode = false;
      _selectedKeys.clear();
    });
    if (deleted > 0 && archivedFallback == 0) {
      showBriefNotice(context, '已删除 $deleted 条对话');
    } else if (archivedFallback > 0) {
      showBriefNotice(context, '已处理 ${deleted + archivedFallback} 条（其中 $archivedFallback 条已移入归档）');
    } else if (failed > 0) {
      showBriefNotice(context, '删除失败，请检查引擎连接或先停止运行中的对话');
    }
  }

  Future<void> _batchArchive(List<EvaInboxEntry> visibleEntries) async {
    final targets = [
      for (final e in visibleEntries)
        if (_selectedKeys.contains(e.key)) e,
    ];
    await _archiveEntries(targets, unarchive: _showArchived);
  }

  Future<void> _batchDelete(List<EvaInboxEntry> visibleEntries) async {
    final targets = [
      for (final e in visibleEntries)
        if (_selectedKeys.contains(e.key)) e,
    ];
    await _deleteEntries(targets);
  }

  Future<void> _batchPin() async {
    final ctrl = ref.read(evaUiProvider.notifier);
    for (final k in _selectedKeys) {
      await ctrl.togglePin(k);
    }
    if (mounted) {
      setState(() {
        _manageMode = false;
        _selectedKeys.clear();
      });
    }
  }

  Future<void> _showRowMenu(EvaInboxEntry entry, {bool isArchived = false}) async {
    Feel.tick();
    final pinned = ref.read(evaUiProvider).pinnedSessionIds.contains(entry.key);
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isArchived)
              ListTile(
                leading: Icon(pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
                title: Text(pinned ? '取消置顶' : '置顶到顶部'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  unawaited(ref.read(evaUiProvider.notifier).togglePin(entry.key));
                },
              ),
            ListTile(
              leading: Icon(isArchived ? Icons.unarchive_outlined : Icons.archive_outlined),
              title: Text(isArchived ? '取消归档（恢复到列表）' : '归档会话'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_archiveEntries([entry], unarchive: isArchived));
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              title: const Text('彻底删除', style: TextStyle(color: Colors.redAccent)),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_deleteEntries([entry]));
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final conn = ref.watch(activeConnectionProvider).value;
    final runtimePhase = ref.watch(localRuntimeProvider.select((r) => r.status.phase));
    final connected = conn != null;
    final sessions = ref.watch(sessionsProvider).value ?? const <SessionSummary>[];
    final archivedDshSessions = ref.read(sessionsProvider.notifier).archivedSessions;
    final agentArchive = ref.watch(agentArchiveProvider);
    final pendingMap = ref.watch(pendingInteractionsProvider);
    final unreadSet = ref.watch(unreadSessionIdsProvider);
    final cachedAgents = ref.watch(evaCachedAgentSessionsProvider).value ?? const <EvaCachedAgentSession>[];
    final liveAgents = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];
    final hiveModel = ref.watch(hiveProvider);

    // Collect every session belonging to a Hive room so Command Center traffic never floods 1v1 chats.
    final hiveRoomSessionIds = <String>{};
    void recordHiveSessionKey(String? key) {
      if (key == null || key.isEmpty) return;
      hiveRoomSessionIds.add(key);
      final slash = key.indexOf('/');
      if (slash >= 0 && slash + 1 < key.length) {
        hiveRoomSessionIds.add(key.substring(slash + 1));
      }
    }

    for (final device in hiveModel.devices) {
      for (final s in device.view.sessions) {
        if (s.room != null && s.room!.isNotEmpty) {
          recordHiveSessionKey(s.key);
        }
      }
    }
    for (final cell in [...hiveModel.cells.values, ...hiveModel.away.values]) {
      if (cell.room != null && cell.room!.isNotEmpty) {
        recordHiveSessionKey(cell.session);
      }
    }

    bool isHiveRoomConversation(String sessionId, String? rawTitle) {
      if (hiveRoomSessionIds.contains(sessionId)) return true;
      final t = rawTitle == null ? '' : withoutAppNotes(rawTitle).trim();
      if (t.isEmpty) return false;
      return t.startsWith('The person says to everybody in room/') ||
          t.startsWith('Every task in room/') ||
          RegExp(r'^room/[a-z0-9_-]+\s+has work nobody is doing', caseSensitive: false).hasMatch(t) ||
          RegExp(r'^a\d+\s+from\s+.+another agent working for the same person', caseSensitive: false).hasMatch(t);
    }

    // Unified 1v1 Single-Chat entries ONLY (STRICTLY ZERO Hive rooms!)
    final filterId = widget.agentFilterId;
    final activeEntries = <EvaInboxEntry>[];
    final archivedEntries = <EvaInboxEntry>[];
    final liveAgentSessionKeys = <String>{};

    EvaInboxEntry buildDshEntry(SessionSummary s, {required bool archived}) {
      final rawTitle = s.title == null ? null : withoutAppNotes(s.title!).trim();
      final title = rawTitle != null && rawTitle.isNotEmpty ? chatTitleShown(rawTitle) : '未命名对话';
      final pendingKind = archived ? null : pendingMap[s.sessionId];
      final key = 'dsh:${s.sessionId}';
      final actualModel = [s.raw['model'], s.raw['modelId'], s.raw['modelName'], s.raw['agentModel']]
          .whereType<String>()
          .map((value) => value.trim())
          .firstWhere((value) => value.isNotEmpty, orElse: () => 'DeepSeek');
      late final EvaInboxEntry entry;
      entry = EvaInboxEntry(
        key: key,
        title: title,
        subtitle: archived
            ? '已归档 · 长按可恢复或删除'
            : pendingKind != null
            ? '${pendingKind.label} · 点击立即处理'
            : s.running
            ? '$actualModel · 正在执行中…'
            : (s.cwd?.split('/').last ?? '$actualModel / DSH 主核心'),
        kind: actualModel,
        running: !archived && s.running,
        pending: pendingKind != null,
        unread: !archived && unreadSet.contains(s.sessionId),
        pinned: !archived && eva.pinnedSessionIds.contains(key),
        updatedMs: s.updatedAt.millisecondsSinceEpoch,
        dshSessionId: s.sessionId,
        coreLabel: actualModel,
        onTap: () => _openDshChat(s.sessionId),
        onLongPress: () => unawaited(_showRowMenu(entry, isArchived: archived)),
      );
      return entry;
    }

    // 1) Built-in DSH / DeepSeek 1v1 sessions (active + archived)
    if (filterId == null || filterId == 'dsh') {
      for (final s in sessions.where((s) => s.parentSessionId == null)) {
        if (isHiveRoomConversation(s.sessionId, s.title)) continue;
        activeEntries.add(buildDshEntry(s, archived: false));
      }
      for (final s in archivedDshSessions.where((s) => s.parentSessionId == null)) {
        if (isHiveRoomConversation(s.sessionId, s.title)) continue;
        archivedEntries.add(buildDshEntry(s, archived: true));
      }
    }

    // 2) Live External Combat Core 1v1 sessions
    if (filterId == null || filterId != 'dsh') {
      for (final a in liveAgents) {
        if (filterId != null && a.backendId != filterId) continue;
        if (isHiveRoomConversation(a.sessionId, a.title)) continue;
        liveAgentSessionKeys.add('${a.backendId}:${a.sessionId}');
        final key = 'agent:${a.backendId}:${a.sessionId}';
        if (agentArchive.deleted.contains(key)) continue;
        final isArch = agentArchive.archived.contains(key);
        final cleanAgentTitle = a.title == null ? '' : withoutAppNotes(a.title!).trim();
        final title = cleanAgentTitle.isNotEmpty ? cleanAgentTitle : a.backendId;
        late final EvaInboxEntry entry;
        entry = EvaInboxEntry(
          key: key,
          title: title,
          subtitle: isArch
              ? '已归档 · 长按可恢复或删除'
              : a.status == 'requires-action'
              ? '等待你审批/回复'
              : a.status == 'running'
              ? '${a.model ?? a.backendId} · 正在执行中…'
              : (a.model ?? a.backendId),
          kind: a.backendId,
          running: !isArch && a.status == 'running',
          pending: !isArch && a.status == 'requires-action',
          unread: !isArch && a.status == 'requires-action',
          pinned: !isArch && eva.pinnedSessionIds.contains(key),
          updatedMs: (a.lastActive ?? DateTime.now()).millisecondsSinceEpoch,
          coreLabel: a.backendId == 'acp:agy' ? 'Antigravity' : a.backendId,
          agentBackendId: a.backendId,
          agentSessionId: a.sessionId,
          onTap: () => _openExternalAgent(
            a.backendId,
            resumeSummary: AgentSessionSummary(
              id: a.sessionId,
              title: title,
              cwd: a.cwd,
              updatedAt: a.lastActive,
              model: a.model,
            ),
          ),
          onLongPress: () => unawaited(_showRowMenu(entry, isArchived: isArch)),
        );
        (isArch ? archivedEntries : activeEntries).add(entry);
      }

      // 3) Passively Cached Dormant External Combat Core History (Antigravity / Claude / Codex / OpenCode)
      // Never wakes `agy acp` silently.
      for (final c in cachedAgents) {
        if (filterId != null && c.backendId != filterId) continue;
        if (liveAgentSessionKeys.contains('${c.backendId}:${c.session.id}')) continue;
        if (isHiveRoomConversation(c.session.id, c.session.title)) continue;
        final key = 'agent:${c.backendId}:${c.session.id}';
        if (agentArchive.deleted.contains(key)) continue;
        final isArch = agentArchive.archived.contains(key);
        final cleanCachedTitle = withoutAppNotes(c.session.title).trim();
        final title = cleanCachedTitle.isNotEmpty ? cleanCachedTitle : '${c.backendLabel} 历史对话';
        late final EvaInboxEntry entry;
        entry = EvaInboxEntry(
          key: key,
          title: title,
          subtitle: isArch
              ? '已归档 · 长按可恢复或删除'
              : '${c.backendLabel}${c.session.model != null ? ' · ${c.session.model}' : ''}',
          kind: c.backendId,
          running: false,
          pending: false,
          unread: false,
          pinned: !isArch && eva.pinnedSessionIds.contains(key),
          updatedMs: c.session.updatedAt?.millisecondsSinceEpoch ?? 0,
          coreLabel: c.backendLabel,
          agentBackendId: c.backendId,
          agentSessionId: c.session.id,
          onTap: () => _openExternalAgent(c.backendId, resumeSummary: c.session),
          onLongPress: () => unawaited(_showRowMenu(entry, isArchived: isArch)),
        );
        (isArch ? archivedEntries : activeEntries).add(entry);
      }
    }

    final entries = _showArchived ? archivedEntries : activeEntries;
    final totalPending = activeEntries.where((e) => e.pending).length;
    final filtered = entries.where((e) {
      if (_query.isEmpty) return true;
      return e.title.toLowerCase().contains(_query) ||
          e.subtitle.toLowerCase().contains(_query) ||
          (e.coreLabel?.toLowerCase().contains(_query) ?? false);
    }).toList()
      ..sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        if (a.pending != b.pending) return a.pending ? -1 : 1;
        return b.updatedMs.compareTo(a.updatedMs);
      });

    return ColoredBox(
      color: tokens.canvasBg,
      child: Stack(
        children: [
          Column(
            children: [
              EvaSingleChatHeader(
                tokens: tokens,
                compactMode: eva.isStandard,
                showHomeBack: widget.showHomeBack && (eva.isEva || filterId != null),
                headerTitle: widget.customHeaderTitle,
                headerNumber: filterId != null ? '02' : '01',
                searchOpen: _searchOpen,
                searchController: _searchCtrl,
                searchFocus: _searchFocus,
                manageMode: _manageMode,
                hasEntries: entries.isNotEmpty,
                selectedCount: _selectedKeys.length,
                allSelected: _selectedKeys.length == filtered.length && filtered.isNotEmpty,
                onBackToHome: () {
                  Feel.tick();
                  widget.onBackToHome?.call();
                },
                onOpenDrawer: () {
                  Feel.tick();
                  widget.onOpenDrawer();
                },
                onToggleSearch: () {
                  Feel.tick();
                  setState(() {
                    _searchOpen = !_searchOpen;
                    if (!_searchOpen) {
                      _searchCtrl.clear();
                      _searchFocus.unfocus();
                    } else {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _searchFocus.requestFocus();
                      });
                    }
                  });
                },
                onEnterManage: () {
                  Feel.tick();
                  setState(() {
                    _manageMode = true;
                    _selectedKeys.clear();
                  });
                },
                onCancelManage: () => setState(() {
                  _manageMode = false;
                  _selectedKeys.clear();
                }),
                onToggleSelectAll: () {
                  setState(() {
                    if (_selectedKeys.length == filtered.length && filtered.isNotEmpty) {
                      _selectedKeys.clear();
                    } else {
                      _selectedKeys
                        ..clear()
                        ..addAll(filtered.map((e) => e.key));
                    }
                  });
                },
                onNewTap: () {
                  if (filterId == 'dsh') {
                    _openDshChat(null);
                  } else if (filterId != null) {
                    _openExternalAgent(filterId, newChat: true);
                  } else {
                    unawaited(showEvaCombatCoresSheet(context, ref, tokens: tokens));
                  }
                },
              ),

              Expanded(
                child: RefreshIndicator(
                  color: tokens.accentPrimary,
                  onRefresh: () async {
                    ref.invalidate(sessionsProvider);
                    ref.invalidate(agentLiveProvider);
                    ref.invalidate(evaCachedAgentSessionsProvider);
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      if (!connected && runtimePhase == RuntimePhase.installed)
                        Container(
                          margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: tokens.semanticWarning.withValues(alpha: isDark ? 0.14 : 0.09),
                            border: Border.all(color: tokens.semanticWarning.withValues(alpha: 0.42), width: 0.8),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.power_settings_new_rounded, size: 17, color: tokens.semanticWarning),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '本机核心引擎未启动',
                                  style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                                ),
                              ),
                              TextButton(
                                onPressed: () => unawaited(
                                  EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false)),
                                ),
                                child: const Text('一键启动'),
                              ),
                            ],
                          ),
                        ),

                      if (archivedEntries.isNotEmpty || _showArchived)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                          child: Row(
                            children: [
                              ChoiceChip(
                                label: Text('全部对话 (${activeEntries.length})'),
                                selected: !_showArchived,
                                onSelected: (_) => setState(() {
                                  _showArchived = false;
                                  _selectedKeys.clear();
                                }),
                              ),
                              const SizedBox(width: 8),
                              ChoiceChip(
                                label: Text('已归档 (${archivedEntries.length})'),
                                selected: _showArchived,
                                onSelected: (_) => setState(() {
                                  _showArchived = true;
                                  _selectedKeys.clear();
                                }),
                              ),
                            ],
                          ),
                        ),

                      if (totalPending > 0 && !_showArchived)
                        Builder(
                          builder: (_) {
                            final firstPending = activeEntries.firstWhere((x) => x.pending);
                            return InkWell(
                              onTap: firstPending.onTap,
                              child: Container(
                                margin: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                decoration: BoxDecoration(
                                  color: tokens.semanticDanger.withValues(alpha: isDark ? 0.16 : 0.08),
                                  border: Border(
                                    left: BorderSide(color: tokens.semanticDanger, width: 3),
                                    top: BorderSide(color: tokens.semanticDanger.withValues(alpha: 0.28), width: 0.6),
                                    right: BorderSide(color: tokens.semanticDanger.withValues(alpha: 0.28), width: 0.6),
                                    bottom: BorderSide(color: tokens.semanticDanger.withValues(alpha: 0.28), width: 0.6),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.priority_high_rounded, size: 15, color: tokens.semanticDanger),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        '$totalPending 项单聊待你处理 · ${firstPending.title}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.4,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.semanticDanger,
                                        ),
                                      ),
                                    ),
                                    Icon(Icons.chevron_right_rounded, size: 16, color: tokens.semanticDanger),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),

                      if (filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(28, 64, 28, 32),
                          child: Column(
                            children: [
                              Text(
                                _query.isNotEmpty ? '没有匹配的单聊记录' : '暂无终端对话',
                                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: tokens.textPrimary),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _query.isNotEmpty
                                    ? '可换个关键词搜索，或点击右上角 + 发起新会话'
                                    : '点击下方 + 或右上角选择作战核心，所有单聊将按时间统一汇合于此',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.2, height: 1.5, color: tokens.textSecondary),
                              ),
                              if (_query.isEmpty) ...[
                                const SizedBox(height: 18),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: tokens.accentPrimary,
                                    side: BorderSide(color: tokens.accentPrimary, width: 1.1),
                                    shape: const RoundedRectangleBorder(),
                                  ),
                                  onPressed: () => unawaited(showEvaCombatCoresSheet(context, ref, tokens: tokens)),
                                  icon: const Icon(Icons.add_rounded, size: 17),
                                  label: const Text('选择作战核心并开始对话'),
                                ),
                              ],
                            ],
                          ),
                        )
                      else
                        for (int i = 0; i < filtered.length; i++) ...[
                          if (i > 0)
                            Padding(
                              padding: const EdgeInsets.only(left: 55, right: 16),
                              child: Divider(height: 1, thickness: 0.55, color: tokens.hairline),
                            ),
                          EvaInboxRowCard(
                            entry: filtered[i],
                            tokens: tokens,
                            compact: eva.isStandard,
                            manageMode: _manageMode,
                            selected: _selectedKeys.contains(filtered[i].key),
                            onToggleSelect: () {
                              Feel.tick();
                              setState(() {
                                if (!_selectedKeys.add(filtered[i].key)) _selectedKeys.remove(filtered[i].key);
                              });
                            },
                          ),
                        ],
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Batch Action Bar in manage mode
          if (_manageMode && _selectedKeys.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  border: Border.all(color: tokens.accentPrimary, width: 1.0),
                ),
                child: Row(
                  children: [
                    if (!_showArchived) ...[
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => unawaited(_batchPin()),
                          icon: const Icon(Icons.push_pin_outlined, size: 15),
                          label: const Text('置顶', maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(_batchArchive(entries)),
                        icon: Icon(_showArchived ? Icons.unarchive_outlined : Icons.archive_outlined, size: 15),
                        label: Text(_showArchived ? '恢复' : '归档', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: tokens.semanticDanger),
                        onPressed: () => unawaited(_batchDelete(entries)),
                        icon: const Icon(Icons.delete_outline_rounded, size: 15),
                        label: Text('删除 (${_selectedKeys.length})', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
