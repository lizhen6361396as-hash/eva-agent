import 'package:dsh_client/dsh_client.dart';

import '../../eva/eva_cached_agent_sessions.dart';
import '../../state/agent_archive_state.dart';
import '../../state/app_notes.dart' show withoutAppNotes;
import '../../state/hive_state.dart';

/// Sessions that belong to a Hive room (group chat traffic) and must never be listed or counted
/// as 1v1 single chats. Shared by `01 终端对话` and the home counter so both see the same rows.
class EvaHiveRoomScope {
  EvaHiveRoomScope(HiveModel hive) : _sessionKeys = _collect(hive);

  final Set<String> _sessionKeys;

  static Set<String> _collect(HiveModel hive) {
    final keys = <String>{};
    void record(String? key) {
      if (key == null || key.isEmpty) return;
      keys.add(key);
      final slash = key.indexOf('/');
      if (slash >= 0 && slash + 1 < key.length) keys.add(key.substring(slash + 1));
    }

    for (final device in hive.devices) {
      for (final s in device.view.sessions) {
        if (s.room != null && s.room!.isNotEmpty) record(s.key);
      }
    }
    for (final cell in [...hive.cells.values, ...hive.away.values]) {
      if (cell.room != null && cell.room!.isNotEmpty) record(cell.session);
    }
    return keys;
  }

  bool isRoom(String sessionId, String? rawTitle) {
    if (_sessionKeys.contains(sessionId)) return true;
    final t = rawTitle == null ? '' : withoutAppNotes(rawTitle).trim();
    if (t.isEmpty) return false;
    return t.startsWith('The person says to everybody in room/') ||
        t.startsWith('Every task in room/') ||
        RegExp(r'^room/[a-z0-9_-]+\s+has work nobody is doing', caseSensitive: false).hasMatch(t) ||
        RegExp(r'^a\d+\s+from\s+.+another agent working for the same person', caseSensitive: false).hasMatch(t);
  }
}

/// Active 1v1 rows of `01 终端对话` (全部对话): same room exclusion, live/cached dedup and
/// archive/delete filtering as the inbox list, so the home page count matches that tab.
int countEvaActiveSingleChats({
  required List<SessionSummary> sessions,
  required List<AgentLiveSession> liveAgents,
  required List<EvaCachedAgentSession> cachedAgents,
  required HiveModel hive,
  required AgentArchiveState archive,
}) {
  final scope = EvaHiveRoomScope(hive);
  var total = 0;
  for (final s in sessions) {
    if (s.parentSessionId != null) continue;
    if (scope.isRoom(s.sessionId, s.title)) continue;
    total++;
  }

  final liveSessionKeys = <String>{};
  for (final a in liveAgents) {
    if (scope.isRoom(a.sessionId, a.title)) continue;
    liveSessionKeys.add('${a.backendId}:${a.sessionId}');
    final key = 'agent:${a.backendId}:${a.sessionId}';
    if (archive.deleted.contains(key) || archive.archived.contains(key)) continue;
    total++;
  }

  for (final c in cachedAgents) {
    if (liveSessionKeys.contains('${c.backendId}:${c.session.id}')) continue;
    if (scope.isRoom(c.session.id, c.session.title)) continue;
    final key = 'agent:${c.backendId}:${c.session.id}';
    if (archive.deleted.contains(key) || archive.archived.contains(key)) continue;
    total++;
  }
  return total;
}
