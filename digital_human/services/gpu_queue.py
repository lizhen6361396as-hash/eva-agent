"""GPU 任务队列：4070 显存有限，默认所有重型任务串行执行。"""

from __future__ import annotations

import asyncio
from typing import Any, Awaitable, Callable, TypeVar

T = TypeVar("T")


class GpuQueue:
    def __init__(self, concurrency: int = 1):
        self.concurrency = max(1, int(concurrency or 1))
        self._sem = asyncio.Semaphore(self.concurrency)
        self._active = 0
        self._waiting = 0

    @property
    def stats(self) -> dict[str, int]:
        return {"concurrency": self.concurrency, "active": self._active, "waiting": self._waiting}

    async def run(self, job: Callable[[], Awaitable[T]]) -> T:
        self._waiting += 1
        waiting_counted = True
        acquired = False
        try:
            await self._sem.acquire()
            acquired = True
            self._waiting -= 1
            waiting_counted = False
            self._active += 1
            try:
                return await job()
            finally:
                self._active -= 1
        finally:
            if waiting_counted:
                self._waiting -= 1
            if acquired:
                self._sem.release()

    async def run_sync(self, fn: Callable[[], T]) -> T:
        return await self.run(lambda: asyncio.to_thread(fn))

    async def shutdown(self) -> None:
        # 等待运行中的任务自然结束（调用方在关闭前已取消任务）。
        for _ in range(self.concurrency):
            await self._sem.acquire()
        for _ in range(self.concurrency):
            self._sem.release()

    def describe(self) -> dict[str, Any]:
        return self.stats
