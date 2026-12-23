# Keystore modules

[README](../README.md) · **English** · [简体中文](zh-CN/keystore.md)

The module detects which keystore / attestation provider is installed and reads the keybox that provider uses. Tested on a real device with TeeKa, ITxiao6666's CustomMyKeymint, and TEESimulator. It may support other engines too (the TrickyStore family is detected the same way). **If an engine does not work for you, please report it** with the **Report Issue** button in Settings:

| Keystore module | Module ID | Keybox location |
| --- | --- | --- |
| [TeeKa](https://github.com/Najip/TeeKa) (preferred) | `teeka` | `/data/misc/keystore/teeka/keybox.xml` |
| Oh My Keymint forks (for example [ITxiao6666/CustomMyKeymint](https://github.com/ITxiao6666/CustomMyKeymint)) | `oh_my_keymint` | `/data/misc/keystore/omk/keybox.xml` |
| [Oh My Keymint](https://github.com/qwq233/OhMyKeymint) (the original by James Clef / qwq233) | `oh_my_keymint` | not paired with, see below |
| [TrickyStore](https://github.com/5ec1cff/TrickyStore) | `tricky_store` | `/data/adb/tricky_store/keybox.xml` |
| [TrickyStore OSS](https://github.com/beakthoven/TrickyStoreOSS) | `tricky_store` | `/data/adb/tricky_store/keybox.xml` (+ `[file.xml]` headers in `target.txt`) |
| [TEESimulator-RS](https://github.com/Enginex0/TEESimulator-RS) | `tricky_store` | `/data/adb/tricky_store/keybox.xml` (+ `[file.xml]` headers in `target.txt`) |
| [TEESimulator](https://github.com/JingMatrix/TEESimulator) | `teesim` | keybox referenced by every profile in `/data/adb/teesim/config.json` |
| Unknown / legacy setup | - | `/data/adb/TEESimulator/keybox.xml`, `/data/adb/omk/keybox.xml` |

How the active keybox is chosen:

- **Enabled modules win over paths that only exist.** A leftover Oh My Keymint keybox no longer overrides an enabled TrickyStore / TEESimulator install, which used to apply the wrong manufacturer.
- **The highest-priority enabled module is authoritative** (TEESimulator, then the TrickyStore family, then TeeKa and the Oh My Keymint forks). Its keyboxes are checked in order and the first RKP keybox with `map[3]` is applied.
- **Multi-keybox setups are understood.** TEESimulator profiles and TrickyStore / TEESimulator-RS `[file.xml]` headers are all parsed, so an alternate keybox is still found.
- **Conflicts are reported.** If more than one keystore module is enabled, or the keyboxes in use declare different manufacturers, the WebUI shows a compatibility warning instead of silently picking one.
- **Disabled modules are not used.** If the only keystore module is disabled, the module waits instead of spoofing from stale data.

**TeeKa is the preferred setup** and the one this module is made to work with (see the [README](../README.md#recommended-pair)).

**The original Oh My Keymint by qwq233 is no longer paired with.** While it is the active keystore module, nothing is applied: the installer, the module card and Home say so (RKP-10). Forks of it keep working: they share its module id and keybox location, and are told apart by the name, author and update address in their `module.prop`. The WebUI names the fork's author so you can tell which one is installed. A Canary build of a keystore module (version ending in `-Canary`, such as the daily rebuilds of upstream's newest commit) is named after upstream's author, since its code is upstream's.

**Switching from the original to TeeKa.** With the original Oh My Keymint active and the OMK WebUI addon installed, installing or updating RKP in the root manager offers to switch: Volume UP keeps Oh My Keymint, Volume DOWN switches, and **no key in 7.5 seconds switches too**. TeeKa is downloaded and checked first, then Oh My Keymint is switched off (not removed) and TeeKa goes in with your app list, keybox and app keys, so apps stay logged in. Wait for the notification "TeeKa is ready", then restart the phone once. If anything fails, Oh My Keymint stays on, also when the phone restarts in the middle (the switch is then tried once more); the log is `/data/adb/rkp_mfr_auto/logs/takeover.log`. The question is not asked when the app keys cannot come along, or during an update from the WebUI. To go back, remove TeeKa, switch Oh My Keymint on again and restart; what apps saved in TeeKa since then stays behind.

Only one keystore module should stay active: they hook the same keystore path, and installing a second one usually disables or breaks the first.
