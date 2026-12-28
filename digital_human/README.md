# EVA 真人数字人引擎（Digital Human Engine）

独立于 EVA Agent 对话核心的预渲染数字人引擎：把一条 AI 回答变成**带中文口型、字幕和声音的 MP4**，并提供待机动画。

```
文本/回答 ──> 表现指令校验(emotion_engine) ──> TTS(WAV) ──> MuseTalk(口型) ──> FFmpeg ──> MP4
                                         └─ 无可用基础视频时：LivePortrait(人物母版 + 参考视频) 生成 base/idle
人物母版与高清立绘：ComfyUI + 已有 LoRA（按需调用，不逐字重绘）
```

## 1. 与 EVA Agent 的关系（先看清楚现状）

- EVA Agent 本体是 **Flutter（Dart）+ Riverpod 3.4.3** 的手机 App，聊天/外部 Agent 走内嵌 DSH 运行时；App 没有 Python 后端。
- 因此本服务是仓库内新增的**独立 Python 服务**（`digital_human/`），跑在 GPU 主机（RTX 4070）上；手机 App 只通过 HTTP 访问它。
- App 侧新增模块在 `app/lib/digital_human/`，不改 Agent 核心：
  - 对话页右上角数字人展示层（`EvaDigitalHumanLayer`，只在 EVA 构建 `evaUiBuild` 下显示）；
  - 操作台抽屉新增「真人数字人」入口（连接配置 / 开关 / 预览）；
  - 关闭开关或关闭面板即恢复普通聊天模式，渲染失败也只影响小面板。
- 现有能力复用：`app/lib/media/video.dart` 的 `MediaVideoChannel`（原生纹理播放，无需新增依赖）、`path_provider`、`shared_preferences`、EVA 现有抽屉组件。
- 不改红线：没有动聊天页气泡、胶囊、壁纸、时钟等任何已定案视觉。

## 2. 目录

```
digital_human/
  config/avatar.yaml         # 全部可调参数（相对路径按本文件所在目录解析）
  models/avatar_task.py      # 任务、状态、表现指令、统一返回体
  providers/                 # 独立 Provider 层
    ollama_provider.py       # GET /api/tags 自动发现模型 + POST /api/chat
    comfyui_provider.py      # /prompt、/history、/view、/free + 可选 WebSocket
    tts_provider.py          # F5-TTS(command) / CosyVoice(HTTP|command) -> WAV
    liveportrait_provider.py # 官方仓库子进程 -> 待机/基础视频
    musetalk_provider.py     # 官方仓库子进程 -> 口型视频
  services/
    emotion_engine.py        # Agent 表现协议、JSON 校验回退、朗读文本清洗、字幕分句
    cache_service.py         # 内容寻址缓存（音频/口型/成片，LRU 上限）
    gpu_queue.py             # 默认串行的 GPU 任务队列
    task_store.py            # 任务 JSON 持久化（原子写）
    render_service.py        # 渲染流水线
    video_composer.py        # FFmpeg 合成（缩放/字幕/AAC/MP4）
    avatar_controller.py     # 任务生命周期：取消/重试/超时/素材/鉴权外查询
  api/avatar_routes.py       # /api/avatar/* 路由
  main.py                    # FastAPI 组装
  doctor.py                  # 第一阶段环境体检
  tests/                     # 32 个用例（无 GPU 可跑）
```

App 侧新增：

```
app/lib/digital_human/
  digital_human_state.dart   # 配置持久化（服务地址 / API Key / 开关 / 声音 / 语速）
  digital_human_client.dart  # HTTP 客户端（dart:io，零新依赖）
  digital_human_stage.dart   # 对话页展示层：待机循环、自动播报、字幕、自动回待机
  digital_human_page.dart    # 「真人数字人」配置与预览页
```

## 3. 快速开始（GPU 主机，仓库根目录）

```bash
cd eva-agent                   # 或者你的仓库路径
python3 -m venv digital_human/.venv
source digital_human/.venv/bin/activate
pip install -r digital_human/requirements.txt

# 1) 按实际路径修改 digital_human/config/avatar.yaml
#    至少要改：tts 参考音频、ComfyUI 工作流、LivePortrait/MuseTalk 仓库路径、assets 素材

# 2) 环境体检（确认 Ollama / ComfyUI / 仓库 / FFmpeg / 显存）
python -m digital_human.doctor

# 3) 启动服务（手机需要局域网访问时把 host 改为 0.0.0.0 并设置 server.api_key）
uvicorn digital_human.main:create_app --factory --host 0.0.0.0 --port 8765
```

服务默认数据目录 `digital_human/data/`（已 gitignore）：`tasks/`、`media/`、`cache/`、`work/`、`assets/`。

Windows 上把命令里的 `python` 换成 `py -3`，路径注意 YAML 里用正斜杠 `/` 或双引号。

## 4. 分阶段实施与验证

> 本文档写作环境是 Android 手机（proot Ubuntu），**没有** `nvidia-smi`、Ollama、ComfyUI 与本机 GPU；以下“实机验证”必须在你那台 RTX 4070 主机上执行。手机环境能验证的是：服务代码、API、任务流水线（用替身 Provider + 真 FFmpeg），已跑通 32 个测试。

### 第一阶段 · 基础连接

1. 核实显存：`nvidia-smi --query-gpu=name,memory.total,memory.free --format=csv`
2. Ollama：
   ```bash
   curl http://127.0.0.1:11434/api/tags
   curl http://127.0.0.1:11434/api/chat -d '{"model":"<tags 里的实际名字>","messages":[{"role":"user","content":"hi"}],"stream":false}'
   ```
   不要假设模型名；`avatar.yaml` 的 `ollama.model` 留空时服务会自动按 `minimax`,`h3` 匹配 `/api/tags`，找不到会在错误里列出可用模型。
3. ComfyUI：浏览器或 `curl http://127.0.0.1:8188/system_stats` 确认在线；在 ComfyUI 里打开你**已训练 LoRA 的工作流** → 菜单「Save (API Format)」→ 存为 `digital_human/workflows/eva_portrait_api.json`。
   - 工作流字符串里想动态替换的位置写 `{{POSITIVE}}` / `{{NEGATIVE}}` / `{{PROMPT}}` 等，值填在 `comfyui.tokens`；
   - 想固定覆盖节点输入（如 seed、ckpt 名）写 `comfyui.overrides: {"6": {"seed": 123}}`，节点 id 看 API Format JSON 的顶层键。
4. 一键体检：`python -m digital_human.doctor`；输出 JSON 里 `ollama.ok`、`comfyui.ok`、`ffmpeg.ok` 都应为 true。
5. 调一次 LoRA 出图验证：
   ```bash
   curl -X POST http://127.0.0.1:8765/api/avatar/assets/portrait \
     -H 'Content-Type: application/json' \
     -d '{"prompt":"1girl, Asuka Langley, solo, upper body, soft light"}'
   ```
   成功后生成到 `digital_human/data/assets/portrait_*.png`（若手机要访问请用主机局域网 IP）。

### 第二阶段 · 数字人素材

1. 人物母版：用上面接口 / 现有 LoRA 工作流生成一张高清立绘，复制到 `assets/portrait_image` 所指路径。
2. 参考视频：把你已有的人物视频放到 `assets/driving_video`；如果这段视频本身张嘴清晰、适合直接对口型，把它同时填到 `assets.lipsync_video`（优先级最高，会省掉 LivePortrait）。
3. 部署 LivePortrait（官方仓库 + 权重，见第 8 节许可），把 `liveportrait.repo_dir` / `python` 指到本地虚拟环境；默认命令参数是 `inference.py -s {source} -d {driving} -o {output_dir} --flag_use_cuda`，若你本地版本参数不同，以仓库 README 为准改 `liveportrait.command`。
4. 生成待机动画：
   ```bash
   curl -X POST http://127.0.0.1:8765/api/avatar/assets/idle
   ```
   产物：`data/assets/idle.mp4`（LivePortrait 输出 → FFmpeg 无音轨 H.264 MP4，供 App 循环播放）。若已有现成待机视频，直接放 `assets/idle_video` 即可跳过。

### 第三阶段 · 说话能力

1. 二选一部署 TTS（见第 8 节许可核对）：
   - **F5-TTS**：`tts.provider: f5tts`，按官方仓库安装后填 `tts.f5tts.python` / `repo_dir`；命令模板默认 `-m f5_tts.infer.infer_cli ... --output_dir {output_dir} --speed {speed}`，运行后自动找最新 WAV 回传。
   - **CosyVoice**：`tts.provider: cosyvoice`，`cosyvoice.mode: http` 或 `command`；HTTP 模式默认按官方 `inference_zero_shot` 的字段表（`tts_text` / `prompt_text` / `prompt_wav`），按你部署版本的字段名改 `cosyvoice.fields/files`。
   - 参考音频必须是你**已获授权**的声音素材，逐字稿填 `tts.reference_text`。
2. 部署 MuseTalk（官方仓库 + 权重），填 `musetalk.repo_dir` / `python`；默认命令按 v1.5 布局（`models/musetalkV15/...`、`models/whisper`、`--vae_type sd-vae-ft-mse`），以你本地版本 README 为准改 `musetalk.command` 与 `musetalk.inference_config`（生成供它读取的视频+音频 YAML）。
3. 端到端渲染：
   ```bash
   curl -X POST http://127.0.0.1:8765/api/avatar/render -H 'Content-Type: application/json' \
     -d '{"text":"今天有三件事情需要关注。","emotion":"neutral","expression":"gentle"}'
   # 记下 task_id，轮询：
   curl http://127.0.0.1:8765/api/avatar/task/<task_id>
   # status=COMPLETED 后：video_url=/media/<task_id>.mp4
   ```

### 第四阶段 · EVA 集成（代码已完成，待在 GPU 主机上走一遍云编译并实机验证）

App 内操作：操作台抽屉 → 「真人数字人」→ 填服务地址（如 `http://192.168.1.10:8765`）与 API Key → 打开「启用数字人模式」→ 保存并测试连接 → 回到对话页。

- 对话页右上角出现 128px 宽的数字人小舞台：新回复到来时自动申请渲染、播报、显示字幕（按服务端返回的 cues 与播放进度同步），播完自动回待机循环；
- 面板标题显示当前表现状态（待机/倾听/思考/说话/开心/严肃），右上角 × 一键关闭并持久化关闭状态；
- 等待渲染时仍播放待机视频；服务不可用时面板只显示「未连接」提示并可点重试，不影响聊天；
- 待在手机实机验证的点：原生纹理视频在现有 `MediaVideoChannel` 下循环播放、App 切后台/回前台后的句柄状态、与聊天滚动/胶囊的遮挡关系。

渲染是异步任务（HTTP 202 + 轮询），不阻塞任何聊天线程。`GET /api/avatar/task/{id}` 的 `status` 依次经过 `CREATED → GENERATING_TEXT → GENERATING_AUDIO → GENERATING_VIDEO → COMPOSING → COMPLETED`（若直接给 text 会跳过纯等待的生成文本细分），失败为 `FAILED`，取消为 `CANCELLED`。

## 5. API 一览

鉴权：设置了 `server.api_key` 后，除 `/api/avatar/health` 外都要带 `X-API-Key` 头（或 `?api_key=`）。

| 方法 | 路径 | 作用 |
|---|---|---|
| POST | `/api/avatar/render` | 创建数字人视频任务（传 `text`，或 `generate_text:true` 并提供 `messages`）；返回统一任务体 |
| POST | `/api/avatar/preview` | 预览：不带 text 时用内置预览台词；`render_mode=preview` |
| GET | `/api/avatar/task/{id}` | 查询任务（统一返回体：`task_id/status/video_url/duration/...`） |
| DELETE | `/api/avatar/task/{id}` | 取消任务 |
| POST | `/api/avatar/task/{id}/retry` | 重试 `FAILED/CANCELLED` 任务 |
| GET | `/api/avatar/tasks?limit=20` | 最近任务 |
| GET | `/api/avatar/assets` | 素材列表（role: idle/portrait/driving/lipsync/base/voice/library，含 url） |
| POST | `/api/avatar/assets/idle` | 用 LivePortrait 生成待机视频 idle.mp4 |
| POST | `/api/avatar/assets/portrait` | 用 ComfyUI + 现有 LoRA 工作流出母版图 |
| GET | `/api/avatar/video/{id}` | 下载成片 MP4（未完成返回 409） |
| GET | `/api/avatar/task/{id}/audio`、`/subtitle` | 下载 WAV 与 SRT |
| GET | `/api/avatar/asset/{role\|library:name}` | 取素材文件（待机/母版/参考/成片） |
| GET | `/api/avatar/health` | 服务/队列状态（无需 Key） |

统一任务返回（节选）：

```json
{
  "task_id": "eva_001",
  "status": "COMPLETED",
  "video_url": "/media/eva_001.mp4",
  "duration": 8.5,
  "directive": {"text": "今天有三件事情需要关注。", "emotion": "neutral",
                "expression": "gentle", "action": "speaking",
                "voice_id": "eva_default", "render_mode": "pre_render"},
  "subtitles": [{"start_s": 0.0, "end_s": 1.2, "text": "今天有三件事情需要关注。"}],
  "error": null, "progress": 1.0, "attempts": 1, "cache_hit": false
}
```

错误统一为 `{"error":{"code","message","detail","retryable"}}` 或 FastAPI 的 `{"detail": ...}`。

## 6. Agent 输出协议

- 服务端用 `emotion_engine.protocol_system_prompt()` 要求模型**只输出一个 JSON 对象**：`text/emotion/expression/action/voice_id/render_mode`；
- 解析支持整段 JSON、Markdown 代码块里的 JSON、以及正文中混入 JSON 的兜底扫描；
- **任何解析失败**都回退到默认表现参数（`neutral/gentle/speaking/pre_render`），原文保留为 `text`，绝不打断对话；
- 不识别的 emotion/expression/action 会被归一化到合法值；
- 如果 EVA 侧已经拿到模型输出的指令字段，可直接放进 `POST /api/avatar/render` 的 `emotion/expression/action/voice_id`，服务端以请求显式覆盖为准；`use_llm_directive=true` 时会额外让 Ollama 为既有回答补全指令（失败自动回退启发式）；
- 只要直接传 `text`（EVA App 当前做法），服务端用本地启发式推导表现参数，不额外增加一次大模型调用。

## 7. GPU 资源管理

- 所有重型渲染任务经 `GpuQueue` 串行执行（`queue.concurrency: 1`），不会同时加载 ComfyUI/TTS/MuseTalk/LivePortrait 的大模型；HTTP 立即返回 202。
- `gpu.release_between_stages: true` 且 ComfyUI `release_after: true` 时，每次渲染开始前调用 ComfyUI `POST /free {"unload_models": true, "free_memory": true}` 把显存让出来。
- 子进程型 Provider 每次做完即退出，显存自动归还；`run_process` 在超时或任务取消时杀掉整个进程组。
- 内容寻址缓存：TTS（文本+声音+语速+参考音频指纹）、LivePortrait 基础视频、MuseTalk 口型视频、最终 MP4 全部可命中；缓存上限 `cache.max_bytes`（默认 4GB），超出按 LRU 淘汰。
- 任务级超时 `queue.task_timeout_s`（默认 900s）；单 Provider 另有超时；可重试错误自动重试 `queue.max_attempts` 次并记录每次 attempt。

## 8. 检查许可（下载模型前务必逐项确认）

| 组件 | 代码仓库 | 需要核对的内容 |
|---|---|---|
| F5-TTS | https://github.com/SWivid/F5-TTS | 仓库 LICENSE 与所选权重（HuggingFace/ModelScope 模型卡）是否限制商用；参考音频授权 |
| CosyVoice | https://github.com/FunAudioLLM/CosyVoice | 仓库 LICENSE 与具体模型权重许可；声音克隆素材授权 |
| MuseTalk | https://github.com/TMElyralab/MuseTalk | 代码许可证与权重使用条款（面部模型、VAE、Whisper 等依赖各自许可） |
| LivePortrait | https://github.com/KwaiVGI/LivePortrait | 代码许可证、权重条款及第三方人脸检测模型许可 |
| ComfyUI 工作流中的底模/LoRA | 你本地已有 | 底模和 LoRA 的授权范围；人物素材肖像权 |

本服务不替你打包任何权重。README/模型卡以你下载时页面为准；若仅内部个人使用也建议留一份版本与许可记录。

## 9. 测试（无需 GPU）

```bash
cd eva-agent
python -m pytest digital_human/tests -q
```

覆盖：表现协议解析与回退、朗读文本清洗、字幕分句、缓存 LRU、Ollama/ComfyUI（MockTransport）、命令模板与子进程超时、FFmpeg 合成（本机有 ffmpeg 时真实跑一遍）、完整 API 流水线（替身 TTS/MuseTalk）、缓存命中、失败记录与重试、任务取消、API Key 鉴权。当前 32 个用例全部通过。

## 10. 已知限制与注意

- MuseTalk 是在给定视频上改口型（面部位），不是整段数字人重渲染；成片清晰度上限取决于传入的基础视频。
- 待机动画若来自 LivePortrait，首尾帧未必自然无缝，本服务只做统一编码；需要更自然的循环可在驱动视频上裁剪/做往复（ping-pong）后再喂入。
- 生成视频的长短由朗读文本决定；如果回答很长，建议在 EVA 侧只把要朗读的摘要送给数字人（`tts.max_chars` 也可硬截断），避免单条任务过久。
- 摄像头/麦克风与 GPU 主机全部走局域网 HTTP：请设置 `server.api_key`，不要把服务端口暴露到公网。
- App 端新增 Dart 代码已在手机上下载 Dart 3.14 SDK 做过解析检查，但本机没有 Flutter SDK，**整包编译与实机播放需走 GitHub Actions 云编译后在手机上验证**。
