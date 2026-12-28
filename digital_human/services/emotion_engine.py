"""Agent 表现协议：提示词、JSON 解析校验与安全回退、字幕分句。"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from typing import Any

from ..models.avatar_task import PerformanceDirective, SubtitleCue

# 表现状态（spec）：idle / listening / thinking / speaking / happy / serious
EMOTIONS = ("neutral", "idle", "listening", "thinking", "speaking", "happy", "serious")
EXPRESSIONS = ("neutral", "gentle", "smile", "serious")
ACTIONS = ("idle", "speaking", "listening", "thinking")
RENDER_MODES = ("pre_render", "preview")

_EMOTION_ALIASES = {
    "neutral": "neutral",
    "中性": "neutral",
    "平静": "neutral",
    "calm": "neutral",
    "idle": "idle",
    "待机": "idle",
    "listening": "listening",
    "倾听": "listening",
    "thinking": "thinking",
    "思考": "thinking",
    "speaking": "speaking",
    "说话": "speaking",
    "happy": "happy",
    "joy": "happy",
    "开心": "happy",
    "高兴": "happy",
    "serious": "serious",
    "严肃": "serious",
}
_EXPRESSION_ALIASES = {
    "neutral": "neutral",
    "平静": "neutral",
    "gentle": "gentle",
    "温柔": "gentle",
    "smile": "smile",
    "微笑": "smile",
    "happy": "smile",
    "serious": "serious",
    "严肃": "serious",
}
_ACTION_ALIASES = {
    "idle": "idle",
    "待机": "idle",
    "speaking": "speaking",
    "说话": "speaking",
    "listening": "listening",
    "倾听": "listening",
    "thinking": "thinking",
    "思考": "thinking",
}


def normalize_emotion(value: Any, default: str = "neutral") -> str:
    key = str(value or "").strip().lower()
    return _EMOTION_ALIASES.get(key, default)


def normalize_expression(value: Any, default: str = "gentle") -> str:
    key = str(value or "").strip().lower()
    return _EXPRESSION_ALIASES.get(key, default)


def normalize_action(value: Any, default: str = "speaking") -> str:
    key = str(value or "").strip().lower()
    return _ACTION_ALIASES.get(key, default)


def normalize_render_mode(value: Any, default: str = "pre_render") -> str:
    key = str(value or "").strip().lower()
    return key if key in RENDER_MODES else default


def protocol_system_prompt() -> str:
    """给 MiniMax H3 等对话模型的协议提示词：只输出一个 JSON 对象。"""
    return (
        "你是 EVA 的数字人表现控制器。请在正常回答之外，把回答与表现指令合并输出为**一个** JSON 对象，不要输出任何额外文字或代码块标记。\n"
        "字段：\n"
        '  "text": 要朗读的完整中文回答（不要包含 Markdown 代码围栏）；\n'
        '  "emotion": idle | listening | thinking | speaking | happy | serious 之一；\n'
        '  "expression": neutral | gentle | smile | serious 之一；\n'
        '  "action": idle | speaking | listening | thinking 之一；\n'
        '  "voice_id": 声音 id，默认 "eva_default"；\n'
        '  "render_mode": "pre_render" | "preview"，默认 "pre_render"。\n'
        "只允许输出合法 JSON，不要注释、不要尾逗号。"
    )


@dataclass
class ParseOutcome:
    directive: PerformanceDirective
    used_json: bool
    error: str = ""


def _extract_json_object(raw: str) -> dict[str, Any] | None:
    text = raw.strip()
    if not text:
        return None
    # 1) 整段就是 JSON
    try:
        value = json.loads(text)
        if isinstance(value, dict):
            return value
    except Exception:  # noqa: BLE001
        pass
    # 2) fenced code block
    for match in re.finditer(r"```(?:json)?\s*(.*?)```", text, re.DOTALL | re.IGNORECASE):
        try:
            value = json.loads(match.group(1).strip())
            if isinstance(value, dict):
                return value
        except Exception:  # noqa: BLE001
            continue
    # 3) 扫描第一个可解码的 {...}
    decoder = json.JSONDecoder()
    for idx, ch in enumerate(text):
        if ch != "{":
            continue
        try:
            value, _ = decoder.raw_decode(text[idx:])
        except Exception:  # noqa: BLE001
            continue
        if isinstance(value, dict):
            return value
    return None


def parse_llm_output(
    raw: str,
    *,
    default_voice_id: str = "eva_default",
    default_render_mode: str = "pre_render",
    default_emotion: str = "neutral",
    default_expression: str = "gentle",
    default_action: str = "speaking",
) -> ParseOutcome:
    """解析模型输出。解析失败时保留原文作为 text，表现参数使用默认值。"""
    raw = (raw or "").strip()
    fallback_text = raw
    data = _extract_json_object(raw)
    if data is None:
        directive = PerformanceDirective(
            text=fallback_text,
            emotion=normalize_emotion(default_emotion, "neutral"),
            expression=normalize_expression(default_expression, "gentle"),
            action=normalize_action(default_action, "speaking"),
            voice_id=default_voice_id or "eva_default",
            render_mode=normalize_render_mode(default_render_mode),
        )
        return ParseOutcome(directive=directive, used_json=False, error="no_json_object")

    text_value = data.get("text")
    text = str(text_value).strip() if isinstance(text_value, (str, int, float)) else ""
    text_ok = bool(text)
    if not text:
        text = fallback_text
    voice = data.get("voice_id")
    directive = PerformanceDirective(
        text=text,
        emotion=normalize_emotion(data.get("emotion"), normalize_emotion(default_emotion, "neutral")),
        expression=normalize_expression(data.get("expression"), normalize_expression(default_expression, "gentle")),
        action=normalize_action(data.get("action"), normalize_action(default_action, "speaking")),
        voice_id=str(voice).strip() if isinstance(voice, str) and voice.strip() else (default_voice_id or "eva_default"),
        render_mode=normalize_render_mode(data.get("render_mode"), normalize_render_mode(default_render_mode)),
    )
    return ParseOutcome(directive=directive, used_json=text_ok, error="" if text_ok else "missing_text")


def derive_from_text(
    text: str,
    *,
    voice_id: str,
    render_mode: str = "pre_render",
    emotion: str | None = None,
    expression: str | None = None,
    action: str | None = None,
) -> PerformanceDirective:
    """不额外调用大模型时的本地启发式表现参数。"""
    body = (text or "").strip()
    if emotion is not None:
        emo = normalize_emotion(emotion)
    elif re.search(r"(哈哈|太棒|开心|高兴|恭喜|🎉|😊)", body):
        emo = "happy"
    elif re.search(r"(警告|注意|严重|危险|必须|重要|严肃)", body):
        emo = "serious"
    else:
        emo = "neutral"
    if expression is not None:
        expr = normalize_expression(expression)
    elif emo == "happy":
        expr = "smile"
    elif emo == "serious":
        expr = "serious"
    else:
        expr = "gentle"
    act = normalize_action(action, "speaking")
    return PerformanceDirective(
        text=body,
        emotion=emo,
        expression=expr,
        action=act,
        voice_id=voice_id or "eva_default",
        render_mode=normalize_render_mode(render_mode),
    )


def speakable_text(text: str, max_chars: int = 0) -> str:
    """Markdown -> 适合朗读的纯文本。"""
    t = text or ""
    t = re.sub(r"```.*?```", " ", t, flags=re.DOTALL)
    t = re.sub(r"!\[([^\]]*)\]\([^)]*\)", r"\1", t)
    t = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", t)
    t = re.sub(r"<[^>]+>", " ", t)
    t = re.sub(r"^\s{0,3}#{1,6}\s*", "", t, flags=re.MULTILINE)
    t = re.sub(r"^\s{0,3}>\s?", "", t, flags=re.MULTILINE)
    t = re.sub(r"^\s{0,3}([-*+]|\d+\.)\s+", "", t, flags=re.MULTILINE)
    t = t.replace("`", "").replace("**", "").replace("__", "").replace("~~", "")
    t = re.sub(r"\s+", " ", t).strip()
    if max_chars and max_chars > 0 and len(t) > max_chars:
        cut = t[:max_chars]
        # 尽量在句末截断
        for sep in ("。", "！", "？", "；", ".", "!", "?"):
            pos = cut.rfind(sep)
            if pos >= max_chars // 2:
                return cut[: pos + 1]
        return cut
    return t


def split_subtitle_chunks(text: str, duration_s: float, max_chars: int = 18) -> list[SubtitleCue]:
    """按字数和标点把朗读文本拆成字幕分段，时间轴按字符占比分配。"""
    body = re.sub(r"\s+", " ", (text or "").strip())
    if not body:
        return []
    max_chars = max(6, int(max_chars or 18))
    sentences = re.findall(r"[^。！？!?；;\n]+[。！？!?；;]?", body)
    chunks: list[str] = []
    for sentence in sentences:
        sentence = sentence.strip()
        while len(sentence) > max_chars:
            chunks.append(sentence[:max_chars])
            sentence = sentence[max_chars:]
        if sentence:
            chunks.append(sentence)
    chunks = [c for c in chunks if c.strip()]
    if not chunks:
        return []
    total = sum(max(1, len(c)) for c in chunks)
    dur = duration_s if duration_s and duration_s > 0 else max(1.5, len(body) / 4.5)
    cues: list[SubtitleCue] = []
    cursor = 0.0
    for idx, chunk in enumerate(chunks):
        weight = max(1, len(chunk))
        end = cursor + dur * weight / total
        if idx == len(chunks) - 1:
            end = dur
        cues.append(SubtitleCue(start_s=round(cursor, 3), end_s=round(max(end, cursor + 0.05), 3), text=chunk))
        cursor = end
    return cues
