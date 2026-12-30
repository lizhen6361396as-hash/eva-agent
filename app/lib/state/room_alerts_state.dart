// A word to the person in a room — or a task that waits for their decision —
// is worth a system notification: the hive page is not always open, and a room
// that stops for the person must not wait unnoticed.
//
// Sources, all from the hive model the shell already keeps alive:
// - a `say` record addressed to the person (record.to contains `you`), or one
//   said to the whole room (record.to empty);
// - a task in the `need` state: the members ask the person to decide.
// Each is notified once (its record id, or `need:<task>:<rev>`), and only when
// it is newer than the last one already handled — so a fresh install does not
// replay old rooms, while what arrived while the app was closed still shows.

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import 'hive_state.dart';
import 'hosts_state.dart';
import 'notify_state.dart';

/// The kind of a room notification, as the native tap carries it back.
const roomAlertKind = 'room';

/// The room whose page is on screen right now, if any: a word to the person
/// in it is read at once, so it is not notified.
final viewedRoomProvider = NotifierProvider<ViewedRoomController, String?>(ViewedRoomController.new);

class ViewedRoomController extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? room) {
    if (state != room) state = room;
  }
}

/// One thing in a room that wants the person.
class RoomAlert {
  const RoomAlert({
    required this.host,
    required this.room,
    required this.roomTitle,
    required this.key,
    required this.text,
    required this.time,
  });

  final HostRef host;
  final String room;

  /// The room's own title (`open.title`); empty for a room without one.
  final String roomTitle;

  /// The record id, or `need:<task>:<rev>` for a task waiting for the person.
  final String key;

  /// What the notification says: the speaker and the first line, or the question.
  final String text;

  /// When it was written (milliseconds).
  final int time;
}

/// Watches the hive for what wants the person in a room and posts a system
/// notification for it (the 「等你确认」 channel, as approval/question alerts).
class RoomAlertsController extends Notifier<int> {
  static const _seenKey = 'room_alerts_seen_v1';
  static const _atKey = 'room_alerts_at_v1';
  static const _readyKey = 'room_alerts_ready_v1';
  static const _maxSeen = 400;

  final Set<String> _seen = {};
  int _at = 0;
  bool _ready = false;
  bool _loaded = false;
  bool _disposed = false;

  NotifyChannel get _channel => ref.read(notifyChannelProvider);

  @override
  int build() {
    _loaded = false;
    _disposed = false;
    _seen.clear();
    _at = 0;
    _ready = false;
    ref.onDispose(() => _disposed = true);
    unawaited(_load());
    // A plain listen does not hold an auto-dispose provider: watch keeps the
    // hive alive with the shell, and the select keeps this provider from
    // rebuilding on every tick of it.
    ref.watch(hiveProvider.select((_) => 0));
    ref.listen(hiveProvider, (_, model) => _onModel(model), fireImmediately: true);
    ref.listen(notifyPrefsProvider.select((p) => p.loaded), (_, loaded) {
      if (loaded) _onModel(ref.read(hiveProvider));
    });
    return 0;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_seenKey);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw);
        if (list is List) _seen.addAll(list.whereType<String>());
      }
      _at = prefs.getInt(_atKey) ?? 0;
      _ready = prefs.getBool(_readyKey) ?? false;
    } catch (_) {
      // No preferences backend (tests): start from what the model holds.
    }
    if (_disposed || !ref.mounted) return;
    _loaded = true;
    // 1 once the stored marks are in (the state is otherwise unused).
    state = 1;
    _onModel(ref.read(hiveProvider));
  }

  void _onModel(HiveModel model) {
    if (!_loaded || _disposed) return;
    final alerts = _alertsOf(model);
    if (!_ready) {
      // A fresh install: the rooms that are already there are not news.
      for (final alert in alerts) {
        _seen.add(alert.key);
        if (alert.time > _at) _at = alert.time;
      }
      _ready = true;
      _persist();
      return;
    }
    var changed = false;
    for (final alert in alerts) {
      // Already handled, or written before the last one handled.
      if (_seen.contains(alert.key) || alert.time <= _at) continue;
      _seen.add(alert.key);
      _at = alert.time;
      changed = true;
      _notify(alert);
    }
    if (changed) _persist();
  }

  List<RoomAlert> _alertsOf(HiveModel model) {
    final rooms = {for (final room in model.rooms) room.id: room};
    final out = <RoomAlert>[];
    for (final event in model.events) {
      final room = rooms[event.room];
      if (room == null || event.kind != HiveEventKind.say) continue;
      if (event.from == HiveCell.you || !event.to.contains(HiveCell.you)) continue;
      final text = event.headline;
      if (text.isEmpty) continue;
      final name = model.who(event.from)?.name ?? '';
      out.add(
        RoomAlert(
          host: room.source.host,
          room: room.id,
          roomTitle: room.view.title,
          key: event.id,
          text: name.isEmpty ? text : '$name：$text',
          time: event.time,
        ),
      );
    }
    for (final room in model.rooms) {
      for (final task in room.view.tasks.values) {
        if (task.state != RoomTaskState.need) continue;
        final text = headlineOf(task.question ?? '');
        final name = model.who(task.who)?.name ?? '';
        out.add(
          RoomAlert(
            host: room.source.host,
            room: room.id,
            roomTitle: room.view.title,
            key: 'need:${room.id}:${task.id}:${task.rev}',
            text: name.isEmpty ? (text.isEmpty ? task.title : text) : '$name：${text.isEmpty ? task.title : text}',
            time: task.time,
          ),
        );
      }
    }
    return out;
  }

  void _notify(RoomAlert alert) {
    final prefs = ref.read(notifyPrefsProvider);
    // A room that asks the person is a question, not a finished turn.
    if (!prefs.enabled || !prefs.question) return;
    // Read on screen already: no notification for what the person is looking at.
    if (ref.read(appForegroundProvider) && ref.read(viewedRoomProvider) == alert.room) return;
    unawaited(
      _channel.show(
        NotifyPost(
          group: notifyGroup(alert.host, 'room:${alert.room}'),
          key: alert.key,
          attention: true,
          title: alert.roomTitle.isEmpty ? appL10n.hiveYou : alert.roomTitle,
          text: alert.text,
          publicText: appL10n.stateAlertPublicQuestion,
          sessionId: alert.room,
          host: alert.host,
          kind: roomAlertKind,
        ),
      ),
    );
  }

  void _persist() {
    final seen = _seen.length > _maxSeen ? _seen.skip(_seen.length - _maxSeen).toList() : _seen.toList();
    if (seen.length != _seen.length) {
      _seen
        ..clear()
        ..addAll(seen);
    }
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_seenKey, jsonEncode(seen));
        await prefs.setInt(_atKey, _at);
        await prefs.setBool(_readyKey, _ready);
      } catch (_) {
        // Kept for this run only.
      }
    }());
  }
}

final roomAlertsProvider = NotifierProvider<RoomAlertsController, int>(RoomAlertsController.new);
