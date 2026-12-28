import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/agent_backend_state.dart';
import '../../state/agent_install_state.dart';
import '../../state/app_info.dart';
import '../plugins/plugins_screen.dart';
import '../shell/page_frame.dart';
import 'about_page.dart';
import 'settings_widgets.dart';

/// Antigravity 专用的手动自检：DSH Go 安装包、Antigravity/agy (ACP)、插件。
class AntigravityUpdatePage extends ConsumerStatefulWidget {
  const AntigravityUpdatePage({super.key});

  @override
  ConsumerState<AntigravityUpdatePage> createState() => _AntigravityUpdatePageState();
}

class _AntigravityUpdatePageState extends ConsumerState<AntigravityUpdatePage> {
  String? _message;
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    // Opening this page is the person asking for a fresh check; no timer polls it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _opened) return;
      _opened = true;
      ref.read(agentBackendsRefreshProvider.notifier).refresh();
    });
  }

  Future<void> _refresh() async {
    ref.read(agentBackendsRefreshProvider.notifier).refresh();
    if (mounted) setState(() => _message = '已请求重新检测 Antigravity (agy) 状态与官方最新版本');
  }

  Future<void> _install(dynamic backend) async {
    setState(() => _message = null);
    final failure = await ref.read(agentInstallsProvider.notifier).install(backend);
    if (mounted) setState(() => _message = failure == null ? 'Antigravity (agy) 已更新/安装完成' : '更新失败：$failure');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final snapshot = ref.watch(agentBackendsProvider);
    final backend = snapshot.value?.backends.where((b) => b.id == 'acp:agy').firstOrNull;
    final installs = ref.watch(agentInstallsProvider);
    final progress = backend == null ? null : installs[backend.id];
    final installed = backend?.installed == true;
    final version = backend?.version;
    final installVersion = backend?.installVersion;
    final latest = backend?.latestVersion;
    String? normalize(String? value) => value?.trim().replaceFirst(RegExp('^[vV]'), '');
    final hasUpdate = installed && latest != null && version != null && normalize(latest) != normalize(version);
    final state = backend == null
        ? (snapshot.isLoading ? '正在检测…' : '未检测到 Antigravity')
        : installed
        ? '已安装${version == null ? '' : ' v$version'}${hasUpdate ? '（可更新到 v$latest）' : latest != null && version != null ? ' · 最新' : backend!.stale ? '（版本过旧）' : ''}'
        : '未安装${installVersion == null ? '' : '（可安装 v$installVersion）'}';

    return AppPage.list(
      title: '检查更新',
      subtitle: Text('Antigravity 手动自检 · 仅打开或点「重新检测」时访问官方清单，不后台轮询',
          style: theme.textTheme.bodySmall),
      children: [
        if (_message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(_message!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary)),
          ),
        SettingsSection(
          title: 'DSH Go 安装包',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text('当前版本 ${AppInfo.displayVersion}', style: theme.textTheme.bodyMedium),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AboutPage())),
                    child: const Text('打开更新页'),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'Antigravity / agy (ACP)',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Text(state, style: theme.textTheme.bodyMedium),
            ),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text(progress.isEmpty ? '正在安装/更新…' : progress, style: theme.textTheme.bodySmall),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: snapshot.isLoading ? null : _refresh,
                    child: const Text('重新检测'),
                  ),
                  if (backend != null && (installVersion != null || hasUpdate))
                    FilledButton(
                      onPressed: progress != null ? null : () => unawaited(_install(backend)),
                      child: Text(progress != null ? '处理中…' : installed ? '更新 Antigravity' : '安装 Antigravity'),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '更新/安装只使用官方 agy 发布产物（SHA-512 校验）；最新版本只在点「重新检测」或打开本页时查询一次。',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: '插件',
          children: [
            SettingsTile(
              title: 'DSH Go 插件',
              subtitle: '查看已安装插件、连接器与插件市场',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PluginsScreen())),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
