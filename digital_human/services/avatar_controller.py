"""任务控制器：创建、排队、取消、重试、素材列表与端口查询。"""

from __future__ import annotations

import asyncio
import logging
import shutil
import time
import traceback
from pathlib import Path
from typing import Any

from ..config import AvatarConfig
from ..models.avatar_task import AvatarTask, RenderRequest, TaskError, TaskResult, TaskStatus, new_task_id
from ..providers.base import ProviderError
from .gpu_queue import GpuQueue
from .render_service import RenderService, TaskCancelled
from .task_store import TaskStore

log = logging.getLogger("digital_human.controller")

ASSET_ROLES = ("idle", "portrait", "driving", "lipsync", "base", "voice")


class AvatarController:
    def __init__(
        self,
        config: AvatarConfig,
        *,
        store: TaskStore,
        queue: GpuQueue,
        render_service: RenderService,
    ):
        self.config = config
        self.store = store
        self.queue = queue
        self.render_service = render_service
        self._jobs: dict[str, asyncio.Task[Any]] = {}
        self._cancel_flags: set[str] = set()
        self._shutting_down = False

    # ------------------------------------------------------------------ 生命周期
    async def startup(self) -> None:
        for d in (
            self.config.data_dir,
            self.config.media_dir,
            self.config.tasks_dir,
            self.config.work_dir,
            self.config.assets_dir,
        ):
            Path(d).mkdir(parents=True, exist_ok=True)
        self.render_service.cache.prune()

    async def shutdown(self) -> None:
        self._shutting_down = True
        jobs = list(self._jobs.values())
        for job in jobs:
            job.cancel()
        if jobs:
            await asyncio.gather(*jobs, return_exceptions=True)
        for provider in (
            self.render_service.ollama,
            self.render_service.comfyui,
        ):
            close = getattr(provider, "close", None)
            if close is not None:
                try:
                    await close()
                except Exception:  # noqa: BLE001
                    pass

    # ------------------------------------------------------------------ 任务
    async def create_task(self, request: RenderRequest) -> AvatarTask:
        task = AvatarTask(
            task_id=new_task_id(),
            request=request,
            max_attempts=max(1, int(self.config.queue.max_attempts)),
        )
        await self.store.create(task)
        self._schedule(task.task_id)
        return task

    async def preview(self, request: RenderRequest) -> AvatarTask:
        preview_request = request.model_copy(update={"render_mode": "preview"})
        if not (preview_request.text or "").strip() and not preview_request.generate_text:
            preview_request = preview_request.model_copy(
                update={"text": "你好，我是 EVA。这是一段数字人预览。", "generate_text": False}
            )
        return await self.create_task(preview_request)

    def _schedule(self, task_id: str) -> None:
        if self._shutting_down:
            return
        job = asyncio.create_task(self._execute(task_id))
        self._jobs[task_id] = job

        def _cleanup(finished: asyncio.Task[Any]) -> None:
            if self._jobs.get(task_id) is finished:
                self._jobs.pop(task_id, None)

        job.add_done_callback(_cleanup)

    async def get_task(self, task_id: str) -> AvatarTask | None:
        return await self.store.get(task_id)

    async def list_recent(self, limit: int = 20) -> list[dict[str, Any]]:
        return await self.store.list_recent(limit)

    async def cancel_task(self, task_id: str) -> AvatarTask | None:
        task = await self.store.get(task_id)
        if task is None:
            return None
        if task.status in (TaskStatus.COMPLETED, TaskStatus.FAILED, TaskStatus.CANCELLED):
            return task
        self._cancel_flags.add(task_id)
        await self.store.update(task_id, cancel_requested=True)
        job = self._jobs.get(task_id)
        if job is not None and not job.done():
            job.cancel()
        else:
            await self.store.update(task_id, status=TaskStatus.CANCELLED)
            self._cancel_flags.discard(task_id)
        return await self.store.get(task_id)

    async def retry_task(self, task_id: str) -> AvatarTask | None:
        task = await self.store.get(task_id)
        if task is None:
            return None
        if task.status not in (TaskStatus.FAILED, TaskStatus.CANCELLED):
            raise ProviderError(
                "task_not_retryable", f"只有 FAILED / CANCELLED 任务可以重试（当前 {task.status.value}）"
            )
        if task_id in self._jobs:
            raise ProviderError("task_running", "任务仍在执行中")
        self._cancel_flags.discard(task_id)
        await self.store.update(
            task_id,
            status=TaskStatus.CREATED,
            error=None,
            progress=0.0,
            result=None,
            cancel_requested=False,
            directive=None,
            attempts=0,
            history=[],
        )
        self._schedule(task_id)
        return await self.store.get(task_id)

    async def _execute(self, task_id: str) -> None:
        task = await self.store.get(task_id)
        if task is None:
            return
        request = task.request
        max_attempts = max(1, int(task.max_attempts or self.config.queue.max_attempts))
        timeout_s = float(self.config.queue.task_timeout_s)

        async def update(**fields: Any) -> None:
            await self.store.update(task_id, **fields)

        def check_cancel() -> None:
            if task_id in self._cancel_flags:
                raise TaskCancelled()

        for attempt in range(1, max_attempts + 1):
            if task_id in self._cancel_flags:
                await self._mark_cancelled(task_id)
                return
            await self.store.update(task_id, attempts=attempt, error=None)
            try:
                result: TaskResult = await asyncio.wait_for(
                    self.queue.run(
                        lambda: self.render_service.render(
                            task_id, request, update=update, check_cancel=check_cancel
                        )
                    ),
                    timeout=timeout_s,
                )
            except (TaskCancelled, asyncio.CancelledError):
                await self._mark_cancelled(task_id)
                return
            except asyncio.TimeoutError:
                error = TaskError(
                    code="task_timeout",
                    message=f"任务超时（{timeout_s:g}s）",
                    detail="",
                    retryable=True,
                )
            except ProviderError as exc:
                error = TaskError(
                    code=exc.code, message=exc.message, detail=exc.detail[:2000], retryable=exc.retryable
                )
            except Exception as exc:  # noqa: BLE001
                error = TaskError(
                    code="internal_error",
                    message=f"{type(exc).__name__}: {exc}",
                    detail=traceback.format_exc()[-1800:],
                    retryable=False,
                )
            else:
                await self._publish(task_id, result)
                return

            await self._record_attempt(task_id, attempt, error)
            if error.retryable and attempt < max_attempts:
                log.warning("任务 %s 第 %d 次失败（%s），准备重试", task_id, attempt, error.code)
                try:
                    await asyncio.sleep(max(0.0, float(self.config.queue.retry_backoff_s)))
                except asyncio.CancelledError:
                    await self._mark_cancelled(task_id)
                    return
                continue
            await self.store.update(task_id, status=TaskStatus.FAILED, error=error)
            return
        await self.store.update(
            task_id,
            status=TaskStatus.FAILED,
            error=TaskError(code="retries_exhausted", message="重试次数已用尽"),
        )

    async def _publish(self, task_id: str, result: TaskResult) -> None:
        source = Path(result.video_path)
        target = self.config.media_dir / f"{task_id}.mp4"
        target.parent.mkdir(parents=True, exist_ok=True)
        if source.is_file():
            tmp = target.with_suffix(".mp4.tmp")
            shutil.copyfile(source, tmp)
            tmp.replace(target)
        result.video_path = str(target)
        result.video_url = f"/media/{task_id}.mp4"
        self._cancel_flags.discard(task_id)
        await self.store.update(
            task_id,
            status=TaskStatus.COMPLETED,
            progress=1.0,
            error=None,
            result=result,
        )

    async def _mark_cancelled(self, task_id: str) -> None:
        self._cancel_flags.discard(task_id)
        await self.store.update(task_id, status=TaskStatus.CANCELLED, error=None)

    async def _record_attempt(self, task_id: str, attempt: int, error: TaskError) -> None:
        task = await self.store.get(task_id)
        history = list(task.history) if task else []
        history.append(
            {
                "attempt": attempt,
                "time": time.time(),
                "code": error.code,
                "message": error.message,
                "retryable": error.retryable,
            }
        )
        await self.store.update(task_id, history=history[-20:])

    # ------------------------------------------------------------------ 资产
    def role_path(self, role: str) -> Path | None:
        a = self.config.assets
        defaults = {
            "idle": self.config.assets_dir / "idle.mp4",
            "base": self.config.assets_dir / "base_video.mp4",
        }
        configured = {
            "idle": a.idle_video,
            "portrait": a.portrait_image,
            "driving": a.driving_video,
            "lipsync": a.lipsync_video,
            "base": a.base_video,
            "voice": self.config.tts.reference_audio,
        }
        for candidate in (configured.get(role, ""), str(defaults.get(role, ""))):
            if candidate and Path(candidate).is_file():
                return Path(candidate)
        return None

    async def list_assets(self) -> list[dict[str, Any]]:
        entries: list[dict[str, Any]] = []
        for role in ASSET_ROLES:
            path = self.role_path(role)
            if path is None:
                continue
            st = path.stat()
            kind = "image" if path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"} else (
                "audio" if path.suffix.lower() in {".wav", ".mp3"} else "video"
            )
            entries.append(
                {
                    "id": f"{role}:{path.name}",
                    "role": role,
                    "kind": kind,
                    "name": path.name,
                    "url": f"/api/avatar/asset/{role}",
                    "size_bytes": st.st_size,
                    "mtime": st.st_mtime,
                }
            )
        assets_dir = self.config.assets_dir
        if assets_dir.is_dir():
            for path in sorted(assets_dir.iterdir()):
                if not path.is_file():
                    continue
                if path.suffix.lower() not in {".mp4", ".png", ".jpg", ".jpeg", ".webp", ".wav"}:
                    continue
                st = path.stat()
                kind = (
                    "image"
                    if path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}
                    else ("audio" if path.suffix.lower() == ".wav" else "video")
                )
                entries.append(
                    {
                        "id": f"library:{path.name}",
                        "role": "library",
                        "kind": kind,
                        "name": path.name,
                        "url": f"/api/avatar/asset/library:{path.name}",
                        "size_bytes": st.st_size,
                        "mtime": st.st_mtime,
                    }
                )
        return entries

    def resolve_asset_file(self, name: str) -> Path | None:
        if name in ASSET_ROLES:
            return self.role_path(name)
        if name.startswith("library:"):
            name = name[len("library:") :]
        assets_dir = self.config.assets_dir.resolve()
        candidate = (assets_dir / name).resolve()
        if not str(candidate).startswith(str(assets_dir) + "/") and candidate != assets_dir:
            return None
        return candidate if candidate.is_file() else None

    async def ensure_idle(self) -> Path:
        return await self.queue.run(lambda: self._ensure_idle_strict())

    async def _ensure_idle_strict(self) -> Path:
        path = await self.render_service.ensure_idle_video(strict=True)
        if path is None:
            raise ProviderError("idle_generation_failed", "待机视频生成失败")
        return path

    async def generate_portrait(self, params: dict[str, Any] | None = None) -> Path:
        return await self.queue.run(lambda: self.render_service.generate_portrait(params))
