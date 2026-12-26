import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/agent_archive_state.dart';
import '../state/agent_transcript_cache.dart';
import '../state/hive_state.dart';
import '../state/hosts_state.dart';
import 'eva_cached_agent_sessions.dart';

const _prefKey = 'eva_hive_room_sessions_v1';

/// A session explicitly created for and bound to a specific Hive room seat.
/// Shared or user-original 1v1 sessions are never represented here.
@immutable
class HiveDedicatedSession {
  const HiveDedicatedSession({
    required this.roomId,
    required this.host,
    required this.baseAgent,
    required this.sessionId,
  });

  final String roomId;
  final HostRef host;
  final String baseAgent;
  final String sessionId;

  String get hostKey => '${host.kind.name}.${host.id}';

  /// True only for native DSH workspace sessions (`dsh/<id>`), matching
  /// `runtime/bridge/dsh-go-bridge/lib/agents/dsh-peer.js` and `hub.js` (`!key.startsWith('dsh/')`).
  bool get isDsh => baseAgent == 'dsh';

  String get agentArchiveKey => 'agent:$baseAgent:$sessionId';
  String get uniqueKey => '$hostKey|$baseAgent|$sessionId';

  Map<String, dynamic> toJson() => {
        'roomId': roomId,
        'host': host.encode(),
        'baseAgent': baseAgent,
        'sessionId': sessionId,
      };

  static HiveDedicatedSession? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final roomId = raw['roomId']?.toString() ?? '';
    final baseAgent = raw['baseAgent']?.toString() ?? '';
    final sessionId = raw['sessionId']?.toString() ?? '';
    if (roomId.isEmpty || baseAgent.isEmpty || sessionId.isEmpty) return null;
    final hostRaw = raw['host']?.toString();
    if (hostRaw == null || hostRaw.isEmpty) return null;
    final host = HostRef.decode(hostRaw, HostRef.local);
    return HiveDedicatedSession(
      roomId: roomId,
      host: host,
      baseAgent: baseAgent,
      sessionId: sessionId,
    );
  }

  @override
  bool operator ==(Object other) => other is HiveDedicatedSession && other.uniqueKey == uniqueKey;

  @override
  int get hashCode => uniqueKey.hashCode;
}

({String baseAgent, String sessionId})? _parseSessionKey(String key, String agent) {
  final slash = key.indexOf('/');
  if (slash <= 0 || slash + 1 >= key.length) return null;
  final prefix = key.substring(0, slash);
  final sessionId = key.substring(slash + 1);
  if (sessionId.isEmpty) return null;
  final baseAgent = hiveAgentBaseId(prefix.isNotEmpty ? prefix : agent);
  if (baseAgent.isEmpty) return null;
  return (baseAgent: baseAgent, sessionId: sessionId);
}

/// Agent-created rooms may seat an existing conversation by key. The feed
/// cannot distinguish such a seat from one newly created for that room.
bool hasDedicatedRoomSeats(HiveRoom room) =>
    room.view.records.where((r) => r.json['open'] != null).firstOrNull?.by == roomYou;

/// Extracts only sessions strictly bound to [room]'s own seats (`s.room == room.id` and
/// `s.seat` matches a seat in `room.view.seats` on the matching node), excluding any
/// session shared with or rebound to another room.
List<HiveDedicatedSession> extractDedicatedRoomSessions(HiveModel model, HiveRoom room) {
  if (!hasDedicatedRoomSeats(room)) return const [];
  final invalidKeys = collectDisqualifiedSessionKeys(model, roomId: room.id);
  final seen = <String>{};
  final out = <HiveDedicatedSession>[];

  for (final device in model.devices) {
    for (final session in device.view.sessions) {
      if (session.room != room.id) continue;
      final seatId = session.seat;
      if (seatId == null || seatId.isEmpty) continue;
      final seat = room.view.seats[seatId];
      if (seat == null) continue;
      // When both node ids are known, ensure the session is on the seat's own Host.
      if (seat.node.isNotEmpty && device.view.id.isNotEmpty && seat.node != device.view.id) {
        continue;
      }
      final parsed = _parseSessionKey(session.key, session.agent);
      if (parsed == null) continue;
      final item = HiveDedicatedSession(
        roomId: room.id,
        host: device.host,
        baseAgent: parsed.baseAgent,
        sessionId: parsed.sessionId,
      );
      if (invalidKeys.contains(item.uniqueKey)) continue;
      if (seen.add(item.uniqueKey)) out.add(item);
    }
  }
  return out;
}

/// Session keys that must NOT be archived/deleted for [roomId]:
/// - sessions currently bound to a different room, OR
/// - sessions currently live on a Host with `room == null` (standalone/rebound shared session).
Set<String> collectDisqualifiedSessionKeys(HiveModel model, {required String roomId}) {
  final keys = <String>{};
  for (final device in model.devices) {
    for (final session in device.view.sessions) {
      final r = session.room;
      if (r == roomId && session.seat != null && session.seat!.isNotEmpty) continue;
      final parsed = _parseSessionKey(session.key, session.agent);
      if (parsed == null) continue;
      keys.add('${device.host.kind.name}.${device.host.id}|${parsed.baseAgent}|${parsed.sessionId}');
    }
  }
  return keys;
}

/// A reply settles a chat turn, not the room. Only a manual archive may
/// bypass task completion, including when restoring the ledger on startup.
bool shouldArchiveHiveSessions(HiveModel model, HiveRoom room, AgentArchiveState archive) {
  final key = 'hive:${room.id}';
  if (!archive.loaded || archive.deleted.contains(key) || !hasDedicatedRoomSeats(room)) return false;
  if (!archive.archived.contains(key) && !(room.finished && room.view.settled)) return false;
  for (final device in model.devices) {
    for (final session in device.view.sessions) {
      if (session.room == room.id && (session.busy || session.waiting)) {
        return false;
      }
    }
  }
  return true;
}

/// Persisted ledger mapping each Hive room to its verified dedicated sessions and
/// tracking which specific session keys have already been archived.
@immutable
class EvaHiveRoomSessionsState {
  const EvaHiveRoomSessionsState({
    this.loaded = false,
    this.byRoom = const {},
    this.archivedSessionKeys = const {},
  });

  final bool loaded;
  final Map<String, List<HiveDedicatedSession>> byRoom;
  final Map<String, Set<String>> archivedSessionKeys;

  /// Returns verified dedicated sessions for [roomId], merging persisted + live and
  /// excluding any session that was rebound/shared or belongs to another room.
  List<HiveDedicatedSession> sessionsFor(
    String roomId, {
    Iterable<HiveDedicatedSession> live = const [],
    Set<String> excludeKeys = const {},
  }) {
    final merged = <String, HiveDedicatedSession>{};
    for (final s in byRoom[roomId] ?? const <HiveDedicatedSession>[]) {
      if (!excludeKeys.contains(s.uniqueKey)) merged[s.uniqueKey] = s;
    }
    for (final s in live) {
      if (!excludeKeys.contains(s.uniqueKey)) merged[s.uniqueKey] = s;
    }
    return merged.values.toList();
  }

  /// Returns only sessions for [roomId] that have not yet been archived.
  /// Empty when nothing needs archiving; late-arriving members remain unarchived until handled.
  List<HiveDedicatedSession> pendingArchiveFor(
    String roomId, {
    Iterable<HiveDedicatedSession> live = const [],
    Set<String> excludeKeys = const {},
  }) {
    final done = archivedSessionKeys[roomId] ?? const <String>{};
    return [
      for (final s in sessionsFor(roomId, live: live, excludeKeys: excludeKeys))
        if (!done.contains(s.uniqueKey)) s,
    ];
  }

  bool hasUnrecorded(String roomId, Iterable<HiveDedicatedSession> live) {
    final existing = {for (final s in byRoom[roomId] ?? const <HiveDedicatedSession>[]) s.uniqueKey};
    return live.any((s) => !existing.contains(s.uniqueKey));
  }

  EvaHiveRoomSessionsState copyWith({
    bool? loaded,
    Map<String, List<HiveDedicatedSession>>? byRoom,
    Map<String, Set<String>>? archivedSessionKeys,
  }) =>
      EvaHiveRoomSessionsState(
        loaded: loaded ?? this.loaded,
        byRoom: byRoom ?? this.byRoom,
        archivedSessionKeys: archivedSessionKeys ?? this.archivedSessionKeys,
      );
}

class EvaHiveRoomSessionsController extends Notifier<EvaHiveRoomSessionsState> {
  Future<void>? _loadFuture;
  Future<void> _writeChain = Future<void>.value();

  @override
  EvaHiveRoomSessionsState build() {
    _loadFuture = _load();
    return const EvaHiveRoomSessionsState();
  }

  Future<void> _ensureLoaded() async {
    if (!state.loaded) await _loadFuture;
  }

  Future<void> _load() async {
    final byRoom = <String, List<HiveDedicatedSession>>{};
    final archivedKeys = <String, Set<String>>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final roomsMap = decoded['byRoom'];
          if (roomsMap is Map) {
            roomsMap.forEach((k, v) {
              if (v is List) {
                final items = v.map(HiveDedicatedSession.fromJson).nonNulls.toList();
                if (items.isNotEmpty) byRoom[k.toString()] = items;
              }
            });
          }
          final archMap = decoded['archivedSessionKeys'];
          if (archMap is Map) {
            archMap.forEach((k, v) {
              if (v is List) {
                final set = v.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet();
                if (set.isNotEmpty) archivedKeys[k.toString()] = set;
              }
            });
          }
        }
      }
    } catch (_) {}
    if (ref.mounted) {
      state = EvaHiveRoomSessionsState(
        loaded: true,
        byRoom: byRoom,
        archivedSessionKeys: archivedKeys,
      );
    }
  }

  Future<void> _mutate(EvaHiveRoomSessionsState? Function(EvaHiveRoomSessionsState) update) {
    final op = _writeChain.then((_) async {
      await _ensureLoaded();
      if (!ref.mounted) return;
      final next = update(state);
      if (next == null) return;
      state = next;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _prefKey,
          jsonEncode({
            'byRoom': {
              for (final e in next.byRoom.entries) e.key: e.value.map((s) => s.toJson()).toList(),
            },
            'archivedSessionKeys': {
              for (final e in next.archivedSessionKeys.entries) e.key: e.value.toList(),
            },
          }),
        );
      } catch (_) {}
    });
    _writeChain = op.catchError((_) {});
    return op;
  }

  Future<void> record(String roomId, List<HiveDedicatedSession> sessions) {
    if (sessions.isEmpty || !state.hasUnrecorded(roomId, sessions)) return Future<void>.value();
    return _mutate((curr) {
      if (!curr.hasUnrecorded(roomId, sessions)) return null;
      final existing = curr.byRoom[roomId] ?? const <HiveDedicatedSession>[];
      final merged = <String, HiveDedicatedSession>{
        for (final s in existing) s.uniqueKey: s,
        for (final s in sessions) s.uniqueKey: s,
      };
      return curr.copyWith(
        byRoom: {...curr.byRoom, roomId: merged.values.toList()},
      );
    });
  }

  Future<void> markArchivedSessions(String roomId, Set<String> sessionKeys) {
    if (sessionKeys.isEmpty) return Future<void>.value();
    return _mutate((curr) {
      final existing = curr.archivedSessionKeys[roomId] ?? const <String>{};
      if (sessionKeys.every(existing.contains)) return null;
      return curr.copyWith(
        archivedSessionKeys: {
          ...curr.archivedSessionKeys,
          roomId: {...existing, ...sessionKeys},
        },
      );
    });
  }

  Future<void> forgetRoom(String roomId) => _mutate((curr) {
        if (!curr.byRoom.containsKey(roomId) && !curr.archivedSessionKeys.containsKey(roomId)) {
          return null;
        }
        final nextByRoom = Map<String, List<HiveDedicatedSession>>.from(curr.byRoom)..remove(roomId);
        final nextArchived = Map<String, Set<String>>.from(curr.archivedSessionKeys)..remove(roomId);
        return curr.copyWith(byRoom: nextByRoom, archivedSessionKeys: nextArchived);
      });
}

final evaHiveRoomSessionsProvider =
    NotifierProvider<EvaHiveRoomSessionsController, EvaHiveRoomSessionsState>(
  EvaHiveRoomSessionsController.new,
);

/// Archives verified dedicated sessions of a finished Hive room using existing Host / local archive APIs.
/// Returns the exact set of successfully archived session keys and DSH hosts touched.
Future<({Set<String> archivedKeys, int failed, Set<HostRef> dshHostsTouched})>
    archiveHiveRoomDedicatedSessions({
  required List<HiveDedicatedSession> sessions,
  required DshClient? Function(HostRef host) clientForHost,
  required Future<void> Function(String agentArchiveKey) archiveAgentKey,
  required void Function(DshClient client, String sessionId) onDshArchived,
}) async {
  final archivedKeys = <String>{};
  final dshHostsTouched = <HostRef>{};
  var failed = 0;
  for (final s in sessions) {
    if (s.isDsh) {
      final client = clientForHost(s.host);
      if (client == null) {
        failed++;
        continue;
      }
      try {
        final ids = await client.archiveSession(s.sessionId, stopActivity: false);
        if (!ids.contains(s.sessionId)) {
          failed++;
          continue;
        }
        archivedKeys.add(s.uniqueKey);
        dshHostsTouched.add(s.host);
        onDshArchived(client, s.sessionId);
      } catch (_) {
        failed++;
      }
    } else {
      try {
        await archiveAgentKey(s.agentArchiveKey);
        archivedKeys.add(s.uniqueKey);
      } catch (_) {
        failed++;
      }
    }
  }
  return (archivedKeys: archivedKeys, failed: failed, dshHostsTouched: dshHostsTouched);
}

/// Cleans up verified dedicated sessions of a deleted Hive room after Host room-forget succeeds:
/// - Native DSH sessions are permanently deleted on their exact owning Host via `deleteSessionPermanently`.
/// - External Agent sessions are cleared from local EVA archive/history/transcript cache only.
Future<({int dshDeleted, int localCleared, int failed, Set<HostRef> dshHostsTouched})>
    deleteHiveRoomDedicatedSessions({
  required List<HiveDedicatedSession> sessions,
  required DshClient? Function(HostRef host) clientForHost,
  required void Function(HostRef host, String sessionId) onDshDeleted,
  required Future<void> Function(HiveDedicatedSession session) clearLocalAgentSession,
}) async {
  var dshDeleted = 0;
  var localCleared = 0;
  var failed = 0;
  final dshHostsTouched = <HostRef>{};
  for (final s in sessions) {
    if (s.isDsh) {
      final client = clientForHost(s.host);
      if (client == null) {
        failed++;
        continue;
      }
      try {
        await client.deleteSessionPermanently(s.sessionId);
        onDshDeleted(s.host, s.sessionId);
        dshDeleted++;
        dshHostsTouched.add(s.host);
      } catch (_) {
        failed++;
      }
    } else {
      try {
        await clearLocalAgentSession(s);
        localCleared++;
      } catch (_) {
        failed++;
      }
    }
  }
  return (
    dshDeleted: dshDeleted,
    localCleared: localCleared,
    failed: failed,
    dshHostsTouched: dshHostsTouched,
  );
}

/// Removes a single external-agent dedicated session from local EVA archive, history ledger & transcript cache.
Future<void> clearLocalExternalHiveSession({
  required HiveDedicatedSession session,
  required AgentArchiveController archiveCtrl,
  required AgentTranscriptCache transcriptCache,
  required EvaAgentHistoryVersion historyVersion,
}) async {
  await archiveCtrl.deleteForever(session.agentArchiveKey);
  await removeEvaAgentSession(
    host: session.host,
    backendId: session.baseAgent,
    sessionId: session.sessionId,
  );
  transcriptCache.drop(session.hostKey, '${session.baseAgent}/${session.sessionId}');
  historyVersion.bump();
}
