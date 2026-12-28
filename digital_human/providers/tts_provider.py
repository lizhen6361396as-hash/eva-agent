"""TTS Provider：F5-TTS（command）与 CosyVoice（HTTP / command）。输出统一 WAV。"""

from __future__ import annotations

import asyncio
import base64
import shutil
import uuid
from pathlib import Path
from typing import Any

import httpx

from ..config import CosyVoiceConfig, F5Config, TtsConfig
from .base import ProviderError, format_args, newest_file, run_process, tail


def _valid_wav(path: Path) -> bool:
    try:
        if path.stat().st_size <= 44:
            return False
        head = path.read_bytes()[:16]
        return head[:4] == b"RIFF" and head[8:12] == b"WAVE"
    except OSError:
        return False


class TTSProvider:
    name = "tts"

    def __init__(self, config: TtsConfig):
        self.config = config

    def _check_reference(self) -> str:
        ref = self.config.reference_audio
        if not ref:
            raise ProviderError("tts_reference_missing", "未配置已授权的参考音频 tts.reference_audio")
        path = Path(ref)
        if not path.exists():
            raise ProviderError("tts_reference_missing", f"参考音频不存在：{ref}")
        return str(path.resolve())

    async def synthesize(
        self, text: str, output_wav: str | Path, *, voice_id: str | None = None, speed: float | None = None
    ) -> Path:
        raise NotImplementedError

    async def check(self) -> dict[str, Any]:
        return {"ok": True, "detail": "configured"}

    async def release(self) -> None:
        return None


class _CommandTtsMixin:
    """用官方命令行为一个 TTS 后端生成 WAV。"""

    config: TtsConfig

    async def _synthesize_command(
        self,
        sub: F5Config | CosyVoiceConfig,
        text: str,
        output_wav: str | Path,
        voice_id: str | None,
        speed: float | None,
    ) -> Path:
        cfg = self.config
        if not text.strip():
            raise ProviderError("tts_empty_text", "TTS 文本为空")
        if not sub.command:
            raise ProviderError("tts_not_configured", "TTS command 未配置")
        ref_audio = self._check_reference()  # type: ignore[attr-defined]
        spd = max(0.5, min(2.0, float(cfg.speed if speed is None else speed)))
        out = Path(output_wav)
        out.parent.mkdir(parents=True, exist_ok=True)
        out_dir = out.parent / f".tts_{out.stem}_{uuid.uuid4().hex[:6]}"
        out_dir.mkdir(parents=True, exist_ok=True)
        values = {
            "python": sub.python or "python",
            "text": text,
            "output": str(out.resolve()),
            "output_dir": str(out_dir),
            "output_name": out.name,
            "voice": voice_id or cfg.voice_id,
            "speed": f"{spd:.2f}",
            "ref_audio": ref_audio,
            "ref_text": cfg.reference_text,
            "repo_dir": sub.repo_dir,
        }
        try:
            args = format_args(sub.command, values)
            result = await run_process(
                [sub.python or "python", *args],
                cwd=sub.repo_dir or None,
                timeout=cfg.timeout_s,
            )
            if result.returncode != 0:
                raise ProviderError(
                    "tts_failed",
                    f"TTS 命令失败（rc={result.returncode}）",
                    tail(result.stderr or result.stdout),
                )
            produced: Path | None = out if out.exists() else newest_file(out_dir, "*.wav")
            if produced is None or not _valid_wav(produced):
                raise ProviderError("tts_bad_output", "TTS 没有生成有效的 WAV 文件", tail(result.stdout + result.stderr))
            if produced.resolve() != out.resolve():
                tmp = out.with_suffix(out.suffix + ".tmp")
                shutil.copyfile(produced, tmp)
                tmp.replace(out)
            return out
        finally:
            shutil.rmtree(out_dir, ignore_errors=True)


class F5TTSProvider(TTSProvider, _CommandTtsMixin):
    name = "f5tts"

    async def synthesize(self, text, output_wav, *, voice_id=None, speed=None) -> Path:
        return await self._synthesize_command(self.config.f5ts, text, output_wav, voice_id, speed)

    async def check(self) -> dict[str, Any]:
        ok_ref = bool(self.config.reference_audio) and Path(self.config.reference_audio).exists()
        return {
            "ok": ok_ref and bool(self.config.f5tts.command),
            "detail": {
                "reference_audio": ok_ref,
                "repo_dir_exists": bool(self.config.f5tts.repo_dir) and Path(self.config.f5tts.repo_dir).exists(),
                "command_configured": bool(self.config.f5tts.command),
            },
        }


class CosyVoiceProvider(TTSProvider, _CommandTtsMixin):
    name = "cosyvoice"

    def __init__(self, config: TtsConfig):
        super().__init__(config)
        self._own_client = True

    async def synthesize(self, text, output_wav, *, voice_id=None, speed=None) -> Path:
        sub = self.config.cosyvoice
        if sub.mode.lower() == "command":
            return await self._synthesize_command(sub, text, output_wav, voice_id, speed)
        return await self._synthesize_http(sub, text, output_wav, voice_id, speed)

    async def _synthesize_http(
        self,
        sub: CosyVoiceConfig,
        text: str,
        output_wav: str | Path,
        voice_id: str | None,
        speed: float | None,
    ) -> Path:
        cfg = self.config
        if not text.strip():
            raise ProviderError("tts_empty_text", "TTS 文本为空")
        if not sub.url:
            raise ProviderError("tts_not_configured", "CosyVoice url 未配置")
        ref_audio = self._check_reference()
        spd = max(0.5, min(2.0, float(cfg.speed if speed is None else speed)))
        out = Path(output_wav)
        out.parent.mkdir(parents=True, exist_ok=True)
        values = {
            "text": text,
            "voice": voice_id or cfg.voice_id,
            "speed": f"{spd:.2f}",
            "ref_audio": ref_audio,
            "ref_text": cfg.reference_text,
        }
        try:
            data: dict[str, str] = {}
            for key, template in sub.fields.items():
                data[key] = format_args([template], values)[0]
            files: dict[str, Any] = {}
            for field_name, template in sub.files.items():
                file_path = Path(format_args([template], values)[0])
                if not file_path.exists():
                    raise ProviderError("tts_reference_missing", f"上传文件不存在：{file_path}")
                files[field_name] = (file_path.name, file_path.read_bytes(), "audio/wav")
        except ProviderError:
            raise
        except Exception as exc:  # noqa: BLE001
            raise ProviderError("tts_request_invalid", f"CosyVoice 请求参数错误：{exc}") from exc

        try:
            async with httpx.AsyncClient(timeout=httpx.Timeout(sub.timeout_s or cfg.timeout_s, connect=5.0)) as client:
                resp = await client.post(sub.url, data=data, files=files, headers=sub.headers or None)
        except httpx.TimeoutException as exc:
            raise ProviderError("tts_timeout", "CosyVoice 请求超时", str(exc), retryable=True) from exc
        except httpx.HTTPError as exc:
            raise ProviderError("tts_unreachable", f"无法连接 CosyVoice：{sub.url}", str(exc), retryable=True) from exc
        if resp.status_code >= 400:
            raise ProviderError(
                "tts_http_error",
                f"CosyVoice 返回 {resp.status_code}",
                resp.text[:800],
                retryable=resp.status_code >= 500,
            )

        content_type = (resp.headers.get("content-type") or "").lower()
        audio = resp.content
        if "json" in content_type:
            try:
                payload = resp.json()
            except Exception as exc:  # noqa: BLE001
                raise ProviderError("tts_bad_output", "CosyVoice JSON 响应解析失败", str(exc)) from exc
            if isinstance(payload, dict):
                if isinstance(payload.get("audio"), str):
                    try:
                        audio = base64.b64decode(payload["audio"])
                    except Exception as exc:  # noqa: BLE001
                        raise ProviderError("tts_bad_output", "CosyVoice 返回的 audio base64 无法解码") from exc
                elif isinstance(payload.get("data"), str):
                    try:
                        audio = base64.b64decode(payload["data"])
                    except Exception:  # noqa: BLE001
                        audio = b""
                elif isinstance(payload.get("url"), str):
                    try:
                        async with httpx.AsyncClient(timeout=60) as client:
                            dl = await client.get(payload["url"])
                            dl.raise_for_status()
                            audio = dl.content
                    except Exception as exc:  # noqa: BLE001
                        raise ProviderError("tts_bad_output", "下载 CosyVoice 音频失败", str(exc)) from exc
        tmp = out.with_suffix(out.suffix + ".tmp")
        tmp.write_bytes(audio)
        tmp.replace(out)
        if not _valid_wav(out):
            out.unlink(missing_ok=True)
            raise ProviderError("tts_bad_output", "CosyVoice 没有返回有效的 WAV 音频")
        return out

    async def check(self) -> dict[str, Any]:
        sub = self.config.cosyvoice
        ok_ref = bool(self.config.reference_audio) and Path(self.config.reference_audio).exists()
        if sub.mode.lower() == "command":
            return {"ok": ok_ref and bool(sub.command), "detail": {"reference_audio": ok_ref, "command": bool(sub.command)}}
        ok_http = False
        detail: Any = sub.url
        try:
            async with httpx.AsyncClient(timeout=3.0) as client:
                # 任意 GET 是否可达（服务可能 405，但能连通即可）
                await client.get(sub.url)
                ok_http = True
        except httpx.HTTPError as exc:
            detail = str(exc)
        return {"ok": ok_ref and ok_http, "detail": {"reference_audio": ok_ref, "endpoint": detail}}


def create_tts_provider(config: TtsConfig) -> TTSProvider | None:
    name = (config.provider or "").strip().lower()
    if name in ("", "none", "disabled", "off"):
        return None
    if name in ("f5tts", "f5", "f5-tts"):
        return F5TTSProvider(config)
    if name in ("cosyvoice", "cosy", "cosyvoice2"):
        return CosyVoiceProvider(config)
    raise ValueError(f"未知的 tts.provider：{config.provider}（可选 f5tts / cosyvoice / none）")
