import 'package:dsh_app/eva/eva_cached_agent_sessions.dart';
import 'package:dsh_app/ui/eva/eva_inbox_tab.dart';
import 'package:dsh_app/ui/eva/eva_inbox_widgets.dart';
import 'package:dsh_app/ui/eva/eva_liquid_glass.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

AgentLiveSession _live({String? model}) =>
    AgentLiveSession(key: 'acp:agy/s1', backendId: 'acp:agy', sessionId: 's1', cwd: '/w', status: 'idle', model: model);

EvaCachedAgentSession _cached(String id, String? model, {String backend = 'acp:agy', DateTime? at}) =>
    EvaCachedAgentSession(
      backendId: backend,
      backendLabel: 'Antigravity',
      session: AgentSessionSummary(id: id, title: 't', cwd: '/w', updatedAt: at, model: model),
    );

SessionSummary _dsh(Map<String, Object?> raw) => SessionSummary(
  sessionId: 'dsh1',
  updatedAt: DateTime(2026),
  running: false,
  blank: false,
  agentAvailable: true,
  raw: raw,
);

Map<String, Object?> _modelSelection(Map<String, Object?> selection, {String kind = 'sequenced'}) => {
  'kind': kind,
  if (kind == 'sequenced') 'asOfSeq': 42,
  'values': {'modelSelection': selection},
};

SessionSummary _dshRow(Map<String, Object?> projections, {Map<String, Object?> extra = const {}}) =>
    SessionSummary.fromJson({
      'sessionId': 'dsh1',
      'updatedAt': 1798280434446,
      'running': false,
      'blank': false,
      'agentAvailable': true,
      ...extra,
      'projections': projections,
    });

void main() {
  group('terminal conversation model icon', () {
    test('follows the final model, including slash-prefixed ids', () {
      String? icon(String raw, {bool dark = false}) => EvaModelBrandIcon.assetForModelName(raw, isDark: dark);

      expect(icon('Gemini 4 Neon'), 'assets/eva/icons/gemini.png');
      expect(icon('Claude Sonnet 4.5'), 'assets/eva/icons/claude.png');
      expect(icon('GPT-5'), 'assets/eva/icons/openai.png');
      expect(icon('gpt-5', dark: true), 'assets/eva/icons/openai_dark.png');
      expect(icon('opencode-go/deepseek-v4.1-flash'), 'assets/eva/icons/deepseek.png');
      expect(icon('/gemini-4-neon'), 'assets/eva/icons/gemini.png');
      expect(icon('acp:agy|gemini-4-neon'), 'assets/eva/icons/gemini.png');
      expect(icon('dsh:opencode-go:claude-sonnet-4'), 'assets/eva/icons/claude.png');
      // 前缀是 provider / agent：不能把前缀里的品牌当成最终模型。
      expect(icon('openai:claude-3'), 'assets/eva/icons/claude.png');
      expect(icon('acp:codex|gemini'), 'assets/eva/icons/gemini.png');
      expect(evaInboxIconKind('  Gemini 4 Neon '), 'Gemini 4 Neon');
      expect(evaInboxIconKind(null), '');
    });

    test('unknown models never borrow relay or agent icons', () {
      expect(EvaModelBrandIcon.assetForModelName('opencode-go/nova', isDark: false), isNull);
      expect(EvaModelBrandIcon.assetForModelName('acp:agy', isDark: false), isNull);
      expect(EvaModelBrandIcon.assetForModelName('openai:unknown', isDark: false), isNull);
      expect(EvaModelBrandIcon.assetForModelName('acp:codex|unknown-model', isDark: false), isNull);
      expect(EvaModelBrandIcon.assetForModelName('openai:', isDark: false), isNull);
      expect(EvaModelBrandIcon.assetForModelName('', isDark: false), isNull);
      expect(EvaModelBrandIcon.assetForModelName('llama-3', isDark: false), isNull);
      // 非终端入口（agent 选择页等）的品牌图标规则保持不变。
      expect(EvaModelBrandIcon.assetForKind('acp:agy', isDark: false), 'assets/eva/icons/antigravity.png');
    });
  });

  group('terminal conversation model fallbacks', () {
    test('DSH sessions without a model stay empty (no DeepSeek default)', () {
      expect(evaDshSessionModel(_dsh(const {})), '');
      expect(evaDshSessionModel(_dsh(const {'model': '  '})), '');
      expect(evaDshSessionModel(_dsh(const {'modelId': 'glm-4.6'})), 'glm-4.6');
    });

    test('DSH session/list rows carry the model only in projections, and pick the right brand', () {
      // 真实 session/list 行没有顶层 model 字段；模型在
      // projections.values.modelSelection.lastUsed（provider 与 model 分开）。
      final deepseek = _dshRow(_modelSelection({
        'lastUsed': {'provider': 'opencode-go', 'model': 'deepseek-v4.1-flash'},
        'next': {'provider': 'opencode-go', 'model': 'deepseek-v4.1-flash'},
      }));
      expect(deepseek.raw.containsKey('model'), isFalse);
      expect(evaDshSessionModel(deepseek), 'deepseek-v4.1-flash');
      expect(
        EvaModelBrandIcon.assetForModelName(evaDshSessionModel(deepseek), isDark: false),
        'assets/eva/icons/deepseek.png',
      );

      final gpt = _dshRow(_modelSelection({
        'lastUsed': {'provider': 'cnmoai-gpt', 'model': 'gpt-6.3-astra'},
        'next': {'provider': 'cnmoai-gpt', 'model': 'gpt-6.3-astra'},
      }));
      expect(evaDshSessionModel(gpt), 'gpt-6.3-astra');
      expect(
        EvaModelBrandIcon.assetForModelName(evaDshSessionModel(gpt), isDark: false),
        'assets/eva/icons/openai.png',
      );
      expect(
        EvaModelBrandIcon.assetForModelName(evaDshSessionModel(gpt), isDark: true),
        'assets/eva/icons/openai_dark.png',
      );
    });

    test('DSH model source prefers the model actually used over the pending next one', () {
      final used = _dshRow(_modelSelection({
        'lastUsed': {'provider': 'opencode-go', 'model': 'deepseek-v4.1-flash'},
        'next': {'provider': 'cnmoai-gpt', 'model': 'gpt-6.3-astra'},
      }));
      expect(evaDshSessionModel(used), 'deepseek-v4.1-flash');

      // 还没发出过请求时 lastUsed 为空，用用户已选的 next。
      final pending = _dshRow(_modelSelection({
        'lastUsed': null,
        'next': {'provider': 'cnmoai-gpt', 'model': 'gpt-6.3-astra'},
      }));
      expect(evaDshSessionModel(pending), 'gpt-6.3-astra');

      // provider 缺失的残块按无效处理，不拿半个选择顶替。
      final broken = _dshRow(_modelSelection({
        'lastUsed': {'model': 'gpt-6.3-astra'},
        'next': {'provider': 'opencode-go', 'model': 'deepseek-v4.1-flash'},
      }));
      expect(evaDshSessionModel(broken), 'deepseek-v4.1-flash');
    });

    test('DSH cached projection blocks and raw fallback still resolve', () {
      final cached = _dshRow(
        _modelSelection(
          {'lastUsed': {'provider': 'opencode-go', 'model': 'deepseek-v4.1-flash'}},
          kind: 'cached',
        ),
      );
      expect(evaDshSessionModel(cached), 'deepseek-v4.1-flash');

      final legacy = _dshRow(
        {'kind': 'sequenced', 'asOfSeq': 3, 'values': <String, Object?>{}},
        extra: {'modelId': 'claude-sonnet-4'},
      );
      expect(evaDshSessionModel(legacy), 'claude-sonnet-4');

      final none = _dshRow({'kind': 'sequenced', 'asOfSeq': 1, 'values': <String, Object?>{}});
      expect(evaDshSessionModel(none), '');
      expect(EvaModelBrandIcon.assetForModelName(evaDshSessionModel(none), isDark: false), isNull);
    });

    test('live agent without a model uses only the same session cache', () {
      expect(evaLiveAgentModel(_live(model: 'Gemini 4 Neon'), const []), 'Gemini 4 Neon');
      expect(
        evaLiveAgentModel(_live(), [
          _cached('s1', 'claude-sonnet-4'),
          _cached('s2', 'gpt-5', at: DateTime(2026, 1, 2)),
        ]),
        'claude-sonnet-4',
      );
      // 不同 session 即使同 backend 也可能是别的模型，不能顶替。
      expect(
        evaLiveAgentModel(_live(), [
          _cached('old', 'gpt-5', at: DateTime(2026, 1, 1)),
          _cached('new', 'gemini-4-neon', at: DateTime(2026, 1, 2)),
        ]),
        isNull,
      );
      expect(evaLiveAgentModel(_live(), [_cached('s1', 'gpt-5', backend: 'acp:claude')]), isNull);
      expect(evaLiveAgentModel(_live(), const []), isNull);
    });
  });
}
