# LoxCloud

基于 [concord-net/FlClash](https://github.com/concord-net/FlClash) 的 LoxCloud 多平台客户端，覆盖 Android、Windows、macOS
与 Linux。本仓库是下游分支，在上游基础上改造品牌、接入 LoxCloud 账号与托管订阅。

完整文档以英文版为准：[README.md](README.md)。这里只记录中文用户最容易踩的几处差异。

## 上游基线

| | |
| --- | --- |
| 上游项目 | [concord-net/FlClash](https://github.com/concord-net/FlClash) |
| 上游版本 | **`v0.9.7`** |
| 上游 commit | `d488ab617865816df06690b39a98f5a14c9b7f46` |

两个 submodule 均使用 HTTPS 地址，无需部署密钥：

| 路径 | 仓库 | 锁定 commit |
| --- | --- | --- |
| `concord` | [concord-net/concord](https://github.com/concord-net/concord) | `681f54bb28278a28875bfd8bf2304e551f71a5ec` |
| `plugins/prism_ui` | [chen08209/prism_ui](https://github.com/chen08209/prism_ui) | `c661c8040033daac613f12e8bedae0f4d061e69f` |

```bash
git clone --recursive https://github.com/LoxCloud/app-clash.git
cd app-clash
git submodule update --init --recursive
```

## 工具链

Flutter **3.50.3**（Dart 3.14.3）、Go **1.27.3**、Rust **1.99.0**（由
`plugins/native/rust/rust-toolchain.toml` 锁定）。内核只接受这个 Go 版本，装了其他版本时，先运行
`export PATH="$(GOTOOLCHAIN=go1.27.3 go env GOROOT)/bin:$PATH"`，`go` 会自动下载 1.27.3。Linux 桌面构建另需 `libgtk-3-dev`、`ninja-build`、
`libsecret-1-dev`、`cmake`、`clang`、`pkg-config`。

## 构建与测试

```bash
flutter pub get
flutter analyze
flutter test
```

`pubspec.yaml` 的 `hooks` 会在 `pub get` / `test` 期间编译原生代码。其中 `setup.build_assets` 编译 Concord
内核（Rust + Go，耗时很长），只跑 Dart 单测时不需要，可以关掉——CI 也是这么做的：

```bash
yq -i '.hooks.user_defines.setup.build_assets = false' pubspec.yaml
flutter test --timeout=120s --concurrency=4
```

**注意：`native.build_assets` 不能关**——编辑器、`code_forge` 与 IPC 测试都要加载 `libnative.so`，关掉会报
`Editor native library not found` 并让这些测试全部失败。CI 的 `PR gate` 只关 `setup`，并会安装 Rust 缓存与
`libgtk-3-dev`。

推送前请把 hooks 恢复为提交里的默认值（`true`），发布构建需要它们。

完整打包：`dart tool/package.dart android --allow-debug-signing`（`windows`、`macos`、`linux` 不带该参数），产物在
`dist/`。该参数生成调试签名的测试包 `com.loxcloud.clash.dev`；不带时必须配齐正式签名，缺任何一项都会失败。

打包前先运行一次 `tool/fetch_ca_bundle.sh`，取回内核内置的 CA 证书包。

每个发行版本附带完整源码包 `FlClash-<版本>-source.tar.gz`，包含锁定提交的两个子模块，不需要 git，按包内 `SOURCE.md` 即可构建；
`dart tool/package.dart source` 生成 `HEAD` 的源码包。GitHub 自动生成的「Source code」不含子模块，无法构建。

## 品牌与协议常量

对外名称统一为 **`LoxCloud`**，包名统一为 **`com.loxcloud.clash`**。

但 `lib/common/constant.dart` 里的 `appName = 'FlClash'` **不要改**：它是协议值而非品牌——Helper 只接受该名字
目录下的 Core socket，订阅服务端也会在 User-Agent 里匹配它。`appHelperService`、`helperSocketPath`、
`helperUnitName`、`coreFileName`（`FlClashCore`）同理。界面展示一律读 `brandName = 'LoxCloud'`。

## 自更新

上游 FlClash 会从 `concord-net/FlClash` 的 GitHub Releases 自更新，本分支**已完全禁用**：`lib/common/lox_update.dart`
定义了 `LoxUpdateChecker` 扩展点，默认注入 `DisabledLoxUpdateChecker`（空实现，不发任何请求），启动时不再检查更新，
关于页在没有更新源时隐藏检查按钮。后续接入后端 `ClientService/CheckUpdate` 时替换该实现即可。

## 隐私

应用设置中的「免责声明」写明了哪些数据只留在设备上、LoxCloud 会收到哪些数据，以及会访问哪些第三方，文案是 `arb/` 里的
`disclaimerPrivacyContent` 和 `disclaimerServiceDataContent`。应用或服务端发送、记录的内容有变化时，须同步修改各语言文案。

## 支持与安全

- 账号、套餐与付款：在应用中提交工单，或发邮件到 support@loxcloud.com
- 使用交流：[Telegram 群](https://t.me/LoxCloudGroup)
- 安全漏洞：按 [SECURITY.md](SECURITY.md) 私下报告

## 许可证与致谢

沿用上游 **GPL-3.0**（见 [LICENSE](LICENSE)）。本项目基于以下上游项目构建，关于页提供本仓库链接、许可证全文，并保留了它们的链接与致谢：

- [concord-net/FlClash](https://github.com/concord-net/FlClash) — 应用本体，GPL-3.0
- [concord-net/concord](https://github.com/concord-net/concord) — 内核
- [chen08209/prism_ui](https://github.com/chen08209/prism_ui) — 组件库

其余随附的第三方内容见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
