import hashlib
from pathlib import Path

from digital_human.services.cache_service import CacheService


def test_cache_key_stable_and_order_independent():
    a = CacheService.key("tts", {"x": 1, "y": 2}, ["a"])
    b = CacheService.key("tts", {"y": 2, "x": 1}, ["a"])
    assert a == b
    assert a != CacheService.key("tts", {"x": 1, "y": 3}, ["a"])


def test_put_get_and_lru_prune(tmp_path: Path):
    cache = CacheService(tmp_path / "cache", max_bytes=2000)
    src = tmp_path / "a.bin"
    src.write_bytes(b"x" * 800)
    key1 = cache.key("k", 1)
    key2 = cache.key("k", 2)
    key3 = cache.key("k", 3)
    cache.put_file("video", key1, ".mp4", src)
    cache.put_file("video", key2, ".mp4", src)
    got = cache.get("video", key1, ".mp4")
    assert got is not None and got.read_bytes() == b"x" * 800
    # key1 刚被访问（LRU 更新），再放 key3 触发淘汰时应先删 key2
    cache.put_file("video", key3, ".mp4", src)
    assert cache.get("video", key1, ".mp4") is not None
    assert cache.get("video", key2, ".mp4") is None
    assert cache.total_bytes() <= 2000


def test_cache_disabled_returns_none(tmp_path: Path):
    cache = CacheService(tmp_path / "cache", enabled=False)
    assert cache.put_bytes("x", "k", ".bin", b"123") is None
    assert cache.get("x", "k", ".bin") is None


def test_file_fingerprint_changes_with_size(tmp_path: Path):
    f = tmp_path / "f.bin"
    f.write_bytes(b"a")
    first = CacheService.file_fingerprint(f)
    f.write_bytes(b"ab")
    assert CacheService.file_fingerprint(f) != first
    assert CacheService.file_fingerprint("") == "missing"
    assert hashlib.sha256(b"x").hexdigest()  # sanity import
