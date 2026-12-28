import asyncio
import shutil
import subprocess
from pathlib import Path

import pytest

from digital_human.config import VideoConfig
from digital_human.models.avatar_task import SubtitleCue
from digital_human.services.emotion_engine import split_subtitle_chunks
from digital_human.services.video_composer import VideoComposer, build_srt


def test_build_srt_format():
    srt = build_srt([SubtitleCue(start_s=0, end_s=1.5, text="你好"), SubtitleCue(start_s=1.5, end_s=3.0, text="世界")])
    assert "1\n00:00:00,000 --> 00:00:01,500\n你好" in srt
    assert "2\n00:00:01,500 --> 00:00:03,000\n世界" in srt


def test_compose_command_resolution_and_subtitles(tmp_path: Path):
    cfg = VideoConfig(width=720, height=1280, fps=25, crf=18)
    composer = VideoComposer(cfg)
    cmd = composer.build_compose_command(
        tmp_path / "v.mp4", tmp_path / "a.wav", tmp_path / "o.mp4", subtitle_path=tmp_path / "o.srt", burn_subtitles=True
    )
    joined = " ".join(cmd)
    assert "scale=720:1280:force_original_aspect_ratio=decrease" in joined
    assert "pad=720:1280" in joined
    assert "subtitles=" in joined
    assert "-c:v libx264" in joined and "-c:a aac" in joined and "-shortest" in joined
    assert cmd[-1].endswith("o.mp4")


@pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="需要本机 ffmpeg")
def test_real_ffmpeg_compose_with_audio_and_subtitles(tmp_path: Path):
    src = tmp_path / "src.mp4"
    wav = tmp_path / "voice.wav"
    subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=c=navy:s=320x240:d=1", "-pix_fmt", "yuv420p", str(src)],
        check=True,
    )
    subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-ar", "24000", str(wav)],
        check=True,
    )
    composer = VideoComposer(VideoConfig(width=240, height=320, crf=28, preset="ultrafast"))
    cues = split_subtitle_chunks("今天有三件事情需要关注。", 1.0, 12)

    async def run():
        result = await composer.compose(src, wav, tmp_path / "final.mp4", subtitle_cues=cues, burn=True)
        assert result.output_path.is_file() and result.output_path.stat().st_size > 0
        assert 0.5 <= result.duration_s <= 1.6
        assert Path(result.subtitle_path).is_file()
        probe = await composer.duration(result.output_path)
        assert 0.5 <= probe <= 1.6

    asyncio.run(run())
