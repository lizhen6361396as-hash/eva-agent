// EVA 真人数字人：对话页右上角的展示层。
// 启用后等待 chatProvider 给出新的最终回复 -> 调用引擎渲染 -> 播完自动回待机。
// 任何一步失败都只影响这个小组件，不阻塞普通对话。
import 'dart:async';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../media/video.dart';
import '../state/chat_state.dart';
import '../state/eva_ui_state.dart' show evaUiBuild;
import 'digital_human_client.dart';
import 'digital_human_state.dart';

class EvaDigitalHumanLayer extends ConsumerStatefulWidget {
  const EvaDigitalHumanLayer({super.key, required this.sessionId});

  final String? sessionId;

  @override
  ConsumerState<EvaDigitalHumanLayer> createState() => _EvaDigitalHumanLayerState();
}

class _EvaDigitalHumanLayerState extends ConsumerState<EvaDigitalHumanLayer> {
  MediaVideoChannel? _channel;
  MediaVideoHandle? _idleHandle;
  MediaVideoHandle? _speechHandle;
  Timer? _ticker;
  bool _ticking = false;
  Completer<void>? _speechDone;
  String _phase = 'idle';
  String _emotion = 'neutral';
  String _subtitle = '';
  String? _error;
  String? _lastSpokenKey;
  bool _baselineSet = false;
  bool _busy = false;
  bool _preparingIdle = false;
  int _idleGeneration = 0;
  List<DigitalHumanCue> _cues = const [];
  int _cueIndex = -1;
  DigitalHumanClient? _client;
  String _clientKey = '';

  MediaVideoChannel get _media {
    final existing = _channel;
    if (existing != null) return existing;
    final channel = ref.read(mediaVideoChannelProvider);
    _channel = channel;
    return channel;
  }

  @override
  void didUpdateWidget(covariant EvaDigitalHumanLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      _baselineSet = false;
      _lastSpokenKey = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    final done = _speechDone;
    if (done != null && !done.isCompleted) done.complete();
    final channel = _channel;
    if (channel != null) {
      for (final handle in <MediaVideoHandle?>[_idleHandle, _speechHandle]) {
        if (handle != null) {
          unawaited(channel.close(handle.texture).catchError((Object _) {}));
        }
      }
    }
    super.dispose();
  }

  DigitalHumanClient _clientFor(DigitalHumanSettings settings) {
    final key = '${settings.baseUrl}|${settings.apiKey}';
    if (_client == null || _clientKey != key) {
      _client = DigitalHumanClient(baseUrl: settings.baseUrl, apiKey: settings.apiKey);
      _clientKey = key;
    }
    return _client!;
  }

  DigitalHumanSettings? get _settings => ref.read(digitalHumanSettingsProvider).value;

  bool _isEnabled() {
    final settings = _settings;
    return settings != null && settings.enabled;
  }

  void _teardown() {
    _idleGeneration++;
    _ticker?.cancel();
    _ticker = null;
    final done = _speechDone;
    _speechDone = null;
    if (done != null && !done.isCompleted) done.complete();
    void close(MediaVideoHandle? handle) {
      if (handle == null) return;
      unawaited(_media.close(handle.texture).catchError((Object _) {}));
    }

    close(_idleHandle);
    close(_speechHandle);
    _idleHandle = null;
    _speechHandle = null;
    _busy = false;
    _preparingIdle = false;
    _phase = 'idle';
    _emotion = 'neutral';
    _subtitle = '';
    _error = null;
    _cues = const [];
    _cueIndex = -1;
    if (mounted) setState(() {});
  }

  Future<void> _disable() async {
    _teardown();
    try {
      await ref.read(digitalHumanSettingsProvider.notifier).setEnabled(false);
    } catch (_) {
      // 设置写盘失败不阻塞关闭数字人显示
    }
  }

  Future<void> _releaseIdle() async {
    final idle = _idleHandle;
    _idleHandle = null;
    if (idle == null) return;
    try {
      await _media.close(idle.texture);
    } catch (_) {
      // 平台可能已释放
    }
  }

  Future<Directory> _cacheDir() async {
    Directory base;
    try {
      base = await getTemporaryDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final dir = Directory('${base.path}/digital_human');
    await dir.create(recursive: true);
    return dir;
  }

  Future<void> _prepareIdle() async {
    if (_preparingIdle || _idleHandle != null || _busy || !_isEnabled()) return;
    final settings = _settings;
    if (settings == null) return;
    final generation = _idleGeneration;
    _preparingIdle = true;
    try {
      final client = _clientFor(settings);
      final assets = await client.assets();
      if (!mounted || !_isEnabled() || _busy || generation != _idleGeneration) return;
      DigitalHumanAsset? idle;
      for (final asset in assets) {
        if (asset.role == 'idle') {
          idle = asset;
          break;
        }
      }
      if (idle == null || idle.url.isEmpty) {
        throw HttpException('数字人服务还没有待机视频（assets 里没有 idle）');
      }
      if (!mounted || !_isEnabled() || _busy || generation != _idleGeneration) return;
      await _releaseIdle();
      if (!mounted || !_isEnabled() || _busy || generation != _idleGeneration) return;
      final dir = await _cacheDir();
      final local = File('${dir.path}/idle_${settings.baseUrl.hashCode.toUnsigned(32).toRadixString(16)}.mp4');
      if (!await local.exists() || await local.length() < 64) {
        await client.download(idle.url, local.path);
      }
      if (!mounted || !_isEnabled() || _busy || generation != _idleGeneration) return;
      final handle = await _media.open(local.path);
      if (!mounted || !_isEnabled() || _busy || generation != _idleGeneration) {
        try {
          await _media.close(handle.texture);
        } catch (_) {}
        return;
      }
      _idleHandle = handle;
      await _media.play(handle.texture);
      _startTicker();
      if (mounted && (_phase == 'idle' || _phase == 'error')) {
        setState(() {
          _error = null;
          _phase = 'idle';
          _emotion = 'neutral';
        });
      }
    } catch (e) {
      if (mounted && generation == _idleGeneration) {
        setState(() {
          _phase = 'error';
          _error = _shortError(e, '待机视频不可用');
        });
      }
    } finally {
      _preparingIdle = false;
    }
  }

  void _onChatState(ChatState state) {
    if (!mounted || !_isEnabled()) return;
    final last = _lastFinalAssistant(state);
    if (!_baselineSet) {
      _baselineSet = true;
      _lastSpokenKey = last?.key;
      return;
    }
    if (state.running) {
      if (!_busy && _phase == 'idle' && mounted) {
        setState(() => _phase = 'thinking');
      }
      return;
    }
    if (last != null && last.key != _lastSpokenKey && !_busy) {
      _lastSpokenKey = last.key;
      unawaited(_speak(last));
      return;
    }
    if (_phase == 'thinking' && !_busy && mounted) {
      setState(() => _phase = 'idle');
    }
  }

  AssistantChatItem? _lastFinalAssistant(ChatState state) {
    for (final item in state.items.reversed) {
      if (item is AssistantChatItem && !item.streaming && item.text.trim().isNotEmpty) {
        return item;
      }
    }
    return null;
  }

  Future<void> _speak(AssistantChatItem item) async {
    if (_busy) return;
    final settings = _settings;
    if (settings == null || !settings.enabled) return;
    _busy = true;
    if (mounted) {
      setState(() {
        _phase = 'generating';
        _emotion = 'thinking';
        _subtitle = '';
        _cues = const [];
        _cueIndex = -1;
        _error = null;
      });
    }
    final client = _clientFor(settings);
    try {
      final created = await client.render(
        text: item.text.trim(),
        voiceId: settings.voiceId,
        speed: settings.speed,
        sessionId: widget.sessionId,
        messageId: item.id,
      );
      if (!mounted || !_isEnabled()) return;
      final task = await _pollTask(client, created.taskId);
      if (!mounted) return;
      if (task == null) throw HttpException('等待数字人渲染超时');
      if (task.status != 'COMPLETED' || task.videoUrl == null) {
        throw HttpException(task.error ?? '数字人渲染失败（${task.status}）');
      }
      final dir = await _cacheDir();
      final file = await client.download(task.videoUrl!, '${dir.path}/speech_${task.taskId}.mp4');
      if (!mounted || !_isEnabled()) return;
      final text = task.text.trim().isNotEmpty ? task.text.trim() : item.text.trim();
      await _playSpeech(file, text: text, cues: task.subtitles, emotion: task.emotion);
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _idleHandle != null ? 'idle' : 'error';
          _emotion = 'neutral';
          _subtitle = '';
          _error = _shortError(e, '数字人暂不可用');
        });
      }
    } finally {
      _busy = false;
      if (mounted && _isEnabled() && _idleHandle == null) {
        unawaited(_prepareIdle());
      }
      // 播报期间如果来了更新的回答，播完后补上说最新这一条。
      final sid = widget.sessionId;
      if (mounted && _isEnabled() && sid != null && sid.isNotEmpty) {
        _onChatState(ref.read(chatProvider(sid)));
      }
    }
  }

  Future<DigitalHumanTask?> _pollTask(DigitalHumanClient client, String taskId) async {
    final deadline = DateTime.now().add(const Duration(minutes: 10));
    while (DateTime.now().isBefore(deadline)) {
      if (!mounted || !_isEnabled()) return null;
      final task = await client.getTask(taskId);
      if (task.isTerminal) return task;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    try {
      await client.cancel(taskId);
    } catch (_) {}
    return null;
  }

  Future<void> _playSpeech(File file, {required String text, required List<DigitalHumanCue> cues, required String emotion}) async {
    await _releaseIdle();
    if (!mounted || !_isEnabled()) return;
    final handle = await _media.open(file.path);
    if (!mounted || !_isEnabled()) {
      try {
        await _media.close(handle.texture);
      } catch (_) {}
      return;
    }
    _cues = cues;
    _cueIndex = -1;
    final done = Completer<void>();
    _speechDone = done;
    setState(() {
      _speechHandle = handle;
      _phase = 'speaking';
      _emotion = emotion;
      _subtitle = cues.isNotEmpty ? cues.first.text : _firstChunk(text);
    });
    _startTicker();
    await _media.play(handle.texture);
    try {
      await done.future.timeout(
        const Duration(minutes: 5),
        onTimeout: () => unawaited(_finishSpeech()),
      );
    } catch (_) {
      await _finishSpeech();
    }
  }

  Future<void> _finishSpeech() async {
    final handle = _speechHandle;
    _speechHandle = null;
    if (handle != null) {
      try {
        await _media.close(handle.texture);
      } catch (_) {}
    }
    final done = _speechDone;
    _speechDone = null;
    if (done != null && !done.isCompleted) done.complete();
    if (!mounted) return;
    setState(() {
      _phase = 'idle';
      _emotion = 'neutral';
      _subtitle = '';
      _cues = const [];
      _cueIndex = -1;
    });
  }

  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(milliseconds: 200), (_) => unawaited(_tick()));
  }

  Future<void> _tick() async {
    if (!mounted || _ticking) return;
    _ticking = true;
    try {
      final idle = _idleHandle;
      if (idle != null && _speechHandle == null) {
        final state = await _media.state(idle.texture);
        if (!state.playing && state.durationMs > 0 && state.positionMs >= state.durationMs - 150) {
          await _media.seek(idle.texture, 0);
          await _media.play(idle.texture);
        }
      }
      final speech = _speechHandle;
      if (speech != null) {
        final state = await _media.state(speech.texture);
        _updateCue(state.positionMs);
        if (!state.playing && state.durationMs > 0 && state.positionMs >= state.durationMs - 150) {
          await _finishSpeech();
        }
      }
    } catch (_) {
      // 句柄已关闭或平台暂时拒绝；下一 tick 重试
    } finally {
      _ticking = false;
    }
  }

  void _updateCue(int positionMs) {
    if (_cues.isEmpty) return;
    final t = positionMs / 1000.0;
    var index = -1;
    for (var i = 0; i < _cues.length; i++) {
      if (t >= _cues[i].start && t < _cues[i].end) {
        index = i;
        break;
      }
    }
    if (index < 0 && t >= _cues.last.end) index = _cues.length - 1;
    if (index >= 0 && index != _cueIndex && mounted) {
      _cueIndex = index;
      setState(() => _subtitle = _cues[index].text);
    }
  }

  String _firstChunk(String text) {
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length > 36 ? compact.substring(0, 36) : compact;
  }

  String _shortError(Object e, String prefix) {
    final raw = e is HttpException ? (e.message.isEmpty ? '$e' : e.message) : '$e';
    final text = raw.replaceAll('Exception: ', '').replaceAll('\n', ' ').trim();
    return '$prefix：${text.length > 48 ? text.substring(0, 48) : text}';
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(digitalHumanSettingsProvider);
    ref.listen<AsyncValue<DigitalHumanSettings>>(digitalHumanSettingsProvider, (previous, next) {
      final prev = previous?.value;
      final cur = next.value;
      if (cur == null) return;
      if (prev != null && prev.enabled && !cur.enabled) _teardown();
      if (prev != null && (prev.baseUrl != cur.baseUrl || prev.apiKey != cur.apiKey)) {
        _client = null;
        _clientKey = '';
        _teardown();
      }
    });
    if (!evaUiBuild) return const SizedBox.shrink();
    final sessionId = widget.sessionId;
    if (sessionId != null && sessionId.isNotEmpty) {
      ref.listen<ChatState>(chatProvider(sessionId), (previous, next) => _onChatState(next));
    }
    final settings = settingsAsync.value;
    if (settings == null || !settings.enabled) return const SizedBox.shrink();
    if (_idleHandle == null && _speechHandle == null && !_busy && !_preparingIdle && _error == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_prepareIdle());
      });
    }
    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 8, right: 10),
        child: SizedBox(width: 128, child: _panel()),
      ),
    );
  }

  Widget _panel() {
    final handle = _speechHandle ?? _idleHandle;
    final aspect = handle != null && handle.aspectRatio > 0 ? handle.aspectRatio : 9 / 16;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Row(
            children: [
              Container(width: 6, height: 6, decoration: BoxDecoration(color: _emotionColor(_emotion), shape: BoxShape.circle)),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '数字人 · ${_emotionLabel(_emotion)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(_disable()),
                child: const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.close, color: Colors.white70, size: 13),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(aspectRatio: aspect.clamp(0.5, 1.6).toDouble(), child: _videoBox()),
        ),
        if (_subtitle.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.62),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _subtitle,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 10, height: 1.25),
            ),
          ),
        if (_error != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() => _error = null);
              unawaited(_prepareIdle());
            },
            child: Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$_error（点此重试）',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.orangeAccent, fontSize: 9, height: 1.2),
              ),
            ),
          ),
      ],
    );
  }

  Widget _videoBox() {
    final handle = _speechHandle ?? _idleHandle;
    if (handle != null) {
      return ColoredBox(color: Colors.black, child: Texture(textureId: handle.texture));
    }
    return Container(
      color: Colors.black.withValues(alpha: 0.55),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Text(
        _error != null ? '未连接' : (_busy ? '生成中…' : '连接中…'),
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white70, fontSize: 10),
      ),
    );
  }

  String _emotionLabel(String emotion) => switch (emotion) {
    'idle' => '待机',
    'listening' => '倾听',
    'thinking' => '思考',
    'speaking' => '说话',
    'happy' => '开心',
    'serious' => '严肃',
    'neutral' => '平静',
    _ => '待机',
  };

  Color _emotionColor(String emotion) => switch (emotion) {
    'happy' => const Color(0xFFFFC857),
    'serious' => const Color(0xFFFF6B6B),
    'thinking' => const Color(0xFF80D8FF),
    'speaking' => const Color(0xFF7CFFB2),
    'listening' => const Color(0xFFB388FF),
    _ => Colors.white70,
  };
}
