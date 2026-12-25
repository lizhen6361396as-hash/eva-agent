# 来源声明与致谢 / Attribution & Thanks

## 中文

**EVA Agent** 是借鉴 **DSH Go** 源码进行魔改的衍生版本。

| 项目 | 信息 |
| --- | --- |
| 上游项目 | DSH Go |
| 原作者 | [ccch1mneyyy](https://github.com/ccch1mneyyy) |
| 上游仓库 | <https://github.com/ccch1mneyyy/dsh-go> |
| 上游版本基线 | DSH Go 2.1.0 |
| 许可 | AGPL-3.0 为主（`sdk/`、`examples/` 为 MIT），见 [LICENSE](LICENSE) |

感谢原作者 **ccch1mneyyy** 的无私开源与持续投入。本项目的界面与功能改动建立在 DSH Go 的架构、桥接、三端运行时和大量测试之上；没有上游的开源，就没有这个版本。

本仓库的主要改动方向：

- 新增 EVA 双 UI 主题与 NERV 指挥舱/浅色界面、插入栓九宫格、蜂巢字墙等视觉；
- 蜂巢群聊、看板任务、对话/群聊链接与 APK 直开、主题粒子转场；
- 构建变体与发布工作流适配 Android / iOS / HarmonyOS 的 EVA Agent 变体。

本仓库不代表原作者，也不是 DSH Go 官方发布。DSH Go 名称、标识及 Deepy、鲸娘等美术素材的权利与使用限制仍归原作者，详见 [ASSETS.md](ASSETS.md)；第三方组件与素材声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。本项目按 AGPL-3.0 分发，继续保留上游版权与许可声明。

## English

**EVA Agent** is a modified derivative of the **DSH Go** source code.

| Item | Info |
| --- | --- |
| Upstream project | DSH Go |
| Original author | [ccch1mneyyy](https://github.com/ccch1mneyyy) |
| Upstream repository | <https://github.com/ccch1mneyyy/dsh-go> |
| Upstream baseline | DSH Go 2.1.0 |
| License | Primarily AGPL-3.0 (`sdk/` and `examples/` are MIT); see [LICENSE](LICENSE) |

Many thanks to **ccch1mneyyy** for open-sourcing DSH Go and for the continued work on it. The UI and feature changes in this project build on DSH Go's architecture, bridge, multi-platform runtime, and extensive test suite. This version would not exist without the upstream open-source work.

Main areas changed in this repository:

- EVA dual-UI themes, NERV cockpit/light interfaces, entry-plug nine-slice plates, hive letter walls, and related visuals;
- Hive group chat, board tasks, conversation/group links with direct APK launch, and theme particle transitions;
- Build variants and release workflows for the EVA Agent variant on Android / iOS / HarmonyOS.

This repository is not affiliated with or endorsed by the original author, and it is not an official DSH Go release. Rights and usage restrictions for the DSH Go name, marks, and artwork (including Deepy and Whale girl) remain with the original author; see [ASSETS.md](ASSETS.md). Third-party notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This project is distributed under AGPL-3.0 and retains the upstream copyright and license notices.
