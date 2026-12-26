import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_splash_catalog.dart';
import '../../launch/custom_launch.dart';
import '../../launch/launch_import.dart';
import '../../state/eva_ui_state.dart';
import '../../state/launch_screen_state.dart';
import '../common/brief_notice.dart';
import '../launch/launch_editor_page.dart';
import '../launch/launch_preview_page.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import 'eva_theme.dart';

/// EVA 开屏动画: pick an online resource (or bundled animation), or bring a
/// static picture of your own. Everything here ends in the same [CustomLaunch]
/// that the cold-start launch screen already reads, so the next launch plays it.
class EvaSplashPage extends ConsumerStatefulWidget {
  const EvaSplashPage({super.key});

  @override
  ConsumerState<EvaSplashPage> createState() => _EvaSplashPageState();
}

class _EvaSplashPageState extends ConsumerState<EvaSplashPage> {
  final _directUrl = TextEditingController();

  List<EvaSplashResource> _resources = const [];
  bool _loading = true;
  bool _failed = false;
  String? _busyId;
  double? _progress;
  bool _choosing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCatalog(initial: true));
  }

  @override
  void dispose() {
    _directUrl.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog({bool initial = false}) async {
    if (!initial) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final resources = await EvaSplashCatalog().load();
      if (!mounted) return;
      setState(() {
        _resources = resources;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _notice(String text) => showBriefNotice(context, text);

  String _problemText(LaunchImportProblem? problem) => switch (problem) {
    null => '已更新开屏动画',
    LaunchImportProblem.cancelled => '',
    LaunchImportProblem.unavailable => '当前设备不支持系统选择器',
    LaunchImportProblem.tooLarge => '图片或动图超过 8 MB 上限，请换一张轻一点的',
    LaunchImportProblem.overLimit => '文件超过 30 MB 上限，请换一个',
    LaunchImportProblem.unsupported => '仅支持 PNG / JPG / WebP / GIF / MP4 / WebM',
    LaunchImportProblem.unreadable => '文件无法读取或已损坏，请换一个',
  };

  String _downloadText(String code) => switch (code) {
    'tooLarge' => '资源超过 30 MB 上限',
    'hash' => '资源校验失败，请重试',
    'missing' => '这个资源没有可用的下载地址',
    _ => '下载失败，请检查网络后重试',
  };

  Future<void> _apply(EvaSplashResource resource) async {
    if (_busyId != null || _choosing) return;
    final previous = ref.read(customLaunchProvider).value;
    setState(() {
      _busyId = resource.id;
      _progress = null;
    });
    File? temp;
    try {
      final Stream<List<int>> bytes;
      final asset = resource.assetPath;
      if (asset != null) {
        final data = await rootBundle.load(asset);
        bytes = Stream<List<int>>.value(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      } else {
        final dir = await LaunchImport.launchDirectory();
        temp = await downloadEvaSplashResource(
          resource: resource,
          directory: dir,
          onProgress: (received, total) {
            if (!mounted || total == null || total <= 0) return;
            setState(() => _progress = (received / total).clamp(0.0, 1.0).toDouble());
          },
        );
        bytes = temp.openRead();
      }
      final (custom, problem) = await LaunchImport().keep(bytes, previous: previous);
      if (!mounted) return;
      if (custom == null) {
        final text = _problemText(problem);
        if (text.isNotEmpty) _notice(text);
        return;
      }
      final saved = await ref.read(customLaunchProvider.notifier).adopt(custom);
      if (!mounted) return;
      _notice(saved ? '已应用开屏：${resource.title}' : '开屏保存失败，请重试');
    } on EvaSplashDownloadException catch (e) {
      if (mounted) _notice(_downloadText(e.code));
    } catch (_) {
      if (mounted) _notice('开屏资源加载失败，请重试');
    } finally {
      if (temp != null) {
        try {
          if (temp.existsSync()) temp.deleteSync();
        } catch (_) {
          // 临时文件清不掉也不影响导入结果。
        }
      }
      if (mounted) {
        setState(() {
          _busyId = null;
          _progress = null;
        });
      }
    }
  }

  Future<void> _applyDirectUrl() async {
    final raw = _directUrl.text.trim();
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      _notice('请填写 https:// 开头的图片 / 动图 / 视频直链');
      return;
    }
    await _apply(EvaSplashResource(id: 'direct', title: '链接资源', urls: [uri]));
  }

  Future<void> _chooseLocal() async {
    if (_choosing || _busyId != null) return;
    setState(() => _choosing = true);
    LaunchImportProblem? problem;
    try {
      problem = await ref.read(customLaunchProvider.notifier).choose();
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
    if (!mounted) return;
    final text = _problemText(problem);
    if (text.isNotEmpty) _notice(text);
  }

  Future<void> _useDefault() async {
    await ref.read(customLaunchProvider.notifier).use(false);
    if (mounted) _notice('已恢复 EVA 默认开屏动画');
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final custom = ref.watch(customLaunchProvider).value;
    final launch = custom != null && custom.on ? custom : null;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final title = launch == null
        ? 'EVA 默认开屏动画'
        : switch (launch.kind) {
            LaunchMediaKind.image => '自定义静态图片',
            LaunchMediaKind.animation => '自定义动图',
            LaunchMediaKind.video => '自定义短视频',
          };
    return AppPage.list(
      title: '開屏動畫',
      subtitle: const Text('每次启动 App 的开屏画面：从在线资源选择，或接入自己的静态图片'),
      children: [
        SettingsSection(
          title: '当前开屏',
          children: [
            SettingsTile(
              icon: Icons.movie_filter_outlined,
              title: title,
              subtitle: launch != null ? '自定义开屏已启用，冷启动时播放一轮，轻点可跳过' : '冷启动时播放 EVA 同步环动画，轻点可跳过',
              value: Text(_busyId != null ? '处理中…' : (launch != null ? '已启用' : '默认')),
            ),
            SettingsTile(
              icon: Icons.play_circle_outline_rounded,
              title: '预览当前开屏',
              onTap: () => unawaited(showLaunchPreview(context, custom: launch)),
            ),
            if (launch != null)
              SettingsTile(
                icon: Icons.crop_free_rounded,
                title: '适配方式与画面位置',
                subtitle: '铺满 / 居中、背景色、缩放与对齐',
                onTap: () => unawaited(showLaunchEditor(context, launch)),
              ),
          ],
        ),
        _onlineSection(tokens),
        SettingsSection(
          title: '本地图片',
          children: [
            SettingsTile(
              icon: Icons.photo_library_outlined,
              title: '接入自己的静态图片',
              subtitle: '也可以选择动图或短视频；支持 PNG / JPG / WebP / GIF / MP4 / WebM',
              value: Text(_choosing ? '导入中…' : '选择文件'),
              onTap: _choosing || _busyId != null ? null : () => unawaited(_chooseLocal()),
            ),
            SettingsTile(
              icon: Icons.restore_rounded,
              title: '恢复 EVA 默认开屏动画',
              subtitle: '已导入的文件会保留，随时可以切回来',
              onTap: () => unawaited(_useDefault()),
            ),
          ],
        ),
      ],
    );
  }

  Widget _onlineSection(EvaThemeTokens tokens) {
    return SettingsSection(
      title: '在线资源与内置动画',
      footer: const Padding(
        padding: EdgeInsets.only(top: 8, left: 4, right: 4),
        child: Text('选择后会下载到本机并立即启用，下次冷启动生效；离线时也可以使用内置动画。'),
      ),
      children: [
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(18),
            child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else if (_failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text('在线资源加载失败', style: TextStyle(color: tokens.textSecondary)),
                ),
                TextButton(onPressed: () => unawaited(_loadCatalog()), child: const Text('重试')),
              ],
            ),
          )
        else if (_resources.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('暂无可用开屏资源', style: TextStyle(color: tokens.textMuted)),
          )
        else
          for (final resource in _resources) _resourceCard(resource, tokens),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _directUrl,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(labelText: '资源直链', hintText: 'https://…（图片 / 动图 / 视频）'),
              ),
              const SizedBox(height: 8),
              FilledButton.tonal(
                onPressed: _busyId != null || _choosing ? null : () => unawaited(_applyDirectUrl()),
                child: const Text('下载并应用'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _resourceCard(EvaSplashResource resource, EvaThemeTokens tokens) {
    final busy = _busyId == resource.id;
    final p = resource.previewSource;
    final meta = [resource.builtIn ? '内置' : '在线', resource.kind.label, ?resource.sizeLabel].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.glassFill,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.hairline, width: 0.9),
        ),
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 54,
                height: 96,
                color: tokens.canvasBg,
                child: p == null
                    ? Icon(Icons.movie_outlined, color: tokens.textMuted, size: 22)
                    : p.startsWith('assets/')
                    ? Image.asset(p, fit: BoxFit.cover, cacheWidth: 120, errorBuilder: _placeholder)
                    : Image.network(p, fit: BoxFit.cover, cacheWidth: 120, errorBuilder: _placeholder),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    resource.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                  ),
                  if (resource.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      resource.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, height: 1.35, color: tokens.textSecondary),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(meta, style: TextStyle(fontSize: 10.5, color: tokens.textMuted)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (busy)
              SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: _progress != null && _progress! > 0
                      ? CircularProgressIndicator(value: _progress, strokeWidth: 2.4)
                      : const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              )
            else
              TextButton(
                onPressed: _busyId != null || _choosing ? null : () => unawaited(_apply(resource)),
                child: const Text('使用'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context, Object error, StackTrace? stack) =>
      Icon(Icons.image_not_supported_outlined, color: Theme.of(context).colorScheme.outline, size: 20);
}
