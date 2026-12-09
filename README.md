# RKP Manufacturer Auto-Match

[English](README.md) | [简体中文](README.zh-CN.md)

Simple KSU / APatch / Magisk module to auto-match manufacturer props with your active RKP keybox.

Instead of hardcoding `nubia` (or whatever OEM the public RKP kb is from), this reads `map[3]` straight from the keybox that your keystore module actually uses at boot, and applies it via `resetprop`, with Zygisk handling Pixel Camera / whitelisted app restore. It keeps working when you switch to a different public RKP keybox later.

## Quick start

1. Have a Zygisk provider (ReZygisk, Zygisk Next, BreZygisk, NeoZygisk, Magisk Zygisk, ...) and a keystore module (the original [Oh My Keymint](https://github.com/qwq233/OhMyKeymint) is preferred; TrickyStore, TrickyStore OSS, TEESimulator and TEESimulator-RS are detected too).
2. Flash the zip from Releases in KSU / APatch / Magisk. Updates install hot; reboot only when the module card asks for it.
3. Open the module WebUI to see what was detected. If your keybox is not RKP, or your phone already matches, the module touches nothing.

Found a problem? In the WebUI open **Settings > Report Issue**. If a keystore engine does not work for you, please report that too.

## Docs

| Page | What is in it |
| --- | --- |
| [Keystore modules](docs/keystore.md) | Supported modules, keybox locations, how the active keybox is chosen |
| [How it works](docs/how-it-works.md) | Props, Zygisk per-app restore, whitelist / blacklist mode, detector apps, Oh My Keymint attestation IDs |
| [Install](docs/install.md) | Install, hot-install, update, uninstall, dry-run |
| [WebUI](docs/webui.md) | Home, Apps and Settings tabs |
| [Notes](docs/notes.md) | Pixel Camera, strict banking / UPI apps |
| [Troubleshooting](docs/troubleshooting.md) | Every error code in the WebUI, what it means and what to do |
| [Roadmap](docs/roadmap.md) | What is planned and why |

<!-- rec-note:start -->
## Companion WebUI

A separate WebUI companion for the original Oh My Keymint used to be recommended here. It has been made **private for the time being**, following disrespect directed at the project and its author, with **no timeline and no promise** that it returns public.

RKP Manufacturer Auto-Match is complete on its own and needs no companion to do its job. Installations that already have the companion keep working exactly as before.
<!-- rec-note:end -->

## Roadmap

Easiest first. Details in [docs/roadmap.md](docs/roadmap.md).

- [x] Auto-read `map[3]` manufacturer from the keybox
- [x] WebUI (Home / Apps / Settings, themes)
- [x] Zygisk per-app restore, Pixel Camera detection, editable whitelist
- [x] Debug log and a pre-filled bug report button (log tools for developers are hidden)
- [x] Hot-install and KernelSU / Next update support
- [x] In-WebUI updater with Release / Pre-release / Canary channels (rolling canary build from CI)
- [x] Oh My Keymint / TrickyStore / TrickyStore OSS / TEESimulator / TEESimulator-RS detection and keybox discovery
- [x] English + Simplified Chinese WebUI that follows the system language
- [x] Report issue button with prefilled fields
- [x] Props health check in WebUI
- [ ] Attestation-only test mode
- [ ] Read-only keybox / OMK audit helper
- [ ] Zygisk Next (ZN) API mode
- [ ] Keep up with detector changes

## Credits

- [dlagia](https://github.com/dlagia): original idea and RKP manufacturer fix script ([`archive/fix-rkp.sh`](archive/fix-rkp.sh)). This module grew from it.
- [qwq233/OhMyKeymint](https://github.com/qwq233/OhMyKeymint): the original Oh My Keymint, the preferred keystore module.
- [ITxiao6666/OhMyKeymint](https://github.com/ITxiao6666/OhMyKeymint): a fork of it, the setup this was first tested against; still supported.
- [5ec1cff/TrickyStore](https://github.com/5ec1cff/TrickyStore), [beakthoven/TrickyStoreOSS](https://github.com/beakthoven/TrickyStoreOSS), [JingMatrix/TEESimulator](https://github.com/JingMatrix/TEESimulator), [Enginex0/TEESimulator-RS](https://github.com/Enginex0/TEESimulator-RS): supported keystore providers.
