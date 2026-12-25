import 'dart:async';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/eva_ui_state.dart' show evaUiBuild;
import '../eva/eva_theme.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

Map<String, dynamic> _asMap(Object? raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return <String, dynamic>{};
}

/// Antigravity 并发与运行时合规自检（已移除全部 Clash 控制与代理弹窗设置，代理节点由用户自行管理）。
class AntigravityRiskGuardPage extends ConsumerStatefulWidget {
  const AntigravityRiskGuardPage({super.key});

  @override
  ConsumerState<AntigravityRiskGuardPage> createState() => _AntigravityRiskGuardPageState();
}

class _AntigravityRiskGuardPageState extends ConsumerState<AntigravityRiskGuardPage> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Map<String, dynamic> _guard = const {};
  Map<String, dynamic> _audit = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_refresh()));
  }

  AgentChannel? _openChannel() {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null) return null;
    return connection.client.openAgentChannel();
  }

  Future<T> _withChannel<T>(Future<T> Function(AgentChannel channel) action) async {
    final channel = _openChannel();
    if (channel == null) throw Exception('当前没有连接的主机');
    try {
      return await action(channel);
    } finally {
      await channel.dispose();
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await _withChannel(
        (channel) => Future.wait<Object?>([
          channel.request('antigravity-guard-settings', {}),
          channel.request('antigravity-risk-audit', {}),
        ]),
      );
      if (!mounted) return;
      setState(() {
        _guard = _asMap(results[0]);
        _audit = _asMap(results[1]);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取守护状态失败：$e';
      });
    }
  }

  Future<void> _updateConcurrency(int concurrent) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final (result, audit) = await _withChannel((channel) async {
        final nextGuard = _asMap(
          await channel.request('antigravity-guard-settings', {'maxConcurrentAgy': concurrent}),
        );
        final nextAudit = _asMap(await channel.request('antigravity-risk-audit', {}));
        return (nextGuard, nextAudit);
      });
      if (!mounted) return;
      setState(() {
        _guard = result;
        _audit = audit;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '保存并发设置失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tokens = evaUiBuild ? EvaThemeTokens.of(context) : null;
    final rawItems = (_audit['items'] is List) ? (_audit['items'] as List) : const [];
    // Filter out Clash / proxy controller items (user manages VPN/nodes directly).
    final items = rawItems.where((raw) {
      final m = _asMap(raw);
      final id = (m['id'] ?? '').toString().toLowerCase();
      final title = (m['title'] ?? '').toString().toLowerCase();
      return !id.contains('clash') && !title.contains('clash') && !title.contains('代理');
    }).toList();
    final okCount = items.where((raw) => (_asMap(raw)['status'] ?? '') == 'ok').length;
    final hasFail = items.any((raw) => (_asMap(raw)['status'] ?? '') == 'fail');
    final score = items.isEmpty ? 100 : ((okCount * 100) / items.length).round();
    final running = _guard['runningAgy'] is num ? (_guard['runningAgy'] as num).toInt() : 0;
    final cap = _guard['maxConcurrentAgy'] is num ? (_guard['maxConcurrentAgy'] as num).toInt() : 1;
    final statusBadgeLabel = _loading
        ? 'CHECK'
        : _error != null || hasFail
        ? 'ALERT'
        : 'SAFE';
    final bannerText = _loading
        ? '正在执行本地合规自检…'
        : _error != null
        ? _error!
        : hasFail
        ? '检测到本地运行环境异常，请按下方红项排查'
        : '本地运行时与并发守护正常';
    final statusColor = _error != null || hasFail
        ? (tokens?.semanticDanger ?? scheme.error)
        : (tokens?.semanticSuccess ?? scheme.primary);

    return AppPage.list(
      title: evaUiBuild ? '風控守護' : '并发与合规守护',
      subtitle: Text('Antigravity 并发护栏与本地二进制自检（网络节点由系统代理自行切换）', style: theme.textTheme.bodySmall),
      children: [
        if (_loading) const LinearProgressIndicator(),
        if (tokens != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
              decoration: BoxDecoration(
                color: tokens.isDark ? const Color(0xFF12161E) : const Color(0xFFFCFAF5),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: tokens.isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : const Color(0xFF1A1C22).withValues(alpha: 0.10),
                  width: 0.9,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: tokens.isDark ? 0.18 : 0.10),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: statusColor.withValues(alpha: 0.35), width: 0.8),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _loading ? '--' : '$score',
                          style: TextStyle(
                            fontFamily: 'JetBrainsMono',
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            height: 1.0,
                            color: statusColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusBadgeLabel,
                          style: TextStyle(
                            fontFamily: 'JetBrainsMono',
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bannerText,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _error != null || hasFail ? statusColor : tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '当前并发 $running / $cap 路 · 指挥部永久硬锁 1 路',
                          style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '重新自检',
                    onPressed: _loading || _busy ? null : _refresh,
                    icon: Icon(Icons.refresh_rounded, size: 20, color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Text(
              bannerText,
              style: theme.textTheme.bodyMedium?.copyWith(color: _error != null || hasFail ? scheme.error : statusColor),
            ),
          ),
        if (items.isNotEmpty)
          SettingsSection(
            title: '本地合规自检',
            children: [
              for (final raw in items)
                Builder(builder: (context) {
                  final item = _asMap(raw);
                  final status = (item['status'] ?? '').toString();
                  final ok = status == 'ok';
                  final warn = status == 'warn';
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          ok ? Icons.verified_outlined : warn ? Icons.warning_amber_rounded : Icons.error_outline_rounded,
                          size: 20,
                          color: ok ? scheme.primary : warn ? scheme.tertiary : scheme.error,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((item['title'] ?? '').toString(), style: theme.textTheme.bodyMedium),
                              const SizedBox(height: 2),
                              Text(
                                (item['detail'] ?? '').toString(),
                                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        SettingsSection(
          title: '并发控制',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: Row(
                children: [
                  Expanded(child: Text('Antigravity 并发上限', style: theme.textTheme.bodyMedium)),
                  Text('运行中 $running 路', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('1 路（默认合规）'),
                    selected: cap == 1,
                    onSelected: _busy || cap == 1 ? null : (_) => unawaited(_updateConcurrency(1)),
                  ),
                  ChoiceChip(
                    label: const Text('2 路（手动单聊并行）'),
                    selected: cap == 2,
                    onSelected: _busy || cap == 2 ? null : (_) => unawaited(_updateConcurrency(2)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '默认 1 路合规单并发；蜂巢多 Agent 自动协作永久硬锁 1 路。正常手动单聊最高可调至 2 路。',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          child: OutlinedButton.icon(
            onPressed: _loading || _busy ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('重新执行自检'),
          ),
        ),
      ],
    );
  }
}
