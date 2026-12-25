# EVA Agent

基于 [ccch1mneyyy/dsh-Go](https://github.com/ccch1mneyyy/dsh-go) 源码魔改的 DeepSeek Harness 移动端，支持 Android / iOS / HarmonyOS。

> 感谢原作者 [ccch1mneyyy](https://github.com/ccch1mneyyy) 的无私开源！本项目是二次创作版本，不是 DSH Go 官方仓库。主体代码沿用 AGPL-3.0，`sdk/` 与 `examples/` 为 MIT，详见 [ATTRIBUTION.md](ATTRIBUTION.md)。

<p align="center">
  <img src="docs/assets/eva/light-home.jpg" width="30%" alt="EVA Agent 浅色首页">
  <img src="docs/assets/eva/dark-cockpit.jpg" width="30%" alt="EVA Agent 深色指令终端">
  <img src="docs/assets/eva/hive-light.jpg" width="30%" alt="EVA Agent 蜂巢指挥部">
</p>

## 下载

- Android arm64 安装包：[最新版 APK](https://github.com/lizhen6361396as-hash/eva-agent/releases/latest/download/eva-agent-2.1.0-arm64.apk)
- 所有版本：[Releases](https://github.com/lizhen6361396as-hash/eva-agent/releases)

## 特点

- **EVA 双 UI**：浅色 NERV 档案首页 / 深色指令终端，七段时钟与电量、明日香 & 绫波丽主题。
- **蜂巢指挥部**：多模型协作群、看板任务、群聊链接与 APK 直开。
- **完整能力**：保留 DSH Go 的本机引擎、远程主机、手机操控、分享、插件与三端构建。
- **独立变体**：应用名 `EVA Agent`，包名 `io.github.ccch1mneyyy.dsh_app.eva`，scheme `evaagent`。

## 构建

- 在 GitHub Actions 手动运行 **EVA Agent APK (artifact only)**，从 artifact 下载 APK。
- 签名 Secrets：`KEYSTORE_BASE64`、`KEYSTORE_PASSWORD`、`KEY_ALIAS`、`KEY_PASSWORD`；未配置时工作流会生成临时 release 证书。
- 完整构建与三端说明见 [docs/release.md](docs/release.md)、[app/ios/README.md](app/ios/README.md)、[app/ohos/README.md](app/ohos/README.md)。

## 文档

- [使用指南](docs/guide/README.md)
- [架构](docs/architecture.md)
- [插件开发](docs/plugins/README.md)
- [上游 DSH Go](https://github.com/ccch1mneyyy/dsh-go)

## 许可与致谢

主体代码采用 [AGPL-3.0](LICENSE)，`sdk/` 与 `examples/` 为 MIT。上游版权、素材限制与第三方声明继续保留，见 [ATTRIBUTION.md](ATTRIBUTION.md)、[ASSETS.md](ASSETS.md)、[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

感谢 DSH Go 原作者 [ccch1mneyyy](https://github.com/ccch1mneyyy) 的开源工作。
