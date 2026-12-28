"""Ollama Provider：状态检测、模型自动发现、/api/chat。"""

from __future__ import annotations

import asyncio
from typing import Any

import httpx

from ..config import OllamaConfig
from .base import ProviderError


class OllamaProvider:
    name = "ollama"

    def __init__(self, config: OllamaConfig, *, client: httpx.AsyncClient | None = None):
        self.config = config
        self._own = client is None
        self._client = client or httpx.AsyncClient(
            base_url=config.base_url.rstrip("/"),
            timeout=httpx.Timeout(config.timeout_s, connect=5.0),
        )
        self._resolved_model: str | None = None
        self._resolve_lock = asyncio.Lock()

    async def close(self) -> None:
        if self._own:
            await self._client.aclose()

    def _transport_error(self, exc: Exception, what: str) -> ProviderError:
        if isinstance(exc, httpx.TimeoutException):
            return ProviderError("ollama_timeout", f"Ollama {what}超时", str(exc), retryable=True)
        return ProviderError("ollama_unreachable", f"无法连接 Ollama：{self.config.base_url}", str(exc), retryable=True)

    async def list_models(self) -> list[str]:
        try:
            resp = await self._client.get("/api/tags")
            resp.raise_for_status()
            data = resp.json()
        except httpx.HTTPStatusError as exc:
            raise ProviderError("ollama_http_error", f"Ollama /api/tags 返回 {exc.response.status_code}") from exc
        except Exception as exc:  # noqa: BLE001 - 网络层统一转换
            raise self._transport_error(exc, "模型列表") from exc
        names: list[str] = []
        for item in data.get("models", []) if isinstance(data, dict) else []:
            name = item.get("name") or item.get("model")
            if name:
                names.append(str(name))
        return names

    async def health(self) -> bool:
        try:
            await self.list_models()
            return True
        except ProviderError:
            return False

    async def resolve_model(self) -> str:
        async with self._resolve_lock:
            if self._resolved_model:
                return self._resolved_model
            names = await self.list_models()
            if self.config.model:
                if self.config.model in names:
                    self._resolved_model = self.config.model
                    return self._resolved_model
                # 配置了 tag 之外的短名时允许前缀匹配
                base = self.config.model.split(":")[0]
                for candidate in names:
                    if candidate == self.config.model or candidate.split(":")[0] == base:
                        self._resolved_model = candidate
                        return candidate
                raise ProviderError(
                    "ollama_model_not_found",
                    f"Ollama 中找不到配置的模型：{self.config.model}",
                    "available=" + ", ".join(names),
                )
            lowered = [(n, n.lower()) for n in names]
            for token in self.config.model_match:
                needle = token.lower()
                for original, low in lowered:
                    if needle in low:
                        self._resolved_model = original
                        return original
            if len(names) == 1:
                self._resolved_model = names[0]
                return names[0]
            raise ProviderError(
                "ollama_model_not_found",
                "未能自动匹配 Ollama 模型，请在 avatar.yaml 的 ollama.model 里显式指定",
                "available=" + (", ".join(names) or "<empty>"),
            )

    async def chat(
        self,
        messages: list[dict[str, Any]],
        *,
        format: str | dict[str, Any] | None = None,
        temperature: float | None = None,
    ) -> str:
        model = await self.resolve_model()
        options: dict[str, Any] = {"temperature": self.config.temperature if temperature is None else temperature}
        payload: dict[str, Any] = {
            "model": model,
            "messages": messages,
            "stream": False,
            "options": options,
        }
        if format is not None:
            payload["format"] = format
        if self.config.keep_alive:
            payload["keep_alive"] = self.config.keep_alive
        try:
            resp = await self._client.post("/api/chat", json=payload)
            resp.raise_for_status()
            data = resp.json()
        except httpx.HTTPStatusError as exc:
            raise ProviderError(
                "ollama_http_error",
                f"Ollama /api/chat 返回 {exc.response.status_code}",
                exc.response.text[:800],
                retryable=exc.response.status_code >= 500,
            ) from exc
        except Exception as exc:  # noqa: BLE001
            raise self._transport_error(exc, "对话") from exc
        if isinstance(data, dict) and data.get("error"):
            raise ProviderError("ollama_error", str(data["error"]))
        try:
            content = data["message"]["content"]
        except (KeyError, TypeError) as exc:
            raise ProviderError("ollama_bad_response", "Ollama /api/chat 响应缺少 message.content") from exc
        if not isinstance(content, str):
            raise ProviderError("ollama_bad_response", "Ollama message.content 不是字符串")
        return content
