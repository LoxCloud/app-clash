# LoxCloud

A multi-platform proxy client for LoxCloud, built on the Concord core. Android, Windows, macOS and Linux.

This repository is a downstream fork of [concord-net/FlClash](https://github.com/concord-net/FlClash), rebranded and
extended with LoxCloud accounts, orders and hosted profiles. The upstream GitHub self-update is disabled here (see
[Self-update](#self-update)).

## Upstream baseline

The tree was imported from an exact upstream tag. Everything below is pinned; a bump is a reviewed change.

| | |
| --- | --- |
| Upstream project | [concord-net/FlClash](https://github.com/concord-net/FlClash) |
| Upstream version | **`v0.9.7`** |
| Upstream commit | `d488ab617865816df06690b39a98f5a14c9b7f46` (2026-12-20) |
| Imported into | `LoxCloud/app-clash`, 2026-12-25 |

## Submodules

Two submodules are vendored, both public and fetched over HTTPS so no deploy key is needed:

| Path | Repository | Pinned commit |
| --- | --- | --- |
| `concord` | [concord-net/concord](https://github.com/concord-net/concord) | `75f4014f32e149732979cf167485820199263400` |
| `plugins/prism_ui` | [chen08209/prism_ui](https://github.com/chen08209/prism_ui) | `c661c8040033daac613f12e8bedae0f4d061e69f` |

Clone with the submodules, or fetch them after a plain clone:

```bash
git clone --recursive https://github.com/LoxCloud/app-clash.git
cd app-clash

# already cloned without them, or to move both to the pinned commits
git submodule update --init --recursive
```

`concord` holds the Core: a Rust workspace that the `setup` build hook compiles, and whose C ABI
`android/core/jni` wraps for Android. Do not patch it in place; a local change there is lost on the next
`git submodule update` and breaks the Core checksum the Helper verifies.

## Toolchain

| Tool | Version | Used for |
| --- | --- | --- |
| Flutter | **3.50.3** (Dart 3.14.3) | the app; `pubspec.yaml` requires `flutter: '>=3.50.0'` |
| Go | **1.27.3** | the Core's `tsnet` support |
| Rust | **1.99.0** (pinned by `plugins/native/rust/rust-toolchain.toml`) | the Core and the `native` plugin |
| Android SDK + NDK | NDK `r28c`, Java 17 | Android builds only |

The Core refuses any other Go version. With another one installed, put 1.27.3 first on `PATH`; `go` fetches it itself:

```bash
export PATH="$(GOTOOLCHAIN=go1.27.3 go env GOROOT)/bin:$PATH"
```

Linux desktop builds also need `libgtk-3-dev`, `ninja-build`, `libsecret-1-dev`, `cmake`, `clang` and `pkg-config`.
CI installs them with `apt`.

## Build and test

```bash
flutter pub get
flutter analyze
flutter test
```

Both `flutter analyze` and `flutter test` run in CI on every pull request to `main` (job `PR gate` in
`.github/workflows/build.yaml`), so they are the checks to keep green.

The `pubspec.yaml` `hooks` section builds native code during `pub get` and `test`:

- `setup.build_assets` compiles the Concord Core (Rust and Go). It takes many minutes and is **not** needed for the
  analyzer or the unit tests.
- `native.build_assets` compiles the Rust `native` plugin. **This one must stay on**: the editor, `code_forge` and IPC
  tests load `libnative.so`, and fail with `Editor native library not found` without it. The `PR gate` job keeps it on
  and installs the Rust cache and `libgtk-3-dev` it needs.

To iterate on Dart alone, turn **only** the Core build off — this is what CI does:

```bash
yq -i '.hooks.user_defines.setup.build_assets = false' pubspec.yaml
flutter test --timeout=120s --concurrency=4
```

Leave the hooks at their committed values (`true`) in anything you push; the release jobs need them.

A full package build, which does compile everything, is:

```bash
dart tool/package.dart android --allow-debug-signing   # or windows, macos, linux without the flag
```

`--allow-debug-signing` makes a test APK, `com.loxcloud.clash.dev`, signed with the debug key. Without it an Android build
needs the release key and stops when any part of it is missing.

The source archive of a release, `FlClash-<version>-source.tar.gz`, holds both submodules at their pinned commits and
builds without git, following its `SOURCE.md`. `dart tool/package.dart source` writes the one of `HEAD`. GitHub's own
"Source code" archives lack the submodules.

`tool/fetch_ca_bundle.sh` puts the CA bundle the Core embeds in place; run it once before packaging.

Packages land in `dist/`. See `dart run tool/package.dart --help` for `--targets` and `--dry-run`.

| Platform | Also needed |
| --- | --- |
| Android | Android SDK with the NDK. `--arch arm64` builds a single ABI. |
| Windows | GCC (MinGW-w64) and Inno Setup 6. |
| macOS | Xcode and Node.js; the script installs `appdmg` through npm. |
| Linux | Debian or Ubuntu; the script apt-installs its packages and downloads `appimagetool`. |

## Branding and protocol constants

The app shows **`LoxCloud`** and installs as **`com.loxcloud.clash`** on all four platforms.

Not everything is renamed. `lib/common/constant.dart` keeps `appName = 'FlClash'` because it is a protocol value,
not a brand: the Helper only accepts a Core socket under a directory of that name, and subscription servers match it
in the User-Agent. The same goes for `appHelperService`, `helperSocketPath`, `helperUnitName` and `coreFileName`
(`FlClashCore`). `brandName = 'LoxCloud'` is what every user-facing surface reads instead.

Changing any of the protocol constants means changing `concord`, `services/helper` and the Android JNI glue
together. `test/tool/app_identity_test.dart` pins both sets so a rename cannot silently break one of them.

## Self-update

Upstream FlClash updates itself from `concord-net/FlClash` GitHub Releases. That is **disabled** in this fork:

- `lib/common/lox_update.dart` defines `LoxUpdateChecker`, the seam an update source plugs into. The shipped
  `DisabledLoxUpdateChecker` is a no-op that makes no request, and it is what `loxUpdateChecker` binds.
- `UpdateAction.checkUpdate()` and `testDownload()` return immediately while the checker is disabled, so nothing
  reaches `api.github.com` or `github.com/concord-net/FlClash`.
- Startup no longer checks for an update, and the About page hides the check button while no source is configured.

`test/providers/lox_update_disabled_test.dart` asserts all of the above. A future backend `ClientService/CheckUpdate`
is what replaces the disabled checker; nothing else has to change.

## Privacy

The app states what stays on the device, what LoxCloud receives and which third parties it contacts under
**Disclaimer** in its settings; the text is `disclaimerPrivacyContent` and `disclaimerServiceDataContent` in `arb/`. A
change to what the app or the service sends or records has to change that text too, in every language.

## Support and security

- Account, plan and payment questions: a ticket in the app, or support@loxcloud.com
- Usage questions: [Telegram group](https://t.me/LoxCloudGroup)
- Vulnerabilities: in private, as [SECURITY.md](SECURITY.md) says

## License and attribution

LoxCloud is distributed under the [GPL-3.0 license](LICENSE), inherited from FlClash. The upstream projects this app
is built on are:

- [concord-net/FlClash](https://github.com/concord-net/FlClash) — the application, GPL-3.0
- [concord-net/concord](https://github.com/concord-net/concord) — the Core
- [chen08209/prism_ui](https://github.com/chen08209/prism_ui) — the component library

Everything else the app bundles is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The About page links to this repository, the full license text and all three upstream projects. Their copyright notices and license texts are unchanged.
