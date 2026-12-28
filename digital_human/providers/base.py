"""Provider 公共工具：错误类型、子进程执行、命令模板格式化。"""

from __future__ import annotations

import asyncio
import os
import signal
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence


class ProviderError(Exception):
    """所有 Provider 的统一异常；code 稳定，可被任务错误记录与前端识别。"""

    def __init__(self, code: str, message: str, detail: str = "", *, retryable: bool = False):
        super().__init__(f"{code}: {message}")
        self.code = code
        self.message = message
        self.detail = detail
        self.retryable = retryable


@dataclass
class ProviderResult:
    returncode: int
    stdout: str
    stderr: str


def _kill_tree(proc: asyncio.subprocess.Process) -> None:
    if proc.returncode is not None:
        return
    try:
        os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
    except (ProcessLookupError, PermissionError, OSError):
        try:
            proc.kill()
        except ProcessLookupError:
            pass


async def run_process(
    argv: Sequence[str],
    *,
    cwd: str | None = None,
    timeout: float = 120.0,
    env: Mapping[str, str] | None = None,
) -> ProviderResult:
    """执行外部命令（不经过 shell），超时或取消时杀掉整个进程组。"""
    merged_env = {**os.environ, **env} if env else None
    try:
        proc = await asyncio.create_subprocess_exec(
            *[str(a) for a in argv],
            cwd=str(cwd) if cwd else None,
            env=merged_env,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            start_new_session=True,
        )
    except FileNotFoundError as exc:
        raise ProviderError("command_not_found", f"无法启动命令：{argv[0]}", str(exc)) from exc
    except OSError as exc:
        raise ProviderError("command_failed", f"无法启动命令：{argv[0]}", str(exc)) from exc

    try:
        out, err = await asyncio.wait_for(proc.communicate(), timeout=timeout)
    except asyncio.TimeoutError as exc:
        _kill_tree(proc)
        try:
            await asyncio.wait_for(proc.wait(), timeout=5)
        except asyncio.TimeoutError:
            pass
        raise ProviderError(
            "command_timeout",
            f"命令执行超时（{timeout:g}s）：{Path(str(argv[0])).name}",
            retryable=True,
        ) from exc
    except asyncio.CancelledError:
        _kill_tree(proc)
        try:
            await asyncio.wait_for(proc.wait(), timeout=5)
        except asyncio.TimeoutError:
            pass
        raise
    return ProviderResult(
        returncode=proc.returncode or 0,
        stdout=(out or b"").decode("utf-8", errors="replace"),
        stderr=(err or b"").decode("utf-8", errors="replace"),
    )


class _TemplateMap(dict):
    def __missing__(self, key: str) -> str:
        raise ProviderError("template_error", f"命令模板缺少占位符值：{{{key}}}")


def format_args(template: Sequence[str], values: Mapping[str, Any]) -> list[str]:
    merged = _TemplateMap({k: str(v) for k, v in values.items() if v is not None})
    out: list[str] = []
    for item in template:
        try:
            out.append(str(item).format_map(merged))
        except ProviderError:
            raise
        except (ValueError, IndexError, KeyError) as exc:
            raise ProviderError("template_error", f"命令模板格式错误：{exc}") from exc
    return out


def tail(text: str, limit: int = 1200) -> str:
    text = (text or "").strip()
    return text[-limit:]


def newest_file(directory: Path, pattern: str = "*.mp4", *, not_preexisting: set[Path] | None = None) -> Path | None:
    if not directory.exists():
        return None
    candidates = [p for p in directory.rglob(pattern) if p.is_file() and p.stat().st_size > 0]
    if not_preexisting:
        candidates = [p for p in candidates if p.resolve() not in not_preexisting]
    if not candidates:
        return None
    return max(candidates, key=lambda p: p.stat().st_mtime_ns)
