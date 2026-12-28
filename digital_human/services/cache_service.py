"""内容寻址缓存：相同素材 / 文本 / 参数不重复生成。"""

from __future__ import annotations

import hashlib
import json
import re
import shutil
import threading
import time
from pathlib import Path
from typing import Any


def _safe_kind(kind: str) -> str:
    clean = re.sub(r"[^A-Za-z0-9_-]", "_", kind or "misc")
    return clean or "misc"


class CacheService:
    def __init__(self, root: str | Path, max_bytes: int = 4 * 1024**3, enabled: bool = True):
        self.root = Path(root)
        self.max_bytes = int(max_bytes)
        self.enabled = enabled
        self._lock = threading.Lock()
        # 进程内 LRU 次序（文件 mtime 粒度不足以分辨同秒内的读写）
        self._seq = 0
        self._used: dict[Path, int] = {}
        if self.enabled:
            self.root.mkdir(parents=True, exist_ok=True)

    @staticmethod
    def key(*parts: Any) -> str:
        canonical = json.dumps(parts, ensure_ascii=False, sort_keys=True, separators=(",", ":"), default=str)
        return hashlib.sha256(canonical.encode("utf-8")).hexdigest()

    @staticmethod
    def file_fingerprint(path: str | Path) -> str:
        if not path:
            return "missing"
        p = Path(path)
        try:
            st = p.stat()
        except OSError:
            return "missing"
        return f"{st.st_size}:{st.st_mtime_ns}"

    def _path(self, kind: str, key: str, ext: str) -> Path:
        if not ext.startswith("."):
            ext = "." + ext
        return self.root / _safe_kind(kind) / f"{key}{ext}"

    def get(self, kind: str, key: str, ext: str) -> Path | None:
        if not self.enabled:
            return None
        path = self._path(kind, key, ext)
        if path.is_file() and path.stat().st_size > 0:
            with self._lock:
                self._seq += 1
                self._used[path] = self._seq
            try:
                path.touch()  # 让外部工具也能看到最近使用时间
            except OSError:
                pass
            return path
        return None

    def put_file(self, kind: str, key: str, ext: str, src: str | Path) -> Path | None:
        if not self.enabled:
            return None
        src_path = Path(src)
        if not src_path.is_file():
            raise FileNotFoundError(str(src_path))
        target = self._path(kind, key, ext)
        with self._lock:
            target.parent.mkdir(parents=True, exist_ok=True)
            tmp = target.with_name(target.name + ".tmp")
            shutil.copyfile(src_path, tmp)
            tmp.replace(target)
            self._seq += 1
            self._used[target] = self._seq
        self.prune()
        return target

    def put_bytes(self, kind: str, key: str, ext: str, data: bytes) -> Path | None:
        if not self.enabled:
            return None
        target = self._path(kind, key, ext)
        with self._lock:
            target.parent.mkdir(parents=True, exist_ok=True)
            tmp = target.with_name(target.name + ".tmp")
            tmp.write_bytes(data)
            tmp.replace(target)
            self._seq += 1
            self._used[target] = self._seq
        self.prune()
        return target

    def total_bytes(self) -> int:
        if not self.root.exists():
            return 0
        return sum(p.stat().st_size for p in self.root.rglob("*") if p.is_file())

    def prune(self) -> int:
        """超过上限时按最久未使用删除，删到 90% 水位。返回删除字节数。"""
        if not self.enabled or self.max_bytes <= 0 or not self.root.exists():
            return 0
        files = [p for p in self.root.rglob("*") if p.is_file() and not p.name.endswith(".tmp")]
        total = sum(p.stat().st_size for p in files)
        if total <= self.max_bytes:
            return 0
        removed = 0
        def lru_key(p: Path) -> tuple[int, int]:
            order = self._used.get(p, -1)
            return (order, p.stat().st_mtime_ns)

        for path in sorted(files, key=lru_key):
            if total - removed <= int(self.max_bytes * 0.9):
                break
            try:
                size = path.stat().st_size
                path.unlink()
                removed += size
            except OSError:
                continue
        return removed

    def clear(self) -> None:
        if self.root.exists():
            shutil.rmtree(self.root, ignore_errors=True)
        if self.enabled:
            self.root.mkdir(parents=True, exist_ok=True)
