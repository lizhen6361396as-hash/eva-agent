"""LivePortrait Provider：用官方仓库命令行生成自然动作 / 待机视频。"""

from __future__ import annotations

import shutil
import uuid
from pathlib import Path
from typing import Any

from ..config import LivePortraitConfig
from .base import ProviderError, format_args, newest_file, run_process, tail


class LivePortraitProvider:
    name = "liveportrait"

    def __init__(self, config: LivePortraitConfig):
        self.config = config

    def check(self) -> dict[str, Any]:
        repo = Path(self.config.repo_dir) if self.config.repo_dir else None
        script = repo / self.config.script if repo else None
        ok = bool(self.config.enabled and repo and repo.exists() and script and script.exists())
        return {
            "ok": ok,
            "detail": {
                "enabled": self.config.enabled,
                "repo_dir": str(repo or ""),
                "repo_exists": bool(repo and repo.exists()),
                "script_exists": bool(script and script.exists()),
            },
        }

    async def generate(self, source_image: str | Path, driving_video: str | Path, output_file: str | Path) -> Path:
        cfg = self.config
        if not cfg.enabled:
            raise ProviderError("liveportrait_disabled", "LivePortrait 未启用")
        repo = Path(cfg.repo_dir) if cfg.repo_dir else None
        script = repo / cfg.script if repo else None
        if repo is None or not repo.exists() or script is None or not script.exists():
            raise ProviderError(
                "liveportrait_not_configured",
                "LivePortrait 仓库或入口脚本不存在",
                detail=str(script or ""),
            )
        src = Path(source_image)
        drv = Path(driving_video)
        for asset in (src, drv):
            if not asset.exists():
                raise ProviderError("asset_missing", f"缺少人物素材：{asset}")
        out = Path(output_file)
        out.parent.mkdir(parents=True, exist_ok=True)
        stage = out.parent / f".lp_{out.stem}_{uuid.uuid4().hex[:8]}"
        stage.mkdir(parents=True, exist_ok=True)
        values = {
            "script": str(script),
            "source": str(src.resolve()),
            "driving": str(drv.resolve()),
            "output_dir": str(stage),
            "repo_dir": str(repo),
            "python": cfg.python,
        }
        try:
            args = format_args(cfg.command, values)
            result = await run_process([cfg.python, *args], cwd=str(repo), timeout=cfg.timeout_s)
            if result.returncode != 0:
                raise ProviderError(
                    "liveportrait_failed",
                    f"LivePortrait 执行失败（rc={result.returncode}）",
                    tail(result.stderr or result.stdout),
                )
            produced = newest_file(stage, "*.mp4")
            if produced is None:
                raise ProviderError(
                    "liveportrait_output_missing",
                    "LivePortrait 执行完成但没有找到 mp4 输出",
                    tail(result.stdout + result.stderr),
                )
            tmp = out.with_suffix(out.suffix + ".tmp")
            shutil.copyfile(produced, tmp)
            tmp.replace(out)
            return out
        finally:
            shutil.rmtree(stage, ignore_errors=True)
