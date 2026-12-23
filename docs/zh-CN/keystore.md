# 密钥库模块

[README](../../README.zh-CN.md) · [English](../keystore.md) · **简体中文**

模块会检测设备上安装的密钥库 / 认证提供者，并读取该提供者使用的密钥库。已在真机上用 TeeKa、ITxiao6666 的 CustomMyKeymint 和 TEESimulator 测试过。也可能支持其他引擎（TrickyStore 系列以相同方式检测）。**如果某个引擎无法正常使用，请反馈**，可使用设置里的 **反馈问题** 按钮：

| 密钥库模块 | 模块 ID | 密钥库位置 |
| --- | --- | --- |
| [TeeKa](https://github.com/Najip/TeeKa)（首选） | `teeka` | `/data/misc/keystore/teeka/keybox.xml` |
| Oh My Keymint 分支版本（例如 [ITxiao6666/CustomMyKeymint](https://github.com/ITxiao6666/CustomMyKeymint)） | `oh_my_keymint` | `/data/misc/keystore/omk/keybox.xml` |
| [Oh My Keymint](https://github.com/qwq233/OhMyKeymint)（James Clef / qwq233 的原版） | `oh_my_keymint` | 不再搭配，见下文 |
| [TrickyStore](https://github.com/5ec1cff/TrickyStore) | `tricky_store` | `/data/adb/tricky_store/keybox.xml` |
| [TrickyStore OSS](https://github.com/beakthoven/TrickyStoreOSS) | `tricky_store` | `/data/adb/tricky_store/keybox.xml`（以及 `target.txt` 中的 `[file.xml]` 标题） |
| [TEESimulator-RS](https://github.com/Enginex0/TEESimulator-RS) | `tricky_store` | `/data/adb/tricky_store/keybox.xml`（以及 `target.txt` 中的 `[file.xml]` 标题） |
| [TEESimulator](https://github.com/JingMatrix/TEESimulator) | `teesim` | `/data/adb/teesim/config.json` 中每个 profile 引用的密钥库 |
| 未知 / 旧版环境 | - | `/data/adb/TEESimulator/keybox.xml`、`/data/adb/omk/keybox.xml` |

当前密钥库的选择规则：

- **已启用的模块优先于仅存在于磁盘上的路径。** 残留的 Oh My Keymint 密钥库不会再覆盖已启用的 TrickyStore / TEESimulator，此前这会导致应用错误的厂商。
- **优先级最高的已启用模块具有决定权**（TEESimulator → TrickyStore 系列 → TeeKa 与 Oh My Keymint 分支版本）。按其密钥库顺序检查，第一个包含 `map[3]` 的 RKP 密钥库生效。
- **支持多密钥库配置。** 会解析 TEESimulator 的 profile，以及 TrickyStore / TEESimulator-RS 的 `[file.xml]` 标题，因此备用密钥库也能被发现。
- **冲突会被报告。** 若同时启用多个密钥库模块，或正在使用的密钥库声明了不同的厂商，WebUI 会显示兼容性提示，而不是静默选择其中一个。
- **不会使用已禁用的模块。** 如果唯一的密钥库模块处于禁用状态，模块会等待，而不是用过期数据伪装。

**首选 TeeKa**，本模块就是为与它搭配而做（见 [README](../../README.zh-CN.md)）。

**不再与 qwq233 的原版 Oh My Keymint 搭配。** 当它是当前启用的密钥库模块时，不会应用任何设置：安装程序、模块卡片和首页都会说明（RKP-10）。它的分支版本依然可用：它们使用相同的模块 ID 和密钥库位置，通过 `module.prop` 中的名称、作者和更新地址来区分。WebUI 会显示分支作者以便你分辨安装的是哪一个。密钥库模块的 Canary 构建（版本以 `-Canary` 结尾，例如每日重新构建上游最新提交的版本）会显示上游作者，因为其代码来自上游。

**从原版切换到 TeeKa。** 当原版 Oh My Keymint 处于启用状态且已安装 OMK WebUI 插件时，在 root 管理器中安装或更新 RKP 会询问是否切换：音量上键保留 Oh My Keymint，音量下键切换，**7.5 秒内没有按键也会切换**。会先下载并检查 TeeKa，然后关闭（不删除）Oh My Keymint，再安装 TeeKa，并带上你的应用列表、密钥库（keybox）和应用密钥，因此应用会保持登录。请等待通知“TeeKa is ready”，然后重启一次手机。如果任何一步失败，或者手机在中途重启，Oh My Keymint 都会保持启用（中途重启后会再尝试一次）；日志位于 `/data/adb/rkp_mfr_auto/logs/takeover.log`。如果应用密钥无法带过去，或者是从 WebUI 更新，则不会询问。如需恢复，请移除 TeeKa，重新启用 Oh My Keymint 并重启；此后应用在 TeeKa 中保存的密钥不会带回。

同一时间只应保留一个密钥库模块：它们挂接同一个 keystore 路径，安装第二个通常会禁用或破坏第一个。
