"""FFmpeg 合成：视频 + 音频、字幕、编码、分辨率调整，输出 MP4。"""

from __future__ import annotations

import asyncio
import shutil
import wave
from dataclasses import dataclass
from pathlib import Path

from ..config import VideoConfig
from ..models.avatar_task import SubtitleCue
from ..providers.base import ProviderError, run_process, tail
from .emotion_engine import split_subtitle_chunks


def _srt_time(seconds: float) -> str:
    ms = int(round(max(0.0, seconds) * 1000))
    hours, rem = divmod(ms, 3600_000)
    minutes, rem = divmod(rem, 60_000)
    secs, millis = divmod(rem, 1000)
    return f"{hours:02d}:{minutes:02d}:{secs:02d},{millis:03d}"


def build_srt(cues: list[SubtitleCue]) -> str:
    lines: list[str] = []
    for index, cue in enumerate(cues, start=1):
        lines.append(str(index))
        lines.append(f"{_srt_time(cue.start_s)} --> {_srt_time(cue.end_s)}")
        lines.append(cue.text)
        lines.append("")
    return "\n".join(lines)


def _filter_path_escape(path: str) -> str:
    return (
        path.replace("\\", "\\\\")
        .replace(":", "\\:")
        .replace("'", "\\'")
        .replace(",", "\\,")
        .replace("[", "\\[")
        .replace("]", "\\]")
    )


@dataclass
class ComposeResult:
    output_path: Path
    duration_s: float
    subtitle_path: str = ""
    burn_applied: bool = False


class VideoComposer:
    def __init__(self, config: VideoConfig):
        self.config = config

    def available(self) -> bool:
        return bool(shutil.which(self.config.ffmpeg) or Path(self.config.ffmpeg).exists())

    def ffprobe_available(self) -> bool:
        return bool(shutil.which(self.config.ffprobe) or Path(self.config.ffprobe).exists())

    def cues_for(self, text: str, duration_s: float) -> list[SubtitleCue]:
        return split_subtitle_chunks(text, duration_s, self.config.subtitles.max_chars_per_line)

    def write_srt(self, cues: list[SubtitleCue], path: str | Path) -> Path:
        srt = Path(path)
        srt.parent.mkdir(parents=True, exist_ok=True)
        srt.write_text(build_srt(cues), encoding="utf-8")
        return srt

    def build_compose_command(
        self,
        video: str | Path,
        audio: str | Path,
        output: str | Path,
        *,
        subtitle_path: str | Path | None = None,
        burn_subtitles: bool = False,
    ) -> list[str]:
        cfg = self.config
        args: list[str] = [
            cfg.ffmpeg,
            "-hide_banner",
            "-loglevel",
            "error",
            "-y",
            "-i",
            str(video),
            "-i",
            str(audio),
        ]
        filters: list[str] = []
        if cfg.width > 0 and cfg.height > 0:
            filters.append(f"scale={cfg.width}:{cfg.height}:force_original_aspect_ratio=decrease")
            filters.append(f"pad={cfg.width}:{cfg.height}:(ow-iw)/2:(oh-ih)/2:color=black")
        elif cfg.width > 0:
            filters.append(f"scale={cfg.width}:-2")
        elif cfg.height > 0:
            filters.append(f"scale=-2:{cfg.height}")
        if burn_subtitles and subtitle_path:
            filters.append(f"subtitles='{_filter_path_escape(str(Path(subtitle_path).resolve()))}'")
        if filters:
            args += ["-vf", ",".join(filters)]
        if cfg.fps > 0:
            args += ["-r", str(cfg.fps)]
        args += [
            "-map",
            "0:v:0",
            "-map",
            "1:a:0",
            "-c:v",
            "libx264",
            "-preset",
            cfg.preset,
            "-crf",
            str(cfg.crf),
            "-pix_fmt",
            "yuv420p",
            "-c:a",
            "aac",
            "-b:a",
            cfg.audio_bitrate,
            "-ar",
            str(cfg.audio_sample_rate),
            "-shortest",
            "-movflags",
            "+faststart",
            str(output),
        ]
        return args

    async def duration(self, path: str | Path) -> float:
        target = Path(path)
        if not target.exists():
            return 0.0
        if self.ffprobe_available():
            try:
                result = await run_process(
                    [
                        self.config.ffprobe,
                        "-v",
                        "error",
                        "-show_entries",
                        "format=duration",
                        "-of",
                        "default=nw=1:nk=1",
                        str(target),
                    ],
                    timeout=30.0,
                )
                if result.returncode == 0:
                    value = result.stdout.strip().splitlines()[-1] if result.stdout.strip() else ""
                    return float(value)
            except (ProviderError, ValueError, IndexError):
                pass
        if target.suffix.lower() == ".wav":
            try:
                with wave.open(str(target), "rb") as wav:
                    frames = wav.getnframes()
                    rate = wav.getframerate() or 1
                    return frames / rate
            except Exception:  # noqa: BLE001
                return 0.0
        return 0.0

    async def compose(
        self,
        video: str | Path,
        audio: str | Path,
        output: str | Path,
        *,
        subtitle_cues: list[SubtitleCue] | None = None,
        burn: bool | None = None,
    ) -> ComposeResult:
        cfg = self.config
        out = Path(output)
        out.parent.mkdir(parents=True, exist_ok=True)
        subtitle_path = ""
        use_burn = bool(cfg.subtitles.burn if burn is None else burn)
        if subtitle_cues:
            srt = self.write_srt(subtitle_cues, out.with_suffix(".srt"))
            subtitle_path = str(srt)
        tmp = out.with_name(out.stem + ".tmp" + out.suffix)
        cmd = self.build_compose_command(
            video, audio, tmp, subtitle_path=subtitle_path or None, burn_subtitles=use_burn and bool(subtitle_path)
        )
        result = await run_process(cmd, timeout=cfg.timeout_s)
        burn_applied = use_burn and bool(subtitle_path)
        if result.returncode != 0 and use_burn and subtitle_path:
            # 系统 ffmpeg 缺 libass 时退化为不烧录字幕，仍保留 .srt 与分段 cues
            cmd = self.build_compose_command(video, audio, tmp, subtitle_path=None, burn_subtitles=False)
            result = await run_process(cmd, timeout=cfg.timeout_s)
            burn_applied = False
        if result.returncode != 0:
            raise ProviderError(
                "ffmpeg_failed",
                f"FFmpeg 合成失败（rc={result.returncode}）",
                tail(result.stderr or result.stdout),
            )
        if not tmp.is_file() or tmp.stat().st_size <= 0:
            raise ProviderError("ffmpeg_bad_output", "FFmpeg 没有生成有效的 MP4 文件")
        tmp.replace(out)
        duration = await self.duration(out)
        if duration <= 0:
            duration = await self.duration(audio)
        return ComposeResult(
            output_path=out,
            duration_s=round(duration, 3),
            subtitle_path=subtitle_path,
            burn_applied=burn_applied,
        )

    async def make_idle_loop(self, source: str | Path, output: str | Path) -> Path:
        """把一段待机动作裁剪/重编码成标准 MP4（保留原长，供前端循环播放）。"""
        out = Path(output)
        out.parent.mkdir(parents=True, exist_ok=True)
        tmp = out.with_name(out.stem + ".tmp" + out.suffix)
        cfg = self.config
        args = [cfg.ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-i", str(source), "-an"]
        filters: list[str] = []
        if cfg.width > 0 and cfg.height > 0:
            filters.append(f"scale={cfg.width}:{cfg.height}:force_original_aspect_ratio=decrease")
            filters.append(f"pad={cfg.width}:{cfg.height}:(ow-iw)/2:(oh-ih)/2:color=black")
        if filters:
            args += ["-vf", ",".join(filters)]
        if cfg.fps > 0:
            args += ["-r", str(cfg.fps)]
        args += [
            "-c:v",
            "libx264",
            "-preset",
            cfg.preset,
            "-crf",
            str(cfg.crf),
            "-pix_fmt",
            "yuv420p",
            "-movflags",
            "+faststart",
            str(tmp),
        ]
        result = await run_process(args, timeout=cfg.timeout_s)
        if result.returncode != 0 or not tmp.is_file():
            raise ProviderError("ffmpeg_failed", "FFmpeg 待机视频编码失败", tail(result.stderr))
        tmp.replace(out)
        return out
