from digital_human.services.emotion_engine import (
    derive_from_text,
    parse_llm_output,
    protocol_system_prompt,
    speakable_text,
    split_subtitle_chunks,
)


def test_parse_plain_json():
    raw = '{"text":"今天有三件事情需要关注。","emotion":"neutral","expression":"gentle","action":"speaking","voice_id":"eva_default","render_mode":"pre_render"}'
    outcome = parse_llm_output(raw)
    assert outcome.used_json
    assert outcome.directive.text == "今天有三件事情需要关注。"
    assert outcome.directive.emotion == "neutral"
    assert outcome.directive.voice_id == "eva_default"


def test_parse_fenced_json_inside_text():
    raw = '好的，输出如下：\n```json\n{"text":"太棒了！","emotion":"happy","expression":"smile","action":"speaking"}\n```\n'
    outcome = parse_llm_output(raw)
    assert outcome.used_json
    assert outcome.directive.emotion == "happy"
    assert outcome.directive.expression == "smile"


def test_parse_failure_falls_back_to_defaults_but_keeps_text():
    raw = "这只是一段普通回答，没有任何 JSON。"
    outcome = parse_llm_output(raw)
    assert not outcome.used_json
    assert outcome.directive.text == raw
    assert outcome.directive.emotion == "neutral"
    assert outcome.directive.expression == "gentle"
    assert outcome.directive.action == "speaking"
    assert outcome.directive.render_mode == "pre_render"


def test_parse_unknown_emotion_normalized():
    raw = '{"text":"注意！","emotion":"angry","expression":"???","action":"dance","render_mode":"bogus"}'
    outcome = parse_llm_output(raw)
    assert outcome.used_json
    assert outcome.directive.emotion == "neutral"
    assert outcome.directive.expression == "gentle"
    assert outcome.directive.action == "speaking"
    assert outcome.directive.render_mode == "pre_render"


def test_parse_json_without_text_keeps_raw():
    raw = '{"emotion":"happy"}'
    outcome = parse_llm_output(raw)
    assert outcome.directive.text == raw
    assert not outcome.used_json


def test_derive_heuristics():
    assert derive_from_text("太棒了，恭喜！", voice_id="v").emotion == "happy"
    assert derive_from_text("警告：注意安全，这很重要。", voice_id="v").emotion == "serious"
    explicit = derive_from_text("随便", voice_id="v", emotion="happy", expression="smile")
    assert explicit.emotion == "happy" and explicit.expression == "smile"


def test_speakable_text_strips_markdown():
    md = "# 标题\n\n**重点** 看 [链接](https://example.com)\n\n```python\nprint(1)\n```\n- 第一项"
    text = speakable_text(md)
    assert "https://" not in text
    assert "```" not in text
    assert "print(1)" not in text
    assert "重点" in text and "链接" in text
    assert speakable_text("一" * 100, 10) == "一" * 10


def test_subtitle_chunks_cover_duration():
    cues = split_subtitle_chunks("今天有三件事情需要关注。第一件是吃饭，第二件是睡觉，第三件是打明日香。", 3.0, 8)
    assert len(cues) >= 3
    assert cues[0].start_s == 0.0
    assert abs(cues[-1].end_s - 3.0) < 1e-6
    for prev, cur in zip(cues, cues[1:]):
        assert prev.end_s <= cur.start_s + 1e-6


def test_protocol_prompt_lists_all_states():
    prompt = protocol_system_prompt()
    for token in ("emotion", "expression", "action", "voice_id", "render_mode", "speaking", "serious"):
        assert token in prompt
