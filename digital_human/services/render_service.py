"""渲染流水线：文本协议 -> TTS -> 基础视频 -> MuseTalk -> FFmpeg -> MP4。"""

from __future__ import annotations

import asyncio
import dataclasses
import json
import logging
import shutil
import time
from pathlib import Path
from typing import Any, Awaitable, Callable

from ..config import AvatarConfig
from ..models.avatar_task import PerformanceDirective, RenderRequest, TaskResult, TaskStatus
from ..providers.base import ProviderError
from .cache_service import CacheService
from .emotion_engine import (
    derive_from_text,
    normalize_action,
    normalize_emotion,
    normalize_expression,
    normalize_render_mode,
    parse_llm_output,
    protocol_system_prompt,
    speakable_text,
)
from .video_composer import VideoComposer

log = logging.getLogger("digital_human.render")

UpdateFn = Callable[..., Awaitable[None]]
CheckCancel = Callable[[], None]


class TaskCancelled(Exception):
    """任务被取消（由 controller 的 cancel 标志触发）。"""


def _cfg_json(obj: Any) -> str:
    return json.dumps(dataclasses.asdict(obj), ensure_ascii=False, sort_keys=True, default=str)


class RenderService:
    def __init__(
        self,
        config: AvatarConfig,
        *,
        ollama: Any = None,
        comfyui: Any = None,
        tts: Any = None,
        liveportrait: Any = None,
        musetalk: Any = None,
        composer: VideoComposer | None = None,
        cache: CacheService | None = None,
    ):
        self.config = config
        self.ollama = ollama
        self.comfyui = comfyui
        self.tts = tts
        self.liveportrait = liveportrait
        self.musetalk = musetalk
        self.composer = composer or VideoComposer(config.video)
        self.cache = cache or CacheService(config.cache.dir, config.cache.max_bytes, config.cache.enabled)

    # ------------------------------------------------------------------ 文本协议
    async def _resolve_directive(
        self, request: RenderRequest, *, update: UpdateFn, check_cancel: CheckCancel
    ) -> tuple[PerformanceDirective, str]:
        cfg = self.config
        default_voice = request.voice_id or cfg.tts.voice_id or "eva_default"
        default_mode = normalize_render_mode(request.render_mode)
        await update(status=TaskStatus.GENERATING_TEXT, progress=0.05)
        check_cancel()

        raw_text = (request.text or "").strip()
        if raw_text:
            base = derive_from_text(
                raw_text,
                voice_id=default_voice,
                render_mode=default_mode,
                emotion=request.emotion,
                expression=request.expression,
                action=request.action,
            )
            if request.use_llm_directive and self.ollama is not None:
                try:
                    raw = await self.ollama.chat(
                        [
                            {"role": "system", "content": protocol_system_prompt()},
                            {
                                "role": "user",
                                "content": "请只为下面这段回答补充表现指令；text 字段必须原样保留这段回答：\n" + raw_text,
                            },
                        ],
                        format="json",
                    )
                    check_cancel()
                    outcome = parse_llm_output(
                        raw,
                        default_voice_id=default_voice,
                        default_render_mode=default_mode,
                        default_emotion=request.emotion or "neutral",
                        default_expression=request.expression or "gentle",
                        default_action=request.action or "speaking",
                    )
                    if outcome.used_json:
                        directive = outcome.directive
                        directive.text = raw_text  # EVA 已经确定的回答原文不被改写
                        if request.emotion:
                            directive.emotion = normalize_emotion(request.emotion)
                        if request.expression:
                            directive.expression = normalize_expression(request.expression)
                        if request.action:
                            directive.action = normalize_action(request.action)
                        directive.voice_id = default_voice
                        directive.render_mode = default_mode
                        return directive, "llm"
                except ProviderError as exc:
                    log.warning("表现指令 LLM 调用失败，使用本地启发式：%s", exc)
            return base, "heuristic"

        if not (request.generate_text or request.messages):
            raise ProviderError(
                "text_required",
                "render 请求缺少 text；如需服务端生成回答，请设置 generate_text=true 并提供 messages",
            )
        if self.ollama is None:
            raise ProviderError("ollama_not_configured", "未配置 Ollama，无法生成回答文本")
        messages: list[dict[str, Any]] = [{"role": "system", "content": protocol_system_prompt()}]
        if request.messages:
            for item in request.messages:
                if isinstance(item, dict) and item.get("role") in {"system", "user", "assistant"}:
                    messages.append({"role": item["role"], "content": str(item.get("content", ""))})
        else:
            messages.append({"role": "user", "content": "你好，请简单介绍一下你自己。"})
        raw = await self.ollama.chat(messages, format="json")
        check_cancel()
        outcome = parse_llm_output(
            raw,
            default_voice_id=default_voice,
            default_render_mode=default_mode,
            default_emotion=request.emotion or "neutral",
            default_expression=request.expression or "gentle",
            default_action=request.action or "speaking",
        )
        directive = outcome.directive
        if request.emotion:
            directive.emotion = normalize_emotion(request.emotion)
        if request.expression:
            directive.expression = normalize_expression(request.expression)
        if request.action:
            directive.action = normalize_action(request.action)
        directive.voice_id = default_voice
        directive.render_mode = default_mode
        if not directive.text.strip():
            raise ProviderError("empty_reply", "模型没有返回可朗读的文本")
        return directive, ("llm" if outcome.used_json else "fallback")

    # ------------------------------------------------------------------ 素材
    def _assets_fingerprint(self) -> list[str]:
        a = self.config.assets
        paths = [
            a.lipsync_video,
            a.base_video,
            a.portrait_image,
            a.driving_video,
            str(self.config.assets_dir / "base_video.mp4"),
            str(self.config.assets_dir / "idle.mp4"),
        ]
        return [CacheService.file_fingerprint(p) for p in paths]

    def _existing_asset(self, configured: str, default_in_assets_dir: str = "") -> Path | None:
        for candidate in (configured, default_in_assets_dir):
            if candidate and Path(candidate).is_file():
                return Path(candidate)
        return None

    async def _generate_liveportrait(
        self, *, source: str, driving: str, target: Path, kind: str, check_cancel: CheckCancel
    ) -> Path:
        if self.liveportrait is None:
            raise ProviderError("liveportrait_not_configured", "未配置 LivePortrait Provider")
        check = self.liveportrait.check()
        if not check.get("ok"):
            raise ProviderError(
                "base_video_unavailable",
                "没有可用的基础视频：请配置 assets.lipsync_video / assets.base_video，"
                "或部署 LivePortrait 并配置 assets.portrait_image 与 assets.driving_video",
                detail=json.dumps(check, ensure_ascii=False),
            )
        if not source or not Path(source).is_file():
            raise ProviderError("asset_missing", f"缺少人物母版图片：{source}")
        if not driving or not Path(driving).is_file():
            raise ProviderError("asset_missing", f"缺少驱动参考视频：{driving}")
        cfg = self.config
        key = self.cache.key(
            "liveportrait-v1",
            kind,
            CacheService.file_fingerprint(source),
            CacheService.file_fingerprint(driving),
            cfg.liveportrait.repo_dir,
            cfg.liveportrait.script,
            cfg.liveportrait.command,
        )
        cached = self.cache.get("video", key, ".mp4")
        target.parent.mkdir(parents=True, exist_ok=True)
        if cached is not None:
            tmp = target.with_suffix(target.suffix + ".tmp")
            shutil.copyfile(cached, tmp)
            tmp.replace(target)
            return target
        check_cancel()
        await self.liveportrait.generate(source, driving, target)
        self.cache.put_file("video", key, ".mp4", target)
        return target

    async def _ensure_base_video(self, check_cancel: CheckCancel) -> Path:
        a = self.config.assets
        existing = self._existing_asset(a.lipsync_video, "") or self._existing_asset(
            a.base_video, ""
        ) or self._existing_asset(str(self.config.assets_dir / "base_video.mp4"), "")
        if existing is not None:
            return existing
        return await self._generate_liveportrait(
            source=a.portrait_image,
            driving=a.driving_video,
            target=self.config.assets_dir / "base_video.mp4",
            kind="base",
            check_cancel=check_cancel,
        )

    async def ensure_idle_video(self, *, strict: bool = False) -> Path | None:
        """待机视频：已有配置文件直接用；否则用 LivePortrait 生成并 FFmpeg 编码。"""
        cfg = self.config
        a = cfg.assets
        existing = self._existing_asset(a.idle_video, str(cfg.assets_dir / "idle.mp4"))
        if existing is not None:
            return existing
        target = cfg.assets_dir / "idle.mp4"
        try:
            raw = await self._generate_liveportrait(
                source=a.portrait_image,
                driving=a.driving_video,
                target=cfg.assets_dir / "idle_raw.mp4",
                kind="idle",
                check_cancel=lambda: None,
            )
            if self.composer.available():
                await self.composer.make_idle_loop(raw, target)
            else:
                shutil.copyfile(raw, target)
            return target
        except Exception as exc:  # noqa: BLE001
            if strict:
                raise
            log.warning("待机视频不可用：%s", exc)
            return None

    async def generate_portrait(self, params: dict[str, Any] | None = None) -> Path:
        if self.comfyui is None:
            raise ProviderError("comfyui_not_configured", "未配置 ComfyUI Provider")
        params = params or {}
        target = self.config.assets_dir / f"portrait_{int(time.time())}.png"
        return await self.comfyui.generate_image(
            target,
            prompt=params.get("prompt"),
            negative=params.get("negative"),
            overrides=params.get("overrides"),
            tokens=params.get("tokens"),
        )

    # ------------------------------------------------------------------ 主流程
    async def render(
        self,
        task_id: str,
        request: RenderRequest,
        *,
        update: UpdateFn,
        check_cancel: CheckCancel,
    ) -> TaskResult:
        cfg = self.config
        work = cfg.work_dir / task_id
        work.mkdir(parents=True, exist_ok=True)

        directive, directive_source = await self._resolve_directive(request, update=update, check_cancel=check_cancel)
        await update(directive=directive)
        check_cancel()

        # 阶段开始前把 ComfyUI 的显存让出来（如果开启了统一管理）
        if cfg.gpu.release_between_stages and self.comfyui is not None and cfg.comfyui.release_after:
            await self.comfyui.release()

        speech = speakable_text(directive.text, cfg.tts.max_chars)
        if not speech:
            speech = (directive.text or "").strip()
        if not speech:
            raise ProviderError("empty_speech_text", "可朗读文本为空")

        speed = max(0.5, min(2.0, float(request.speed if request.speed is not None else cfg.tts.speed)))
        voice = directive.voice_id or cfg.tts.voice_id or "eva_default"
        tts_fp = CacheService.file_fingerprint(cfg.tts.reference_audio)
        subtitles_enabled = cfg.video.subtitles.enabled if request.subtitle is None else bool(request.subtitle)
        sub_enabled_key = bool(subtitles_enabled)

        final_key = self.cache.key(
            "final-v1",
            speech,
            voice,
            f"{speed:.2f}",
            cfg.tts.provider,
            tts_fp,
            cfg.tts.reference_text,
            self._assets_fingerprint(),
            _cfg_json(cfg.musetalk),
            _cfg_json(cfg.video),
            sub_enabled_key,
        )
        cached_final = self.cache.get("final", final_key, ".mp4")
        if cached_final is not None:
            final_copy = work / "final.mp4"
            shutil.copyfile(cached_final, final_copy)
            duration = await self.composer.duration(final_copy)
            cues = (
                self.composer.cues_for(speech, duration) if subtitles_enabled and duration > 0 else []
            )
            subtitle_path = ""
            if cues:
                subtitle_path = str(self.composer.write_srt(cues, work / "final.srt"))
            log.info("任务 %s 命中最终缓存", task_id)
            return TaskResult(
                video_path=str(final_copy),
                duration_s=duration,
                subtitles=cues,
                subtitle_path=subtitle_path,
                cache_hit=True,
                directive_source=directive_source,
            )

        # --- TTS ---
        await update(status=TaskStatus.GENERATING_AUDIO, progress=0.2)
        check_cancel()
        if self.tts is None:
            raise ProviderError("tts_not_configured", "尚未配置 TTS：请把 tts.provider 设为 f5tts 或 cosyvoice")
        audio_path = work / "speech.wav"
        audio_key = self.cache.key(
            "tts-v1", self.tts.name, voice, f"{speed:.2f}", tts_fp, cfg.tts.reference_text, speech
        )
        cached_audio = self.cache.get("audio", audio_key, ".wav")
        if cached_audio is not None:
            shutil.copyfile(cached_audio, audio_path)
        else:
            await self.tts.synthesize(speech, audio_path, voice_id=voice, speed=speed)
            if not audio_path.is_file() or audio_path.stat().st_size <= 44:
                raise ProviderError("tts_bad_output", "TTS 没有生成有效的 WAV 文件")
            self.cache.put_file("audio", audio_key, ".wav", audio_path)
        check_cancel()

        # --- 基础视频 + 口型同步 ---
        await update(status=TaskStatus.GENERATING_VIDEO, progress=0.4)
        check_cancel()
        base_video = await self._ensure_base_video(check_cancel)
        if self.musetalk is None or not cfg.musetalk.enabled:
            raise ProviderError("musetalk_not_configured", "尚未接入 MuseTalk（口型同步）")
        lipsync_key = self.cache.key(
            "lipsync-v1",
            CacheService.file_fingerprint(base_video),
            audio_key,
            _cfg_json(cfg.musetalk),
        )
        lipsync_path = work / "lipsync.mp4"
        cached_video = self.cache.get("video", lipsync_key, ".mp4")
        if cached_video is not None:
            shutil.copyfile(cached_video, lipsync_path)
        else:
            await self.musetalk.generate(base_video, audio_path, lipsync_path)
            if not lipsync_path.is_file() or lipsync_path.stat().st_size <= 0:
                raise ProviderError("musetalk_bad_output", "MuseTalk 没有生成有效的口型视频")
            self.cache.put_file("video", lipsync_key, ".mp4", lipsync_path)
        check_cancel()

        # --- 合成 ---
        await update(status=TaskStatus.COMPOSING, progress=0.85)
        check_cancel()
        if self.composer is None or not self.composer.available():
            raise ProviderError("ffmpeg_not_configured", "未找到 ffmpeg：请安装 ffmpeg 或配置 video.ffmpeg")
        audio_duration = await self.composer.duration(audio_path)
        cues = self.composer.cues_for(speech, audio_duration) if subtitles_enabled else []
        final_path = work / "final.mp4"
        compose_result = await self.composer.compose(
            lipsync_path,
            audio_path,
            final_path,
            subtitle_cues=cues or None,
            burn=bool(cfg.video.subtitles.burn and subtitles_enabled and cues),
        )
        if not final_path.is_file() or final_path.stat().st_size <= 0:
            raise ProviderError("ffmpeg_bad_output", "合成后的 MP4 不存在或为空")
        self.cache.put_file("final", final_key, ".mp4", final_path)
        duration = compose_result.duration_s or audio_duration
        if cues and duration > 0:
            # 以成片时长为准重算字幕时间轴，写入最终 srt
            cues = self.composer.cues_for(speech, duration)
            compose_result.subtitle_path = str(self.composer.write_srt(cues, work / "final.srt"))
        return TaskResult(
            video_path=str(final_path),
            audio_path=str(audio_path),
            duration_s=duration,
            subtitles=cues,
            subtitle_path=compose_result.subtitle_path,
            cache_hit=False,
            directive_source=directive_source,
        )
