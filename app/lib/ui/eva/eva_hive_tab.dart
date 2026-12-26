import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart' show AgentLiveSession, DshClient;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cached_agent_sessions.dart' show evaAgentHistoryVersionProvider;
import '../../eva/eva_hive_room_sessions.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_archive_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/agent_transcript_cache.dart';
import '../../state/connection_state.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart';
import '../common/brief_notice.dart';
import '../hive/hive_bits.dart' show roomStatus, hiveEventText, hiveAgo;
import '../hive/hive_front.dart';
import '../hive/new_room_sheet.dart';
import '../hive/room_page.dart';
import '../remote/agents_page.dart';
import 'eva_console_widgets.dart';
import 'eva_hive_canvas.dart';
import 'eva_liquid_glass.dart';
import 'eva_tactical_kit.dart';
import 'eva_theme.dart';

/// Tab 2 (`03 NERV 指揮部`): 1:1 Unit-03 × EVA Ceramic/OLED Fusion
/// (faithful to velon-06a-hive-light-v2.png & velon-06b-hive-dark-v3.png).
/// - Clean `03 NERV 指揮部 //// [MAGI·03] [AGY 0/1]` header + sleek `[icon] 模型` pill.
/// - Borderless Unit-03 hexagonal honeycomb directly beneath the crimson hairline (ZERO extra wrapper bar).
/// - Real-time 1-hour amber→vermilion activity sparkline (`最近 1 小时`).
/// - Crisp 2-column Unit-03 room cards (title + official icons + segmented pill bar + 1-line status).
/// - Frameless transparent cross-room live activity timeline at the bottom.
class EvaHiveTab extends ConsumerStatefulWidget {
  const EvaHiveTab({super.key, required this.onOpenDrawer});

  final VoidCallback onOpenDrawer;

  @override
  ConsumerState<EvaHiveTab> createState() => _EvaHiveTabState();
}

class _EvaHiveTabState extends ConsumerState<EvaHiveTab> {
  String? _selectedCellId;
  String? _selectedRoomId;
  bool _showArchivedRooms = false;
  final ScrollController _scroll = ScrollController();
  final Set<String> _archivingRooms = {};
  bool _initialSyncScheduled = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  DshClient? _clientForHost(HiveModel model, HostRef host) {
    for (final device in model.devices) {
      if (device.direct && device.host == host && device.client != null) {
        return device.client;
      }
    }
    if (ref.read(activeHostProvider) == host) {
      return ref.read(activeConnectionProvider).value?.client;
    }
    return null;
  }

  void _syncRoomSessions(HiveModel model) {
    for (final room in model.rooms) {
      unawaited(_syncRoom(model, room));
    }
  }

  Future<({int archived, int failed})?> _syncRoom(HiveModel model, HiveRoom room) async {
    final ledger = ref.read(evaHiveRoomSessionsProvider);
    final archive = ref.read(agentArchiveProvider);
    if (!ledger.loaded || !archive.loaded || archive.deleted.contains(_roomKey(room.id))) return null;
    final ledgerCtrl = ref.read(evaHiveRoomSessionsProvider.notifier);
    final live = extractDedicatedRoomSessions(model, room);
    if (ledger.hasUnrecorded(room.id, live)) unawaited(ledgerCtrl.record(room.id, live));
    if (!shouldArchiveHiveSessions(model, room, archive) || !_archivingRooms.add(room.id)) return null;
    try {
      final pending = ledger.pendingArchiveFor(
        room.id,
        live: live,
        excludeKeys: collectDisqualifiedSessionKeys(model, roomId: room.id),
      );
      if (pending.isEmpty) return (archived: 0, failed: 0);
      final res = await archiveHiveRoomDedicatedSessions(
        sessions: pending,
        clientForHost: (host) => mounted ? _clientForHost(model, host) : null,
        archiveAgentKey: ref.read(agentArchiveProvider.notifier).archive,
        onDshArchived: (client, id) {
          if (mounted) ref.read(sessionsProvider.notifier).confirmArchived(client, id);
        },
      );
      if (!mounted) return null;
      await ledgerCtrl.markArchivedSessions(room.id, res.archivedKeys);
      if (mounted && res.dshHostsTouched.contains(ref.read(activeHostProvider))) {
        unawaited(ref.read(sessionsProvider.notifier).refresh());
      }
      return (archived: res.archivedKeys.length, failed: res.failed);
    } finally {
      _archivingRooms.remove(room.id);
      // A seat may have arrived while the Host was confirming the first batch.
      if (mounted) {
        final latest = ref.read(hiveProvider);
        final current = latest.room(room.id);
        if (!identical(model, latest) && current != null) unawaited(_syncRoom(latest, current));
      }
    }
  }

  String _roomKey(String roomId) => 'hive:$roomId';

  /// The honeycomb only belongs to a group: scope cells/events to its seats so the
  /// device's other model sessions never pile up as stray DS nodes on the map.
  HiveModel _scopeToRoom(HiveModel model, HiveRoom room) {
    final seats = <String, HiveCell>{};
    final away = <String, HiveCell>{};
    for (final id in room.cells.values) {
      if (model.cells[id] case final cell?) {
        seats[id] = cell;
      } else if (model.away[id] case final cell?) {
        away[id] = cell;
      }
    }
    // A cell's own agent is the shared backend (`dsh`/`acp:agy`); the seat keeps the
    // per-model id, which is what tells GPT/OpenCode/DeepSeek seats apart on the map.
    final seatAgents = <String, String>{
      for (final entry in room.cells.entries)
        if (entry.key != HiveCell.you)
          if (room.view.seats[entry.key] case final seat?) entry.value: seat.agent,
    };
    final seatNames = <String, String>{
      for (final entry in room.cells.entries)
        if (entry.key != HiveCell.you)
          if (room.view.seats[entry.key] case final seat?) entry.value: hiveSeatName(seat),
    };
    // Keep device indices stable for the cells we show, drop devices that hold no seat.
    final used = {
      for (final cell in seats.values)
        if (cell.device >= 0 && cell.device < model.devices.length) cell.device,
    }.toList()
      ..sort();
    final devices = [for (final i in used) model.devices[i]];
    final indexOf = {for (var n = 0; n < used.length; n++) used[n]: n};
    HiveCell move(HiveCell c) => HiveCell(
          id: c.id,
          device: indexOf[c.device] ?? 0,
          agent: seatAgents[c.id] ?? c.agent,
          name: seatNames[c.id] ?? c.name,
          session: c.session,
          busy: c.busy,
          waiting: c.waiting,
          asked: c.asked,
          task: c.task,
          room: c.room,
          doing: c.doing,
          still: c.still,
          asks: c.asks,
          mode: c.mode,
          syntheticBypass: c.syntheticBypass,
        );
    final cells = {
      for (final e in seats.entries)
        if (indexOf.containsKey(e.value.device)) e.key: move(e.value),
    };
    if (!cells.containsKey(HiveCell.you)) {
      final you = model.cells[HiveCell.you];
      if (you != null && indexOf.containsKey(you.device)) cells[HiveCell.you] = move(you);
    }
    return HiveModel(
      devices: devices,
      cells: cells,
      rooms: [room],
      events: model.events.where((e) => e.room == room.id).toList(),
      away: away,
    );
  }

  void _selectRoom(String roomId) {
    Feel.tick();
    if (_selectedRoomId == roomId) {
      _openRoom(roomId);
      return;
    }
    setState(() {
      _selectedRoomId = roomId;
      _selectedCellId = null;
    });
    if (_scroll.hasClients) {
      unawaited(
        _scroll.animateTo(0, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic),
      );
    }
  }

  Future<void> _showRoomMenu(HiveRoom room, {required bool isArchived}) async {
    Feel.tick();
    final key = _roomKey(room.id);
    final title = room.view.title.isNotEmpty ? room.view.title : '协作群';
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(isArchived ? Icons.unarchive_outlined : Icons.archive_outlined),
              title: Text(isArchived ? '恢复协作群' : '归档协作群'),
              onTap: () async {
                Navigator.of(ctx).pop();
                if (isArchived) {
                  await ref.read(agentArchiveProvider.notifier).restore(key);
                  if (mounted) {
                    showBriefNotice(context, '已恢复「$title」');
                  }
                  return;
                }
                await ref.read(agentArchiveProvider.notifier).archive(key);
                if (!mounted) return;
                final model = ref.read(hiveProvider);
                final current = model.room(room.id);
                final result = current == null ? null : await _syncRoom(model, current);
                if (mounted) {
                  if (_selectedRoomId == room.id) {
                    setState(() {
                      _selectedRoomId = null;
                      _selectedCellId = null;
                    });
                  }
                  final notice = switch (result) {
                    null => '已归档「$title」，专属对话待同步',
                    (archived: 0, failed: 0) => '已归档「$title」',
                    (archived: final n, failed: 0) => '已归档「$title」及 $n 条专属对话',
                    (archived: final n, failed: final f) => '已归档「$title」，专属对话已归档 $n 条，$f 条失败',
                  };
                  showBriefNotice(context, notice);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              title: const Text('删除群聊', style: TextStyle(color: Colors.redAccent)),
              onTap: () async {
                Navigator.of(ctx).pop();
                final previewModel = ref.read(hiveProvider);
                final previewLedger = ref.read(evaHiveRoomSessionsProvider);
                final previewDedicated = !hasDedicatedRoomSeats(room) ? const <HiveDedicatedSession>[] : previewLedger.sessionsFor(
                  room.id,
                  live: extractDedicatedRoomSessions(previewModel, room),
                  excludeKeys: collectDisqualifiedSessionKeys(previewModel, roomId: room.id),
                );
                final hasDsh = previewDedicated.any((s) => s.isDsh);
                final hasExternal = previewDedicated.any((s) => !s.isDsh);
                final cascadeSubtitle = hasDsh && hasExternal
                    ? '仅清理本群创建的专属会话（DSH 经主机删除，外部 Agent 仅清理本机记录），保留共享与原有对话'
                    : hasDsh
                        ? '仅删除本群创建的 DSH 专属会话，保留共享与原有对话'
                        : '仅清理本群创建的外部 Agent 本机记录（不删远端），保留共享与原有对话';
                var deleteDedicated = false;
                final choice = await showDialog<({bool confirmed, bool deleteDedicated})>(
                  context: context,
                  builder: (dCtx) => StatefulBuilder(
                    builder: (dCtx, setDialogState) => AlertDialog(
                      title: const Text('删除协作群'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('确定删除群聊「$title」？若有运行中的成员将先自动停止，删除后无法恢复。'),
                          if (previewDedicated.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            CheckboxListTile(
                              value: deleteDedicated,
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: Text('同时清理 ${previewDedicated.length} 条蜂群专属对话'),
                              subtitle: Text(cascadeSubtitle),
                              onChanged: (v) => setDialogState(() => deleteDedicated = v ?? false),
                            ),
                          ],
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dCtx).pop((confirmed: false, deleteDedicated: false)),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                          onPressed: () => Navigator.of(dCtx).pop((confirmed: true, deleteDedicated: deleteDedicated)),
                          child: const Text('删除'),
                        ),
                      ],
                    ),
                  ),
                );
                if (choice == null || !choice.confirmed || !mounted) return;

                // Require a live Host watch and confirmed Host receipt before deleting anything.
                final watch = room.source.watch;
                if (watch == null) {
                  showBriefNotice(context, '主机未连接，未能删除群聊「$title」');
                  return;
                }
                try {
                  await watch.stopRoom(room.id);
                } catch (_) {
                  if (mounted) showBriefNotice(context, '停止群聊失败，未删除群聊与关联对话');
                  return;
                }
                try {
                  await watch.forgetRoom(room.id);
                } catch (_) {
                  if (mounted) showBriefNotice(context, '主机删除群聊失败，未删除关联对话');
                  return;
                }
                if (!mounted) return;
                await ref.read(agentArchiveProvider.notifier).deleteForever(key);
                if (!mounted) return;

                // Re-verify dedicated targets against the latest model after confirmation & Host forget.
                final latestModel = ref.read(hiveProvider);
                final latestLedger = ref.read(evaHiveRoomSessionsProvider);
                final latestRoom = latestModel.room(room.id) ?? room;
                final verifiedDedicated = latestLedger.sessionsFor(
                  room.id,
                  live: extractDedicatedRoomSessions(latestModel, latestRoom),
                  excludeKeys: collectDisqualifiedSessionKeys(latestModel, roomId: room.id),
                );

                var dshDeleted = 0;
                var localCleared = 0;
                var failedSessions = 0;
                if (choice.deleteDedicated && hasDedicatedRoomSeats(latestRoom) && verifiedDedicated.isNotEmpty) {
                  final activeHost = ref.read(activeHostProvider);
                  final sessionsCtrl = ref.read(sessionsProvider.notifier);
                  final archiveCtrl = ref.read(agentArchiveProvider.notifier);
                  final transcriptCache = ref.read(agentTranscriptCacheProvider);
                  final historyVersion = ref.read(evaAgentHistoryVersionProvider.notifier);
                  final currentId = ref.read(currentSessionProvider);
                  final res = await deleteHiveRoomDedicatedSessions(
                    sessions: verifiedDedicated,
                    clientForHost: (host) => _clientForHost(latestModel, host),
                    onDshDeleted: (host, sid) {
                      if (!mounted || host != activeHost) return;
                      sessionsCtrl.confirmDeleted(sid);
                      if (currentId == sid) {
                        ref.read(currentSessionProvider.notifier).select(null);
                      }
                    },
                    clearLocalAgentSession: (s) => clearLocalExternalHiveSession(
                      session: s,
                      archiveCtrl: archiveCtrl,
                      transcriptCache: transcriptCache,
                      historyVersion: historyVersion,
                    ),
                  );
                  dshDeleted = res.dshDeleted;
                  localCleared = res.localCleared;
                  failedSessions = res.failed;
                  if (mounted && res.dshHostsTouched.contains(ref.read(activeHostProvider))) {
                    unawaited(sessionsCtrl.refresh());
                  }
                }
                if (!mounted) return;
                await ref.read(evaHiveRoomSessionsProvider.notifier).forgetRoom(room.id);
                if (mounted) {
                  if (_selectedRoomId == room.id) {
                    setState(() {
                      _selectedRoomId = null;
                      _selectedCellId = null;
                    });
                  }
                  final details = <String>[
                    if (dshDeleted > 0) '删除 $dshDeleted 条 DSH 专属对话',
                    if (localCleared > 0) '清理 $localCleared 条外部 Agent 本机记录',
                    if (failedSessions > 0) '$failedSessions 条失败',
                  ];
                  final notice = !choice.deleteDedicated || details.isEmpty
                      ? '已删除群聊「$title」'
                      : '已删除群聊「$title」（${details.join('，')}）';
                  showBriefNotice(context, notice);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createRoom() async {
    Feel.tick();
    final roomId = await showNewRoomSheet(context);
    if (!mounted || roomId == null) return;
    unawaited(Navigator.of(context).push(RoomPage.route(roomId)));
  }

  void _openRoom(String roomId) {
    Feel.tick();
    unawaited(Navigator.of(context).push(RoomPage.route(roomId)));
  }

  void _onTapCell(HiveCell cell, HiveModel model, EvaHivePalette pal) {
    Feel.tick();
    setState(() => _selectedCellId = cell.id);
    _openNodeDetailSheet(cell, model, pal);
  }

  /// Unit-03 Node Detail Sheet: tap any hex node to view status, recent 3 messages,
  /// open room / manage agent, or send a quick message directly ("对 XXX 说…").
  void _openNodeDetailSheet(HiveCell cell, HiveModel model, EvaHivePalette pal) {
    final quickCtrl = TextEditingController();
    final isDark = pal.isDark;
    final place = model.placeOf(cell) ?? '这台手机';
    final statusLabel = cell.waiting
        ? '等你拍板'
        : cell.busy
            ? '在忙'
            : '空闲就绪';
    final recent = model.events
        .where((e) => e.from == cell.id || e.to.contains(cell.id))
        .toList()
        .reversed
        .take(3)
        .toList();
    final now = DateTime.now().millisecondsSinceEpoch;

    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0E131C) : const Color(0xFFFFFEFA),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            border: Border(top: BorderSide(color: pal.cardBorder, width: 0.9)),
          ),
          padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.viewInsetsOf(ctx).bottom + MediaQuery.paddingOf(ctx).bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: pal.textMuted.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (cell.isYou)
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF171D28) : const Color(0xFFF3EFE6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.person_outline_rounded, size: 24, color: pal.textPrimary),
                    )
                  else
                    EvaModelBrandIcon(kind: model.brandOf(cell) ?? cell.agent, size: 42, showBg: true, isDark: isDark),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cell.name,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: pal.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$place · $statusLabel · ${model.brandOf(cell) ?? cell.agent}',
                          style: TextStyle(fontSize: 12, color: pal.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (recent.isEmpty)
                Text('暂无该节点的近期动态', style: TextStyle(fontSize: 12.2, color: pal.textMuted))
              else
                for (final ev in recent)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        EvaModelBrandIcon(
                          kind: model.brandOf(model.who(ev.from)) ?? model.who(ev.from)?.agent ?? ev.from,
                          size: 18,
                          showBg: false,
                          isDark: isDark,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hiveEventText(context.l10n, ev),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.8, color: pal.textPrimary),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(hiveAgo(context.l10n, ev.time, now), style: TextStyle(fontSize: 11, color: pal.textMuted)),
                      ],
                    ),
                  ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (cell.room != null && model.rooms.any((r) => r.id == cell.room))
                    ActionChip(
                      avatar: Icon(Icons.forum_outlined, size: 16, color: pal.accent),
                      label: const Text('进入所在协作群'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openRoom(cell.room!);
                      },
                    ),
                  ActionChip(
                    avatar: Icon(Icons.groups_outlined, size: 16, color: pal.amber),
                    label: const Text('新建协作群'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_createRoom());
                    },
                  ),
                  ActionChip(
                    avatar: Icon(Icons.settings_outlined, size: 16, color: pal.textSecondary),
                    label: const Text('管理 Agent 模型'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AgentsPage())));
                    },
                  ),
                ],
              ),
              if (!cell.isYou) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFEBE6DC),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: TextField(
                          controller: quickCtrl,
                          style: TextStyle(fontSize: 13.2, color: pal.textPrimary),
                          decoration: InputDecoration(
                            hintText: '对 ${cell.name} 说…',
                            hintStyle: TextStyle(fontSize: 12.5, color: pal.textMuted),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: pal.accent,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                      onPressed: () {
                        final msg = quickCtrl.text.trim();
                        Navigator.pop(ctx);
                        if (msg.isEmpty) return;
                        unawaited(
                          showNewRoomSheet(context, initialText: msg).then((roomId) {
                            if (mounted && roomId != null) _openRoom(roomId);
                          }),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ).whenComplete(quickCtrl.dispose),
    );
  }

  /// Unit-03 Model & Node Hub Sheet (`[模型]` header pill).
  void _openModelHubSheet(HiveModel model, EvaHivePalette pal) {
    final isDark = pal.isDark;
    final nodes = model.cells.values.where((c) => !c.isYou).toList();
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0E131C) : const Color(0xFFFFFEFA),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            border: Border(top: BorderSide(color: pal.cardBorder, width: 0.9)),
          ),
          padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.paddingOf(ctx).bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: pal.textMuted.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    '模型节点管理 (${nodes.length})',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: pal.textPrimary),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AgentsPage())));
                    },
                    icon: const Icon(Icons.tune_rounded, size: 16),
                    label: const Text('配置后端'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (nodes.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text('暂未检测到在线模型节点，请先启动本机核心或配置 Agent。', style: TextStyle(color: pal.textMuted)),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.45),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: nodes.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final n = nodes[idx];
                      final place = model.placeOf(n) ?? '这台手机';
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF3EFE6),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Row(
                          children: [
                            EvaModelBrandIcon(
                              kind: model.brandOf(n) ?? n.agent,
                              size: 28,
                              showBg: false,
                              isDark: isDark,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(n.name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: pal.textPrimary)),
                                  Text(
                                    '$place · ${model.brandOf(n) ?? n.agent}',
                                    style: TextStyle(fontSize: 11.5, color: pal.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: (n.busy ? pal.amber : pal.nervGreen).withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                n.busy ? '在忙' : '就绪',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: n.busy ? pal.amber : pal.nervGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: pal.accent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  unawaited(_createRoom());
                },
                icon: const Icon(Icons.groups_rounded, size: 18),
                label: const Text('新建多模型协作群', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final pal = EvaHivePalette(tokens: tokens, standard: eva.isStandard);
    final model = ref.watch(hiveProvider);
    final hiveArchive = ref.watch(agentArchiveProvider);
    final ledgerLoaded = ref.watch(evaHiveRoomSessionsProvider.select((s) => s.loaded));
    if (ledgerLoaded && hiveArchive.loaded && !_initialSyncScheduled) {
      _initialSyncScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncRoomSessions(ref.read(hiveProvider));
      });
    }
    ref.listen<HiveModel>(hiveProvider, (_, next) => _syncRoomSessions(next));
    final liveAgents = ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[];
    final runningAgy = liveAgents.where((a) => a.backendId == 'acp:agy' && a.status == 'running').length;
    final topPad = MediaQuery.paddingOf(context).top;
    final now = DateTime.now().millisecondsSinceEpoch;

    final deviceCount = model.devices.isEmpty ? 1 : model.devices.length;
    final agentCells = model.cells.values.where((c) => !c.isYou).toList();
    final allRooms = [...model.rooms]..sort((a, b) => b.last.compareTo(a.last));
    final activeRooms = hiveArchive.loaded
        ? allRooms.where((r) => !hiveArchive.isHidden(_roomKey(r.id))).toList()
        : const <HiveRoom>[];
    final archivedRooms = hiveArchive.loaded
        ? allRooms
            .where((r) => hiveArchive.archived.contains(_roomKey(r.id)) && !hiveArchive.deleted.contains(_roomKey(r.id)))
            .toList()
        : const <HiveRoom>[];
    final rooms = _showArchivedRooms ? archivedRooms : activeRooms;
    // The selection only counts while the room is in the list being shown: an archive,
    // delete or tab flip elsewhere must not leave a stale honeycomb on screen.
    final selectedRoom = _selectedRoomId == null
        ? null
        : rooms.where((r) => r.id == _selectedRoomId).firstOrNull;
    final scopedModel = selectedRoom == null ? null : _scopeToRoom(model, selectedRoom);
    final focusCells = selectedRoom == null
        ? agentCells
        : scopedModel!.cells.values.where((c) => !c.isYou).toList();
    final busyCount = focusCells.where((c) => c.busy).length;

    final cardFill = isDark ? const Color(0xFF0D1118) : const Color(0xFFFFFEFA);
    final cardBorder = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFF17191E).withValues(alpha: 0.08);

    return HiveInFront(
      child: Container(
        color: tokens.canvasBg,
        child: ListView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: EdgeInsets.fromLTRB(16, topPad + 8, 16, 28),
          children: [
            // 1) Exact 03 NERV 指揮部 Header (velon-06a-hive-light-v2 / 06b-dark-v3)
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  '03',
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
                          eva.isStandard ? '多模型協作' : 'NERV 指揮部',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'EvaMatisse',
                            fontSize: 22.5,
                            fontWeight: FontWeight.w900,
                            color: pal.textPrimary,
                            letterSpacing: 0.3,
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
                  icon: Icons.hub_outlined,
                  label: '模型',
                  dotColor: busyCount > 0 ? pal.amber : pal.nervGreen,
                  onTap: () => _openModelHubSheet(model, pal),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '$deviceCount 台设备 · ${focusCells.length} 个模型节点 · $busyCount 个在忙',
                  style: TextStyle(fontSize: 12, color: pal.textSecondary),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: pal.amber.withValues(alpha: isDark ? 0.16 : 0.12),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: pal.amber.withValues(alpha: isDark ? 0.34 : 0.28),
                      width: 0.7,
                    ),
                  ),
                  child: Text(
                    'MAGI · 03',
                    style: TextStyle(
                      fontFamily: 'JetBrainsMono',
                      fontSize: 9.8,
                      fontWeight: FontWeight.w700,
                      color: pal.amber,
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: pal.nervGreen,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'AGY $runningAgy/1',
                      style: TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 10.2,
                        fontWeight: FontWeight.w600,
                        color: pal.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 9),
            Container(
              height: 1.1,
              color: tokens.accentPrimary.withValues(alpha: isDark ? 0.72 : 0.58),
            ),

            // 2) Honeycomb belongs to a group: the map only appears after its group is tapped,
            //    so the device's other model sessions never pile up as stray DS nodes.
            const SizedBox(height: 6),
            if (selectedRoom != null && scopedModel != null) ...[
              _HiveGroupFocusBar(
                title: selectedRoom.view.title.isNotEmpty ? selectedRoom.view.title : '协作群',
                memberCount: focusCells.length,
                pal: pal,
                onBack: () {
                  Feel.tick();
                  setState(() {
                    _selectedRoomId = null;
                    _selectedCellId = null;
                  });
                },
                onOpenRoom: () => _openRoom(selectedRoom.id),
              ),
              EvaHiveHexCanvas(
                key: ValueKey('hive-room-${selectedRoom.id}'),
                model: scopedModel,
                pal: pal,
                selectedCellId: _selectedCellId,
                enableMotion: eva.effectiveEnableMotion,
                onTapCell: (cell) => _onTapCell(cell, scopedModel, pal),
              ),
              // 3) Frameless 1-hour Activity Pulse Bar for the selected group
              _HiveActivityPulseStrip(
                events: scopedModel.events,
                now: now,
                pal: pal,
              ),
            ] else
              _HiveGroupPickHint(roomCount: rooms.length, pal: pal),

            // 4) Unit-03 Two-Column Room Cards (1:1 velon-06a/06b, with archive & delete support)
            const SizedBox(height: 12),
            if (archivedRooms.isNotEmpty || _showArchivedRooms)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    ChoiceChip(
                      label: Text('协作群 (${activeRooms.length})'),
                      selected: !_showArchivedRooms,
                      onSelected: (_) => setState(() {
                        _showArchivedRooms = false;
                        _selectedRoomId = null;
                        _selectedCellId = null;
                      }),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('已归档 (${archivedRooms.length})'),
                      selected: _showArchivedRooms,
                      onSelected: (_) => setState(() {
                        _showArchivedRooms = true;
                        _selectedRoomId = null;
                        _selectedCellId = null;
                      }),
                    ),
                  ],
                ),
              ),
            if (rooms.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
                decoration: BoxDecoration(
                  color: cardFill,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cardBorder, width: 0.85),
                ),
                child: Column(
                  children: [
                    Text(
                      '蜂巢待命中 · 暂无协作群',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: pal.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '拉上 Antigravity、DeepSeek、OpenCode 或 Claude 并行协作与评审。',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: pal.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: tokens.accentPrimary,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => unawaited(_createRoom()),
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('发起协作群'),
                    ),
                  ],
                ),
              )
            else ...[
              for (int i = 0; i < rooms.length; i += 2)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _Unit03RoomCard(
                          room: rooms[i],
                          model: model,
                          now: now,
                          pal: pal,
                          cardFill: cardFill,
                          cardBorder: cardBorder,
                          focused: rooms[i].id == _selectedRoomId,
                          onTap: () => _selectRoom(rooms[i].id),
                          onMenu: () => unawaited(_showRoomMenu(rooms[i], isArchived: _showArchivedRooms)),
                        ),
                      ),
                      if (i + 1 < rooms.length) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: _Unit03RoomCard(
                            room: rooms[i + 1],
                            model: model,
                            now: now,
                            pal: pal,
                            cardFill: cardFill,
                            cardBorder: cardBorder,
                            focused: rooms[i + 1].id == _selectedRoomId,
                            onTap: () => _selectRoom(rooms[i + 1].id),
                            onMenu: () => unawaited(_showRoomMenu(rooms[i + 1], isArchived: _showArchivedRooms)),
                          ),
                        ),
                      ] else if (rooms.length > 1) ...[
                        const SizedBox(width: 10),
                        const Expanded(child: SizedBox.shrink()),
                      ],
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.accentPrimary,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  ),
                  onPressed: () => unawaited(_createRoom()),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('新建协作群', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600)),
                ),
              ),
            ],

            // 5) EVA Matisse NERV Logo & Typographic Wall (black in light mode, red in dark mode)
            const SizedBox(height: 10),
            EvaHiveLogoWall(
              isDark: isDark,
              enableMotion: eva.effectiveEnableMotion,
            ),
          ],
        ),
      ),
    );
  }
}

/// Header above the group-scoped honeycomb: back to all groups + open the group chat.
class _HiveGroupFocusBar extends StatelessWidget {
  const _HiveGroupFocusBar({
    required this.title,
    required this.memberCount,
    required this.pal,
    required this.onBack,
    required this.onOpenRoom,
  });

  final String title;
  final int memberCount;
  final EvaHivePalette pal;
  final VoidCallback onBack;
  final VoidCallback onOpenRoom;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onBack,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_back_rounded, size: 16, color: pal.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                    '协作群',
                    style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w600, color: pal.textSecondary),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$title · 本群蜂巢',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: pal.textPrimary),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpenRoom,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$memberCount 位成员 · 进入群聊',
                    style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: pal.accent),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded, size: 16, color: pal.accent),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Placeholder shown before a group is picked: the map stays hidden on purpose.
class _HiveGroupPickHint extends StatelessWidget {
  const _HiveGroupPickHint({required this.roomCount, required this.pal});

  final int roomCount;
  final EvaHivePalette pal;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: pal.hexNodeFill,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.cardBorder, width: 0.85),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: pal.amber.withValues(alpha: pal.isDark ? 0.16 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.hub_outlined, size: 18, color: pal.amber),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '点击协作群查看蜂巢构造',
                  style: TextStyle(fontSize: 13.6, fontWeight: FontWeight.w700, color: pal.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  roomCount > 0
                      ? '每个群只看本群成员，不再把设备上的全部模型堆进蜂巢。'
                      : '先新建一个协作群，再点开它的蜂巢构造。',
                  style: TextStyle(fontSize: 11.8, height: 1.3, color: pal.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Real-time 1-hour amber→vermilion activity sparkline (1:1 velon-06a/06b).
class _HiveActivityPulseStrip extends StatelessWidget {
  const _HiveActivityPulseStrip({
    required this.events,
    required this.now,
    required this.pal,
  });

  final List<HiveEvent> events;
  final int now;
  final EvaHivePalette pal;

  @override
  Widget build(BuildContext context) {
    const bins = 24;
    const spanMs = 3600 * 1000;
    final counts = List<int>.filled(bins, 0);
    for (final e in events) {
      final age = now - e.time;
      if (age < 0 || age > spanMs) continue;
      final idx = (((spanMs - age) / spanMs) * bins).floor().clamp(0, bins - 1);
      counts[idx]++;
    }
    final peak = counts.fold<int>(0, (a, b) => a > b ? a : b);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: SizedBox(
              height: 28,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (int i = 0; i < bins; i++) ...[
                    if (i > 0) const SizedBox(width: 3),
                    Expanded(
                      child: FractionallySizedBox(
                        heightFactor: peak == 0
                            ? (i % 5 == 2 ? 0.30 : 0.16)
                            : (0.16 + 0.84 * (counts[i] / peak)).clamp(0.16, 1.0),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2.5),
                            color: i >= bins - 5
                                ? pal.accent.withValues(alpha: pal.isDark ? 0.90 : 0.80)
                                : pal.amber.withValues(alpha: pal.isDark ? 0.86 : 0.78),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '最近 1 小时',
            style: TextStyle(fontSize: 11.4, color: pal.textMuted),
          ),
        ],
      ),
    );
  }
}

/// Exact Unit-03 × EVA room card matching velon-06a-hive-light-v2 / velon-06b-hive-dark-v3.
class _Unit03RoomCard extends StatelessWidget {
  const _Unit03RoomCard({
    required this.room,
    required this.model,
    required this.now,
    required this.pal,
    required this.cardFill,
    required this.cardBorder,
    this.focused = false,
    required this.onTap,
    required this.onMenu,
  });

  final HiveRoom room;
  final HiveModel model;
  final int now;
  final EvaHivePalette pal;
  final Color cardFill;
  final Color cardBorder;

  /// This group's honeycomb is on screen; tapping the card again opens its chat.
  final bool focused;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tasks = room.view.tasks.values.toList();
    final seats = room.view.seats.values.toList();
    final (statusLine, isUrgent) = roomStatus(l10n, room, model, now);
    final hasQuestion = room.question != null || isUrgent;
    final title = room.view.title.isNotEmpty ? room.view.title : '协作群';
    // A room's last line can just echo its own title; don't print the title twice.
    final status = statusLine.trim();
    final displayStatus = status.isNotEmpty && status != title
        ? status
        : (room.finished ? '全部已完成' : '${seats.length} 个模型就绪');

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          color: cardFill,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: hasQuestion
                ? pal.nervRed.withValues(alpha: pal.isDark ? 0.36 : 0.24)
                : focused
                    ? pal.accent.withValues(alpha: pal.isDark ? 0.66 : 0.55)
                    : cardBorder,
            width: focused ? 1.5 : 0.9,
          ),
          boxShadow: pal.isDark
              ? null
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
            onTap: onTap,
            onLongPress: onMenu,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final seat in seats.take(3))
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: EvaModelBrandIcon(
                                kind: seat.agent,
                                size: 20,
                                showBg: false,
                                isDark: pal.isDark,
                              ),
                            ),
                          const SizedBox(width: 2),
                          InkResponse(
                            onTap: onMenu,
                            radius: 16,
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(Icons.more_horiz_rounded, size: 18, color: pal.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  EvaSegmentedProgress(tasks: tasks, pal: pal, height: 5.5),
                  const SizedBox(height: 10),
                  Text(
                    displayStatus,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: hasQuestion ? FontWeight.w600 : FontWeight.w500,
                      color: hasQuestion ? pal.nervRed : pal.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Color scheme for the NERV logo block below the hive:
/// black (`#17191E`) in light mode, NERV crimson red in dark mode.
({Color accent, Color primary, Color muted}) evaHiveLogoColors({required bool isDark}) => isDark
    ? (
        accent: const Color(0xFFCB190F),
        primary: const Color(0xFFE0281E),
        muted: const Color(0xFFC82820).withValues(alpha: 0.78),
      )
    : (
        accent: const Color(0xFF17191E),
        primary: const Color(0xFF17191E),
        muted: const Color(0xFF17191E).withValues(alpha: 0.72),
      );

/// EVA Matisse NERV logo & typographic wall rendered below the hive room cards.
class EvaHiveLogoWall extends StatefulWidget {
  const EvaHiveLogoWall({
    super.key,
    required this.isDark,
    required this.enableMotion,
  });

  final bool isDark;
  final bool enableMotion;

  @override
  State<EvaHiveLogoWall> createState() => _EvaHiveLogoWallState();
}

class _EvaHiveLogoWallState extends State<EvaHiveLogoWall>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5200),
  );
  bool _appActive = true;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enableMotion) unawaited(_ctrl.repeat());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant EvaHiveLogoWall oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    _syncTicker();
  }

  void _syncTicker() {
    final run = widget.enableMotion && _appActive && _tickerEnabled;
    if (run) {
      if (!_ctrl.isAnimating) unawaited(_ctrl.repeat());
    } else if (_ctrl.isAnimating) {
      _ctrl.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  double _pulse(double phase, double offset) =>
      0.5 + 0.5 * math.sin((phase + offset) * 2 * math.pi);

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final palette = evaHiveLogoColors(isDark: isDark);
    final accent = palette.accent;
    final primary = palette.primary;
    final muted = palette.muted;

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final p = widget.enableMotion ? _ctrl.value : 0.35;
          final glow = _pulse(p, 0.0);
          final glowAlpha = isDark ? (0.28 + 0.44 * glow) : (0.06 + 0.10 * glow);
          final blur = isDark ? (10.0 + 10.0 * glow) : (4.0 + 3.0 * glow);

          return Container(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: isDark
                  ? RadialGradient(
                      center: Alignment.center,
                      radius: 0.92,
                      colors: [
                        accent.withValues(alpha: 0.16 + 0.08 * glow),
                        const Color(0xFF07080B),
                      ],
                    )
                  : RadialGradient(
                      center: Alignment.center,
                      radius: 0.95,
                      colors: [
                        accent.withValues(alpha: 0.05 + 0.025 * glow),
                        const Color(0xFFF6F2E9),
                      ],
                    ),
              border: Border.all(
                color: accent.withValues(alpha: isDark ? 0.28 : 0.18),
                width: 0.9,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 58,
                  height: 58,
                  child: Image.asset(
                    'assets/eva/nerv-emblem.png',
                    fit: BoxFit.contain,
                    color: primary,
                    colorBlendMode: BlendMode.srcIn,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  "GOD'S IN HIS HEAVEN. ALL'S RIGHT WITH THE WORLD.",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 7.8,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.9,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (_, c) => EvaHazardStripe(
                    width: c.maxWidth,
                    height: 7,
                    color: accent.withValues(alpha: isDark ? 0.85 : 0.72),
                  ),
                ),
                const SizedBox(height: 14),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'NERV ONLY',
                    style: TextStyle(
                      fontFamily: 'EvaMatisse',
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      height: 1.0,
                      letterSpacing: 2.2,
                      color: primary,
                      shadows: [
                        Shadow(color: accent.withValues(alpha: glowAlpha), blurRadius: blur),
                        if (isDark)
                          Shadow(color: accent.withValues(alpha: glowAlpha * 0.5), blurRadius: blur * 2.1),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'AUTHORIZED PERSONNEL ONLY',
                  style: TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 9.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.6,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '關係以外使用禁止',
                  style: TextStyle(
                    fontFamily: 'EvaMatisse',
                    fontSize: 16.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.0,
                    color: primary,
                    shadows: [
                      Shadow(color: accent.withValues(alpha: glowAlpha * 0.85), blurRadius: blur * 0.8),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Icon(Icons.arrow_drop_down_rounded, size: 22, color: primary),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (_, c) => EvaHazardStripe(
                    width: c.maxWidth,
                    height: 7,
                    color: accent.withValues(alpha: isDark ? 0.85 : 0.72),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
