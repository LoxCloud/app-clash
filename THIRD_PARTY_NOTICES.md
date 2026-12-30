# Third-party notices

LoxCloud is distributed under the [GNU General Public License v3.0](LICENSE). It contains the works below, each under its
own license. The license texts stay beside the code they cover, and are not changed here.

| Work | Where | License |
| --- | --- | --- |
| [concord-net/FlClash](https://github.com/concord-net/FlClash) v0.9.7, which this app is a modified version of | the whole tree, except the works below | GPL-3.0 |
| [concord-net/concord](https://github.com/concord-net/concord) | `concord/` | GPL-3.0-or-later; its own third-party code is listed in `concord/THIRD_PARTY_NOTICES.md` |
| [chen08209/prism_ui](https://github.com/chen08209/prism_ui) | `plugins/prism_ui/` | GPL-3.0, `plugins/prism_ui/LICENSE` |
| code_forge, Copyright (c) 2025 Athul A S and FlClash | `plugins/code_forge/` | MIT, `plugins/code_forge/LICENSE` |
| dynamic_color, from the Material Foundation's Flutter packages | `plugins/dynamic_color/` | Apache-2.0, `plugins/dynamic_color/LICENSE` |
| JetBrains Mono, Copyright 2020 The JetBrains Mono Project Authors | `assets/fonts/JetBrainsMono-Regular.ttf` | [SIL OFL 1.1](https://scripts.sil.org/OFL) |
| Twemoji Mozilla ([mozilla/twemoji-colr](https://github.com/mozilla/twemoji-colr)), with Twemoji graphics by Twitter, Inc. and contributors | `assets/fonts/Twemoji.Mozilla.ttf` | Apache-2.0 for the font; [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) for the graphics |
| Archivo, Instrument Sans and Martian Mono | `site/assets/fonts/` | SIL OFL 1.1, `site/assets/fonts/OFL.txt` |
| [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat) routing data | `assets/data/` | GPL-3.0 |
| Service logos, trademarks of their owners | `assets/images/services/` | `assets/images/services/LICENSE.md` |
| Mozilla's CA certificates, as [curl.se](https://curl.se/docs/caextract.html) extracts them | fetched by `tool/fetch_ca_bundle.sh` | MPL-2.0 |

Dart packages are pinned in `pubspec.lock`, and a built app carries their license texts in its `NOTICES.Z` asset. Rust
crates are pinned in the `Cargo.lock` files and Go modules in `concord/crates/tsnet/go/go.sum`; each is fetched from its
public registry under its own license.
