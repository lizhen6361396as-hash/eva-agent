"""任务持久化：每个任务一个 JSON 文件，原子写入。"""

from __future__ import annotations

import asyncio
import json
import re
import time
from pathlib import Path
from typing import Any

from ..models.avatar_task import AvatarTask

_ID_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,64}$")


class TaskStore:
    def __init__(self, directory: str | Path):
        self.directory = Path(directory)
        self.directory.mkdir(parents=True, exist_ok=True)
        self._memory: dict[str, AvatarTask] = {}
        self._lock = asyncio.Lock()

    def _path(self, task_id: str) -> Path:
        if not _ID_PATTERN.match(task_id):
            raise ValueError("invalid task id")
        return self.directory / f"{task_id}.json"

    async def save(self, task: AvatarTask) -> AvatarTask:
        task.updated_at = time.time()
        async with self._lock:
            self._write(task)
            self._memory[task.task_id] = task
        return task

    def _write(self, task: AvatarTask) -> None:
        path = self._path(task.task_id)
        tmp = path.with_suffix(".json.tmp")
        tmp.write_text(task.model_dump_json(), encoding="utf-8")
        tmp.replace(path)

    async def create(self, task: AvatarTask) -> AvatarTask:
        async with self._lock:
            self._write(task)
            self._memory[task.task_id] = task
        return task

    async def get(self, task_id: str) -> AvatarTask | None:
        if not _ID_PATTERN.match(task_id or ""):
            return None
        async with self._lock:
            task = self._memory.get(task_id)
            if task is not None:
                return task
            path = self._path(task_id)
            if not path.is_file():
                return None
            try:
                task = AvatarTask.model_validate_json(path.read_text(encoding="utf-8"))
            except Exception:  # noqa: BLE001
                return None
            self._memory[task_id] = task
            return task

    async def update(self, task_id: str, **fields: Any) -> AvatarTask:
        async with self._lock:
            task = self._memory.get(task_id)
            if task is None:
                path = self._path(task_id)
                task = AvatarTask.model_validate_json(path.read_text(encoding="utf-8"))
                self._memory[task_id] = task
            for name, value in fields.items():
                setattr(task, name, value)
            task.updated_at = time.time()
            self._write(task)
            return task

    async def list_recent(self, limit: int = 20) -> list[dict[str, Any]]:
        paths = sorted(self.directory.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)[:limit]
        out: list[dict[str, Any]] = []
        for path in paths:
            try:
                task = AvatarTask.model_validate_json(path.read_text(encoding="utf-8"))
            except Exception:  # noqa: BLE001
                continue
            out.append(task.public())
        return out
