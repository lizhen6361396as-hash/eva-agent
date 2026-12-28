"""测试用替身：不依赖 GPU、不下载模型。"""

from __future__ import annotations

import asyncio
import wave
from pathlib import Path
from typing import Any

from digital_human.providers.base import ProviderError
from digital_human.services.emotion_engine import split_subtitle_chunks
from digital_human.services.video_composer import ComposeResult


def write_wav(path: str | Path, seconds: float = 0.6, rate: int = 8000) -> Path:
    out = Path(path)
    out.parent.mkdir(parents=True, exist_ok=True)
    frames = b"\x00\x00" * int(rate * seconds)
    with wave.open(str(out), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        wav.writeframes(frames)
    return out


class FakeTTS:
    name = "fake-tts"

    def __init__(self, *, delay: float = 0.0, fail_times: int = 0):
        self.delay = delay
        self.fail_times = fail_times
        self.calls: list[dict[str, Any]] = []

    async def synthesize(self, text, output_wav, *, voice_id=None, speed=None) -> Path:
        self.calls.append({"text": text, "voice_id": voice_id, "speed": speed})
        if self.fail_times > 0:
            self.fail_times -= 1
            raise ProviderError("tts_failed", "模拟失败", retryable=True)
        if self.delay:
            await asyncio.sleep(self.delay)
        return write_wav(output_wav, 0.6)

    async def check(self) -> dict[str, Any]:
        return {"ok": True, "detail": "fake"}

    async def release(self) -> None:
        return None


class FakeMuseTalk:
    name = "musetalk"
    enabled = True

    def __init__(self, *, delay: float = 0.0):
        self.delay = delay
        self.calls: list[dict[str, Any]] = []

    async def generate(self, video_path, audio_path, output_file) -> Path:
        self.calls.append({"video": str(video_path), "audio": str(audio_path)})
        if self.delay:
            await asyncio.sleep(self.delay)
        out = Path(output_file)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(Path(video_path).read_bytes())
        return out


class FakeLivePortrait:
    def __init__(self, *, ok: bool = False):
        self.ok = ok
        self.calls: list[dict[str, str]] = []

    def check(self) -> dict[str, Any]:
        return {"ok": self.ok, "detail": {"fake": True}}

    async def generate(self, source_image, driving_video, output_file) -> Path:
        self.calls.append({"source": str(source_image), "driving": str(driving_video)})
        out = Path(output_file)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(b"FAKE-LP-MP4")
        return out


class FakeComposer:
    """纯内存合成器：让 API / 流水线测试不依赖 ffmpeg。"""

    def __init__(self):
        self.calls: list[dict[str, Any]] = []

    def available(self) -> bool:
        return True

    def cues_for(self, text: str, duration_s: float):
        return split_subtitle_chunks(text, duration_s, 18)

    def write_srt(self, cues, path) -> Path:
        srt = Path(path)
        srt.parent.mkdir(parents=True, exist_ok=True)
        srt.write_text("\n".join(cue.text for cue in cues), encoding="utf-8")
        return srt

    async def duration(self, path) -> float:
        return 0.6

    async def compose(self, video, audio, output, *, subtitle_cues=None, burn=None) -> ComposeResult:
        self.calls.append(
            {
                "video": str(video),
                "audio": str(audio),
                "output": str(output),
                "cues": len(subtitle_cues or []),
                "burn": burn,
            }
        )
        out = Path(output)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(b"FAKE-COMPOSED-MP4:" + Path(video).read_bytes())
        subtitle_path = ""
        if subtitle_cues:
            subtitle_path = str(self.write_srt(subtitle_cues, out.with_suffix(".srt")))
        return ComposeResult(
            output_path=out,
            duration_s=0.6,
            subtitle_path=subtitle_path,
            burn_applied=bool(burn),
        )
