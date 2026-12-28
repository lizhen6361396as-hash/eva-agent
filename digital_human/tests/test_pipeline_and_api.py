import asyncio
import time
from pathlib import Path

from fastapi.testclient import TestClient

from digital_human.config import AvatarConfig
from digital_human.main import create_app
from digital_human.services.avatar_controller import AvatarController
from digital_human.services.cache_service import CacheService
from digital_human.services.gpu_queue import GpuQueue
from digital_human.services.render_service import RenderService
from digital_human.services.task_store import TaskStore

from .fakes import FakeComposer, FakeLivePortrait, FakeMuseTalk, FakeTTS, write_wav


def make_env(tmp_path: Path, *, tts=None, musetalk=None, composer=None, max_attempts=1, backoff=0.0, api_key=""):
    assets = tmp_path / "assets"
    assets.mkdir(parents=True, exist_ok=True)
    write_wav(assets / "voice_ref.wav", 0.3)
    (assets / "base.mp4").write_bytes(b"BASE-VIDEO")
    (assets / "idle.mp4").write_bytes(b"IDLE-VIDEO")

    cfg = AvatarConfig()
    cfg.server.data_dir = str(tmp_path / "data")
    cfg.server.api_key = api_key
    cfg.assets.dir = str(assets)
    cfg.assets.lipsync_video = str(assets / "base.mp4")
    cfg.assets.idle_video = str(assets / "idle.mp4")
    cfg.cache.dir = str(tmp_path / "cache")
    cfg.tts.provider = "f5tts"
    cfg.tts.voice_id = "eva_default"
    cfg.tts.reference_audio = str(assets / "voice_ref.wav")
    cfg.tts.reference_text = "参考文本"
    cfg.queue.max_attempts = max_attempts
    cfg.queue.retry_backoff_s = backoff
    cfg.gpu.release_between_stages = False

    store = TaskStore(cfg.tasks_dir)
    cache = CacheService(cfg.cache.dir, cfg.cache.max_bytes, cfg.cache.enabled)
    queue = GpuQueue(cfg.queue.concurrency)
    render = RenderService(
        cfg,
        ollama=None,
        comfyui=None,
        tts=tts if tts is not None else FakeTTS(),
        liveportrait=FakeLivePortrait(ok=False),
        musetalk=musetalk if musetalk is not None else FakeMuseTalk(),
        composer=composer if composer is not None else FakeComposer(),
        cache=cache,
    )
    controller = AvatarController(cfg, store=store, queue=queue, render_service=render)
    app = create_app(controller=controller)
    return controller, app


def wait_status(
    client: TestClient,
    task_id: str,
    statuses=("COMPLETED", "FAILED", "CANCELLED"),
    timeout=10.0,
    headers=None,
):
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        last = client.get(f"/api/avatar/task/{task_id}", headers=headers or {}).json()
        if last.get("status") in statuses:
            return last
        time.sleep(0.03)
    raise AssertionError(f"timeout waiting status, last={last}")


def test_render_pipeline_completes_and_serves_video(tmp_path: Path):
    controller, app = make_env(tmp_path)
    with TestClient(app) as client:
        resp = client.post("/api/avatar/render", json={"text": "太棒了，今天有三件事情需要关注。", "emotion": "happy"})
        assert resp.status_code == 202
        task_id = resp.json()["task_id"]
        final = wait_status(client, task_id)
        assert final["status"] == "COMPLETED", final
        assert final["video_url"] == f"/media/{task_id}.mp4"
        assert final["duration"] == 0.6
        assert final["directive"]["text"].startswith("太棒了")
        assert final["directive"]["emotion"] == "happy"
        assert final["subtitles"], "应有字幕分段"
        assert final["audio_url"] and final["subtitle_url"]

        video = client.get(final["video_url"])
        assert video.status_code == 200
        assert video.content == b"FAKE-COMPOSED-MP4:BASE-VIDEO"

        task_video = client.get(f"/api/avatar/video/{task_id}")
        assert task_video.status_code == 200 and task_video.content.startswith(b"FAKE-COMPOSED-MP4")

        audio = client.get(final["audio_url"])
        assert audio.status_code == 200 and audio.content[:4] == b"RIFF"

        assets = client.get("/api/avatar/assets").json()
        roles = {a["role"] for a in assets["assets"]}
        assert "idle" in roles and assets["idle"]["url"] == "/api/avatar/asset/idle"
        idle = client.get("/api/avatar/asset/idle")
        assert idle.status_code == 200 and idle.content == b"IDLE-VIDEO"


def test_render_uses_final_cache_on_second_request(tmp_path: Path):
    controller, app = make_env(tmp_path)
    with TestClient(app) as client:
        payload = {"text": "重复的一句话。"}
        first = client.post("/api/avatar/render", json=payload).json()["task_id"]
        assert wait_status(client, first)["status"] == "COMPLETED"
        second = client.post("/api/avatar/render", json=payload).json()["task_id"]
        final = wait_status(client, second)
        assert final["status"] == "COMPLETED"
        assert final["cache_hit"] is True


def test_render_fails_without_tts_and_records_error(tmp_path: Path):
    controller, app = make_env(tmp_path)
    # 直接构造一个 TTS 为 None 的控制器
    cfg = controller.config
    render = controller.render_service
    render.tts = None
    with TestClient(app) as client:
        task_id = client.post("/api/avatar/render", json={"text": "你好"}).json()["task_id"]
        final = wait_status(client, task_id)
        assert final["status"] == "FAILED"
        assert final["error"]["code"] == "tts_not_configured"
        # 失败任务可重试（会再次进入调度）
        retry = client.post(f"/api/avatar/task/{task_id}/retry")
        assert retry.status_code == 200 and retry.json()["status"] in ("CREATED", "GENERATING_TEXT", "FAILED")
        wait_status(client, task_id)


def test_render_requires_text(tmp_path: Path):
    controller, app = make_env(tmp_path)
    with TestClient(app) as client:
        task_id = client.post("/api/avatar/render", json={}).json()["task_id"]
        final = wait_status(client, task_id)
        assert final["status"] == "FAILED"
        assert final["error"]["code"] == "text_required"


def test_retry_after_retryable_tts_failure(tmp_path: Path):
    tts = FakeTTS(fail_times=1)
    controller, app = make_env(tmp_path, tts=tts, max_attempts=2, backoff=0.0)
    with TestClient(app) as client:
        task_id = client.post("/api/avatar/render", json={"text": "重试测试。"}).json()["task_id"]
        final = wait_status(client, task_id)
        assert final["status"] == "COMPLETED", final
        assert final["attempts"] == 2
        assert len(tts.calls) == 2


def test_cancel_running_task(tmp_path: Path):
    tts = FakeTTS(delay=5.0)
    controller, app = make_env(tmp_path, tts=tts)
    with TestClient(app) as client:
        task_id = client.post("/api/avatar/render", json={"text": "慢慢说话。"}).json()["task_id"]
        # 等任务进入 TTS 阶段
        deadline = time.time() + 5
        while time.time() < deadline:
            data = client.get(f"/api/avatar/task/{task_id}").json()
            if data["status"] == "GENERATING_AUDIO":
                break
            time.sleep(0.02)
        cancelled = client.delete(f"/api/avatar/task/{task_id}")
        assert cancelled.status_code == 200
        final = wait_status(client, task_id, statuses=("CANCELLED",))
        assert final["status"] == "CANCELLED"
        assert final["video_url"] is None


def test_api_key_protection(tmp_path: Path):
    controller, app = make_env(tmp_path, api_key="secret-key")
    with TestClient(app) as client:
        assert client.get("/api/avatar/health").status_code == 200
        assert client.post("/api/avatar/render", json={"text": "hi"}).status_code == 401
        resp = client.post("/api/avatar/render", json={"text": "hi"}, headers={"X-API-Key": "secret-key"})
        assert resp.status_code == 202
        task_id = resp.json()["task_id"]
        assert wait_status(client, task_id, timeout=10, headers={"X-API-Key": "secret-key"})["status"] == "COMPLETED"
        assert client.get(f"/api/avatar/task/{task_id}").status_code == 401
        assert client.get(f"/api/avatar/task/{task_id}", headers={"X-API-Key": "secret-key"}).status_code == 200


def test_preview_returns_task(tmp_path: Path):
    controller, app = make_env(tmp_path)
    with TestClient(app) as client:
        resp = client.post("/api/avatar/preview", json={})
        assert resp.status_code == 202
        task_id = resp.json()["task_id"]
        final = wait_status(client, task_id)
        assert final["status"] == "COMPLETED"
        assert final["directive"]["render_mode"] == "preview"


def test_unknown_task_404(tmp_path: Path):
    controller, app = make_env(tmp_path)
    with TestClient(app) as client:
        assert client.get("/api/avatar/task/nope").status_code == 404


def test_gpu_queue_serializes_and_reports_stats():
    from digital_human.services.gpu_queue import GpuQueue

    async def run():
        queue = GpuQueue(concurrency=1)
        order: list[str] = []

        async def job(name: str, delay: float):
            order.append(f"start-{name}")
            await asyncio.sleep(delay)
            order.append(f"end-{name}")

        await asyncio.gather(queue.run(lambda: job("a", 0.1)), queue.run(lambda: job("b", 0.01)))
        return order

    order = asyncio.run(run())
    assert order == ["start-a", "end-a", "start-b", "end-b"]
