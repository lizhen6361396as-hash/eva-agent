"""MuseTalk Provider：视频 + 音频 -> 口型同步视频（面部区域口型修复）。"""

from __future__ import annotations

import shutil
import uuid
from pathlib import Path
from typing import Any

import yaml

from ..config import MuseTalkConfig
from .base import ProviderError, format_args, newest_file, run_process, tail


class _StrictMap(dict):
    """模板缺键时报 ProviderError，方便在任务错误里直接看出配置问题。"""

    def __missing__(self, key: str) -> str:
        raise ProviderError("template_error", f"MuseTalk 配置缺少占位符值：{{{key}}}")


class MuseTalkProvider:
    name = "musetalk"

    def __init__(self, config: MuseTalkConfig):
        self.config = config

    def check(self) -> dict[str, Any]:
        repo = Path(self.config.repo_dir) if self.config.repo_dir else None
        ok = bool(self.config.enabled and repo and repo.exists() and (repo / "scripts").exists())
        return {
            "ok": ok,
            "detail": {
                "enabled": self.config.enabled,
                "repo_dir": str(repo or ""),
                "repo_exists": bool(repo and repo.exists()),
            },
        }

    async def generate(self, video_path: str | Path, audio_path: str | Path, output_file: str | Path) -> Path:
        cfg = self.config
        if not cfg.enabled:
            raise ProviderError("musetalk_disabled", "MuseTalk 未启用")
        repo = Path(cfg.repo_dir) if cfg.repo_dir else None
        if repo is None or not repo.exists():
            raise ProviderError("musetalk_not_configured", "MuseTalk 仓库目录不存在", detail=str(repo or ""))
        video = Path(video_path)
        audio = Path(audio_path)
        for asset in (video, audio):
            if not asset.exists():
                raise ProviderError("asset_missing", f"缺少口型同步输入：{asset}")
        out = Path(output_file)
        out.parent.mkdir(parents=True, exist_ok=True)
        task_dir = out.parent / f".mt_{out.stem}_{uuid.uuid4().hex[:8]}"
        result_dir = task_dir / "results"
        result_dir.mkdir(parents=True, exist_ok=True)
        try:
            template = _StrictMap(
                {
                    "video": str(video.resolve()),
                    "audio": str(audio.resolve()),
                    "repo_dir": str(repo),
                    "task_dir": str(task_dir),
                    "result_dir": str(result_dir),
                    "output": str(out.resolve()),
                }
            )
            try:
                rendered_yaml = cfg.inference_config.format_map(template)
                parsed = yaml.safe_load(rendered_yaml)
            except Exception as exc:  # noqa: BLE001
                raise ProviderError("musetalk_config_invalid", f"MuseTalk inference 配置生成失败：{exc}") from exc
            if not isinstance(parsed, dict) or not parsed:
                raise ProviderError("musetalk_config_invalid", "MuseTalk inference 配置为空")
            inference_config = task_dir / "inference.yaml"
            inference_config.write_text(rendered_yaml, encoding="utf-8")

            values = {
                "inference_config": str(inference_config),
                "result_dir": str(result_dir),
                "video": str(video.resolve()),
                "audio": str(audio.resolve()),
                "repo_dir": str(repo),
                "task_dir": str(task_dir),
                "output": str(out.resolve()),
                "python": cfg.python,
            }
            args = format_args(cfg.command, values)
            result = await run_process([cfg.python, *args], cwd=str(repo), timeout=cfg.timeout_s)
            if result.returncode != 0:
                raise ProviderError(
                    "musetalk_failed",
                    f"MuseTalk 执行失败（rc={result.returncode}）",
                    tail(result.stderr or result.stdout),
                )
            produced = newest_file(result_dir, "*.mp4") or newest_file(task_dir, "*.mp4")
            if produced is None:
                raise ProviderError(
                    "musetalk_output_missing",
                    "MuseTalk 执行完成但没有找到 mp4 输出",
                    tail(result.stdout + result.stderr),
                )
            tmp = out.with_suffix(out.suffix + ".tmp")
            shutil.copyfile(produced, tmp)
            tmp.replace(out)
            return out
        finally:
            shutil.rmtree(task_dir, ignore_errors=True)
