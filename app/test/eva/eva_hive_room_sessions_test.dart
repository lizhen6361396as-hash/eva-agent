import 'package:dsh_app/eva/eva_hive_room_sessions.dart';
import 'package:dsh_app/state/agent_archive_state.dart';
import 'package:dsh_app/state/hive_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/eva/eva_single_chat_scope.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _ArchiveClient extends Fake implements DshClient {
  final stops = <bool?>[];

  @override
  Future<List<String>> archiveSession(String sessionId, {bool? stopActivity}) async {
    stops.add(stopActivity);
    return ['confirmed'];
  }
}

RoomLog _roomLog({
  required List<({String id, String agent, String node})> seats,
  bool withTask = true,
  String openedBy = roomYou,
  bool allDone = false,
  bool settled = false,
}) {
  final log = RoomLog();
  var seq = 1;
  String addRecord(Map<String, Object?> fields) {
    final n = seq++;
    final id = '$n';
    log.know(RoomRecord.fromJson({
      'id': id,
      'at': [n, 'local'],
      'time': 1000 + n * 10,
      ...fields,
    })!);
    return id;
  }

  addRecord({
    'by': openedBy,
    'open': {'title': '测试群', 'cwd': '/work'},
  });
  for (final s in seats) {
    addRecord({
      'by': roomYou,
      'seat': {'id': s.id, 'agent': s.agent, 'node': s.node, 'label': s.id},
    });
  }
  addRecord({'by': roomYou, 'say': '开始'});
  if (withTask) {
    final addId = addRecord({
      'by': seats.first.id,
      'add': {'id': 't1', 'title': '子任务', 'steps': <String>[], 'needs': <String>[]},
    });
    if (allDone) {
      addRecord({
        'by': seats.first.id,
        'task': 't1',
        'on': addId,
        'change': {'state': 'done', 'result': '已完成'},
      });
      addRecord({'by': roomYou, 'finished': 1});
    }
  }
  if (settled) {
    addRecord({'by': seats.first.id, 'to': [roomYou], 'say': '全部搞定'});
  }
  return log;
}

HiveSession _session({
  required String key,
  required String agent,
  String? room,
  String? seat,
  bool busy = false,
  bool waiting = false,
}) =>
    (
      key: key,
      agent: agent,
      label: agent,
      title: null,
      cwd: '/work',
      busy: busy,
      waiting: waiting,
      asks: const [],
      room: room,
      seat: seat,
      doing: null,
      still: null,
      mode: null,
      syntheticBypass: false,
    );

HiveModel _buildModel({
  required List<({HostRef host, String nodeId, Map<String, RoomLog> rooms, List<HiveSession> sessions})> devices,
}) {
  return HiveModel.of([
    for (final d in devices)
      HiveSource(
        host: d.host,
        name: d.nodeId,
        phone: d.host.isLocal,
        view: HiveHostView(
          id: d.nodeId,
          name: d.nodeId,
          agents: const [
            (id: 'dsh', label: 'DSH'),
            (id: 'acp:agy', label: 'Antigravity'),
            (id: 'acp:dsh', label: 'ACP DSH'),
            (id: 'claude', label: 'Claude'),
          ],
          sessions: d.sessions,
          rooms: d.rooms,
          talk: const [],
        ),
      ),
  ]);
}

void main() {
  group('extractDedicatedRoomSessions', () {
    test('handles real runtime keys for model seats, external agents, and excludes shared/user/other-host sessions', () {
      const roomId = 'r1';
      const otherRoomId = 'r2';
      const remoteHost = HostRef.ssh('pc-1');

      final log1 = _roomLog(
        seats: const [
          (id: 'dsh-v4', agent: 'dsh:opencode-go:deepseek-v4', node: 'local'),
          (id: 'agy-neon', agent: 'acp:agy|neon', node: 'local'),
          (id: 'acp-dsh', agent: 'acp:dsh', node: 'local'),
          (id: 'claude-1', agent: 'claude', node: 'local'),
        ],
      );
      final log2 = _roomLog(
        seats: const [(id: 'dsh-other', agent: 'dsh', node: 'local')],
      );

      final model = _buildModel(
        devices: [
          (
            host: HostRef.local,
            nodeId: 'local',
            rooms: {roomId: log1, otherRoomId: log2},
            sessions: [
              // Native DSH model seat (`dsh-peer.js` uses `dsh/<id>` even when seat.agent is `dsh:provider:model`)
              _session(key: 'dsh/sess-room-1', agent: 'dsh:opencode-go:deepseek-v4', room: roomId, seat: 'dsh-v4'),
              // External ACP model seat (`hub.js` uses `<backendId>/<sessionId>`)
              _session(key: 'acp:agy/conv-room-2', agent: 'acp:agy|neon', room: roomId, seat: 'agy-neon'),
              // External ACP DSH backend (`!key.startsWith('dsh/')` -> NOT native DSH)
              _session(key: 'acp:dsh/ext-3', agent: 'acp:dsh', room: roomId, seat: 'acp-dsh'),
              // External Claude session
              _session(key: 'claude/cl-4', agent: 'claude', room: roomId, seat: 'claude-1'),
              // User's original 1v1 session (no room / no seat) -> MUST be excluded
              _session(key: 'dsh/sess-user-1v1', agent: 'dsh', room: null, seat: null),
              // Session with room but missing seat -> MUST be excluded
              _session(key: 'dsh/sess-no-seat', agent: 'dsh', room: roomId, seat: null),
              // Session bound to another room -> MUST be excluded
              _session(key: 'dsh/sess-other-room', agent: 'dsh', room: otherRoomId, seat: 'dsh-other'),
            ],
          ),
          // Another Host with same sessionId -> seat.node ('local') != 'pc-1', MUST be excluded
          (
            host: remoteHost,
            nodeId: 'pc-1',
            rooms: const {},
            sessions: [
              _session(key: 'dsh/sess-room-1', agent: 'dsh', room: roomId, seat: 'dsh-v4'),
            ],
          ),
        ],
      );

      final room = model.room(roomId)!;
      final dedicated = extractDedicatedRoomSessions(model, room);

      expect(dedicated.length, 4);
      final byId = {for (final s in dedicated) s.sessionId: s};
      expect(byId.keys.toSet(), {'sess-room-1', 'conv-room-2', 'ext-3', 'cl-4'});
      expect(byId['sess-room-1']!.isDsh, isTrue);
      expect(byId['sess-room-1']!.host, HostRef.local);
      expect(byId['conv-room-2']!.isDsh, isFalse);
      expect(byId['conv-room-2']!.baseAgent, 'acp:agy');
      expect(byId['ext-3']!.isDsh, isFalse);
      expect(byId['ext-3']!.baseAgent, 'acp:dsh');
      expect(byId['cl-4']!.isDsh, isFalse);
      expect(byId['cl-4']!.baseAgent, 'claude');
      final scope = EvaHiveRoomScope(model, HostRef.local);
      expect(scope.isRoom('sess-room-1', null), isTrue);
      expect(scope.isRoom('sess-room-1', null, backend: 'acp:agy'), isFalse);
      expect(scope.isRoom('conv-room-2', null, backend: 'acp:agy'), isTrue);
      expect(EvaHiveRoomScope(model, remoteHost).isRoom('conv-room-2', null, backend: 'acp:agy'), isFalse);
    });
  });

  group('shouldArchiveHiveSessions', () {
    const active = AgentArchiveState(loaded: true);
    const manual = AgentArchiveState(loaded: true, archived: {'hive:r-done'});
    test('agent-created room cannot archive a reused 1v1 through a previous ledger', () {
      const seats = [(id: 's1', agent: 'dsh', node: 'local')];
      final model = _buildModel(devices: [(
        host: HostRef.local,
        nodeId: 'local',
        rooms: {'r-done': _roomLog(seats: seats, openedBy: 'dsh', allDone: true, settled: true)},
        sessions: [_session(key: 'dsh/existing', agent: 'dsh', room: 'r-done', seat: 's1')],
      )]);
      final room = model.room('r-done')!;
      expect(extractDedicatedRoomSessions(model, room), isEmpty);
      expect(shouldArchiveHiveSessions(model, room, active), isFalse);
      expect(shouldArchiveHiveSessions(model, room, manual), isFalse);
    });
    test('returns true only when finished, settled, and no seat is busy or waiting', () {
      const roomId = 'r-done';
      const seats = [(id: 's1', agent: 'dsh', node: 'local')];

      final runningModel = _buildModel(
        devices: [
          (
            host: HostRef.local,
            nodeId: 'local',
            rooms: {roomId: _roomLog(seats: seats, allDone: true, settled: true)},
            sessions: [_session(key: 'dsh/sess-1', agent: 'dsh', room: roomId, seat: 's1', busy: true)],
          ),
        ],
      );
      final runningRoom = runningModel.room(roomId)!;
      expect(runningRoom.finished, isTrue);
      expect(runningRoom.view.settled, isTrue);
      expect(shouldArchiveHiveSessions(runningModel, runningRoom, active), isFalse);
      expect(shouldArchiveHiveSessions(runningModel, runningRoom, manual), isFalse);

      final unsettledModel = _buildModel(
        devices: [
          (
            host: HostRef.local,
            nodeId: 'local',
            rooms: {roomId: _roomLog(seats: seats, allDone: true, settled: false)},
            sessions: [_session(key: 'dsh/sess-1', agent: 'dsh', room: roomId, seat: 's1')],
          ),
        ],
      );
      final unsettledRoom = unsettledModel.room(roomId)!;
      expect(unsettledRoom.finished, isTrue);
      expect(unsettledRoom.view.settled, isFalse);
      expect(shouldArchiveHiveSessions(unsettledModel, unsettledRoom, active), isFalse);
      expect(shouldArchiveHiveSessions(unsettledModel, unsettledRoom, manual), isTrue);

      final settledModel = _buildModel(
        devices: [
          (
            host: HostRef.local,
            nodeId: 'local',
            rooms: {roomId: _roomLog(seats: seats, allDone: true, settled: true)},
            sessions: [_session(key: 'dsh/sess-1', agent: 'dsh', room: roomId, seat: 's1')],
          ),
        ],
      );
      final settledRoom = settledModel.room(roomId)!;
      expect(settledRoom.finished, isTrue);
      expect(settledRoom.view.settled, isTrue);
      expect(shouldArchiveHiveSessions(settledModel, settledRoom, active), isTrue);
      expect(shouldArchiveHiveSessions(settledModel, settledRoom, const AgentArchiveState()), isFalse);
      expect(shouldArchiveHiveSessions(settledModel, settledRoom, manual.copyWith(deleted: {'hive:r-done'})), isFalse);

      // An idle chat with one reply is not complete. A saved manual archive still applies.
      final tasklessSettled = _buildModel(
        devices: [
          (
            host: HostRef.local,
            nodeId: 'local',
            rooms: {roomId: _roomLog(seats: seats, withTask: false, settled: true)},
            sessions: [_session(key: 'dsh/sess-1', agent: 'dsh', room: roomId, seat: 's1')],
          ),
        ],
      );
      expect(shouldArchiveHiveSessions(tasklessSettled, tasklessSettled.room(roomId)!, active), isFalse);
      expect(shouldArchiveHiveSessions(tasklessSettled, tasklessSettled.room(roomId)!, manual), isTrue);

      final tasklessBusy = _buildModel(
        devices: [
          (
            host: HostRef.local,
            nodeId: 'local',
            rooms: {roomId: _roomLog(seats: seats, withTask: false, settled: true)},
            sessions: [_session(key: 'dsh/sess-1', agent: 'dsh', room: roomId, seat: 's1', busy: true)],
          ),
        ],
      );
      expect(shouldArchiveHiveSessions(tasklessBusy, tasklessBusy.room(roomId)!, manual), isFalse);
    });
  });

  group('EvaHiveRoomSessionsState', () {
    test('a missing receipt is not success and archiving never stops a session', () async {
      final client = _ArchiveClient();
      final ids = <String>[];
      final targets = [
        for (final id in ['miss', 'confirmed'])
          HiveDedicatedSession(roomId: 'r', host: HostRef.local, baseAgent: 'dsh', sessionId: id),
      ];
      final result = await archiveHiveRoomDedicatedSessions(
        sessions: targets,
        clientForHost: (_) => client,
        archiveAgentKey: (_) async => fail('not an external agent'),
        onDshArchived: (_, id) => ids.add(id),
      );
      expect(client.stops, [false, false]);
      expect(ids, ['confirmed']);
      expect(result.archivedKeys, {targets.last.uniqueKey});
      expect(result.failed, 1);
    });

    test('tracks per-session archiving so empty targets are not marked done and late members get archived', () {
      const s1 = HiveDedicatedSession(
        roomId: 'r1',
        host: HostRef.local,
        baseAgent: 'dsh',
        sessionId: 'sess-1',
      );
      const s2 = HiveDedicatedSession(
        roomId: 'r1',
        host: HostRef.local,
        baseAgent: 'acp:agy',
        sessionId: 'conv-2',
      );

      // Initially empty -> pending is empty, nothing marked archived.
      const emptyState = EvaHiveRoomSessionsState(loaded: true);
      expect(emptyState.pendingArchiveFor('r1'), isEmpty);

      // s1 recorded & archived; s2 arrives later -> only s2 is pending.
      final afterS1 = EvaHiveRoomSessionsState(
        loaded: true,
        byRoom: const {'r1': [s1]},
        archivedSessionKeys: {'r1': {s1.uniqueKey}},
      );
      expect(afterS1.hasUnrecorded('r1', const [s1]), isFalse);
      expect(afterS1.hasUnrecorded('r1', const [s1, s2]), isTrue);
      expect(afterS1.pendingArchiveFor('r1', live: const [s1, s2]), [s2]);

      // Disqualified (rebound/shared) session is excluded even if previously persisted.
      expect(afterS1.sessionsFor('r1', live: const [s2], excludeKeys: {s1.uniqueKey}), [s2]);
    });
  });
}
