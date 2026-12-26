// A room's tasks, pinned over what is said in it. One line each: how far, what, who. A
// tap opens one: its steps, what came of it, and a line to add a word for whoever does
// it, or whom to give it to while nobody has it.

import 'dart:async';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/eva_ui_state.dart' show evaUiBuild;
import '../../state/hive_state.dart';
import '../common/app_sheet.dart';
import '../common/expand_reveal.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'hive_bits.dart';
import 'hive_doing.dart';
import 'hive_map.dart' show HiveTint;

// The keyboard can unmount the entire board. Keep the draft and the pending send on a separate route.
Future<void> showRoomAddTask(BuildContext context, HiveWatch watch, String roomId) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (sheet) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetTitleBar(sheet.l10n.roomAddTask),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: HiveInput(
                autofocus: true,
                hint: sheet.l10n.roomNewTask,
                onSend: (text) async {
                  final added = await hiveTry(sheet, () => watch.addTask(roomId, text));
                  if (added && sheet.mounted && ModalRoute.of(sheet)?.isCurrent == true) Navigator.of(sheet).pop();
                  return added;
                },
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

class RoomBoard extends StatefulWidget {
  const RoomBoard({
    super.key,
    required this.room,
    required this.model,
    required this.now,
    this.most,
    this.folded = false,
  });

  final HiveRoom room;
  final HiveModel model;
  final int now;

  /// The tallest its list gets; by default under half the page, so the talk stays in view.
  final double? most;

  /// Starts as one line that says how far things are, so the talk has the page; a tap opens it.
  final bool folded;

  @override
  State<RoomBoard> createState() => _RoomBoardState();
}

class _RoomBoardState extends State<RoomBoard> {
  late bool _folded = widget.folded;
  String? _revealOnOpen;

  @override
  void didUpdateWidget(covariant RoomBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // ExpandReveal unmounts the list while folded, so it cannot diff the old tasks itself.
    if (!evaUiBuild || !_folded || widget.room.id != oldWidget.room.id) return;
    _revealOnOpen = _newTask(widget.room, oldWidget.room)?.id;
    if (_revealOnOpen != null) _folded = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), room = widget.room, tasks = room.view.tasks.values.toList();
    if (tasks.isEmpty) return const SizedBox.shrink();
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    // Blueprint anti-occlusion rule: automatically shrink room task board to a 36dp
    // single-line bar whenever the soft keyboard is up so options/approvals are never covered.
    if (keyboardOpen) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: HivePane(
          radius: 14,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(Icons.checklist_rounded, size: 15, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${l10n.roomBoard} · ${l10n.roomProgress(tasks.length, room.done)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Text('收起键盘展开', style: quiet?.copyWith(fontSize: 11)),
                ],
              ),
            ),
          ),
        ),
      );
    }
    // Never more than half of the page: the talk stays in view.
    final most = widget.most ?? MediaQuery.sizeOf(context).height * 0.42;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: HivePane(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: feelTap(() => setState(() {
                _revealOnOpen = null;
                _folded = !_folded;
              })),
              child: Semantics(
                button: true,
                expanded: !_folded,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 11, 15, 9),
                  child: Column(
                    spacing: 8,
                    children: [
                      Row(
                        children: [
                          Text(
                            l10n.roomBoard,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: evaUiBuild ? 15.5 : null,
                            ),
                          ),
                          if (evaUiBuild) ...[
                            const SizedBox(width: 8),
                            Text(
                              'MAGI · 03',
                              style: TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontSize: 10.2,
                                fontWeight: FontWeight.w700,
                                color: theme.brightness == Brightness.dark
                                    ? const Color(0xFFFFB32B)
                                    : const Color(0xFF837F77),
                              ),
                            ),
                          ],
                          const Spacer(),
                          Text(l10n.roomProgress(tasks.length, room.done), style: quiet),
                          const SizedBox(width: 6),
                          AnimatedRotation(
                            turns: _folded ? 0 : 0.25,
                            duration: AppMotion.of(context, AppMotion.standard),
                            curve: AppMotion.glide,
                            child: Icon(AppIcons.disclosure, size: 12, color: DshColors.of(context).textTertiary),
                          ),
                        ],
                      ),
                      HiveSegments(room.view, height: evaUiBuild ? 5.5 : 4),
                      // Folded, it still says what is going on now.
                      ExpandReveal(
                        open: _folded,
                        child: Builder(
                          builder: (context) {
                            final (status, mine) = roomStatus(l10n, room, widget.model, widget.now);
                            return Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                status,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: mine ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                                  fontWeight: mine ? FontWeight.w600 : null,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ExpandReveal(
              open: !_folded,
              child: RoomTaskList(room: room, model: widget.model, now: widget.now, most: most, initialTask: _revealOnOpen),
            ),
          ],
        ),
      ),
    );
  }
}

RoomTask? _newTask(HiveRoom room, HiveRoom previous) => room.view.tasks.values
    .where((task) => !previous.view.tasks.containsKey(task.id) && task.state != RoomTaskState.done)
    .lastOrNull;

/// The tasks one under another, each opening to its steps and what can be done about it, and
/// a line to add one. Scrolls once it is taller than [most].
class RoomTaskList extends StatefulWidget {
  const RoomTaskList({super.key, required this.room, required this.model, required this.now, required this.most, this.initialTask});

  final HiveRoom room;
  final HiveModel model;
  final int now;
  final double most;
  final String? initialTask;

  @override
  State<RoomTaskList> createState() => _RoomTaskListState();
}

class _RoomTaskListState extends State<RoomTaskList> {
  String? _open;
  bool _adding = false;
  final _addedRow = GlobalKey();
  String? _addedId;

  // The add button is at the bottom, while new work sorts above older open and completed rows.
  void _revealAdded(HiveRoom? previous) {
    final tasks = widget.room.view.tasks;
    if (identical(previous?.view.tasks, tasks)) return;
    final RoomTask? target;
    if (previous == null) {
      final initial = tasks[widget.initialTask];
      final last = initial ?? tasks.values.lastOrNull;
      if (last == null || (initial == null && last.by != roomYou) || last.state == RoomTaskState.done) return;
      target = last;
    } else {
      target = _newTask(widget.room, previous);
    }
    if (target == null) return;
    _addedId = target.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _addedRow.currentContext;
      if (row != null) unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
    });
  }

  static int _rank(RoomTaskState s) => switch (s) {
    RoomTaskState.need => 0,
    RoomTaskState.doing => 1,
    RoomTaskState.open => 2,
    RoomTaskState.done => 3,
  };

  List<RoomTask> _orderedTasks(HiveRoom room) {
    final list = room.view.tasks.values.toList();
    list.sort((a, b) {
      final r = _rank(a.state).compareTo(_rank(b.state));
      if (r != 0) return r;
      // Within active or done groups, put the most recently updated task first.
      return b.time.compareTo(a.time);
    });
    return list;
  }

  String? _pickActiveId(HiveRoom room) {
    final tasks = room.view.tasks.values;
    final doingWithSteps = tasks.where((t) => t.state == RoomTaskState.doing && t.steps.isNotEmpty).firstOrNull;
    if (doingWithSteps != null) return doingWithSteps.id;
    final need = tasks.where((t) => t.state == RoomTaskState.need).firstOrNull;
    if (need != null) return need.id;
    final doing = tasks.where((t) => t.state == RoomTaskState.doing).firstOrNull;
    return doing?.id;
  }

  @override
  void initState() {
    super.initState();
    if (evaUiBuild) {
      // Auto-expand the active working task so steps show directly like Unit-03 (velon-07a/07b)
      _open = _pickActiveId(widget.room);
      _revealAdded(null);
    }
  }

  @override
  void didUpdateWidget(covariant RoomTaskList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!evaUiBuild) return;
    _revealAdded(oldWidget.room);
    final current = _open == null ? null : widget.room.view.tasks[_open];
    if (current == null || current.state == RoomTaskState.done) {
      final next = _pickActiveId(widget.room);
      if (next != null && next != _open) {
        _open = next;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), room = widget.room, tasks = _orderedTasks(room);
    final isDark = theme.brightness == Brightness.dark;
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.most),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final task in tasks) ...[
              _TaskRow(
                key: task.id == _addedId ? _addedRow : ValueKey(task.id),
                task: task,
                room: room,
                at: widget.model.cells[room.cells[task.who]],
                now: widget.now,
                onTap: () => setState(() => _open = _open == task.id ? null : task.id),
              ),
              if (evaUiBuild && task.state == RoomTaskState.need && room.source.watch != null)
                _InlineApprovalCard(task: task, room: room, watch: room.source.watch!),
              ExpandReveal(
                key: ValueKey('${task.id}+'),
                open: _open == task.id,
                child: _More(task: task, room: room),
              ),
            ],
            if (room.source.watch case final watch?)
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 6, 15, 6),
                child: _adding
                    ? HiveInput(
                        height: 36,
                        autofocus: true,
                        hint: l10n.roomNewTask,
                        onSend: (text) async {
                          final added = await hiveTry(context, () => watch.addTask(room.id, text));
                          if (added && mounted) setState(() => _adding = false);
                          return added;
                        },
                      )
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: feelTap(() {
                          if (evaUiBuild) {
                            unawaited(showRoomAddTask(context, watch, room.id));
                          } else {
                            setState(() => _adding = true);
                          }
                        }),
                        child: Semantics(
                          button: true,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              spacing: 8,
                              children: [
                                Icon(
                                  AppIcons.add,
                                  size: 16,
                                  color: evaUiBuild
                                      ? (isDark ? const Color(0xFF9EA6B4) : const Color(0xFFCB190F))
                                      : DshColors.of(context).textTertiary,
                                ),
                                Text(
                                  l10n.roomAddTask,
                                  style: evaUiBuild
                                      ? theme.textTheme.bodySmall?.copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: isDark ? const Color(0xFF9EA6B4) : const Color(0xFFCB190F),
                                        )
                                      : quiet,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Inline rose-tinted approval card rendered directly inside the Kanban (1:1 velon-07a/07b).
class _InlineApprovalCard extends StatefulWidget {
  const _InlineApprovalCard({required this.task, required this.room, required this.watch});

  final RoomTask task;
  final HiveRoom room;
  final HiveWatch watch;

  @override
  State<_InlineApprovalCard> createState() => _InlineApprovalCardState();
}

class _InlineApprovalCardState extends State<_InlineApprovalCard> {
  bool _other = false;

  Future<bool> _answer(String text) {
    Feel.press();
    return hiveTry(context, () => widget.watch.answer(widget.room.id, widget.task.id, text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final task = widget.task;
    final primaryBg = isDark ? const Color(0xFFF5A623) : const Color(0xFFC22720);
    final primaryFg = isDark ? const Color(0xFF171308) : Colors.white;
    final secondaryBg = isDark ? const Color(0xFF1E232E) : const Color(0xFFEBE6DC);
    final secondaryFg = isDark ? const Color(0xFFE2E6EF) : const Color(0xFF2C2E34);

    return Container(
      margin: const EdgeInsets.fromLTRB(36, 4, 14, 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C0F12) : const Color(0xFFFDF2F0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFCB190F).withValues(alpha: isDark ? 0.34 : 0.22),
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 3.5, color: const Color(0xFFCB190F)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 9,
                  children: [
                    Text(
                      task.question ?? task.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.2,
                      ),
                    ),
                    if (task.options.isEmpty || _other)
                      HiveInput(height: 36, hint: l10n.roomOther, onSend: _answer)
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 7,
                        children: [
                          for (int i = 0; i < task.options.length; i++)
                            GestureDetector(
                              onTap: () => unawaited(_answer(task.options[i])),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                decoration: BoxDecoration(
                                  color: i == 0 ? primaryBg : secondaryBg,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Text(
                                  task.options[i],
                                  style: TextStyle(
                                    fontSize: 12.6,
                                    fontWeight: FontWeight.w700,
                                    color: i == 0 ? primaryFg : secondaryFg,
                                  ),
                                ),
                              ),
                            ),
                          GestureDetector(
                            onTap: () => setState(() => _other = true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                color: secondaryBg,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                l10n.roomOther,
                                style: TextStyle(
                                  fontSize: 12.2,
                                  fontWeight: FontWeight.w600,
                                  color: secondaryFg,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.room,
    required this.at,
    required this.now,
    required this.onTap,
  });

  final RoomTask task;
  final HiveRoom room;

  /// Whoever has it.
  final HiveCell? at;
  final int now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), scheme = theme.colorScheme, seat = room.view.seats[task.who];
    final waits = task.needs
        .map((id) => room.view.tasks[id])
        .nonNulls
        .where((each) => each.state != RoomTaskState.done);
    final done = task.state == RoomTaskState.done, mine = task.state == RoomTaskState.need;
    final state = switch (task.state) {
      RoomTaskState.done => hiveAgo(l10n, task.time, now),
      RoomTaskState.need => l10n.roomYourCall,
      RoomTaskState.doing when task.step > 0 && at?.still == null => '${task.step}/${task.steps.length}',
      RoomTaskState.doing => hiveNowText(l10n, at, now) ?? l10n.hiveBusy,
      RoomTaskState.open => waits.isEmpty ? l10n.roomNobody : l10n.roomWaitsFor(waits.first.title),
    };
    return InkWell(
      onTap: feelTap(onTap),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
        child: Row(
          spacing: 9,
          children: [
            _Check(task),
            Expanded(
              child: Text(
                task.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: done ? DshColors.of(context).textTertiary : null),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(
                state,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: AppType.tabular(
                  theme.textTheme.bodySmall!.copyWith(
                    color: mine ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: mine ? FontWeight.w600 : null,
                  ),
                ),
              ),
            ),
            if (seat != null) HiveMark(seat.agent, name: seat.label, size: 19),
          ],
        ),
      ),
    );
  }
}

/// How far a task is, as a ring: dashed while nobody has it.
class _Check extends StatelessWidget {
  const _Check(this.task);

  final RoomTask task;

  @override
  Widget build(BuildContext context) {
    final tint = HiveTint.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: task.progress),
      duration: AppMotion.of(context, AppMotion.slow),
      curve: AppMotion.glide,
      builder: (context, value, _) => CustomPaint(
        size: const Size.square(16),
        painter: _CheckPainter(
          task.state,
          value,
          tint,
          DshColors.of(context).textTertiary,
          Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.state, this.part, this.tint, this.faint, this.accent);

  final RoomTaskState state;
  final double part;
  final HiveTint tint;
  final Color faint;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final ring = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 0.9);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    if (state == RoomTaskState.open) {
      line.color = faint;
      for (var i = 0; i < 10; i++) {
        canvas.drawArc(ring, i * pi / 5, pi / 10, false, line);
      }
      return;
    }
    if (part < 1) canvas.drawOval(ring, line..color = faint.withValues(alpha: 0.35));
    if (part > 0) canvas.drawArc(ring, -pi / 2, pi * 2 * part, false, line..color = tint.honey);
    if (state == RoomTaskState.done) {
      final at = size.width / 20;
      canvas.drawPath(
        Path()
          ..moveTo(6.4 * at, 10.2 * at)
          ..lineTo(8.9 * at, 12.7 * at)
          ..lineTo(13.5 * at, 7.6 * at),
        line..color = tint.honey,
      );
    } else if (state == RoomTaskState.need) {
      line.color = accent;
      canvas
        ..drawLine(size.center(const Offset(0, -3.4)), size.center(const Offset(0, 0.6)), line)
        ..drawLine(size.center(const Offset(0, 3.4)), size.center(const Offset(0, 3.45)), line);
    }
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.state != state || old.part != part || old.tint != tint;
}

class _More extends StatelessWidget {
  const _More({required this.task, required this.room});

  final RoomTask task;
  final HiveRoom room;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n, theme = Theme.of(context), watch = room.source.watch, seat = room.view.seats[task.who];
    final quiet = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final name = seat == null ? '' : hiveSeatName(seat), since = task.since;
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 2, 15, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (task.steps.isNotEmpty) HiveSteps(task),
          if (task.details case final details? when task.state != RoomTaskState.done)
            Text(details, maxLines: 6, overflow: TextOverflow.ellipsis, style: quiet),
          if (task.result case final result? when headlineOf(result).isNotEmpty)
            Text(headlineOf(result), maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
          if (task.state == RoomTaskState.done && since != null)
            Text(l10n.roomTook(name, max(1, (task.time - since) ~/ 60000)), style: quiet),
          if (watch != null && task.state == RoomTaskState.open)
            Row(
              spacing: 10,
              children: [
                Text(l10n.roomGiveTo, style: quiet),
                for (final each in room.view.seats.values)
                  if (room.view.held(each.id) == null)
                    Semantics(
                      button: true,
                      label: hiveSeatName(each),
                      child: GestureDetector(
                        onTap: () {
                          Feel.tap();
                          unawaited(hiveTry(context, () => watch.assign(room.id, task.id, each.id)));
                        },
                        child: HiveMark(each.agent, name: each.label, size: 26),
                      ),
                    ),
              ],
            ),
          if (watch != null && task.state == RoomTaskState.doing && seat != null)
            HiveInput(
              height: 36,
              hint: l10n.roomAddTo(name),
              onSend: (text) =>
                  hiveTry(context, () => watch.say(room.id, l10n.roomAbout(task.title, text), to: seat.id)),
            ),
        ],
      ),
    );
  }
}
