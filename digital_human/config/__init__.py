"""数字人引擎配置：dataclass + YAML 加载。

相对路径一律相对于 avatar.yaml 所在目录解析。CPU/GPU 主机上用真实路径覆盖即可。
"""

from __future__ import annotations

import os
from dataclasses import dataclass, field, fields, is_dataclass
from pathlib import Path
from typing import Any, get_type_hints

import yaml


@dataclass
class ServerConfig:
    host: str = "127.0.0.1"
    port: int = 8765
    # 空 = 不校验。绑定 0.0.0.0 给手机访问时务必设置一个随机 key。
    api_key: str = ""
    data_dir: str = ""
    cors_origins: list[str] = field(default_factory=lambda: ["*"])


@dataclass
class OllamaConfig:
    base_url: str = "http://127.0.0.1:11434"
    # 空 = 启动后自动从 /api/tags 匹配 model_match（不假设模型名一定是 MiniMax H3）
    model: str = ""
    model_match: list[str] = field(default_factory=lambda: ["minimax", "h3"])
    timeout_s: float = 120.0
    temperature: float = 0.7
    keep_alive: str = ""


@dataclass
class ComfyUIConfig:
    base_url: str = "http://127.0.0.1:8188"
    # ComfyUI 导出的「Save (API Format)」工作流 JSON
    workflow_file: str = ""
    # 把工作流字符串里的 {{KEY}} 替换成这里的值
    tokens: dict[str, str] = field(default_factory=dict)
    # 直接写死节点输入：{"6": {"seed": 123}}（节点 id -> inputs 覆盖）
    overrides: dict[str, dict[str, Any]] = field(default_factory=dict)
    # 空 = 取 outputs 里第一个带 images 的节点
    output_node: str = ""
    timeout_s: float = 300.0
    poll_interval_s: float = 1.0
    use_websocket: bool = True
    release_after: bool = True


@dataclass
class F5Config:
    # mode: command（调用官方 f5-tts 命令行，生成 wav）
    mode: str = "command"
    python: str = "python"
    repo_dir: str = ""
    command: list[str] = field(
        default_factory=lambda: [
            "-m",
            "f5_tts.infer.infer_cli",
            "--model",
            "F5TTS_v1_Base",
            "--ref_audio",
            "{ref_audio}",
            "--ref_text",
            "{ref_text}",
            "--gen_text",
            "{text}",
            "--output_dir",
            "{output_dir}",
            "--speed",
            "{speed}",
        ]
    )


@dataclass
class CosyVoiceConfig:
    # mode: http（官方 fastapi 推理服务）| command
    mode: str = "http"
    url: str = "http://127.0.0.1:50000/inference_zero_shot"
    python: str = "python"
    repo_dir: str = ""
    command: list[str] = field(default_factory=list)
    headers: dict[str, str] = field(default_factory=dict)
    # 表单字段模板，例如 {"tts_text": "{text}", "prompt_text": "{ref_text}", "speed": "{speed}"}
    fields: dict[str, str] = field(
        default_factory=lambda: {"tts_text": "{text}", "prompt_text": "{ref_text}", "speed": "{speed}"}
    )
    # 文件字段模板，例如 {"prompt_wav": "{ref_audio}"}
    files: dict[str, str] = field(default_factory=lambda: {"prompt_wav": "{ref_audio}"})
    timeout_s: float = 180.0


@dataclass
class TtsConfig:
    # f5tts | cosyvoice | none
    provider: str = "f5tts"
    voice_id: str = "eva_default"
    speed: float = 1.0
    # 已获授权的参考音频及其文字（逐字稿）
    reference_audio: str = ""
    reference_text: str = ""
    # 0 = 不限制；>0 时超过的朗读文本会被截断（字幕同源）
    max_chars: int = 0
    timeout_s: float = 180.0
    f5tts: F5Config = field(default_factory=F5Config)
    cosyvoice: CosyVoiceConfig = field(default_factory=CosyVoiceConfig)


@dataclass
class LivePortraitConfig:
    enabled: bool = True
    repo_dir: str = ""
    python: str = "python"
    script: str = "inference.py"
    # python 之后的参数；占位符：{script} {source} {driving} {output_dir} {repo_dir}
    command: list[str] = field(
        default_factory=lambda: [
            "{script}",
            "-s",
            "{source}",
            "-d",
            "{driving}",
            "-o",
            "{output_dir}",
            "--flag_use_cuda",
        ]
    )
    timeout_s: float = 600.0


@dataclass
class MuseTalkConfig:
    enabled: bool = True
    repo_dir: str = ""
    python: str = "python"
    task_name: str = "task_0"
    # 占位符：{inference_config} {result_dir} {video} {audio} {repo_dir} {task_dir} {output} {python}
    command: list[str] = field(
        default_factory=lambda: [
            "-m",
            "scripts.inference",
            "--inference_config",
            "{inference_config}",
            "--result_dir",
            "{result_dir}",
            "--unet_model_path",
            "{repo_dir}/models/musetalkV15/unet.pth",
            "--unet_config",
            "{repo_dir}/models/musetalkV15/musetalk.json",
            "--whisper_dir",
            "{repo_dir}/models/whisper",
            "--vae_type",
            "sd-vae-ft-mse",
        ]
    )
    # 生成给 MuseTalk 的 inference yaml 模板（占位符 {video} {audio}）
    inference_config: str = 'task_0:\n  video_path: "{video}"\n  audio_path: "{audio}"\n'
    timeout_s: float = 600.0


@dataclass
class SubtitleConfig:
    enabled: bool = True
    # True = 烧录进画面；False = 只生成 .srt 与分段 cues
    burn: bool = True
    max_chars_per_line: int = 18


@dataclass
class VideoConfig:
    # 0 = 保持原分辨率 / 帧率
    width: int = 0
    height: int = 0
    fps: int = 0
    crf: int = 20
    preset: str = "veryfast"
    audio_bitrate: str = "192k"
    audio_sample_rate: int = 44100
    ffmpeg: str = "ffmpeg"
    ffprobe: str = "ffprobe"
    timeout_s: float = 300.0
    subtitles: SubtitleConfig = field(default_factory=SubtitleConfig)


@dataclass
class CacheConfig:
    dir: str = ""
    max_bytes: int = 4 * 1024**3
    enabled: bool = True


@dataclass
class QueueConfig:
    # 4070 只有 16GB：默认串行执行所有重型任务
    concurrency: int = 1
    task_timeout_s: float = 900.0
    max_attempts: int = 2
    retry_backoff_s: float = 2.0


@dataclass
class GpuConfig:
    # 阶段切换时让 ComfyUI 卸载模型（POST /free），把显存让给 TTS/MuseTalk
    release_between_stages: bool = True


@dataclass
class AssetsConfig:
    dir: str = ""
    portrait_image: str = ""   # 高清人物母版（ComfyUI + LoRA 生成）
    driving_video: str = ""    # 已授权的人物参考视频（驱动 LivePortrait）
    lipsync_video: str = ""    # 适合直接驱动口型的原视频（优先于 LivePortrait）
    base_video: str = ""       # 预生成的基础说话视频
    idle_video: str = ""       # 待机循环视频 idle.mp4


@dataclass
class AvatarConfig:
    server: ServerConfig = field(default_factory=ServerConfig)
    ollama: OllamaConfig = field(default_factory=OllamaConfig)
    comfyui: ComfyUIConfig = field(default_factory=ComfyUIConfig)
    tts: TtsConfig = field(default_factory=TtsConfig)
    liveportrait: LivePortraitConfig = field(default_factory=LivePortraitConfig)
    musetalk: MuseTalkConfig = field(default_factory=MuseTalkConfig)
    video: VideoConfig = field(default_factory=VideoConfig)
    cache: CacheConfig = field(default_factory=CacheConfig)
    queue: QueueConfig = field(default_factory=QueueConfig)
    gpu: GpuConfig = field(default_factory=GpuConfig)
    assets: AssetsConfig = field(default_factory=AssetsConfig)

    @property
    def data_dir(self) -> Path:
        return Path(self.server.data_dir)

    @property
    def media_dir(self) -> Path:
        return self.data_dir / "media"

    @property
    def tasks_dir(self) -> Path:
        return self.data_dir / "tasks"

    @property
    def work_dir(self) -> Path:
        return self.data_dir / "work"

    @property
    def assets_dir(self) -> Path:
        return Path(self.assets.dir)


def _from_dict(cls: type, data: Any) -> Any:
    if data is None:
        return cls()
    if not isinstance(data, dict):
        raise ValueError(f"配置节 {cls.__name__} 必须是对象")
    hints = get_type_hints(cls)
    kwargs: dict[str, Any] = {}
    for f in fields(cls):
        if f.name not in data:
            continue
        value = data[f.name]
        hint = hints.get(f.name)
        if isinstance(value, dict) and isinstance(hint, type) and is_dataclass(hint):
            value = _from_dict(hint, value)
        kwargs[f.name] = value
    return cls(**kwargs)


def _resolve(path_str: str, base: Path) -> str:
    if not path_str:
        return path_str
    candidate = Path(path_str).expanduser()
    if not candidate.is_absolute():
        candidate = base / candidate
    return str(candidate.resolve())


def _resolve_maybe_command(value: str, base: Path) -> str:
    """命令名（如 python/ffmpeg）保持原样；带路径分隔符的相对路径按 base 解析。"""
    if not value or os.sep in value or "/" in value or value.startswith("."):
        return _resolve(value, base)
    return value


def default_config_path() -> Path:
    return Path(__file__).with_name("avatar.yaml")


def load_config(path: str | os.PathLike[str] | None = None) -> AvatarConfig:
    cfg_path = Path(path) if path else default_config_path()
    base = cfg_path.resolve().parent
    raw = yaml.safe_load(cfg_path.read_text(encoding="utf-8")) or {}
    cfg: AvatarConfig = _from_dict(AvatarConfig, raw)

    data_dir = _resolve(cfg.server.data_dir or "../data", base)
    cfg.server.data_dir = data_dir
    cfg.cache.dir = _resolve(cfg.cache.dir or "cache", Path(data_dir))
    cfg.assets.dir = _resolve(cfg.assets.dir or "assets", Path(data_dir))
    for name in ("portrait_image", "driving_video", "lipsync_video", "base_video", "idle_video"):
        setattr(cfg.assets, name, _resolve(getattr(cfg.assets, name), base))
    if cfg.comfyui.workflow_file:
        cfg.comfyui.workflow_file = _resolve(cfg.comfyui.workflow_file, base)

    cfg.tts.reference_audio = _resolve(cfg.tts.reference_audio, base)
    cfg.tts.f5tts.repo_dir = _resolve(cfg.tts.f5tts.repo_dir, base)
    cfg.tts.cosyvoice.repo_dir = _resolve(cfg.tts.cosyvoice.repo_dir, base)
    cfg.tts.f5tts.python = _resolve_maybe_command(cfg.tts.f5tts.python, base)
    cfg.tts.cosyvoice.python = _resolve_maybe_command(cfg.tts.cosyvoice.python, base)
    cfg.liveportrait.repo_dir = _resolve(cfg.liveportrait.repo_dir, base)
    cfg.liveportrait.python = _resolve_maybe_command(cfg.liveportrait.python, base)
    cfg.musetalk.repo_dir = _resolve(cfg.musetalk.repo_dir, base)
    cfg.musetalk.python = _resolve_maybe_command(cfg.musetalk.python, base)
    return cfg
