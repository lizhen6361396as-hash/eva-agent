// A room that wants the person reaches them: a word addressed to the person,
// and a task in `need`, become a system notification once — never for what was
// already there when the app started, and never for the room on screen
// (lib/state/room_alerts_state.dart).

import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/notify_state.dart';
import 'package:dsh_app/state/room_alerts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

typedef _Row = ({String id, int time, Map<String, Object?> body});

const _Row _open = (id: 'open', time: 100, body: {'by': 'you', 'open': {'title': '星绘app优化', 'cwd': '/w'}});
const _Row _leadSeat = (
  id: 'seat-lead',
  time: 101,
  body: {
    'by': 'you',
    'seat': {'id': 'lead', 'agent': 'dsh', 'node': 'pc', 'label': 'DSH', 'name': '统领'},
  },
);
const _Row _helperSeat = (
  id: 'seat-helper',
  time: 102,
  body: {
    'by': 'you',
    'seat': {'id': 'helper', 'agent': 'dsh', 'node': 'pc', 'label': 'DSH', 'name': '辅助'},
  },
);

HiveModel _model(List<_Row> extra) {
  final log = RoomLog();
  for (final (i, row) in [_open, _leadSeat, _helperSeat, ...extra].indexed) {
    log.know(RoomRecord.fromJson({'id': row.id, 'at': [i + 1, 'pc'], 'time': row.time, ...row.body}, host: () => 'pc')!);
  }
  return HiveModel.of([
    HiveSource(
      host: HostRef.local,
      name: '这台手机',
      phone: true,
      view: HiveHostView(
        id: 'pc',
        name: 'pc',
        agents: const [(id: 'dsh', label: 'DSH')],
        sessions: const [],
        rooms: {'r1': log},
        talk: const [],
      ),
    ),
  ]);
}

/// A hive with no room at all: what a fresh install sees before the first room.
HiveModel _noRoom() => HiveModel.of([
  HiveSource(
    host: HostRef.local,
    name: '这台手机',
    phone: true,
    view: const HiveHostView(
      id: 'pc',
      name: 'pc',
      agents: [(id: 'dsh', label: 'DSH')],
      sessions: [],
      rooms: {},
      talk: [],
    ),
  ),
]);

var _initial = <_Row>[];

final _modelProvider = NotifierProvider<_Model, HiveModel>(_Model.new);

class _Model extends Notifier<HiveModel> {
  @override
  HiveModel build() => _model(_initial);

  void set(HiveModel model) => state = model;
}

/// Waits until the controller has read its stored marks (state 1).
Future<void> _loaded(ProviderContainer container) async {
  for (var i = 0; i < 200 && container.read(roomAlertsProvider) != 1; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  await settle();
}

Future<ProviderContainer> _start(FakeNotifyChannel channel) async {
  SharedPreferences.setMockInitialValues({});
  final container = ProviderContainer(
    overrides: [
      hiveProvider.overrideWith((ref) => ref.watch(_modelProvider)),
      notifyChannelProvider.overrideWithValue(channel),
    ],
  );
  addTearDown(container.dispose);
  // Keep it alive as the shell's ChatAlertHost does (an unlistened provider is paused).
  final sub = container.listen(roomAlertsProvider, (_, _) {});
  addTearDown(sub.close);
  await _loaded(container);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a word addressed to the person notifies once; what was there at start is not news', () async {
    _initial = const [];
    final channel = FakeNotifyChannel();
    final container = await _start(channel);
    expect(channel.shown, isEmpty);

    final rows = [
      (id: 'say1', time: 2000, body: {'by': 'lead', 'say': '第二阶段设计稿\n\n正文', 'to': ['you']}),
    ];
    container.read(_modelProvider.notifier).set(_model(rows));
    await settle();
    expect(channel.shown, hasLength(1));
    final post = channel.shown.single;
    expect(post.kind, roomAlertKind);
    expect(post.title, '星绘app优化');
    expect(post.text, 'DSH：第二阶段设计稿');
    expect(post.sessionId, 'r1');
    expect(post.attention, isTrue);

    // The same record again is not notified a second time.
    container.read(_modelProvider.notifier).set(_model(const []));
    await settle();
    container.read(_modelProvider.notifier).set(_model(rows));
    await settle();
    expect(channel.shown, hasLength(1));
  });

  test('a fresh install with no room yet still notifies the first message', () async {
    _initial = const [];
    final channel = FakeNotifyChannel();
    final container = await _start(channel);
    container.read(_modelProvider.notifier).set(_noRoom());
    await settle();
    expect(channel.shown, isEmpty);

    container.read(_modelProvider.notifier).set(
      _model(const [
        (id: 'sayA', time: 5000, body: {'by': 'lead', 'say': '第一阶段设计稿已出', 'to': ['you']}),
      ]),
    );
    await settle();
    expect(channel.shown, hasLength(1));
  });

  test('a task waiting for the person (need) notifies with its question', () async {
    _initial = const [];
    final channel = FakeNotifyChannel();
    final container = await _start(channel);

    container.read(_modelProvider.notifier).set(
      _model(const [
        (
          id: 'addA',
          time: 6000,
          body: {
            'by': 'lead',
            'add': {'id': 't1', 'title': '验证画布窄屏体验', 'steps': <String>[], 'needs': <String>[]},
          },
        ),
        (
          id: 'needA',
          time: 7000,
          body: {
            'by': 'lead',
            'task': 't1',
            'on': 'addA',
            'change': {'state': 'need', 'question': '01 设计稿确认吗？'},
          },
        ),
      ]),
    );
    await settle();
    expect(channel.shown, hasLength(1));
    expect(channel.shown.single.text, contains('01 设计稿确认吗'));
  });

  test('what is said to another member only, and the room on screen, are not notified', () async {
    _initial = const [];
    final channel = FakeNotifyChannel();
    final container = await _start(channel);

    // Said to the other member, not to the person.
    container.read(_modelProvider.notifier).set(
      _model(const [
        (id: 'say1', time: 2000, body: {'by': 'lead', 'say': '你先看一下', 'to': ['helper']}),
      ]),
    );
    await settle();
    expect(channel.shown, isEmpty);

    // The person has the room open: read on screen, so no notification.
    container.read(viewedRoomProvider.notifier).set('r1');
    container.read(_modelProvider.notifier).set(
      _model(const [
        (id: 'say1', time: 2000, body: {'by': 'lead', 'say': '你先看一下', 'to': ['helper']}),
        (id: 'say2', time: 3000, body: {'by': 'lead', 'say': '第二阶段设计稿', 'to': ['you']}),
      ]),
    );
    await settle();
    expect(channel.shown, isEmpty);
  });

  test('notifications switched off: nothing posted, and no replay when switched on', () async {
    _initial = const [];
    SharedPreferences.setMockInitialValues({'notify_question': false});
    final channel = FakeNotifyChannel();
    final container = ProviderContainer(
      overrides: [
        hiveProvider.overrideWith((ref) => ref.watch(_modelProvider)),
        notifyChannelProvider.overrideWithValue(channel),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(roomAlertsProvider, (_, _) {});
    addTearDown(sub.close);
    await _loaded(container);

    container.read(_modelProvider.notifier).set(
      _model(const [
        (id: 'sayZ', time: 9000, body: {'by': 'lead', 'say': '第二阶段设计稿', 'to': ['you']}),
      ]),
    );
    await settle();
    expect(channel.shown, isEmpty);

    await container.read(notifyPrefsProvider.notifier).setQuestion(true);
    await settle();
    expect(channel.shown, isEmpty);
  });
}
