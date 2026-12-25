# EVA Agent

A modified DeepSeek Harness mobile client based on [ccch1mneyyy/dsh-Go](https://github.com/ccch1mneyyy/dsh-go), supporting Android / iOS / HarmonyOS.

> Many thanks to the original author [ccch1mneyyy](https://github.com/ccch1mneyyy) for open-sourcing DSH Go! This is a derivative work, not an official DSH Go repository. The main code remains AGPL-3.0, while `sdk/` and `examples/` are MIT. See [ATTRIBUTION.md](ATTRIBUTION.md).

<p align="center">
  <img src="docs/assets/eva/light-home.jpg" width="30%" alt="EVA Agent light home">
  <img src="docs/assets/eva/dark-cockpit.jpg" width="30%" alt="EVA Agent dark command terminal">
  <img src="docs/assets/eva/hive-light.jpg" width="30%" alt="EVA Agent hive command center">
</p>

## Download

- Android arm64 package: [latest APK](https://github.com/lizhen6361396as-hash/eva-agent/releases/latest/download/eva-agent-2.1.0-arm64.apk)
- All versions: [Releases](https://github.com/lizhen6361396as-hash/eva-agent/releases)

## Highlights

- **EVA dual UI**: light NERV archive home / dark command terminal, seven-segment clock and battery, Asuka & Rei theme.
- **Hive command center**: multi-model collaboration groups, board tasks, group links with direct APK launch.
- **Full capability**: keeps DSH Go's on-device engine, remote hosts, phone control, sharing, plugins, and multi-platform builds.
- **Standalone variant**: app name `EVA Agent`, package `io.github.ccch1mneyyy.dsh_app.eva`, scheme `evaagent`.

## Build

- Manually run **EVA Agent APK (artifact only)** in GitHub Actions and download the APK from the artifact.
- Signing Secrets: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`; if unset, the workflow generates an ephemeral release certificate.
- Full build and platform docs: [docs/release.md](docs/release.md), [app/ios/README.md](app/ios/README.md), [app/ohos/README.md](app/ohos/README.md).

## Docs

- [User guide](docs/guide/README.md)
- [Architecture](docs/architecture.md)
- [Plugin development](docs/plugins/README.md)
- [Upstream DSH Go](https://github.com/ccch1mneyyy/dsh-go)

## License & Thanks

The main code is licensed under [AGPL-3.0](LICENSE); `sdk/` and `examples/` are MIT. Upstream copyrights, asset restrictions, and third-party notices remain in effect: see [ATTRIBUTION.md](ATTRIBUTION.md), [ASSETS.md](ASSETS.md), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Thanks to DSH Go author [ccch1mneyyy](https://github.com/ccch1mneyyy) for the open-source work.
