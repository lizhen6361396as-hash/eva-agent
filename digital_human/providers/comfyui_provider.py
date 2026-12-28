"""ComfyUI Provider：HTTP API（/prompt、/history、/view、/free）+ 可选 WebSocket 进度。"""

from __future__ import annotations

import asyncio
import copy
import json
import time
import uuid
from pathlib import Path
from typing import Any

import httpx

from ..config import ComfyUIConfig
from .base import ProviderError


def replace_tokens(obj: Any, tokens: dict[str, str]) -> Any:
    """递归替换工作流字符串里的 {{KEY}}。"""
    if isinstance(obj, str):
        out = obj
        for key, value in tokens.items():
            out = out.replace("{{" + key + "}}", str(value))
        return out
    if isinstance(obj, list):
        return [replace_tokens(v, tokens) for v in obj]
    if isinstance(obj, dict):
        return {k: replace_tokens(v, tokens) for k, v in obj.items()}
    return obj


def apply_overrides(workflow: dict[str, Any], overrides: dict[str, dict[str, Any]]) -> dict[str, Any]:
    out = copy.deepcopy(workflow)
    for node_id, inputs in overrides.items():
        node = out.get(node_id)
        if not isinstance(node, dict):
            raise ProviderError("workflow_override_missing_node", f"工作流里没有节点 {node_id}")
        node_inputs = node.setdefault("inputs", {})
        if not isinstance(node_inputs, dict):
            raise ProviderError("workflow_bad_node", f"节点 {node_id} 的 inputs 不是对象")
        node_inputs.update(inputs)
    return out


class ComfyUIProvider:
    name = "comfyui"

    def __init__(self, config: ComfyUIConfig, *, client: httpx.AsyncClient | None = None):
        self.config = config
        self._base = config.base_url.rstrip("/")
        self._own = client is None
        self._client = client or httpx.AsyncClient(
            base_url=self._base, timeout=httpx.Timeout(30.0, connect=5.0)
        )
        self.client_id = uuid.uuid4().hex

    async def close(self) -> None:
        if self._own:
            await self._client.aclose()

    async def check(self) -> dict[str, Any]:
        try:
            resp = await self._client.get("/system_stats", timeout=5.0)
            resp.raise_for_status()
            data = resp.json()
            devices = data.get("devices") if isinstance(data, dict) else None
            return {"ok": True, "detail": {"devices": devices} if devices else "system_stats ok"}
        except Exception as exc:  # noqa: BLE001
            return {"ok": False, "detail": str(exc)}

    async def health(self) -> bool:
        return bool((await self.check())["ok"])

    def load_workflow(self) -> dict[str, Any]:
        path = Path(self.config.workflow_file) if self.config.workflow_file else None
        if path is None or not path.exists():
            raise ProviderError(
                "comfyui_workflow_missing",
                "缺少 ComfyUI 工作流文件（请导出 API Format 并设置 comfyui.workflow_file）",
                detail=str(path or ""),
            )
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except Exception as exc:  # noqa: BLE001
            raise ProviderError("comfyui_workflow_invalid", f"工作流 JSON 解析失败：{exc}") from exc
        if isinstance(data, dict) and isinstance(data.get("prompt"), dict):
            data = data["prompt"]
        if not isinstance(data, dict) or not data:
            raise ProviderError("comfyui_workflow_invalid", "工作流必须是节点 id -> 节点对象的 JSON")
        for node_id, node in data.items():
            if not isinstance(node, dict):
                raise ProviderError("comfyui_workflow_invalid", f"节点 {node_id} 不是对象")
        return data

    def prepare_workflow(
        self,
        *,
        prompt: str | None = None,
        negative: str | None = None,
        overrides: dict[str, dict[str, Any]] | None = None,
        tokens: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        workflow = self.load_workflow()
        merged_tokens = {str(k): str(v) for k, v in self.config.tokens.items()}
        if prompt is not None:
            merged_tokens["PROMPT"] = prompt
            merged_tokens["POSITIVE"] = prompt
        if negative is not None:
            merged_tokens["NEGATIVE"] = negative
        merged_tokens.update({str(k): str(v) for k, v in (tokens or {}).items()})
        workflow = replace_tokens(workflow, merged_tokens)
        merged_overrides: dict[str, dict[str, Any]] = {
            str(k): dict(v) for k, v in self.config.overrides.items() if isinstance(v, dict)
        }
        for node_id, inputs in (overrides or {}).items():
            merged_overrides.setdefault(str(node_id), {}).update(inputs)
        return apply_overrides(workflow, merged_overrides)

    async def queue_prompt(self, workflow: dict[str, Any]) -> str:
        try:
            resp = await self._client.post("/prompt", json={"prompt": workflow, "client_id": self.client_id})
            resp.raise_for_status()
            data = resp.json()
        except httpx.HTTPStatusError as exc:
            detail = exc.response.text[:1200]
            if exc.response.status_code == 400:
                raise ProviderError("comfyui_workflow_rejected", "ComfyUI 拒绝了工作流", detail) from exc
            raise ProviderError(
                "comfyui_http_error",
                f"ComfyUI /prompt 返回 {exc.response.status_code}",
                detail,
                retryable=exc.response.status_code >= 500,
            ) from exc
        except Exception as exc:  # noqa: BLE001
            raise ProviderError("comfyui_unreachable", f"无法连接 ComfyUI：{self._base}", str(exc), retryable=True) from exc
        if not isinstance(data, dict):
            raise ProviderError("comfyui_bad_response", "ComfyUI /prompt 响应不是对象")
        if data.get("error") or data.get("node_errors"):
            raise ProviderError(
                "comfyui_workflow_rejected",
                "ComfyUI 拒绝了工作流",
                json.dumps(data, ensure_ascii=False)[:1200],
            )
        prompt_id = data.get("prompt_id")
        if not prompt_id:
            raise ProviderError("comfyui_bad_response", "ComfyUI /prompt 响应缺少 prompt_id")
        return str(prompt_id)

    async def _history(self, prompt_id: str) -> dict[str, Any] | None:
        try:
            resp = await self._client.get(f"/history/{prompt_id}")
            resp.raise_for_status()
            data = resp.json()
        except httpx.HTTPStatusError as exc:
            raise ProviderError(
                "comfyui_http_error",
                f"ComfyUI /history 返回 {exc.response.status_code}",
                retryable=exc.response.status_code >= 500,
            ) from exc
        except Exception as exc:  # noqa: BLE001
            raise ProviderError("comfyui_unreachable", "无法读取 ComfyUI 历史", str(exc), retryable=True) from exc
        if not isinstance(data, dict):
            return None
        entry = data.get(prompt_id)
        return entry if isinstance(entry, dict) else None

    @staticmethod
    def _raise_if_execution_failed(entry: dict[str, Any]) -> None:
        status = entry.get("status") or {}
        if status.get("status_str") == "error":
            detail = json.dumps(status.get("messages") or [], ensure_ascii=False)[:1200]
            raise ProviderError("comfyui_execution_failed", "ComfyUI 工作流执行失败", detail)

    async def _wait_via_websocket(self, prompt_id: str, deadline: float) -> bool | None:
        """返回 True=成功，None=WebSocket 不可用时回退轮询；失败/超时直接抛错。"""
        if not self.config.use_websocket:
            return None
        try:
            import websockets  # type: ignore[import-not-found]
        except Exception:  # noqa: BLE001 - 可选依赖
            return None
        ws_base = self._base.replace("https://", "wss://").replace("http://", "ws://")
        ws_url = f"{ws_base}/ws?clientId={self.client_id}"
        try:
            async with websockets.connect(ws_url, max_size=None, open_timeout=5) as ws:
                while True:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        raise ProviderError("comfyui_timeout", "等待 ComfyUI 执行超时", retryable=True)
                    try:
                        raw = await asyncio.wait_for(ws.recv(), timeout=remaining)
                    except asyncio.TimeoutError as exc:
                        raise ProviderError("comfyui_timeout", "等待 ComfyUI 执行超时", retryable=True) from exc
                    try:
                        message = json.loads(raw)
                    except Exception:  # noqa: BLE001
                        continue
                    kind = message.get("type")
                    data = message.get("data") or {}
                    if kind == "execution_error" and data.get("prompt_id") == prompt_id:
                        raise ProviderError(
                            "comfyui_execution_failed",
                            "ComfyUI 工作流执行出错",
                            str(data.get("exception_message") or "")[:1000],
                        )
                    if kind == "execution_interrupted" and data.get("prompt_id") == prompt_id:
                        raise ProviderError("comfyui_interrupted", "ComfyUI 执行被中断")
                    if kind == "execution_success" and data.get("prompt_id") == prompt_id:
                        return True
        except ProviderError:
            raise
        except Exception:  # noqa: BLE001 - 连接失败回退轮询
            return None

    async def wait_for_history(self, prompt_id: str, timeout: float | None = None) -> dict[str, Any]:
        limit = self.config.timeout_s if timeout is None else timeout
        deadline = time.monotonic() + limit
        if await self._wait_via_websocket(prompt_id, deadline):
            entry = await self._history(prompt_id)
            if entry is not None:
                self._raise_if_execution_failed(entry)
                return entry
        while True:
            entry = await self._history(prompt_id)
            if entry is not None:
                self._raise_if_execution_failed(entry)
                if entry.get("outputs") or (entry.get("status") or {}).get("status_str") == "success":
                    return entry
            if time.monotonic() >= deadline:
                raise ProviderError("comfyui_timeout", "等待 ComfyUI 执行超时", retryable=True)
            await asyncio.sleep(max(0.1, min(self.config.poll_interval_s, max(0.1, deadline - time.monotonic()))))

    def _first_image(self, outputs: dict[str, Any]) -> dict[str, Any] | None:
        node_ids = [self.config.output_node] if self.config.output_node else list(outputs.keys())
        for node_id in node_ids:
            node_output = outputs.get(node_id)
            if not isinstance(node_output, dict):
                continue
            images = node_output.get("images")
            if isinstance(images, list):
                for image in images:
                    if isinstance(image, dict) and image.get("filename"):
                        return image
        return None

    async def fetch_image(self, image: dict[str, Any]) -> bytes:
        params = {
            "filename": image["filename"],
            "subfolder": image.get("subfolder", ""),
            "type": image.get("type", "output"),
        }
        try:
            resp = await self._client.get("/view", params=params)
            resp.raise_for_status()
            return resp.content
        except Exception as exc:  # noqa: BLE001
            raise ProviderError("comfyui_fetch_failed", "拉取 ComfyUI 输出图片失败", str(exc), retryable=True) from exc

    async def generate_image(
        self,
        output_path: str | Path,
        *,
        prompt: str | None = None,
        negative: str | None = None,
        overrides: dict[str, dict[str, Any]] | None = None,
        tokens: dict[str, str] | None = None,
    ) -> Path:
        workflow = self.prepare_workflow(prompt=prompt, negative=negative, overrides=overrides, tokens=tokens)
        prompt_id = await self.queue_prompt(workflow)
        entry = await self.wait_for_history(prompt_id)
        image = self._first_image(entry.get("outputs") or {})
        if image is None:
            raise ProviderError("comfyui_output_missing", "ComfyUI 执行完成但没有输出图片")
        data = await self.fetch_image(image)
        if not data:
            raise ProviderError("comfyui_output_missing", "ComfyUI 输出图片为空")
        out = Path(output_path)
        out.parent.mkdir(parents=True, exist_ok=True)
        tmp = out.with_suffix(out.suffix + ".tmp")
        tmp.write_bytes(data)
        tmp.replace(out)
        if self.config.release_after:
            await self.release()
        return out

    async def release(self) -> None:
        """让 ComfyUI 卸载模型、释放显存。失败不抛错。"""
        try:
            await self._client.post(
                "/free",
                json={"unload_models": True, "free_memory": True},
                timeout=10.0,
            )
        except Exception:  # noqa: BLE001
            pass
