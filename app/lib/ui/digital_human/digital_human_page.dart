import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../digital_human/digital_human_controller.dart';
import '../../digital_human/digital_human_overlay.dart';
import '../../digital_human/digital_human_pack.dart';
import '../../digital_human/digital_human_prefs.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';

const _expressionLabels = <String, String>{
  'happy': '浅笑',
  'serious': '认真',
  'blink': '眨眼',
};

const _chatIntervals = <int>[5, 10, 15, 30, 60, 120];
const _summaryThresholds = <int>[30, 60, 120, 300];

Color _hexColor(String hex) {
  final value = hex.replaceFirst('#', '');
  return Color(int.parse('FF$value', radix: 16));
}

/// 真人数字人设置：系统悬浮窗开关与外观、多数字人资源包、人设与表情帧、
/// 模式 / 语音后端 / 闲聊与任务概括偏好（后三项在 P3/P4/P5 接入）。
class DigitalHumanPage extends ConsumerStatefulWidget {
  const DigitalHumanPage({super.key});

  @override
  ConsumerState<DigitalHumanPage> createState() => _DigitalHumanPageState();
}

class _DigitalHumanPageState extends ConsumerState<DigitalHumanPage> {
  final _name = TextEditingController();
  final _persona = TextEditingController();
  final _voiceId = TextEditingController();
  final _cloudUrl = TextEditingController();
  final _cloudToken = TextEditingController();

  String? _loadedPackId;
  String _style = 'realistic';
  double _speed = 1.0;
  bool _loadedCloud = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _persona.dispose();
    _voiceId.dispose();
    _cloudUrl.dispose();
    _cloudToken.dispose();
    super.dispose();
  }

  void _schedulePackFields(DigitalHumanPack pack) {
    if (_loadedPackId == pack.id) return;
    final id = pack.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _loadedPackId == id) return;
      _loadedPackId = id;
      _name.text = pack.name;
      _persona.text = pack.persona;
      _voiceId.text = pack.voiceId;
      _style = pack.style;
      _speed = pack.speed.clamp(0.5, 2.0).toDouble();
      setState(() {});
    });
  }

  void _scheduleCloudFields(DigitalHumanPrefs prefs) {
    if (_loadedCloud) return;
    _loadedCloud = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _cloudUrl.text = prefs.cloudUrl;
      unawaited(_loadCloudToken());
    });
  }

  Future<void> _loadCloudToken() async {
    final token = await ref.read(digitalHumanControllerProvider.notifier).readCloudToken();
    if (!mounted || token.isEmpty || _cloudToken.text.isNotEmpty) return;
    _cloudToken.text = token;
  }

  Future<void> _toggleEnabled(bool value) async {
    await ref.read(digitalHumanControllerProvider.notifier).setEnabled(value);
    if (!mounted) return;
    final state = ref.read(digitalHumanControllerProvider).value;
    if (value && state != null && !state.overlay.usable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已请求悬浮窗权限，授权后返回本页会自动显示')),
      );
    }
  }

  Future<void> _savePack(DigitalHumanPack pack) async {
    await ref.read(digitalHumanControllerProvider.notifier).savePack(
      pack.copyWith(
        name: _name.text,
        persona: _persona.text,
        voiceId: _voiceId.text,
        speed: _speed,
        style: _style,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已保存「${_name.text.trim().isEmpty ? pack.name : _name.text.trim()}」')),
    );
  }

  Future<void> _importPack() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final controller = ref.read(digitalHumanControllerProvider.notifier);
      final created = await controller.importFromGallery();
      if (!mounted || !created) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已导入照片并切换到新数字人；可在下方改名字与人设')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导入失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importExpression(String packId, String expression) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await ref
          .read(digitalHumanControllerProvider.notifier)
          .importExpression(packId, expression);
      if (!mounted || !ok) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已添加「${_expressionLabels[expression] ?? expression}」表情帧')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导入失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDelete(DigitalHumanPack pack) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除「${pack.name}」？'),
        content: const Text('角色设定与导入的素材会从应用私有目录删除，不会影响系统相册。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final deleted = await ref
        .read(digitalHumanControllerProvider.notifier)
        .deletePack(pack.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(deleted ? '已删除「${pack.name}」' : '至少保留一个数字人')),
    );
  }

  Future<void> _saveCloud(DigitalHumanPrefs prefs) async {
    final controller = ref.read(digitalHumanControllerProvider.notifier);
    await controller.savePrefs(prefs.copyWith(cloudUrl: _cloudUrl.text.trim()));
    await controller.writeCloudToken(_cloudToken.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('云端配置已保存（P5 接入云端语音与口型时生效）')),
    );
  }

  Future<void> _cycleChatInterval(DigitalHumanPrefs prefs) async {
    final index = _chatIntervals.indexOf(prefs.chatIntervalMinutes);
    final next = _chatIntervals[(index + 1) % _chatIntervals.length];
    await ref
        .read(digitalHumanControllerProvider.notifier)
        .savePrefs(prefs.copyWith(chatIntervalMinutes: next));
  }

  Future<void> _cycleSummaryThreshold(DigitalHumanPrefs prefs) async {
    final index = _summaryThresholds.indexOf(prefs.summaryThresholdSeconds);
    final next = _summaryThresholds[(index + 1) % _summaryThresholds.length];
    await ref
        .read(digitalHumanControllerProvider.notifier)
        .savePrefs(prefs.copyWith(summaryThresholdSeconds: next));
  }

  String _overlaySubtitle(DigitalHumanState state) {
    if (!state.prefs.enabled) return '所有应用之上 · 不锁屏 · 小窗 / 大卡可切换';
    if (state.overlay.showing) return '正在显示 · 拖动移动 · 轻点换表情 · 长按打开大卡';
    if (!state.overlay.usable) return '已开启，等待「显示在其他应用上层」权限';
    return '已开启，解锁或回到应用后自动显示';
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(digitalHumanControllerProvider);
    final state = async.asData?.value;
    if (state != null) {
      final pack = state.selected;
      if (pack != null) _schedulePackFields(pack);
      _scheduleCloudFields(state.prefs);
    }

    return AppPage.list(
      title: '真人数字人',
      subtitle: Text(
        '系统悬浮数字人：真人写实 / 二次元立绘、多角色切换、蓝紫霓虹光环。',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      children: [
        if (async.isLoading && state == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (async.hasError && state == null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text('数字人资源读取失败：${async.error}'),
          ),
        if (state != null) ..._sections(context, state),
      ],
    );
  }

  List<Widget> _sections(BuildContext context, DigitalHumanState state) {
    final controller = ref.read(digitalHumanControllerProvider.notifier);
    final prefs = state.prefs;
    final pack = state.selected;
    final overlay = state.overlay;

    return [
      SettingsSection(
        title: '系统悬浮窗',
        children: [
          SettingsSwitchTile(
            icon: Icons.face_retouching_natural,
            title: '开启数字人悬浮窗',
            subtitle: _overlaySubtitle(state),
            value: prefs.enabled,
            onChanged: (value) => unawaited(_toggleEnabled(value)),
          ),
          SettingsTile(
            icon: Icons.verified_user_outlined,
            title: '悬浮窗权限',
            subtitle: overlay.permission == DigitalHumanPermission.blocked
                ? '系统已报权限，但窗口被厂商开关拦截；请在本机设置中允许悬浮窗'
                : overlay.permission == DigitalHumanPermission.granted
                ? '已允许本应用显示在其他应用上层'
                : '需要「显示在其他应用上层」权限；授权后返回本页会自动显示',
            value: Text(overlay.permissionLabel),
            onTap: () => unawaited(controller.requestPermission()),
          ),
          SettingsSegmentTile<DigitalHumanFormFactor>(
            icon: Icons.aspect_ratio_rounded,
            title: '显示形态',
            subtitle: '小窗：半身立绘；大卡：立绘 + 模式 / 设置控制条',
            segments: const [
              PillSegment(DigitalHumanFormFactor.small, '小窗'),
              PillSegment(DigitalHumanFormFactor.big, '大卡'),
            ],
            selected: prefs.formFactor,
            onChanged: (value) => unawaited(controller.setFormFactor(value)),
          ),
          SettingsSwitchTile(
            icon: Icons.touch_app_outlined,
            title: '点击穿透（锁定）',
            subtitle: '锁定后触摸直接穿透到下方应用，悬浮窗不再响应点击与拖动',
            value: prefs.clickThrough,
            onChanged: (value) =>
                unawaited(controller.savePrefs(prefs.copyWith(clickThrough: value))),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '光环配色 · ${digitalHumanHaloPresets[prefs.haloPreset]?.label ?? '蓝紫霓虹'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in digitalHumanHaloPresets.entries)
                      ChoiceChip(
                        selected: prefs.haloPreset == entry.key,
                        onSelected: (_) => unawaited(
                          controller.savePrefs(prefs.copyWith(haloPreset: entry.key)),
                        ),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(
                                  colors: [_hexColor(entry.value.a), _hexColor(entry.value.b)],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(entry.value.label),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      SettingsSection(
        title: '数字人角色（${state.packs.length}）',
        children: [
          for (final item in state.packs)
            SettingsTile(
              icon: pack?.id == item.id ? Icons.check_circle_rounded : Icons.face_outlined,
              title: item.name,
              subtitle:
                  '${item.isAnime ? '二次元立绘' : '真人写实'}'
                  '${item.persona.isEmpty ? '' : ' · ${item.persona}'}',
              value: pack?.id == item.id ? const Text('使用中') : null,
              onTap: () => unawaited(controller.selectPack(item.id)),
              trailing: state.packs.length > 1
                  ? IconButton(
                      tooltip: '删除',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => unawaited(_confirmDelete(item)),
                    )
                  : null,
            ),
          SettingsTile(
            icon: Icons.add_photo_alternate_outlined,
            title: '导入照片创建数字人',
            subtitle: '从相册只读取一张照片，复制进应用私有目录，不进相册',
            onTap: _busy ? null : () => unawaited(_importPack()),
          ),
        ],
      ),
      if (pack != null)
        SettingsSection(
          title: '当前角色设定',
          children: [
            _field(_name, '名称'),
            _field(_persona, '人设（跟随上传照片 / 视频时写的角色设定）', minLines: 3, maxLines: 6),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('真人写实'),
                    selected: _style == 'realistic',
                    onSelected: (_) => setState(() => _style = 'realistic'),
                  ),
                  ChoiceChip(
                    label: const Text('二次元立绘'),
                    selected: _style == 'anime',
                    onSelected: (_) => setState(() => _style = 'anime'),
                  ),
                ],
              ),
            ),
            _field(_voiceId, '音色 ID', hint: 'eva_default'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '语速 ${_speed.toStringAsFixed(2)}×',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Slider(
                    value: _speed.clamp(0.5, 2.0).toDouble(),
                    min: 0.5,
                    max: 2.0,
                    divisions: 15,
                    label: '${_speed.toStringAsFixed(2)}×',
                    onChanged: (value) => setState(() => _speed = value),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '表情帧（可选 · 轻点悬浮窗循环切换，默认用待机立绘）',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in _expressionLabels.entries)
                        if (pack.expressions.containsKey(entry.key))
                          InputChip(
                            label: Text('${entry.value} ✓'),
                            deleteButtonTooltipMessage: '移除',
                            onDeleted: _busy
                                ? null
                                : () => unawaited(controller.removeExpression(pack.id, entry.key)),
                          )
                        else
                          ActionChip(
                            label: Text('${entry.value} · 导入'),
                            onPressed: _busy
                                ? null
                                : () => unawaited(_importExpression(pack.id, entry.key)),
                          ),
                    ],
                  ),
                ],
              ),
            ),
            SettingsTile(
              icon: Icons.save_outlined,
              title: '保存角色设定',
              subtitle: '名称、人设、画风、音色与语速',
              onTap: () => unawaited(_savePack(pack)),
            ),
          ],
        ),
      SettingsSection(
        title: '模式与语音',
        children: [
          SettingsSegmentTile<DigitalHumanMode>(
            icon: Icons.record_voice_over_outlined,
            title: '模式（同一角色）',
            subtitle: '闲聊，或语音下命令；语音指令意图在 P3 接入。',
            segments: const [
              PillSegment(DigitalHumanMode.chat, '闲聊'),
              PillSegment(DigitalHumanMode.command, '语音下命令'),
            ],
            selected: prefs.mode,
            onChanged: (value) => unawaited(controller.setMode(value)),
          ),
          SettingsSegmentTile<DigitalHumanVoiceSource>(
            icon: Icons.graphic_eq_rounded,
            title: '语音后端',
            subtitle: prefs.voiceSource == DigitalHumanVoiceSource.local
                ? '本地兜底：离线识别 + 当前会话模型 + 系统 TTS（P3 接入）'
                : '云端：Colab 实时语音，Qwen4-35B-A3B + Qwen3-TTS（P5 接入）',
            segments: const [
              PillSegment(DigitalHumanVoiceSource.local, '本地兜底'),
              PillSegment(DigitalHumanVoiceSource.cloud, '云端'),
            ],
            selected: prefs.voiceSource,
            onChanged: (value) =>
                unawaited(controller.savePrefs(prefs.copyWith(voiceSource: value))),
          ),
          if (prefs.voiceSource == DigitalHumanVoiceSource.cloud) ...[
            _field(_cloudUrl, '云端服务地址', hint: 'wss://…'),
            _field(_cloudToken, '云端 token（存入系统安全存储）', obscure: true),
            SettingsTile(
              icon: Icons.save_outlined,
              title: '保存云端配置',
              subtitle: '地址随偏好保存，token 只写系统安全存储',
              onTap: () => unawaited(_saveCloud(prefs)),
            ),
          ],
        ],
      ),
      SettingsSection(
        title: '闲聊与任务概括（P4 接入）',
        children: [
          SettingsSwitchTile(
            icon: Icons.chat_bubble_outline,
            title: '空闲闲聊',
            subtitle: '默认关；空闲后触发一句（最近任务 / 聊天摘要 + 新闻 + 时间 / 电量）',
            value: prefs.chatEnabled,
            onChanged: (value) =>
                unawaited(controller.savePrefs(prefs.copyWith(chatEnabled: value))),
          ),
          SettingsTile(
            icon: Icons.schedule_outlined,
            title: '空闲触发间隔',
            subtitle: '仅闲聊开启时生效',
            value: Text('${prefs.chatIntervalMinutes} 分钟'),
            onTap: () => unawaited(_cycleChatInterval(prefs)),
          ),
          SettingsSwitchTile(
            icon: Icons.summarize_outlined,
            title: '长任务 / 后台任务完成时播报',
            subtitle: '一句话 + 气泡 + 语音；只播新发生的正常完成回合',
            value: prefs.summaryEnabled,
            onChanged: (value) =>
                unawaited(controller.savePrefs(prefs.copyWith(summaryEnabled: value))),
          ),
          SettingsTile(
            icon: Icons.timer_outlined,
            title: '长任务阈值',
            subtitle: '运行时长达到阈值，或后台 agent 任务完成',
            value: Text('${prefs.summaryThresholdSeconds} 秒'),
            onTap: () => unawaited(_cycleSummaryThreshold(prefs)),
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        child: Text(
          '换装（P2）、本地语音与语音指挥（P3）、任务摘要与闲聊（P4）、云端实时语音与口型（P5）'
          '将按分期接入；本页保存的配置会被后续阶段直接使用，未接入的能力不会自动触发。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ];
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    int minLines = 1,
    int maxLines = 1,
    bool obscure = false,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
    child: TextField(
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      obscureText: obscure,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    ),
  );
}
