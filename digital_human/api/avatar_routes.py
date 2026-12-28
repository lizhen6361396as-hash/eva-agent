"""数字人 HTTP API：/api/avatar/*。"""

from __future__ import annotations

import secrets
from pathlib import Path
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from ..models.avatar_task import RenderRequest, TaskStatus
from ..providers.base import ProviderError
from ..services.avatar_controller import AvatarController

router = APIRouter(prefix="/api/avatar", tags=["avatar"])


def get_controller(request: Request) -> AvatarController:
    return request.app.state.controller


def require_api_key(request: Request) -> None:
    controller: AvatarController = request.app.state.controller
    expected = controller.config.server.api_key
    if not expected:
        return
    provided = request.headers.get("X-API-Key") or request.query_params.get("api_key") or ""
    if not provided or not secrets.compare_digest(provided, expected):
        raise HTTPException(status_code=401, detail="invalid api key")


class PortraitParams(BaseModel):
    prompt: str | None = None
    negative: str | None = None
    overrides: dict[str, dict[str, Any]] | None = None
    tokens: dict[str, str] | None = None


@router.get("/health")
async def health(controller: AvatarController = Depends(get_controller)) -> dict[str, Any]:
    return {
        "ok": True,
        "service": "eva-digital-human",
        "queue": controller.queue.stats,
        "config": {
            "tts_provider": controller.config.tts.provider,
            "subtitle_enabled": controller.config.video.subtitles.enabled,
        },
    }


@router.post("/render", status_code=202, dependencies=[Depends(require_api_key)])
async def render(
    body: RenderRequest, controller: AvatarController = Depends(get_controller)
) -> dict[str, Any]:
    task = await controller.create_task(body)
    return task.public()


@router.post("/preview", status_code=202, dependencies=[Depends(require_api_key)])
async def preview(
    body: RenderRequest, controller: AvatarController = Depends(get_controller)
) -> dict[str, Any]:
    task = await controller.preview(body)
    return task.public()


@router.get("/tasks", dependencies=[Depends(require_api_key)])
async def tasks(
    limit: int = Query(20, ge=1, le=100), controller: AvatarController = Depends(get_controller)
) -> dict[str, Any]:
    return {"tasks": await controller.list_recent(limit)}


@router.get("/task/{task_id}", dependencies=[Depends(require_api_key)])
async def get_task(task_id: str, controller: AvatarController = Depends(get_controller)) -> dict[str, Any]:
    task = await controller.get_task(task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="task not found")
    return task.public()


@router.delete("/task/{task_id}", dependencies=[Depends(require_api_key)])
async def cancel_task(task_id: str, controller: AvatarController = Depends(get_controller)) -> dict[str, Any]:
    task = await controller.cancel_task(task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="task not found")
    return task.public()


@router.post("/task/{task_id}/retry", dependencies=[Depends(require_api_key)])
async def retry_task(task_id: str, controller: AvatarController = Depends(get_controller)) -> dict[str, Any]:
    try:
        task = await controller.retry_task(task_id)
    except ProviderError as exc:
        raise HTTPException(status_code=409, detail=exc.message) from exc
    if task is None:
        raise HTTPException(status_code=404, detail="task not found")
    return task.public()


@router.get("/video/{task_id}", dependencies=[Depends(require_api_key)])
async def get_video(task_id: str, controller: AvatarController = Depends(get_controller)) -> FileResponse:
    task = await controller.get_task(task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="task not found")
    if task.status != TaskStatus.COMPLETED or task.result is None:
        raise HTTPException(
            status_code=409, detail={"message": "task not completed", "status": task.status.value}
        )
    path = Path(task.result.video_path)
    if not path.is_file():
        raise HTTPException(status_code=404, detail="video file missing")
    return FileResponse(path, media_type="video/mp4", filename=f"{task_id}.mp4")


@router.get("/task/{task_id}/audio", dependencies=[Depends(require_api_key)])
async def get_audio(task_id: str, controller: AvatarController = Depends(get_controller)) -> FileResponse:
    task = await controller.get_task(task_id)
    if task is None or task.result is None or not task.result.audio_path:
        raise HTTPException(status_code=404, detail="audio not found")
    path = Path(task.result.audio_path)
    if not path.is_file():
        raise HTTPException(status_code=404, detail="audio file missing")
    return FileResponse(path, media_type="audio/wav", filename=f"{task_id}.wav")


@router.get("/task/{task_id}/subtitle", dependencies=[Depends(require_api_key)])
async def get_subtitle(task_id: str, controller: AvatarController = Depends(get_controller)) -> FileResponse:
    task = await controller.get_task(task_id)
    if task is None or task.result is None or not task.result.subtitle_path:
        raise HTTPException(status_code=404, detail="subtitle not found")
    path = Path(task.result.subtitle_path)
    if not path.is_file():
        raise HTTPException(status_code=404, detail="subtitle file missing")
    return FileResponse(path, media_type="application/x-subrip", filename=f"{task_id}.srt")


@router.get("/assets", dependencies=[Depends(require_api_key)])
async def assets(controller: AvatarController = Depends(get_controller)) -> dict[str, Any]:
    entries = await controller.list_assets()
    return {"assets": entries, "idle": next((e for e in entries if e["role"] == "idle"), None)}


@router.post("/assets/idle", dependencies=[Depends(require_api_key)])
async def generate_idle(controller: AvatarController = Depends(get_controller)) -> dict[str, Any]:
    path = await controller.ensure_idle()
    return {"ok": True, "path": str(path), "url": "/api/avatar/asset/idle"}


@router.post("/assets/portrait", dependencies=[Depends(require_api_key)])
async def generate_portrait(
    params: PortraitParams, controller: AvatarController = Depends(get_controller)
) -> dict[str, Any]:
    path = await controller.generate_portrait(params.model_dump())
    return {"ok": True, "path": str(path), "url": "/api/avatar/asset/library:" + path.name}


@router.get("/asset/{name:path}", dependencies=[Depends(require_api_key)])
async def get_asset(name: str, controller: AvatarController = Depends(get_controller)) -> FileResponse:
    path = controller.resolve_asset_file(name)
    if path is None:
        raise HTTPException(status_code=404, detail="asset not found")
    suffix = path.suffix.lower()
    media = {
        ".mp4": "video/mp4",
        ".wav": "audio/wav",
        ".png": "image/png",
        ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg",
        ".webp": "image/webp",
    }.get(suffix, "application/octet-stream")
    return FileResponse(path, media_type=media, filename=path.name)
