import asyncio
import json
from pathlib import Path

import httpx

from digital_human.config import ComfyUIConfig, LivePortraitConfig, MuseTalkConfig, OllamaConfig
from digital_human.providers.base import ProviderError, format_args, run_process
from digital_human.providers.comfyui_provider import ComfyUIProvider
from digital_human.providers.liveportrait_provider import LivePortraitProvider
from digital_human.providers.musetalk_provider import MuseTalkProvider
from digital_human.providers.ollama_provider import OllamaProvider


def test_ollama_auto_detect_and_chat():
    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/api/tags":
            return httpx.Response(200, json={"models": [{"name": "qwen3:8b"}, {"name": "minimax-h3:latest"}]})
        if request.url.path == "/api/chat":
            body = json.loads(request.content)
            assert body["model"] == "minimax-h3:latest"
            assert body["stream"] is False
            return httpx.Response(200, json={"message": {"role": "assistant", "content": "ok"}})
        return httpx.Response(404)

    async def run():
        client = httpx.AsyncClient(base_url="http://ollama.test", transport=httpx.MockTransport(handler))
        provider = OllamaProvider(OllamaConfig(), client=client)
        assert await provider.health()
        assert await provider.resolve_model() == "minimax-h3:latest"
        assert await provider.chat([{"role": "user", "content": "hi"}]) == "ok"
        await provider.close()

    asyncio.run(run())


def test_ollama_missing_model_reports_available():
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"models": [{"name": "qwen3:8b"}]})

    async def run():
        client = httpx.AsyncClient(base_url="http://ollama.test", transport=httpx.MockTransport(handler))
        provider = OllamaProvider(OllamaConfig(model="minimax-h3"), client=client)
        try:
            await provider.resolve_model()
        except ProviderError as exc:
            assert exc.code == "ollama_model_not_found"
            assert "qwen3:8b" in exc.detail
        else:
            raise AssertionError("should raise")
        await provider.close()

    asyncio.run(run())


def test_ollama_unreachable_is_retryable():
    def handler(request: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError("connection refused", request=request)

    async def run():
        client = httpx.AsyncClient(base_url="http://ollama.test", transport=httpx.MockTransport(handler))
        provider = OllamaProvider(OllamaConfig(), client=client)
        try:
            await provider.chat([{"role": "user", "content": "hi"}])
        except ProviderError as exc:
            assert exc.code == "ollama_unreachable" and exc.retryable
        else:
            raise AssertionError("should raise")
        await provider.close()

    asyncio.run(run())


def test_comfyui_workflow_tokens_overrides_and_image(tmp_path: Path):
    workflow = {
        "1": {"class_type": "CLIPTextEncode", "inputs": {"text": "{{POSITIVE}}"}},
        "2": {"class_type": "CLIPTextEncode", "inputs": {"text": "{{NEGATIVE}}"}},
        "3": {"class_type": "SaveImage", "inputs": {"filename_prefix": "eva"}},
    }
    wf_path = tmp_path / "workflow.json"
    wf_path.write_text(json.dumps(workflow), encoding="utf-8")

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/system_stats":
            return httpx.Response(200, json={"devices": [{"name": "RTX 4070"}]})
        if request.url.path == "/prompt":
            body = json.loads(request.content)
            sent = body["prompt"]
            assert sent["1"]["inputs"]["text"] == "custom prompt"
            assert sent["2"]["inputs"]["text"] == "bad"
            assert sent["3"]["inputs"]["filename_prefix"] == "eva-test"
            return httpx.Response(200, json={"prompt_id": "p1"})
        if request.url.path == "/history/p1":
            return httpx.Response(
                200,
                json={
                    "p1": {
                        "outputs": {"3": {"images": [{"filename": "eva_0001.png", "subfolder": "", "type": "output"}]}},
                        "status": {"status_str": "success"},
                    }
                },
            )
        if request.url.path == "/view":
            return httpx.Response(200, content=b"\x89PNG\r\n\x1a\nfake")
        if request.url.path == "/free":
            return httpx.Response(200, json={})
        return httpx.Response(404)

    async def run():
        client = httpx.AsyncClient(base_url="http://comfy.test", transport=httpx.MockTransport(handler))
        cfg = ComfyUIConfig(
            base_url="http://comfy.test",
            workflow_file=str(wf_path),
            tokens={"POSITIVE": "default", "NEGATIVE": "default negative"},
            overrides={"3": {"filename_prefix": "eva-test"}},
            use_websocket=False,
            release_after=True,
        )
        provider = ComfyUIProvider(cfg, client=client)
        assert await provider.health()
        out = await provider.generate_image(tmp_path / "out.png", prompt="custom prompt", negative="bad")
        assert out.read_bytes().startswith(b"\x89PNG")
        await provider.close()

    asyncio.run(run())


def test_liveportrait_and_musetalk_check_and_command_failure(tmp_path: Path):
    lp = LivePortraitProvider(LivePortraitConfig(repo_dir=str(tmp_path / "missing")))
    assert not lp.check()["ok"]
    mt = MuseTalkProvider(MuseTalkConfig(repo_dir=str(tmp_path / "missing")))
    assert not mt.check()["ok"]

    async def run():
        try:
            await lp.generate(tmp_path / "a.png", tmp_path / "b.mp4", tmp_path / "out.mp4")
        except ProviderError as exc:
            assert exc.code == "liveportrait_not_configured"
        else:
            raise AssertionError("should raise")
        try:
            await mt.generate(tmp_path / "b.mp4", tmp_path / "c.wav", tmp_path / "out.mp4")
        except ProviderError as exc:
            assert exc.code == "musetalk_not_configured"
        else:
            raise AssertionError("should raise")

    asyncio.run(run())


def test_format_args_missing_placeholder_and_process_timeout(tmp_path: Path):
    try:
        format_args(["{missing}"], {"a": 1})
    except ProviderError as exc:
        assert exc.code == "template_error"
    else:
        raise AssertionError("should raise")

    async def run():
        res = await run_process(["python3", "-c", "print('hello')"], timeout=10)
        assert res.returncode == 0 and "hello" in res.stdout
        try:
            await run_process(["python3", "-c", "import time; time.sleep(5)"], timeout=0.3)
        except ProviderError as exc:
            assert exc.code == "command_timeout" and exc.retryable
        else:
            raise AssertionError("should raise")

    asyncio.run(run())
