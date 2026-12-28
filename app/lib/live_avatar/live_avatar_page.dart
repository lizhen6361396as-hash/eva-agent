// 轻量动态立绘的设置与素材导入页。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'live_avatar_rig.dart';
import 'live_avatar_state.dart';
import 'live_avatar_view.dart';

class LiveAvatarPage extends ConsumerStatefulWidget {
  const LiveAvatarPage({super.key});

  @override
  ConsumerState<LiveAvatarPage> createState() => _LiveAvatarPageState();
}

class _LiveAvatarPageState extends ConsumerState<LiveAvatarPage> {
  LiveAvatarMood _previewMood = LiveAvatarMood.idle;
  bool _smile = false;
  bool _importing = false;
  String _status = '';

  Future<void> _setEnabled(bool value) async {
    await ref.read(liveAvatarSettingsProvider.notifier).setEnabled(value);
  }

  Future<void> _resetToBuiltIn() async {
    await ref.read(liveAvatarSettingsProvider.notifier).setRigPath('');
    if (mounted) setState(() => _status = '已恢复内置单图');
  }

  Future<void> _importZip() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _status = '选择分层素材包…';
    });
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['zip'],
      );
      if (picked == null) {
        if (mounted) {
          setState(() {
            _importing = false;
            _status = '';
          });
        }
        return;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in picked.readAsByteStream()) {
        builder.add(chunk);
        if (builder.length > 16 * 1024 * 1024) {
          throw const FormatException('压缩包超过 16 MB 上限');
        }
      }
      final Archive archive;
      try {
        archive = ZipDecoder().decodeBytes(builder.takeBytes());
      } catch (_) {
        throw const FormatException('不是有效的 ZIP 压缩包');
      }
      var prefix = '';
      var hasRig = false;
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final name = entry.name.replaceAll('\\', '/');
        if (name == 'rig.json') {
          hasRig = true;
          prefix = '';
          break;
        }
        if (name.endsWith('/rig.json') && name.split('/').length == 2) {
          hasRig = true;
          prefix = '${name.split('/').first}/';
          break;
        }
      }
      if (!hasRig) throw const FormatException('压缩包里没有 rig.json');
      final root = await getApplicationSupportDirectory();
      final dir = Directory(
        '${root.path}/live_avatar/rig_${DateTime.now().millisecondsSinceEpoch}',
      );
      await dir.create(recursive: true);
      var total = 0;
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        var rel = entry.name.replaceAll('\\', '/');
        if (prefix.isNotEmpty) {
          if (!rel.startsWith(prefix)) continue;
          rel = rel.substring(prefix.length);
        }
        if (rel.isEmpty ||
            rel.startsWith('/') ||
            rel.contains('..') ||
            rel.startsWith('__MACOSX/'))
          continue;
        final lower = rel.toLowerCase();
        final allowed =
            rel == 'rig.json' ||
            lower.endsWith('.png') ||
            lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.webp');
        if (!allowed) continue;
        final data = entry.content as List<int>;
        total += data.length;
        if (total > 32 * 1024 * 1024)
          throw const FormatException('解压后素材超过 32 MB 上限');
        final out = File('${dir.path}/$rel');
        await out.parent.create(recursive: true);
        await out.writeAsBytes(data, flush: true);
      }
      final rig = await LiveAvatarRig.loadFromDirectory(dir);
      await ref.read(liveAvatarSettingsProvider.notifier).setRigPath(dir.path);
      if (!mounted) return;
      setState(() {
        _importing = false;
        _status = '已导入「${rig.name}」· ${rig.layers.length} 个图层';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _importing = false;
          _status = '导入失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final LiveAvatarSettings settings =
        ref.watch(liveAvatarSettingsProvider).value ?? const LiveAvatarSettings();
    final LiveAvatarRig rig =
        ref.watch(liveAvatarRigProvider(settings.rigPath)).value ?? LiveAvatarRig.builtIn;
    return Scaffold(
      appBar: AppBar(title: const Text('动态立绘')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('启用动态立绘'),
            subtitle: const Text('聊天页右上角显示可收起的人物立绘；关闭恢复普通聊天'),
            value: settings.enabled,
            onChanged: (value) => unawaited(_setEnabled(value)),
          ),
          const Divider(),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 116,
                child: LiveAvatarView(
                  rig: rig,
                  mood: _previewMood,
                  smile: _smile,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(rig.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      settings.rigPath.isEmpty
                          ? '内置单图 · 呼吸/轻摆/点按偏头（导入分层素材可解锁眨眼、微笑）'
                          : '导入素材 · ${rig.layers.length} 个图层'
                                '${rig.hasBlink ? ' · 眨眼' : ''}${rig.hasSmile ? ' · 微笑' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                    ),
                    if (settings.rigPath.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        settings.rigPath,
                        style: theme.textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final item in const [
                (LiveAvatarMood.idle, '待机'),
                (LiveAvatarMood.listening, '倾听'),
                (LiveAvatarMood.thinking, '思考'),
                (LiveAvatarMood.speaking, '说话'),
                (LiveAvatarMood.happy, '开心'),
              ])
                ChoiceChip(
                  label: Text(item.$2),
                  selected: _previewMood == item.$1,
                  onSelected: (_) => setState(() {
                    _previewMood = item.$1;
                    _smile = item.$1 == LiveAvatarMood.happy;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              FilledButton.icon(
                onPressed: _importing ? null : _importZip,
                icon: const Icon(Icons.folder_open, size: 18),
                label: Text(_importing ? '导入中…' : '导入分层素材 ZIP'),
              ),
              const SizedBox(width: 10),
              if (settings.rigPath.isNotEmpty)
                OutlinedButton(
                  onPressed: _importing
                      ? null
                      : () => unawaited(_resetToBuiltIn()),
                  child: const Text('恢复内置'),
                ),
            ],
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_status, style: theme.textTheme.bodySmall),
            ),
          const SizedBox(height: 20),
          Text('分层素材包格式', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Text(
            'ZIP 根目录放 rig.json 和同尺寸的透明 PNG 图层。\n'
            'rig.json 示例：{"name":"维罗","width":512,"height":768,'
            '"layers":[{"id":"body","src":"body.png","z":0}]}\n'
            '可选图层：eyes / eyes_closed（眨眼）、mouth / mouth_smile（微笑）。\n'
            '不联网、不调用模型、不解析视频。',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
          ),
        ],
      ),
    );
  }
}
