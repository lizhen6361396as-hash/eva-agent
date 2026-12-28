"""数字人任务模型与 Agent 输出协议。"""

from __future__ import annotations

import time
import uuid
from enum import Enum
from typing import Any

from pydantic import BaseModel, ConfigDict, Field


class TaskStatus(str, Enum):
    CREATED = "CREATED"
    GENERATING_TEXT = "GENERATING_TEXT"
    GENERATING_AUDIO = "GENERATING_AUDIO"
    GENERATING_VIDEO = "GENERATING_VIDEO"
    COMPOSING = "COMPOSING"
    COMPLETED = "COMPLETED"
    FAILED = "FAILED"
    CANCELLED = "CANCELLED"


class RenderRequest(BaseModel):
    model_config = ConfigDict(extra="ignore")

    # 已有回答文本。为空且 generate_text=true 时才调用 Ollama。
    text: str | None = None
    generate_text: bool = False
    # 可选：对话历史（无 text 时喂给 Ollama）
    messages: list[dict[str, Any]] | None = None
    # EVA 可原样转交模型输出的表现指令；缺省时由服务端推导/校验
    emotion: str | None = None
    expression: str | None = None
    action: str | None = None
    voice_id: str | None = None
    render_mode: str = "pre_render"
    speed: float | None = None
    use_llm_directive: bool = False
    subtitle: bool | None = None
    session_id: str | None = None
    message_id: str | None = None


class PerformanceDirective(BaseModel):
    """Agent 输出协议（全字段可校验、可回退）。"""

    model_config = ConfigDict(extra="ignore")

    text: str = ""
    emotion: str = "neutral"
    expression: str = "gentle"
    action: str = "speaking"
    voice_id: str = "eva_default"
    render_mode: str = "pre_render"


class SubtitleCue(BaseModel):
    start_s: float
    end_s: float
    text: str


class TaskError(BaseModel):
    code: str
    message: str
    detail: str = ""
    retryable: bool = False


class TaskResult(BaseModel):
    video_path: str = ""
    video_url: str = ""
    audio_path: str = ""
    duration_s: float = 0.0
    subtitles: list[SubtitleCue] = Field(default_factory=list)
    subtitle_path: str = ""
    cache_hit: bool = False
    directive_source: str = "provided"  # provided | heuristic | llm | fallback


class AvatarTask(BaseModel):
    model_config = ConfigDict(extra="ignore")

    task_id: str
    status: TaskStatus = TaskStatus.CREATED
    created_at: float = Field(default_factory=time.time)
    updated_at: float = Field(default_factory=time.time)
    request: RenderRequest = Field(default_factory=RenderRequest)
    directive: PerformanceDirective | None = None
    progress: float = 0.0
    error: TaskError | None = None
    attempts: int = 0
    max_attempts: int = 1
    cancel_requested: bool = False
    result: TaskResult | None = None
    history: list[dict[str, Any]] = Field(default_factory=list)

    def public(self) -> dict[str, Any]:
        """API 统一返回体。"""
        result = self.result
        payload: dict[str, Any] = {
            "task_id": self.task_id,
            "status": self.status.value,
            "progress": round(float(self.progress), 3),
            "video_url": result.video_url if result else None,
            "audio_url": f"/api/avatar/task/{self.task_id}/audio" if result and result.audio_path else None,
            "subtitle_url": f"/api/avatar/task/{self.task_id}/subtitle"
            if result and result.subtitle_path
            else None,
            "duration": round(result.duration_s, 3) if result else None,
            "directive": self.directive.model_dump() if self.directive else None,
            "subtitles": [cue.model_dump() for cue in result.subtitles] if result else [],
            "error": self.error.model_dump() if self.error else None,
            "attempts": self.attempts,
            "max_attempts": self.max_attempts,
            "cancel_requested": self.cancel_requested,
            "cache_hit": bool(result.cache_hit) if result else False,
            "created_at": self.created_at,
            "updated_at": self.updated_at,
        }
        return payload


def new_task_id() -> str:
    return f"eva_{uuid.uuid4().hex[:8]}"
