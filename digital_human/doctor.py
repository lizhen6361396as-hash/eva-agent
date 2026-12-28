"""第一阶段环境体检：nvidia-smi / Ollama / ComfyUI / 本地仓库 / 素材 / FFmpeg。

用法（GPU 主机仓库根目录）：python -m digital_human.doctor [--config path]
"""

from __future__ import annotations

import argparse
import asyncio
import json
import shutil
from pathlib import Path
from typing import Any

from .config import AvatarConfig, load_config
from .providers.base import run_process, tail
from .providers.comfyui_provider import ComfyUIProvider
from .providers.liveportrait_provider import LivePortraitProvider
from .providers.musetalk_provider import MuseTalkProvider
from .providers.ollama_provider import OllamaProvider
from .providers.tts_provider import create_tts_provider
from .services.video_composer import VideoComposer


async def _check_gpu() -> dict[str, Any]:
    if not shutil.which("nvidia-smi"):
        return {"ok": False, "detail": "nvidia-smi 不存在（可能不是 NVIDIA 主机）"}
    try:
        res = await run_process(
            [
                "nvidia-smi",
                "--query-gpu=name,memory.total,memory.free",
                "--format=csv,noheader,nounits",
            ],
            timeout=15.0,
        )
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "detail": str(exc)}
    if res.returncode != 0:
        return {"ok": False, "detail": tail(res.stderr or res.stdout)}
    rows = []
    for line in res.stdout.strip().splitlines():
        parts = [p.strip() for p in line.split(",")]
        if len(parts) >= 3:
            rows.append({"name": parts[0], "total_mb": parts[1], "free_mb": parts[2]})
    return {"ok": bool(rows), "detail": rows}


async def run_checks(config: AvatarConfig) -> dict[str, Any]:
    report: dict[str, Any] = {}
    report["gpu"] = await _check_gpu()

    ffmpeg_path = shutil.which(config.video.ffmpeg) or (config.video.ffmpeg if Path(config.video.ffmpeg).exists() else None)
    ffmpeg_version = ""
    if ffmpeg_path:
        try:
            res = await run_process([config.video.ffmpeg, "-version"], timeout=10.0)
            ffmpeg_version = (res.stdout.splitlines() or [""])[0]
        except Exception:  # noqa: BLE001
            pass
    report["ffmpeg"] = {
        "ok": bool(ffmpeg_path),
        "detail": {"path": ffmpeg_path, "version": ffmpeg_version, "composer_available": VideoComposer(config.video).available()},
    }

    ollama = OllamaProvider(config.ollama)
    try:
        tags = await ollama.list_models()
        resolved = ""
        resolve_error = ""
        try:
            resolved = await ollama.resolve_model()
        except Exception as exc:  # noqa: BLE001
            resolve_error = str(exc)
        report["ollama"] = {
            "ok": True,
            "detail": {"base_url": config.ollama.base_url, "models": tags, "resolved_model": resolved, "resolve_error": resolve_error},
        }
    except Exception as exc:  # noqa: BLE001
        report["ollama"] = {"ok": False, "detail": str(exc)}
    finally:
        await ollama.close()

    comfyui = ComfyUIProvider(config.comfyui)
    try:
        check = await comfyui.check()
        workflow_ok = False
        workflow_detail = ""
        try:
            workflow = comfyui.load_workflow()
            workflow_ok = True
            workflow_detail = f"{len(workflow)} nodes"
        except Exception as exc:  # noqa: BLE001
            workflow_detail = str(exc)
        report["comfyui"] = {
            "ok": bool(check.get("ok")),
            "detail": {
                "check": check,
                "workflow_file": config.comfyui.workflow_file,
                "workflow_ok": workflow_ok,
                "workflow_detail": workflow_detail,
                "base_url": config.comfyui.base_url,
            },
        }
    finally:
        await comfyui.close()

    tts = create_tts_provider(config.tts)
    tts_check: dict[str, Any] | None = None
    if tts is not None:
        try:
            tts_check = await tts.check()
        except Exception as exc:  # noqa: BLE001
            tts_check = {"ok": False, "detail": str(exc)}
    report["tts"] = {
        "ok": bool(tts_check and tts_check.get("ok")),
        "detail": {"provider": config.tts.provider, "check": tts_check},
    }
    report["liveportrait"] = LivePortraitProvider(config.liveportrait).check()
    report["musetalk"] = MuseTalkProvider(config.musetalk).check()

    assets: dict[str, bool] = {}
    for name in ("portrait_image", "driving_video", "lipsync_video", "base_video", "idle_video"):
        value = getattr(config.assets, name)
        assets[name] = bool(value) and Path(value).is_file()
    assets["voice_reference"] = bool(config.tts.reference_audio) and Path(config.tts.reference_audio).is_file()
    report["assets"] = {"ok": any(assets.values()), "detail": assets}
    report["paths"] = {
        "data_dir": str(config.data_dir),
        "media_dir": str(config.media_dir),
        "cache_dir": config.cache.dir,
        "assets_dir": str(config.assets_dir),
    }
    return report


def _print_summary(report: dict[str, Any]) -> None:
    print("\n=== EVA Digital Human 环境体检 ===")
    for key in ("gpu", "ffmpeg", "ollama", "comfyui", "tts", "liveportrait", "musetalk", "assets"):
        item = report.get(key, {})
        mark = "OK  " if item.get("ok") else "FAIL"
        print(f"[{mark}] {key}: {json.dumps(item.get('detail'), ensure_ascii=False)}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="EVA 数字人环境体检")
    parser.add_argument("--config", default=None)
    parser.add_argument("--json", action="store_true", help="只输出 JSON")
    args = parser.parse_args(argv)
    cfg = load_config(args.config)
    report = asyncio.run(run_checks(cfg))
    print(json.dumps(report, ensure_ascii=False, indent=2))
    if not args.json:
        _print_summary(report)
    critical_ok = report["ollama"]["ok"] and report["comfyui"]["ok"] and report["ffmpeg"]["ok"]
    return 0 if critical_ok else 1


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
