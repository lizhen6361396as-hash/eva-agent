"""EVA Agent 真人数字人引擎（独立服务）。

预渲染流水线：Agent 文本协议 -> TTS -> MuseTalk 口型同步 -> FFmpeg 合成 MP4。
所有重型推理都在 GPU 主机上以独立 Provider 调用，EVA App 只通过 HTTP 取任务与视频。
"""

__version__ = "0.1.0"
