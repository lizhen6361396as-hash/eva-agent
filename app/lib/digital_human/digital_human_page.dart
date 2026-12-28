// EVA 真人数字人：连接配置、开关与预览页（从操作台抽屉进入）。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../media/video.dart';
import 'digital_human_client.dart';
import 'digital_human_state.dart';

class DigitalHumanPage extends ConsumerStatefulWidget {
  const DigitalHumanPage({super.key});

  @override
  ConsumerState<DigitalHumanPage> createState() => _DigitalHumanPageState();
}

class _DigitalHumanPageState extends ConsumerState<DigitalHumanPage> {
  final _url = TextEditingController();
  final _apiKey = TextEditingController();
  final _voiceId = TextEditingController();
  final _previewText = TextEditingController();
  bool _loaded = false;
  bool _enabled = false;
  double _speed = 1.0;
  bool _saving = false;
  bool _checking = false;
  String _status = '';
  bool _previewing = false;
  String _previewStatus = '';
  File? _previewFile;
  int _previewGeneration = 0;

  @override
  void initState() {
    super.initState();
    final existing = ref.read(digitalHumanSettingsProvider).value;
    if (existing != null) {
      _load(existing);
    } else {
      unawaited(
        ref.read(digitalHumanSettingsProvider.future).then((value) {
          if (mounted) setState(() => _load(value));
        }).catchError((Object _) {}),
      );
    }
  }

  void _load(DigitalHumanSettings settings) {
    if (_loaded) return;
    _loaded = true;
    _url.text = settings.baseUrl;
    _apiKey.text = settings.apiKey;
    _voiceId.text = settings.voiceId;
    _speed = settings.speed.clamp(0.5, 2.0).toDouble();
    _enabled = settings.enabled;
  }

  @override
  void dispose() {
    ++_previewGeneration;
    _url.dispose();
    _apiKey.dispose();
    _voiceId.dispose();
    _previewText.dispose();
    super.dispose();
  }

  DigitalHumanClient _client() => DigitalHumanClient(baseUrl: _url.text, apiKey: _apiKey.text.trim());

  DigitalHumanSettings _current() => DigitalHumanSettings(
    baseUrl: _url.text,
    apiKey: _apiKey.text.trim(),
    enabled: _enabled,
    voiceId: _voiceId.text.trim(),
    speed: _speed,
  );

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      await ref.read(digitalHumanSettingsProvider.notifier).save(_current());
      if (!mounted) return;
      setState(() => _status = '配置已保存');
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('数字人配置已保存')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = '保存失败：${_short(e)}');
    } finally {
      _saving = false;
    }
  }

  Future<void> _test() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _status = '';
    });
    try {
      await _client().health();
      final assets = await _client().assets();
      final hasIdle = assets.any((a) => a.role == 'idle');
      if (mounted) {
        setState(() => _status = hasIdle ? '服务在线，待机视频就绪' : '服务在线，但还没有待机视频（idle）');
      }
    } catch (e) {
      if (mounted) setState(() => _status = '连接失败：${_short(e)}');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _preview() async {
    if (_previewing) return;
    final generation = ++_previewGeneration;
    setState(() {
      _previewing = true;
      _previewStatus = '创建预览任务…';
      _previewFile = null;
    });
    final client = _client();
    try {
      var task = await client.preview(
        text: _previewText.text.trim().isEmpty ? null : _previewText.text.trim(),
      );
      while (!task.isTerminal) {
        if (!mounted || generation != _previewGeneration) return;
        final progress = (task.progress * 100).clamp(0, 100).round();
        setState(() => _previewStatus = '任务 ${task.taskId} · ${_statusLabel(task.status)} $progress%');
        await Future<void>.delayed(const Duration(milliseconds: 700));
        task = await client.getTask(task.taskId);
      }
      if (task.status != 'COMPLETED' || task.videoUrl == null) {
        throw HttpException(task.error ?? '预览失败（${task.status}）');
      }
      final dir = await getTemporaryDirectory();
      final file = await client.download(task.videoUrl!, '${dir.path}/digital_human/preview_${task.taskId}.mp4');
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _previewFile = file;
        _previewStatus = '预览完成 · ${(task.duration ?? 0).toStringAsFixed(1)} 秒';
      });
    } catch (e) {
      if (mounted && generation == _previewGeneration) {
        setState(() => _previewStatus = '预览失败：${_short(e)}');
      }
    } finally {
      if (mounted && generation == _previewGeneration) setState(() => _previewing = false);
    }
  }

  String _short(Object e) {
    final raw = e is HttpException ? (e.message.isEmpty ? '$e' : e.message) : '$e';
    final text = raw.replaceAll('Exception: ', '').replaceAll('\n', ' ').trim();
    return text.length > 120 ? text.substring(0, 120) : text;
  }

  String _statusLabel(String status) => switch (status) {
    'CREATED' => '排队中',
    'GENERATING_TEXT' => '生成文本',
    'GENERATING_AUDIO' => '合成语音',
    'GENERATING_VIDEO' => '对口型',
    'COMPOSING' => '合成视频',
    'COMPLETED' => '完成',
    'FAILED' => '失败',
    'CANCELLED' => '已取消',
    _ => status,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settingsAsync = ref.watch(digitalHumanSettingsProvider);
    final existing = settingsAsync.value;
    if (existing != null && !_loaded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _load(existing));
      });
    }
    return Scaffold(
      appBar: AppBar(title: const Text('真人数字人')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('启用数字人模式'),
            subtitle: const Text('对话页右上角显示数字人并自动播报新回复；关闭后恢复普通聊天模式'),
            value: _enabled,
            onChanged: (value) => setState(() => _enabled = value),
          ),
          const Divider(),
          const SizedBox(height: 4),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '数字人服务地址',
              hintText: 'http://192.168.x.x:8765',
              helperText: '运行 digital_human 服务的 GPU 主机地址',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _apiKey,
            decoration: const InputDecoration(
              labelText: 'API Key（可选）',
              helperText: '与服务端 avatar.yaml 里的 server.api_key 对应',
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _voiceId,
                  decoration: const InputDecoration(labelText: '声音 ID'),
                ),
              ),
              const SizedBox(width: 12),
              Text('语速 ${_speed.toStringAsFixed(2)}×', style: theme.textTheme.bodySmall),
            ],
          ),
          Slider(
            value: _speed,
            min: 0.5,
            max: 2.0,
            divisions: 15,
            label: '${_speed.toStringAsFixed(2)}×',
            onChanged: (value) => setState(() => _speed = value),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              FilledButton(onPressed: _saving ? null : _save, child: const Text('保存配置')),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: _checking ? null : _test,
                child: Text(_checking ? '连接中…' : '测试连接'),
              ),
            ],
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_status, style: theme.textTheme.bodySmall),
            ),
          const SizedBox(height: 20),
          Text('预览', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          TextField(
            controller: _previewText,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: '预览台词（可选）',
              hintText: '留空使用服务端默认的预览台词',
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _previewing ? null : _preview,
            child: Text(_previewing ? '生成中…' : '预览数字人'),
          ),
          if (_previewStatus.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_previewStatus, style: theme.textTheme.bodySmall),
            ),
          if (_previewFile != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(width: 220, height: 300, child: _DigitalHumanPreviewPlayer(file: _previewFile!)),
                ),
              ),
            ),
          const SizedBox(height: 20),
          Text(
            '说明：数字人生成在 GPU 主机上串行排队执行，首次渲染需要加载模型，耗时较长；'
            '之后相同文本会命中缓存。服务端配置文件位于仓库 digital_human/config/avatar.yaml。',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _DigitalHumanPreviewPlayer extends ConsumerStatefulWidget {
  const _DigitalHumanPreviewPlayer({required this.file});

  final File file;

  @override
  ConsumerState<_DigitalHumanPreviewPlayer> createState() => _DigitalHumanPreviewPlayerState();
}

class _DigitalHumanPreviewPlayerState extends ConsumerState<_DigitalHumanPreviewPlayer> {
  MediaVideoChannel? _channel;
  MediaVideoHandle? _handle;
  Timer? _timer;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _channel = ref.read(mediaVideoChannelProvider);
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant _DigitalHumanPreviewPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.path != widget.file.path) unawaited(_open());
  }

  Future<void> _open() async {
    final generation = ++_generation;
    _timer?.cancel();
    final MediaVideoChannel channel = _channel ?? ref.read(mediaVideoChannelProvider);
    _channel = channel;
    final old = _handle;
    _handle = null;
    if (old != null) {
      try {
        await channel.close(old.texture);
      } catch (_) {}
    }
    try {
      final handle = await channel.open(widget.file.path);
      if (!mounted || generation != _generation) {
        try {
          await channel.close(handle.texture);
        } catch (_) {}
        return;
      }
      setState(() {
        _handle = handle;
        _error = null;
      });
      await channel.play(handle.texture);
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
        if (!mounted || _handle == null) return;
        try {
          final state = await channel.state(handle.texture);
          if (!state.playing && state.durationMs > 0 && state.positionMs >= state.durationMs - 200) {
            await channel.seek(handle.texture, 0);
            await channel.play(handle.texture);
          }
        } catch (_) {}
      });
    } catch (e) {
      if (mounted && generation == _generation) setState(() => _error = '$e');
    }
  }

  @override
  void dispose() {
    ++_generation;
    _timer?.cancel();
    final channel = _channel;
    final handle = _handle;
    if (channel != null && handle != null) {
      unawaited(channel.close(handle.texture).catchError((Object _) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final handle = _handle;
    if (handle == null) {
      return ColoredBox(
        color: Colors.black.withValues(alpha: 0.6),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _error == null ? '加载预览视频…' : '无法预览：${_error!}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
          ),
        ),
      );
    }
    return ColoredBox(
      color: Colors.black,
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: handle.width > 0 ? handle.width.toDouble() : 320,
          height: handle.height > 0 ? handle.height.toDouble() : 480,
          child: Texture(textureId: handle.texture),
        ),
      ),
    );
  }
}
