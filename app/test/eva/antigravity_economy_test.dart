import 'package:dsh_app/eva/antigravity_economy.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<AgentOption> options(List<String> ids) => [
    for (final id in ids) AgentOption(id: id, label: id),
  ];

  test('短消息与问候归为低档', () {
    expect(classifyAntigravityTask('你好'), AntigravityEconomyLevel.low);
    expect(classifyAntigravityTask('继续'), AntigravityEconomyLevel.low);
    expect(classifyAntigravityTask('  '), AntigravityEconomyLevel.low);
  });

  test('无复杂词的较长文本归为中档', () {
    expect(classifyAntigravityTask('帮我看看 ${'补充说明' * 20}'), AntigravityEconomyLevel.medium);
  });

  test('复杂任务、代码块与图片归为高档', () {
    expect(classifyAntigravityTask('帮我重构这个模块并修复报错'), AntigravityEconomyLevel.high);
    expect(classifyAntigravityTask('```dart\nmain() {}\n```'), AntigravityEconomyLevel.high);
    expect(classifyAntigravityTask('看看这个', images: 1), AntigravityEconomyLevel.high);
  });

  test('精确命中目标档位', () {
    expect(pickAntigravityEffort(options(['low', 'medium', 'high']), AntigravityEconomyLevel.medium), 'medium');
    expect(pickAntigravityEffort(options(['low', 'medium', 'high']), AntigravityEconomyLevel.high), 'high');
  });

  test('缺档时取不高于目标的最高档，再没有取最低可用档', () {
    expect(pickAntigravityEffort(options(['none', 'medium', 'high']), AntigravityEconomyLevel.low), 'none');
    expect(pickAntigravityEffort(options(['high', 'xhigh']), AntigravityEconomyLevel.low), 'high');
    expect(pickAntigravityEffort(options(['medium', 'high']), AntigravityEconomyLevel.medium), 'medium');
    expect(pickAntigravityEffort(const [], AntigravityEconomyLevel.low), isNull);
    expect(pickAntigravityEffort(options(['']), AntigravityEconomyLevel.low), isNull);
  });

  test('档位排序与降档方向', () {
    expect(antigravityEffortRank('low') < antigravityEffortRank('high'), isTrue);
    expect(antigravityEffortRank('MAX'), 6);
    expect(antigravityEffortRank(null), -1);
    expect(antigravityEffortRank('unknown'), -1);
  });
}
