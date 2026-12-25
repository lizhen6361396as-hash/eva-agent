import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/agent_known_state.dart';
import '../state/hosts_state.dart';

/// Cached historical session from an external agent (Antigravity / Claude / Codex / OpenCode)
/// read passively from local [SharedPreferences] written by `AgentChatController` and
/// `AgentSessionsController`.
///
/// Strictly NEVER invokes or wakes `agy acp` or any external agent CLI process in the background
/// (100% compliant with zero silent standby/prewarm rules).
@immutable
class EvaCachedAgentSession {
  const EvaCachedAgentSession({
    required this.backendId,
    required this.backendLabel,
    required this.session,
  });

  final String backendId;
  final String backendLabel;
  final AgentSessionSummary session;
}

const _agentSessionsPrefPrefix = 'agent_sessions_v1';
const _evaAgentHistoryPrefPrefix = 'eva_agent_history_v1';
const _maxHistoryEntriesPerBackend = 60;

String _evaHistoryKey(HostRef host, String backendId) =>
    '$_evaAgentHistoryPrefPrefix.${host.kind.name}.${host.id}.$backendId';

String _fallbackBackendLabel(String backendId) {
  final low = backendId.toLowerCase();
  if (low == 'acp:agy' || low.contains('agy') || low.contains('antigravity')) return 'Antigravity';
  if (low.contains('claude')) return 'Claude Code';
  if (low.contains('codex')) return 'Codex';
  if (low.contains('opencode')) return 'OpenCode';
  if (low.contains('gemini')) return 'Gemini CLI';
  return backendId;
}

/// Bumped whenever local EVA external-agent history is recorded or deleted so
/// [evaCachedAgentSessionsProvider] refreshes immediately without waking any backend.
class EvaAgentHistoryVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final evaAgentHistoryVersionProvider = NotifierProvider<EvaAgentHistoryVersion, int>(
  EvaAgentHistoryVersion.new,
);

/// Persists an external-agent session summary into local [SharedPreferences] so
/// reopening the app or tapping `+` (`newChat`) NEVER drops previous Antigravity
/// or other external-agent conversations.
Future<void> recordEvaAgentSession({
  required HostRef host,
  required String backendId,
  required AgentSessionSummary session,
}) async {
  if (backendId.isEmpty || session.id.isEmpty) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final key = _evaHistoryKey(host, backendId);
    final list = <Map<String, dynamic>>[];
    final raw = prefs.getString(key);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final entry in decoded) {
          if (entry is Map) list.add(Map<String, dynamic>.from(entry));
        }
      }
    }

    Map<String, dynamic>? existing;
    list.removeWhere((row) {
      if (row['id'] == session.id) {
        existing = row;
        return true;
      }
      return false;
    });

    final cleanTitle = session.title.trim();
    final prevTitle = (existing?['title'] as String? ?? '').trim();
    final cleanCwd = session.cwd.trim();
    final prevCwd = (existing?['cwd'] as String? ?? '').trim();
    final cleanModel = (session.model ?? '').trim();
    final prevModel = (existing?['model'] as String? ?? '').trim();
    final updatedMs = (session.updatedAt ?? DateTime.now()).millisecondsSinceEpoch;

    list.insert(0, <String, dynamic>{
      'id': session.id,
      'title': cleanTitle.isNotEmpty ? cleanTitle : prevTitle,
      'cwd': cleanCwd.isNotEmpty ? cleanCwd : prevCwd,
      'updatedAt': updatedMs,
      if (cleanModel.isNotEmpty || prevModel.isNotEmpty)
        'model': cleanModel.isNotEmpty ? cleanModel : prevModel,
    });

    if (list.length > _maxHistoryEntriesPerBackend) {
      list.removeRange(_maxHistoryEntriesPerBackend, list.length);
    }
    await prefs.setString(key, jsonEncode(list));
  } catch (_) {
    // Ignore storage errors gracefully.
  }
}

/// Removes a deleted external-agent session from the local EVA history ledger
/// and any cached host session list.
Future<void> removeEvaAgentSession({
  required HostRef host,
  required String backendId,
  required String sessionId,
}) async {
  if (backendId.isEmpty || sessionId.isEmpty) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    final historyKey = _evaHistoryKey(host, backendId);
    final rawHistory = prefs.getString(historyKey);
    if (rawHistory != null && rawHistory.isNotEmpty) {
      final decoded = jsonDecode(rawHistory);
      if (decoded is List) {
        final next = [
          for (final entry in decoded)
            if (entry is Map && entry['id'] != sessionId) entry,
        ];
        await prefs.setString(historyKey, jsonEncode(next));
      }
    }

    final sessionsKey = '$_agentSessionsPrefPrefix.${host.kind.name}.${host.id}.$backendId';
    final rawSessions = prefs.getString(sessionsKey);
    if (rawSessions != null && rawSessions.isNotEmpty) {
      final decoded = jsonDecode(rawSessions);
      if (decoded is Map) {
        var changed = false;
        final updated = <String, dynamic>{};
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is Map && value['rows'] is List) {
            final rows = value['rows'] as List;
            final filtered = [
              for (final r in rows)
                if (!(r is Map && r['id'] == sessionId)) r,
            ];
            if (filtered.length != rows.length) changed = true;
            updated[entry.key.toString()] = <String, dynamic>{
              ...Map<String, dynamic>.from(value),
              'rows': filtered,
            };
          } else {
            updated[entry.key.toString()] = value;
          }
        }
        if (changed) {
          await prefs.setString(sessionsKey, jsonEncode(updated));
        }
      }
    }
  } catch (_) {
    // Ignore storage errors gracefully.
  }
}

/// Passively loads locally cached session summaries for every external agent on the
/// active host (both EVA's own persistent ledger and `AgentSessionsController`'s cache)
/// so dormant Antigravity / Claude / Codex / OpenCode conversations appear immediately
/// on cold start and never vanish after `+` (`newChat`), without spawning any process.
final evaCachedAgentSessionsProvider = FutureProvider.autoDispose<List<EvaCachedAgentSession>>((ref) async {
  final host = ref.watch(activeHostProvider);
  final agents = ref.watch(knownAgentsProvider);
  ref.watch(evaAgentHistoryVersionProvider);

  final labels = <String, String>{
    for (final a in agents) a.id: a.label,
  };

  final prefs = await SharedPreferences.getInstance();
  final historyPrefix = '$_evaAgentHistoryPrefPrefix.${host.kind.name}.${host.id}.';
  final sessionsPrefix = '$_agentSessionsPrefPrefix.${host.kind.name}.${host.id}.';

  // Deduplicate by (backendId, session.id), preferring newer / richer metadata.
  final merged = <String, EvaCachedAgentSession>{};

  void put(String backendId, AgentSessionSummary summary) {
    if (backendId.isEmpty || summary.id.isEmpty) return;
    final key = '$backendId\n${summary.id}';
    final label = labels[backendId] ?? _fallbackBackendLabel(backendId);
    final prev = merged[key];
    if (prev == null) {
      merged[key] = EvaCachedAgentSession(backendId: backendId, backendLabel: label, session: summary);
      return;
    }
    final prevMs = prev.session.updatedAt?.millisecondsSinceEpoch ?? 0;
    final nextMs = summary.updatedAt?.millisecondsSinceEpoch ?? 0;
    final newer = nextMs >= prevMs ? summary : prev.session;
    final older = nextMs >= prevMs ? prev.session : summary;
    merged[key] = EvaCachedAgentSession(
      backendId: backendId,
      backendLabel: label,
      session: AgentSessionSummary(
        id: summary.id,
        title: newer.title.trim().isNotEmpty ? newer.title : older.title,
        cwd: newer.cwd.trim().isNotEmpty ? newer.cwd : older.cwd,
        updatedAt: newer.updatedAt ?? older.updatedAt,
        model: (newer.model?.trim().isNotEmpty ?? false) ? newer.model : older.model,
      ),
    );
  }

  for (final prefKey in prefs.getKeys()) {
    if (prefKey.startsWith(historyPrefix)) {
      final backendId = prefKey.substring(historyPrefix.length);
      final raw = prefs.getString(prefKey);
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List) continue;
        for (final row in decoded) {
          if (row is! Map) continue;
          put(backendId, AgentSessionSummary.fromJson(Map<String, dynamic>.from(row)));
        }
      } catch (_) {}
    } else if (prefKey.startsWith(sessionsPrefix)) {
      final backendId = prefKey.substring(sessionsPrefix.length);
      final raw = prefs.getString(prefKey);
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        for (final folderEntry in decoded.values) {
          if (folderEntry is! Map) continue;
          final rows = folderEntry['rows'];
          if (rows is! List) continue;
          for (final row in rows) {
            if (row is! Map) continue;
            put(backendId, AgentSessionSummary.fromJson(Map<String, dynamic>.from(row)));
          }
        }
      } catch (_) {}
    }
  }

  final out = merged.values.toList()
    ..sort((a, b) {
      final ta = a.session.updatedAt?.millisecondsSinceEpoch ?? 0;
      final tb = b.session.updatedAt?.millisecondsSinceEpoch ?? 0;
      return tb.compareTo(ta);
    });
  return out;
});
