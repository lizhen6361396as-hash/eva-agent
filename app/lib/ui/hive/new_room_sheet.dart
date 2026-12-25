// 「拉一个群」: what should come of it, how they go about it, who joins (from any device), and
// where.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart' show agentNewChatCwdProvider;
import '../../state/eva_ui_state.dart' show evaUiBuild;
import '../../state/hive_state.dart';
import '../../state/hosts_state.dart' show activeHostProvider;
import '../common/expand_reveal.dart';
import '../common/app_sheet.dart';
import '../common/segmented_pill.dart';
import '../common/sheet_title_bar.dart';
import '../chat/model_sheet.dart' show ModelCardGrid;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/workspace_switcher.dart' show showWorkspaceSheet;
import '../workspace/workspaces_page.dart' show WorkspacesPage;
import 'hive_bits.dart';
import 'hive_how.dart';
import 'hive_mode_badge.dart';

/// The room opened, once it is there; null when the person left it.
Future<String?> showNewRoomSheet(BuildContext context, {String? initialText, bool initialEach = false}) =>
    showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (_) => _NewRoomSheet(initialText: initialText, initialEach: initialEach),
    );

class _NewRoomSheet extends ConsumerStatefulWidget {
  const _NewRoomSheet({this.initialText, this.initialEach = false});

  final String? initialText;
  final bool initialEach;

  @override
  ConsumerState<_NewRoomSheet> createState() => _NewRoomSheetState();
}

class _NewRoomSheetState extends ConsumerState<_NewRoomSheet> {
  late final _text = TextEditingController(text: widget.initialText ?? '');
  final _titleCtrl = TextEditingController();
  final _duties = <String, String>{};

  /// Who joins, in the order they were picked.
  List<_Pick>? _picked;

  /// Who of them starts on it at once; the first who joins while the person names none.
  List<_Pick> _first = const [];

  /// Per-agent permission mode overrides keyed by [_pickKey].
  final _modes = <String, String>{};
  final _roles = <String, String>{};
  late bool _each = widget.initialEach;
  bool _opening = false;

  String _pickKey(_Pick pick) => '${pick.device.host.kind.name}:${pick.device.host.id}/${pick.agent.id}';

  Future<void> _chooseModels(List<_Pick> current, List<_Pick> choices) async {
    final zh = context.l10n.localeName.startsWith('zh');
    final chosen = await showAppSheet<List<_Pick>>(
      context,
      isScrollControlled: true,
      builder: (_) => _ModelChooserSheet(
        title: zh ? '选择模型加入群聊' : 'Choose models',
        variants: choices,
        selected: current,
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _picked = chosen;
      if (evaUiBuild) _ensureUniqueLeader(chosen);
    });
  }

  /// Ensures Unit-03 rule: exactly 1 unique 统领 among selected members.
  void _ensureUniqueLeader(List<_Pick> picked) {
    if (picked.isEmpty) return;
    final keys = [for (final p in picked) _pickKey(p)];
    final hasLeader = keys.any((k) => _roles[k] == '统领');
    if (!hasLeader) {
      // Prefer Antigravity/Gemini as default 统领 like Unit-03, else first picked
      final preferred = picked.where((p) {
        final id = p.agent.id.toLowerCase();
        return id.contains('agy') || id.contains('gemini') || id.contains('antigravity');
      }).firstOrNull ?? picked.first;
      _roles[_pickKey(preferred)] = '统领';
    }
    for (final k in keys) {
      _roles.putIfAbsent(k, () => '干事');
    }
  }

  void _setUnit03Role(List<_Pick> picked, _Pick target, String nextRole) {
    final targetKey = _pickKey(target);
    if (nextRole == '统领') {
      for (final p in picked) {
        final k = _pickKey(p);
        if (k != targetKey && _roles[k] == '统领') {
          _roles[k] = '干事';
        }
      }
      _roles[targetKey] = '统领';
      return;
    }
    if (_roles[targetKey] == '统领') {
      final other = picked.where((p) => _pickKey(p) != targetKey).firstOrNull;
      if (other == null) return;
      _roles[_pickKey(other)] = '统领';
    }
    _roles[targetKey] = nextRole;
  }

  String _roleOf(_Pick pick) => _roles[_pickKey(pick)] ?? (evaUiBuild ? '干事' : '辅助');

  Future<void> _editRole(_Pick pick) async {
    final l10n = context.l10n, zh = l10n.localeName.startsWith('zh');
    final ctrl = TextEditingController(text: _roleOf(pick));
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(zh ? '角色 / 职位' : 'Role / position'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: zh ? '例如：统领、辅助、开发、测试' : 'e.g. lead, helper, developer, tester',
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final role in (zh ? const ['统领', '辅助', '干事', '审查'] : const ['Lead', 'Helper', 'Worker', 'Reviewer']))
                    ActionChip(
                      label: Text(role),
                      onPressed: () => setDialogState(() => ctrl.text = role),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(ctrl.text.trim()), child: Text(l10n.commonDone)),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (value != null && mounted) setState(() => _roles[_pickKey(pick)] = value);
  }

  String _modeOf(_Pick pick) {
    final key = _pickKey(pick);
    if (_modes[key] case final chosen?) return chosen;
    final saved = pick.device.defaultModes[pick.agent.id] ?? pick.device.defaultModes[hiveAgentBaseId(pick.agent.id)];
    if (saved != null && saved.isNotEmpty) return saved;
    return hiveDefaultModeFor(pick.agent.id);
  }

  Future<void> _pickMode(_Pick pick) async {
    final chosen = await showHiveSeatModeSheet(
      context,
      agentId: pick.agent.id,
      name: hiveAgentName(pick.agent.id, pick.agent.label),
      currentMode: _modeOf(pick),
    );
    if (chosen != null && mounted) setState(() => _modes[_pickKey(pick)] = chosen);
  }

  @override
  void dispose() {
    _text.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  /// The room lives on the device of the first agent; the others are named with theirs.
  Future<void> _start(List<_Pick> picked, List<_Pick> first) async {
    if (_opening) return;
    Feel.press();
    setState(() => _opening = true);
    final navigator = Navigator.of(context), cwd = ref.read(agentNewChatCwdProvider);
    final home = picked.first.device, active = ref.read(activeHostProvider);
    final hostId = home.direct ? home.view.id : home.watch!.view.id;
    final far = [for (final pick in picked) pick.device].where((device) => device != home && device.host == active);
    String name(_Pick pick) => (hostId.isEmpty ? pick.device == home : pick.device.view.id == hostId)
        ? pick.agent.id
        : '${pick.agent.id}@${pick.device.view.id}';
    final rawTopic = _text.text.trim();
    final rawTitle = _titleCtrl.text.trim();
    final initialPrompt = evaUiBuild
        ? (rawTopic.isNotEmpty
            ? (rawTitle.isNotEmpty ? '【$rawTitle】$rawTopic' : rawTopic)
            : (rawTitle.isNotEmpty ? rawTitle : '多模型协作群'))
        : rawTopic;
    String fullRole(_Pick pick) {
      final base = _roleOf(pick);
      final duty = (_duties[_pickKey(pick)] ?? '').trim();
      return duty.isEmpty ? base : '$base · $duty';
    }
    String? room;
    await hiveTry(context, () async {
      room = await home.watch!.openRoom(
        text: initialPrompt,
        agents: picked.map(name).toList(),
        cwd: cwd,
        folders: {if (cwd != null && cwd.isNotEmpty && far.isNotEmpty) far.first.view.id: cwd},
        modes: {for (final pick in picked) name(pick): _modeOf(pick)},
        roles: {for (final pick in picked) name(pick): fullRole(pick)},
        each: _each,
        first: _each ? const [] : first.map(name).toList(),
      );
    });
    if (!mounted) return;
    if (room == null) return setState(() => _opening = false);
    navigator.pop(room);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme;
    final devices = [
      for (final device in ref.watch(hiveSourcesProvider))
        if (device.watch != null && device.view.agents.isNotEmpty) device,
    ];
    final all = [
      for (final device in devices)
        for (final agent in device.view.agents) (device: device, agent: agent),
    ];
    bool same(_Pick a, _Pick b) => a.device.host == b.device.host && a.agent.id == b.agent.id;
    // Where most can join, unless the person says otherwise.
    final preferred = devices.isEmpty
        ? null
        : devices.reduce((a, b) => _modelChoices(b).length >= _modelChoices(a).length ? b : a);
    final modelChoices = [for (final device in devices) ..._modelChoices(device)];
    final wanted = _picked ??
        (evaUiBuild
            ? const <_Pick>[]
            : (preferred == null ? const <_Pick>[] : _modelChoices(preferred).take(3)));
    final picked = [for (final pick in wanted) ?all.where((each) => same(each, pick)).firstOrNull];
    final cwd = ref.watch(agentNewChatCwdProvider), spread = {for (final pick in picked) pick.device.host}.length > 1;
    final head = theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant);
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    Widget part(String title, Widget child) => Padding(
      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 16, SheetTitleBar.inset + 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(title, style: head),
          child,
        ],
      ),
    );
    String named(_Pick pick) => hiveAgentName(pick.agent.id, pick.agent.label);
    // In the order they joined: the first of them works out the parts.
    final chosen = [
      for (final pick in picked)
        if (_first.any((each) => same(each, pick))) pick,
    ];
    final starters = chosen.isEmpty ? picked.take(1).toList() : chosen;
    final first = picked.isEmpty ? '' : named(_each ? picked.first : starters.first);
    final along = starters.skip(1).map(named).join(l10n.localeName.startsWith('zh') ? '、' : ', ');

    // In EVA build, use Unit-03's exact Hive room creation mode (群名称 + 协作模式 + 全彩成员胶囊 + 唯一统领职责卡)
    if (evaUiBuild) {
      _ensureUniqueLeader(picked);
      final isDark = theme.brightness == Brightness.dark;
      final accent = isDark ? const Color(0xFFFFB32B) : const Color(0xFFCB190F);
      final fillSoft = isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFEBE6DC);
      final unit03Leader = picked.where((p) => _roleOf(p) == '统领').firstOrNull ?? picked.firstOrNull;
      final unit03Starters = unit03Leader == null ? const <_Pick>[] : [unit03Leader];
      void toggleQuick(_Pick cand) {
        final next = List<_Pick>.from(picked);
        next.removeWhere((p) => same(p, cand));
        setState(() {
          _picked = next;
          if (next.isNotEmpty) _ensureUniqueLeader(next);
        });
      }

      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: 14 + MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetTitleBar('新建协作群'),
                const SizedBox(height: 6),
                // 1) Group Name (Unit-03 style)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  decoration: BoxDecoration(
                    color: fillSoft,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: TextField(
                    controller: _titleCtrl,
                    onChanged: (_) => setState(() {}),
                    style: theme.textTheme.bodyMedium,
                    decoration: InputDecoration(
                      hintText: '群名称（如：登录重构、UI 审美评审）',
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(color: DshColors.of(context).textTertiary),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Optional opening instruction (never blocks group creation like old DSH Go)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                  decoration: BoxDecoration(
                    color: fillSoft,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 3,
                    onChanged: (_) => setState(() {}),
                    style: theme.textTheme.bodyMedium,
                    decoration: InputDecoration(
                      hintText: '开场指令 / 议题（选填，留空则直接建群）',
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(color: DshColors.of(context).textTertiary),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // 2) Unit-03 2-Pill Collaboration Mode
                Text('协作模式', style: head),
                const SizedBox(height: 6),
                Row(
                  spacing: 8,
                  children: [
                    for (final item in const [(false, '分工协作（统领派单）'), (true, '各想各的（并行观点）')])
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _each = item.$1),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _each == item.$1 ? accent.withValues(alpha: isDark ? 0.22 : 0.12) : fillSoft,
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: _each == item.$1 ? accent.withValues(alpha: 0.60) : Colors.transparent,
                                width: 1.0,
                              ),
                            ),
                            child: Text(
                              item.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.2,
                                fontWeight: _each == item.$1 ? FontWeight.w700 : FontWeight.w500,
                                color: _each == item.$1 ? accent : scheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                // 3) 队伍成员：只列已加入的；模型从和普通对话一样的模型选择器里挑
                Text('群成员（点按移出）', style: head),
                const SizedBox(height: 7),
                Wrap(
                  key: const ValueKey('new-room-who'),
                  spacing: 7,
                  runSpacing: 7,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final cand in picked)
                      GestureDetector(
                        onTap: () => toggleQuick(cand),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: accent.withValues(alpha: 0.55),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              HiveMark(cand.agent.id, name: cand.agent.label, size: 18),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 145),
                                child: Text(
                                  named(cand),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.4,
                                    fontWeight: FontWeight.w700,
                                    color: accent,
                                  ),
                                ),
                              ),
                              Icon(Icons.close_rounded, size: 13, color: accent.withValues(alpha: 0.8)),
                            ],
                          ),
                        ),
                      ),
                    GestureDetector(
                      onTap: () => unawaited(_chooseModels(picked, modelChoices)),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                        decoration: BoxDecoration(
                          color: fillSoft,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: accent.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            Icon(Icons.add_rounded, size: 16, color: accent),
                            Text('选择模型', style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w600, color: accent)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (picked.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '还没有成员：点「选择模型」按渠道挑好模型，确认后会加入下方队伍。',
                      style: quiet,
                    ),
                  ),
                // 4) Unit-03 Member Role & Duty Cards (唯一统领 + 干事/辅助/审查)
                if (picked.isNotEmpty) ...[
                  const SizedBox(height: 13),
                  Text('成员职责（唯一统领负责拆解派单）', style: head),
                  const SizedBox(height: 7),
                  for (final pick in picked)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF10151E) : const Color(0xFFFFFEFA),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: _roleOf(pick) == '统领'
                              ? accent.withValues(alpha: 0.45)
                              : (isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFF17191E).withValues(alpha: 0.08)),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            spacing: 8,
                            children: [
                              HiveMark(pick.agent.id, name: pick.agent.label, size: 22),
                              Expanded(
                                child: Text(
                                  spread ? '${named(pick)} · ${pick.device.name}' : named(pick),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              HiveModeBadge(
                                key: ValueKey('new-room-mode-${pick.device.view.id}/${pick.agent.id}'),
                                mode: _modeOf(pick),
                                memberName: named(pick),
                                onTap: () => unawaited(_pickMode(pick)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final opt in const ['统领', '干事', '辅助', '审查'])
                                GestureDetector(
                                  onTap: () => setState(() => _setUnit03Role(picked, pick, opt)),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: _roleOf(pick) == opt
                                          ? accent.withValues(alpha: isDark ? 0.24 : 0.14)
                                          : fillSoft,
                                      borderRadius: BorderRadius.circular(9),
                                      border: Border.all(
                                        color: _roleOf(pick) == opt ? accent.withValues(alpha: 0.55) : Colors.transparent,
                                      ),
                                    ),
                                    child: Text(
                                      opt,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: _roleOf(pick) == opt ? FontWeight.w700 : FontWeight.w500,
                                        color: _roleOf(pick) == opt ? accent : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: fillSoft,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: TextField(
                              onChanged: (v) => _duties[_pickKey(pick)] = v,
                              style: theme.textTheme.bodySmall,
                              decoration: InputDecoration(
                                hintText: _roleOf(pick) == '统领'
                                    ? '分工说明（选填，默认负责拆解任务与汇总拍板）'
                                    : '分工说明（选填，如：负责视觉评审 / 写单测）',
                                hintStyle: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 6),
                // 5) Workspace picker
                Row(
                  children: [
                    Text('工作区', style: head),
                    const SizedBox(width: 10),
                    HiveKey(
                      label: cwd == null || cwd.isEmpty ? l10n.hiveNewRoomHome : _folderName(cwd),
                      leading: const Icon(AppIcons.folder, size: 16),
                      height: 34,
                      onTap: () => showWorkspaceSheet(
                        context,
                        onManage: () =>
                            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: isDark ? const Color(0xFF14171D) : Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: picked.isEmpty || _opening ? null : () => unawaited(_start(picked, unit03Starters)),
                  child: Text(
                    _opening ? '正在拉群…' : '创建协作群',
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: 14 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.hiveNewRoom),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: HivePane(
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 8,
                    onChanged: (_) => setState(() {}),
                    style: theme.textTheme.bodyLarge,
                    decoration: InputDecoration(
                      hintText: l10n.hiveNewRoomHint,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(color: DshColors.of(context).textTertiary),
                      contentPadding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
              part(
                l10n.hiveHow,
                Row(
                  spacing: 10,
                  children: [
                    for (final each in [false, true])
                      Expanded(
                        child: HiveHow(each: each, on: _each == each, onTap: () => setState(() => _each = each)),
                      ),
                  ],
                ),
              ),
              part(
                l10n.hiveNewRoomWho,
                Wrap(
                  key: const ValueKey('new-room-who'),
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    HiveKey(
                      label: picked.isEmpty
                          ? (l10n.localeName.startsWith('zh') ? '选择模型' : 'Choose models')
                          : '${l10n.localeName.startsWith('zh') ? '选择模型' : 'Choose models'} · ${picked.length}',
                      leading: const Icon(AppIcons.engine, size: 16),
                      on: picked.isNotEmpty,
                      height: 36,
                      onTap: () => unawaited(_chooseModels(picked, modelChoices)),
                    ),
                  ],
                ),
              ),
              // Per-agent permission setup: independent per selected member in both
              // normal (split) and each modes.
              if (picked.isNotEmpty)
                part(
                  l10n.hiveNewRoomPermissions,
                  HivePane(
                    key: const ValueKey('new-room-modes'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (index, pick) in picked.indexed) ...[
                            if (index > 0)
                              Divider(
                                height: 1,
                                thickness: 0.5,
                                indent: 12,
                                endIndent: 12,
                                color: DshColors.of(context).textTertiary.withValues(alpha: 0.2),
                              ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              child: Row(
                                spacing: 8,
                                children: [
                                  HiveMark(pick.agent.id, name: pick.agent.label, size: 22),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text.rich(
                                          TextSpan(
                                            children: [
                                              TextSpan(
                                                text: named(pick),
                                                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                                              ),
                                              if (spread)
                                                TextSpan(
                                                  text: ' · ${pick.device.name}',
                                                  style: quiet,
                                                ),
                                            ],
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            padding: EdgeInsets.zero,
                                            minimumSize: const Size(0, 22),
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            alignment: Alignment.centerLeft,
                                          ),
                                          onPressed: () => unawaited(_editRole(pick)),
                                          child: Text(
                                            '${l10n.localeName.startsWith('zh') ? '角色 / 职位' : 'Role'}：${_roleOf(pick)}',
                                            style: quiet?.copyWith(color: scheme.primary),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  HiveModeBadge(
                                    key: ValueKey('new-room-mode-${pick.device.view.id}/${pick.agent.id}'),
                                    mode: _modeOf(pick),
                                    memberName: named(pick),
                                    onTap: () => unawaited(_pickMode(pick)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              // Who starts on it, when there is somebody to leave out.
              ExpandReveal(
                open: !_each && picked.length > 1,
                child: part(
                  l10n.hiveNewRoomFirst,
                  Wrap(
                    key: const ValueKey('new-room-first'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final pick in picked)
                        HiveKey(
                          label: named(pick),
                          leading: HiveMark(pick.agent.id, name: pick.agent.label),
                          on: starters.any((each) => same(each, pick)),
                          height: 36,
                          onTap: () => setState(() {
                            final on = starters.any((each) => same(each, pick));
                            // Somebody has to.
                            if (on && starters.length == 1) return;
                            _first = [
                              for (final each in starters)
                                if (!on || !same(each, pick)) each,
                              if (!on) pick,
                            ];
                          }),
                        ),
                    ],
                  ),
                ),
              ),
              part(
                l10n.hiveNewRoomWhere,
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    HiveKey(
                      label: cwd == null || cwd.isEmpty ? l10n.hiveNewRoomHome : _folderName(cwd),
                      leading: const Icon(AppIcons.folder, size: 17),
                      height: 36,
                      onTap: () => showWorkspaceSheet(
                        context,
                        onManage: () =>
                            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
                      ),
                    ),
                    if (spread) Text(l10n.hiveNewRoomElsewhere, style: quiet),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: FilledButton(
                  onPressed: _text.text.trim().isEmpty || picked.isEmpty || _opening
                      ? null
                      : () => unawaited(_start(picked, starters)),
                  child: Text(l10n.hiveNewRoomStart),
                ),
              ),
              if (picked.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                  child: AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    child: Text(
                      _each
                          ? l10n.hiveNewRoomEach(first)
                          : along.isEmpty
                          ? l10n.hiveNewRoomSplit(first)
                          : l10n.hiveNewRoomSplitWith(first, along),
                      key: ValueKey((_each, first, along)),
                      textAlign: TextAlign.center,
                      style: quiet,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An agent and the device it is on.
typedef _Pick = ({HiveSource device, ({String id, String label}) agent});

/// One choice per real agent; its model variants are picked in [_ModelChooserSheet].
List<_Pick> _agentChoices(HiveSource device) {
  final seen = <String>{}, result = <_Pick>[];
  for (final agent in device.view.agents) {
    final baseId = hiveAgentBaseId(agent.id);
    if (!seen.add(baseId)) continue;
    var base = agent;
    for (final candidate in device.view.agents) {
      if (candidate.id == baseId) { base = candidate; break; }
    }
    result.add((device: device, agent: base));
  }
  return result;
}

List<_Pick> _agentVariants(HiveSource device, ({String id, String label}) base) => [
  for (final agent in device.view.agents)
    if (hiveAgentBaseId(agent.id) == hiveAgentBaseId(base.id)) (device: device, agent: agent),
];

/// What a person picks in a room: models, not the agents that carry them.
List<_Pick> _modelChoices(HiveSource device) {
  final result = <_Pick>[];
  for (final base in _agentChoices(device)) {
    final models = [
      for (final pick in _agentVariants(device, base.agent))
        if (hiveAgentIsModelSeat(pick.agent.id)) pick,
    ];
    if (models.isNotEmpty) {
      result.addAll(models);
    } else {
      result.add(base);
    }
  }
  return result;
}

class _ModelChooserSheet extends StatefulWidget {
  const _ModelChooserSheet({required this.title, required this.variants, required this.selected});

  final String title;
  final List<_Pick> variants;
  final List<_Pick> selected;

  @override
  State<_ModelChooserSheet> createState() => _ModelChooserSheetState();
}

class _ModelChooserSheetState extends State<_ModelChooserSheet> {
  late final Set<String> _chosen = {for (final pick in widget.selected) _pickId(pick)};
  final _searchCtrl = TextEditingController();
  String _query = '';
  String? _channel;

  static String _pickId(_Pick pick) =>
      '${pick.device.host.kind.name}:${pick.device.host.id}/${pick.agent.id}';

  /// 和普通对话模型表一样的「渠道」分组：来源只是分组，最终模型名才是卡片标题。
  static String _channelOf(_Pick pick) {
    final id = pick.agent.id;
    if (id.startsWith('dsh:')) {
      final parts = id.split(':');
      final provider = parts.length > 1 ? parts[1] : '';
      return switch (provider) {
        'opencode-go' => 'OpenCode Go',
        'deepseek-official' => 'DeepSeek 官方',
        'deepseek-account' => 'DeepSeek 账号',
        'cnmoai-gpt' => 'CNMO · GPT',
        'cnmoai-gemini' => 'CNMO · Gemini',
        'google' => 'Google',
        '' => 'DSH',
        _ => provider,
      };
    }
    if (id.startsWith('acp:agy') || id.contains('antigravity')) return 'Antigravity';
    return hiveAgentName(hiveAgentBaseId(id), pick.agent.label);
  }

  /// 卡片上的模型名：渠道已经在分段里，这里只留最终模型。
  static String _modelName(_Pick pick) {
    var name = pick.agent.label.trim();
    for (final prefix in const ['DSH · ', 'DSH·', 'DSH - ', 'DSH ']) {
      if (name.startsWith(prefix) && name.length > prefix.length) {
        name = name.substring(prefix.length).trim();
        break;
      }
    }
    if (name.isNotEmpty) return name;
    final id = pick.agent.id;
    final bar = id.lastIndexOf('|');
    if (bar >= 0 && bar + 1 < id.length) return id.substring(bar + 1);
    final parts = id.split(':');
    return parts.length > 2 ? parts.sublist(2).join(':') : id;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context);
    final groups = <String, List<_Pick>>{};
    for (final pick in widget.variants) {
      groups.putIfAbsent(_channelOf(pick), () => <_Pick>[]).add(pick);
    }
    final channels = groups.keys.toList(growable: false);
    final shownChannel = _channel != null && groups.containsKey(_channel) ? _channel! : (channels.firstOrNull ?? '');
    final q = _query.trim().toLowerCase();
    final searching = q.isNotEmpty;
    bool matches(_Pick pick) =>
        _modelName(pick).toLowerCase().contains(q) ||
        pick.agent.label.toLowerCase().contains(q) ||
        pick.agent.id.toLowerCase().contains(q);
    final list = searching ? widget.variants.where(matches).toList() : (groups[shownChannel] ?? const <_Pick>[]);
    final chosenKeys = <Key>{
      for (final pick in widget.variants)
        if (_chosen.contains(_pickId(pick))) ValueKey(_pickId(pick)),
    };
    final multiDevice =
        {for (final pick in widget.variants) '${pick.device.host.kind.name}:${pick.device.host.id}'}.length > 1;
    final quietText = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    const inset = SheetTitleBar.inset;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.84),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetTitleBar(widget.title),
            Padding(
              padding: const EdgeInsets.fromLTRB(inset, 2, inset, 10),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (value) => setState(() => _query = value),
                decoration: InputDecoration(
                  hintText: l10n.searchSettingsHint,
                  prefixIcon: const Icon(AppIcons.search, size: 20),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            if (!searching && channels.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final room = constraints.maxWidth - 2 * inset;
                    final natural = SegmentedPill.naturalWidth(context, channels);
                    if (natural <= room) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: inset),
                        child: SegmentedPill<String>(
                          height: 40,
                          segments: [for (final c in channels) PillSegment(c, c)],
                          selected: shownChannel,
                          onChanged: (c) => setState(() => _channel = c),
                        ),
                      );
                    }
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: inset),
                      child: Row(
                        spacing: 8,
                        children: [
                          for (final c in channels)
                            ChoiceChip(
                              label: Text(c),
                              selected: c == shownChannel,
                              onSelected: (_) => setState(() => _channel = c),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(inset, 2, inset, 10),
                child: list.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: Text('没有匹配的模型', style: quietText)),
                      )
                    : ModelCardGrid<_Pick>(
                        key: ValueKey('${searching ? 'q$q' : shownChannel}|${list.length}'),
                        entries: [
                          for (final pick in list)
                            (
                              value: pick,
                              key: ValueKey(_pickId(pick)),
                              name: _modelName(pick),
                              description: multiDevice ? pick.device.name : null,
                            ),
                        ],
                        selected: null,
                        selectedKeys: chosenKeys,
                        onPick: (pick) => setState(() {
                          final id = _pickId(pick);
                          if (!_chosen.add(id)) _chosen.remove(id);
                        }),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(inset, 6, inset, 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop([
                    for (final pick in widget.variants)
                      if (_chosen.contains(_pickId(pick))) pick,
                  ]),
                  child: Text('加入队伍（${_chosen.length}）'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _folderName(String path) => path.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty).lastOrNull ?? path;
