import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/eva_ui_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/ui/eva/eva_hive_canvas.dart';
import 'package:dsh_app/ui/eva/eva_theme.dart';
import 'package:dsh_app/ui/hive/room_board.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show loadTestFonts, testApp, usePhoneView;
import '../hive/hive_sample.dart';

class _Watch extends HiveWatch {
  _Watch() : super(AgentChannel(() => throw const DshClosedException('test')));

  final sent = <(String, String)>[];

  @override
  Future<void> addTask(String room, String title, {String? to}) async {
    sent.add((room, title));
  }
}

RoomRecord _record(int n, Map<String, Object?> body) => RoomRecord.fromJson({
  'id': '$n.pc.$n',
  'at': [n, 'pc'],
  'time': hiveNow,
  'by': roomYou,
  ...body,
}, host: () => 'pc')!;

const _title = '核对安装结果';
final _added = _record(100, {
  'add': {'id': 't4', 'title': _title, 'steps': [], 'needs': []},
});

void main() {
  setUpAll(loadTestFonts);

  testWidgets('task draft survives keyboard hiding the board; a pushed task appears once', (tester) async {
    usePhoneView(tester);
    final watch = _Watch();
    final sources = hiveSampleAcross(watch: watch);
    final board = ValueNotifier(HiveModel.of(sources));
    addTearDown(board.dispose);
    await tester.pumpWidget(
      testApp(
        ValueListenableBuilder<HiveModel>(
          valueListenable: board,
          builder: (context, model, _) => Scaffold(
            body: MediaQuery.viewInsetsOf(context).bottom > 0
                ? const SizedBox.shrink()
                : RoomBoard(room: model.room('r9')!, model: model, now: hiveNow, most: 180),
          ),
        ),
      ),
    );
    await tester.pump();
    final add = find.text(appL10n.roomAddTask);
    await tester.ensureVisible(add);
    await tester.pump();
    await tester.tap(add);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final input = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == appL10n.roomNewTask);
    await tester.enterText(input, _title);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pump();
    expect(find.byType(RoomBoard), findsNothing);
    expect(tester.widget<TextField>(input).controller!.text, _title);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(watch.sent, [('r9', _title)]);
    expect(input, findsNothing);
    tester.view.resetViewInsets();
    await tester.pump();
    expect(find.text(_title), findsNothing);
    sources.first.view.rooms['r9']!.know(_added);
    board.value = HiveModel.of(sources);
    await tester.pump();
    await tester.pump();
    expect(find.text(_title).hitTestable(), findsOneWidget);
  }, skip: !evaUiBuild);

  test('each room only renames the tasks created for its opening round', () {
    final sources = hiveSampleEach();
    sources.last.view.rooms['r7']!
      ..know(_added)
      ..know(
        _record(101, {
          'task': 't4',
          'on': _added.id,
          'change': {'state': 'doing', 'who': 'codex'},
        }),
      );
    final tasks = HiveModel.of(sources).room('r7')!.view.tasks;
    expect(tasks['e-codex']!.title, appL10n.hiveViewOf('Codex'));
    expect(tasks['t4']!.who, 'codex');
    expect(tasks['t4']!.title, _title);
  });

  testWidgets('an eleventh task changes a previously complete room card', (tester) async {
    final done = HiveModel.of(hiveSampleEach(over: true)).room('r7')!.view.tasks.values.first;
    final log = RoomLog()..know(_added);
    final pal = EvaHivePalette(tokens: EvaThemeTokens.resolve(EvaCharacter.asuka, isDark: false), standard: false);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: EvaSegmentedProgress(tasks: [...List.filled(10, done), log.view().tasks['t4']!], pal: pal),
      ),
    );
    final colors = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => (c.decoration as BoxDecoration).color);
    expect(colors.length, 10);
    expect(colors.first, pal.amber);
    expect(colors.last, isNot(pal.amber));
  });

  testWidgets('folded board unfolds and reveals a newly added agent task', (tester) async {
    usePhoneView(tester);
    final watch = _Watch();
    final sources = hiveSampleAcross(watch: watch);
    final board = ValueNotifier(HiveModel.of(sources));
    addTearDown(board.dispose);
    await tester.pumpWidget(
      testApp(
        ValueListenableBuilder<HiveModel>(
          valueListenable: board,
          builder: (context, model, _) => Scaffold(
            body: RoomBoard(room: model.room('r9')!, model: model, now: hiveNow, most: 180, folded: true),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(RoomTaskList), findsNothing);
    const agentTaskTitle = '代理新增的子任务';
    final agentAdded = RoomRecord.fromJson({
      'id': '102.pc.102',
      'at': [102, 'pc'],
      'time': hiveNow + 1000,
      'by': 'codex',
      'add': {'id': 't5', 'title': agentTaskTitle, 'steps': [], 'needs': []},
    }, host: () => 'pc')!;
    sources.first.view.rooms['r9']!.know(agentAdded);
    board.value = HiveModel.of(sources);
    // The live task indicator repeats. Advance the reveal, not the entire ticker tree.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(tester.widget<RoomTaskList>(find.byType(RoomTaskList)).initialTask, 't5');
    expect(find.text(agentTaskTitle).hitTestable(), findsOneWidget);
  }, skip: !evaUiBuild);
}
