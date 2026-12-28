// EVA 立绘工坊：纯本地选图、裁剪、预览并导出 EVA 可导入的动态立绘 ZIP。
// 不联网、不需要 API Key 或服务器地址，照片不离开本机。
import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'crop_page.dart';
import 'rig_bundle.dart';
import 'studio_preview.dart';

class StudioPage extends StatefulWidget {
  const StudioPage({super.key});

  @override
  State<StudioPage> createState() => _StudioPageState();
}

class _StudioPageState extends State<StudioPage> {
  final TextEditingController _name = TextEditingController(text: '我的立绘');
  Uint8List? _base;
  Uint8List? _eyes;
  Uint8List? _eyesClosed;
  Uint8List? _mouth;
  Uint8List? _mouthSmile;
  bool _busy = false;
  String _status = '';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<Uint8List?> _pickImage({required bool pngOnly}) async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: pngOnly ? const ['png'] : const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked == null) return null;
    final length = await picked.length();
    if (length != null && length > 32 * 1024 * 1024) {
      throw const FormatException('图片超过 32 MB 上限');
    }
    return picked.readAsBytes();
  }

  Future<void> _pickBase() async {
    try {
      final bytes = await _pickImage(pngOnly: false);
      if (bytes == null || !mounted) return;
      final result = await Navigator.of(
        context,
      ).push<Uint8List>(MaterialPageRoute(builder: (_) => CropPage(bytes: bytes)));
      if (result == null || !mounted) return;
      setState(() {
        _base = result;
        _status = '';
      });
    } catch (e) {
      if (mounted) setState(() => _status = '选图失败：$e');
    }
  }

  Future<void> _pickLayer(int slot) async {
    try {
      final bytes = await _pickImage(pngOnly: true);
      if (bytes == null || !mounted) return;
      setState(() {
        switch (slot) {
          case 0:
            _eyes = bytes;
          case 1:
            _eyesClosed = bytes;
          case 2:
            _mouth = bytes;
          case 3:
            _mouthSmile = bytes;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _status = '选图失败：$e');
    }
  }

  Future<void> _export() async {
    final base = _base;
    if (base == null) {
      setState(() => _status = '先选一张人物照片');
      return;
    }
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '正在打包…';
    });
    try {
      final result = await buildRigZip(
        bodyPng: base,
        name: _name.text,
        eyes: _eyes,
        eyesClosed: _eyesClosed,
        mouth: _mouth,
        mouthSmile: _mouthSmile,
      );
      final safeName = _name.text.trim().replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
      final uri = await FilePicker.saveFile(
        fileName: '${safeName.isEmpty ? 'eva_avatar' : safeName}.zip',
        bytes: result.bytes,
        mimeType: 'application/zip',
        dialogTitle: '保存立绘 ZIP',
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (uri == null) {
          _status = '已取消保存';
        } else {
          final notes = <String>['已导出（${(result.bytes.length / 1024).round()} KB）：$uri'];
          notes.addAll(result.skipped);
          _status = notes.join('\n');
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '导出失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('EVA 立绘工坊'), centerTitle: false),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 270),
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: StudioPreview(
                  base: _base,
                  eyes: _eyes,
                  eyesClosed: _eyesClosed,
                  mouth: _mouth,
                  mouthSmile: _mouthSmile,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: FilledButton.icon(
              onPressed: _busy ? null : _pickBase,
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: Text(_base == null ? '选择人物照片' : '重新选择照片'),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              '点一下预览可看触摸反应；再选下方分层素材可解锁眨眼/微笑',
              style: theme.textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 14),
          Text('导出名称', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              isDense: true,
              hintText: '我的立绘',
            ),
          ),
          const SizedBox(height: 16),
          Text('眨眼分层（可选）', style: theme.textTheme.titleSmall),
          Text(
            '选一对同画布透明的 PNG：「睁眼区」和「闭眼」各盖住原眼区域；两张都选才生效。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          _LayerRow(
            label: '睁眼区（eyes）',
            bytes: _eyes,
            onPick: () => _pickLayer(0),
            onClear: () => setState(() => _eyes = null),
          ),
          _LayerRow(
            label: '闭眼（eyes_closed）',
            bytes: _eyesClosed,
            onPick: () => _pickLayer(1),
            onClear: () => setState(() => _eyesClosed = null),
          ),
          const SizedBox(height: 12),
          Text('微笑分层（可选）', style: theme.textTheme.titleSmall),
          Text(
            '选一对同画布透明的 PNG：「嘴」和「微笑」各盖住原嘴区域；两张都选才生效。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          _LayerRow(
            label: '嘴（mouth）',
            bytes: _mouth,
            onPick: () => _pickLayer(2),
            onClear: () => setState(() => _mouth = null),
          ),
          _LayerRow(
            label: '微笑（mouth_smile）',
            bytes: _mouthSmile,
            onPick: () => _pickLayer(3),
            onClear: () => setState(() => _mouthSmile = null),
          ),
          const SizedBox(height: 18),
          FilledButton.tonalIcon(
            onPressed: _busy || _base == null ? null : _export,
            icon: const Icon(Icons.ios_share_outlined, size: 18),
            label: Text(_busy ? '正在打包…' : '导出 EVA 立绘 ZIP'),
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_status, style: theme.textTheme.bodySmall),
            ),
          const SizedBox(height: 18),
          Text(
            '纯本地运行：选图、预览、导出都不需要联网，也不需要 API Key。照片只留在本机。\n'
            '导出后到 EVA Agent → 侧边菜单 →「动态立绘」→「导入分层素材 ZIP」选择这个文件。\n'
            '单张照片：呼吸、轻摆、点按偏头；眨眼/微笑需要上面的成对分层素材。',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
          ),
        ],
      ),
    );
  }
}

class _LayerRow extends StatelessWidget {
  const _LayerRow({required this.label, required this.bytes, required this.onPick, required this.onClear});

  final String label;
  final Uint8List? bytes;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final picked = bytes;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              picked == null ? label : '$label · 已选 ${(picked.length / 1024).round()} KB',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (picked != null)
            IconButton(
              onPressed: onClear,
              icon: const Icon(Icons.close, size: 18),
              tooltip: '清除',
            ),
          TextButton(onPressed: onPick, child: Text(picked == null ? '选择' : '更换')),
        ],
      ),
    );
  }
}
