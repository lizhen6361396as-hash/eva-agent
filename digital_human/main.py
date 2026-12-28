"""FastAPI 入口。

启动：uvicorn digital_human.main:create_app --factory --host 0.0.0.0 --port 8765
（在仓库根目录执行；更像是 GPU 主机上的常驻服务）
"""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from . import __version__
from .api.avatar_routes import router as avatar_router
from .config import AvatarConfig, load_config
from .providers.base import ProviderError
from .providers.comfyui_provider import ComfyUIProvider
from .providers.liveportrait_provider import LivePortraitProvider
from .providers.musetalk_provider import MuseTalkProvider
from .providers.ollama_provider import OllamaProvider
from .providers.tts_provider import create_tts_provider
from .services.avatar_controller import AvatarController
from .services.cache_service import CacheService
from .services.gpu_queue import GpuQueue
from .services.render_service import RenderService
from .services.task_store import TaskStore
from .services.video_composer import VideoComposer

log = logging.getLogger("digital_human")


def build_controller(config: AvatarConfig) -> AvatarController:
    for directory in (
        config.data_dir,
        config.media_dir,
        config.tasks_dir,
        config.work_dir,
        config.assets_dir,
        Path(config.cache.dir),
    ):
        Path(directory).mkdir(parents=True, exist_ok=True)
    ollama = OllamaProvider(config.ollama)
    comfyui = ComfyUIProvider(config.comfyui)
    tts = create_tts_provider(config.tts)
    liveportrait = LivePortraitProvider(config.liveportrait)
    musetalk = MuseTalkProvider(config.musetalk)
    composer = VideoComposer(config.video)
    cache = CacheService(config.cache.dir, config.cache.max_bytes, config.cache.enabled)
    store = TaskStore(config.tasks_dir)
    queue = GpuQueue(config.queue.concurrency)
    render_service = RenderService(
        config,
        ollama=ollama,
        comfyui=comfyui,
        tts=tts,
        liveportrait=liveportrait,
        musetalk=musetalk,
        composer=composer,
        cache=cache,
    )
    return AvatarController(config, store=store, queue=queue, render_service=render_service)


def create_app(config_path: str | None = None, controller: AvatarController | None = None) -> FastAPI:
    cfg = controller.config if controller is not None else load_config(config_path)
    if controller is None:
        controller = build_controller(cfg)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        await controller.startup()
        try:
            yield
        finally:
            await controller.shutdown()

    app = FastAPI(title="EVA Digital Human Engine", version=__version__, lifespan=lifespan)
    app.state.controller = controller

    origins = cfg.server.cors_origins or []
    if origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=origins,
            allow_credentials=False,
            allow_methods=["*"],
            allow_headers=["*"],
        )

    @app.exception_handler(ProviderError)
    async def _provider_error(_request: Request, exc: ProviderError) -> JSONResponse:
        status = 503 if exc.retryable else 400
        return JSONResponse(
            status_code=status,
            content={
                "error": {
                    "code": exc.code,
                    "message": exc.message,
                    "detail": exc.detail,
                    "retryable": exc.retryable,
                }
            },
        )

    app.include_router(avatar_router)
    app.mount("/media", StaticFiles(directory=str(cfg.media_dir), check_dir=False), name="media")

    @app.get("/")
    async def root() -> dict[str, str]:
        return {"service": "EVA Digital Human Engine", "version": __version__, "docs": "/docs"}

    return app


def main() -> None:  # pragma: no cover - 本地启动入口
    import uvicorn

    logging.basicConfig(level=logging.INFO)
    cfg = load_config()
    app = create_app(controller=build_controller(cfg))
    uvicorn.run(app, host=cfg.server.host, port=cfg.server.port, log_level="info")


if __name__ == "__main__":  # pragma: no cover
    main()
