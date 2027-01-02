import 'package:dsh_client/dsh_client.dart' show AgentOption;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// EVA 的 Antigravity 节省模式：新回合发送前按任务复杂度自动匹配思考档位。
/// 只改 reasoning effort，不切模型、不改权限，也不拉起 agy 进程。
enum AntigravityEconomyLevel { low, medium, high }

const _effortOrder = <String>['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];

/// 未知档位返回 -1，调用方据此忽略后端没提供的选项。
int antigravityEffortRank(String? effort) {
  if (effort == null) return -1;
  return _effortOrder.indexOf(effort.trim().toLowerCase());
}

final _complexTask = RegExp(
  r'```|(?:重构|实现|架构|调试|排查|修复|部署|迁移|审查|分析|优化|设计|开发|编写|生成|批量|脚本|项目|测试|编译|报错|错误|堆栈|性能|安全|发布|回滚|refactor|implement|debug|architect|deploy|migrat|review|analy[sz]|optimiz|design|develop|script|project|test|build|bug|error|traceback|exception|stack ?trace)',
  caseSensitive: false,
);

/// 纯本地判断，不发模型调用，提示本身不产生 token 开销。
AntigravityEconomyLevel classifyAntigravityTask(String text, {int images = 0}) {
  final trimmed = text.trim();
  if (images > 0) return AntigravityEconomyLevel.high;
  if (trimmed.isEmpty) return AntigravityEconomyLevel.low;
  if (_complexTask.hasMatch(trimmed) || trimmed.length > 400) {
    return AntigravityEconomyLevel.high;
  }
  if (trimmed.length <= 60) return AntigravityEconomyLevel.low;
  return AntigravityEconomyLevel.medium;
}

/// 优先精确命中目标档；没有时取不高于目标的最高档，再没有取最低可用档。
String? pickAntigravityEffort(List<AgentOption> options, AntigravityEconomyLevel level) {
  final target = switch (level) {
    AntigravityEconomyLevel.low => 'low',
    AntigravityEconomyLevel.medium => 'medium',
    AntigravityEconomyLevel.high => 'high',
  };
  final targetRank = antigravityEffortRank(target);
  AgentOption? exact;
  AgentOption? below;
  AgentOption? lowest;
  for (final option in options) {
    final rank = antigravityEffortRank(option.id);
    if (rank < 0) continue;
    if (option.id.trim().toLowerCase() == target) exact = option;
    if (rank <= targetRank && (below == null || rank > antigravityEffortRank(below.id))) below = option;
    if (lowest == null || rank < antigravityEffortRank(lowest.id)) lowest = option;
  }
  return (exact ?? below ?? lowest)?.id;
}

class AntigravityEconomyState {
  const AntigravityEconomyState({this.enabled = false, this.downgraded = 0, this.loaded = false});

  final bool enabled;

  /// 本地记录的自动降档次数（不是 token 计数）。
  final int downgraded;
  final bool loaded;

  AntigravityEconomyState copyWith({bool? enabled, int? downgraded, bool? loaded}) => AntigravityEconomyState(
    enabled: enabled ?? this.enabled,
    downgraded: downgraded ?? this.downgraded,
    loaded: loaded ?? this.loaded,
  );
}

class AntigravityEconomyController extends Notifier<AntigravityEconomyState> {
  static const _enabledKey = 'eva_agy_economy.enabled';
  static const _downgradedKey = 'eva_agy_economy.downgraded';

  late Future<void> _loaded;

  @override
  AntigravityEconomyState build() {
    _loaded = _load();
    return const AntigravityEconomyState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = AntigravityEconomyState(
        enabled: prefs.getBool(_enabledKey) ?? false,
        downgraded: prefs.getInt(_downgradedKey) ?? 0,
        loaded: true,
      );
    } catch (_) {
      state = const AntigravityEconomyState(loaded: true);
    }
  }

  Future<void> setEnabled(bool value) async {
    await _loaded;
    state = state.copyWith(enabled: value, loaded: true);
    try {
      await (await SharedPreferences.getInstance()).setBool(_enabledKey, value);
    } catch (_) {}
  }

  Future<void> recordDowngrade() async {
    await _loaded;
    final next = state.downgraded + 1;
    state = state.copyWith(downgraded: next);
    try {
      await (await SharedPreferences.getInstance()).setInt(_downgradedKey, next);
    } catch (_) {}
  }
}

final antigravityEconomyProvider = NotifierProvider<AntigravityEconomyController, AntigravityEconomyState>(
  AntigravityEconomyController.new,
);
