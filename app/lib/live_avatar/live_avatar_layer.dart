// 对话页右上角的轻量动态立绘：跟聊天状态联动表情，轻点有反应，可收起；
// 只在 EVA 构建且运行在 EVA 界面时出现，加载失败或关闭时只是一块空白，不影响聊天。
import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/chat_state.dart';
import '../state/eva_ui_state.dart' show evaUiBuild, evaUiProvider;
import 'live_avatar_rig.dart';
import 'live_avatar_state.dart';
import 'live_avatar_view.dart';

class EvaLiveAvatarLayer extends ConsumerStatefulWidget {
  const EvaLiveAvatarLayer({super.key, this.sessionId});

  final String? sessionId;

  @override
  ConsumerState<EvaLiveAvatarLayer> createState() => _EvaLiveAvatarLayerState();
}

class _EvaLiveAvatarLayerState extends ConsumerState<EvaLiveAvatarLayer> {
  static const _seriousWords = [
    '警告',
    '严肃',
    '严重',
    '错误',
    '失败',
    '风险',
    '危险',
    '注意',
    '不要',
    'error',
    'warning',
    'failed',
  ];

  LiveAvatarMood _mood = LiveAvatarMood.idle;
  bool _smile = false;
  bool _collapsed = false;
  bool _baselineSet = false;
  String? _lastUserKey;
  String? _lastReplyKey;
  Timer? _resetTimer;

  @override
  void didUpdateWidget(covariant EvaLiveAvatarLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      _resetTimer?.cancel();
      _baselineSet = false;
      _lastUserKey = null;
      _lastReplyKey = null;
      _mood = LiveAvatarMood.idle;
      _smile = false;
    }
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  bool _isSerious(String text) {
    final lower = text.toLowerCase();
    for (final word in _seriousWords) {
      if (lower.contains(word)) return true;
    }
    return false;
  }

  void _setMood(LiveAvatarMood mood, {bool? smile}) {
    if (!mounted) return;
    final nextSmile = smile ?? _smile;
    if (_mood == mood && _smile == nextSmile) return;
    setState(() {
      _mood = mood;
      _smile = nextSmile;
    });
  }

  void _scheduleIdle(Duration delay) {
    _resetTimer?.cancel();
    _resetTimer = Timer(delay, () {
      if (!mounted) return;
      final sid = widget.sessionId;
      final running = sid != null && sid.isNotEmpty
          ? ref.read(chatProvider(sid)).running
          : false;
      if (running) return;
      _setMood(LiveAvatarMood.idle, smile: false);
    });
  }

  void _onChatState(ChatState state) {
    if (!mounted || state.loading || state.syncing) return;
    String? userKey;
    AssistantChatItem? reply;
    for (final item in state.items) {
      if (item is UserChatItem) userKey = item.key;
      if (item is AssistantChatItem &&
          !item.streaming &&
          item.text.trim().isNotEmpty)
        reply = item;
    }
    final replyKey = reply?.key;
    if (!_baselineSet) {
      _baselineSet = true;
      _lastUserKey = userKey;
      _lastReplyKey = replyKey;
      return;
    }
    if (userKey != null && userKey != _lastUserKey) {
      _lastUserKey = userKey;
      _setMood(LiveAvatarMood.listening, smile: false);
      _scheduleIdle(const Duration(milliseconds: 900));
      return;
    }
    if (replyKey != null && replyKey != _lastReplyKey) {
      _lastReplyKey = replyKey;
      final text = reply?.text ?? '';
      _setMood(LiveAvatarMood.speaking, smile: !_isSerious(text));
      _scheduleIdle(const Duration(seconds: 2));
      return;
    }
    if (state.running) {
      _setMood(LiveAvatarMood.thinking);
      return;
    }
    if (_mood == LiveAvatarMood.thinking) {
      _setMood(LiveAvatarMood.idle, smile: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!evaUiBuild) return const SizedBox.shrink();
    final eva = ref.watch(evaUiProvider);
    if (!eva.isEva) return const SizedBox.shrink();
    final settings = ref.watch(liveAvatarSettingsProvider).value;
    if (settings == null || !settings.enabled) return const SizedBox.shrink();
    final rig = ref.watch(liveAvatarRigProvider(settings.rigPath)).value;
    if (rig == null) return const SizedBox.shrink();
    final sid = widget.sessionId;
    if (sid != null && sid.isNotEmpty) {
      ref.listen<ChatState>(
        chatProvider(sid),
        (previous, next) => _onChatState(next),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(132.0, constraints.maxWidth * 0.34);
        final height = width * rig.height / rig.width;
        // 键盘弹起或列表太矮时让位，不压住文字和输入区。
        if (constraints.maxHeight < math.max(320.0, height + 40)) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 8, right: 10),
            child: _collapsed ? _collapsedButton() : _panel(rig, width),
          ),
        );
      },
    );
  }

  Widget _collapsedButton() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _collapsed = false),
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.45),
          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
        ),
        child: const Icon(
          Icons.face_retouching_natural,
          size: 19,
          color: Colors.white70,
        ),
      ),
    );
  }

  Widget _panel(LiveAvatarRig rig, double width) {
    return SizedBox(
      width: width,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          LiveAvatarView(rig: rig, mood: _mood, smile: _smile),
          Positioned(
            top: 2,
            right: 2,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _collapsed = true),
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.5),
                ),
                child: const Icon(
                  Icons.expand_less,
                  size: 14,
                  color: Colors.white70,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
