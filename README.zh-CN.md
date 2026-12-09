# RKP 厂商自动匹配

[English](README.md) | [简体中文](README.zh-CN.md)

用于 KSU / APatch / Magisk 的简单模块：根据当前生效的 RKP 密钥库自动匹配厂商属性。

本模块不再硬编码 `nubia`（或公开 RKP 密钥库所属的其他 OEM），而是在开机时直接从你的密钥库模块**实际使用**的 `keybox.xml` 中读取 `map[3]`，通过 `resetprop` 应用，并由 Zygisk 处理 Pixel 相机和白名单应用的恢复。之后更换其他公开 RKP 密钥库时仍然有效。

## 快速开始

1. 需要一个 Zygisk 提供者（ReZygisk、Zygisk Next、BreZygisk、NeoZygisk、Magisk Zygisk 等）和一个密钥库模块（首选原版 [Oh My Keymint](https://github.com/qwq233/OhMyKeymint)；也能检测 TrickyStore、TrickyStore OSS、TEESimulator 和 TEESimulator-RS）。
2. 在 KSU / APatch / Magisk 中刷入 Releases 里的 zip。更新为热安装；只有模块卡片提示时才需要重启。
3. 打开模块 WebUI 查看检测结果。如果你的密钥库不是 RKP，或手机本来就一致，模块不会改动任何内容。

遇到问题？在 WebUI 中打开 **设置 > 反馈问题**。如果某个密钥库引擎无法使用，也请反馈。

## 文档

| 页面 | 内容 |
| --- | --- |
| [密钥库模块](docs/zh-CN/keystore.md) | 支持的模块、密钥库位置、如何选定生效的密钥库 |
| [工作原理](docs/zh-CN/how-it-works.md) | 属性、Zygisk 按应用恢复、白名单 / 黑名单模式、检测器应用、Oh My Keymint 认证 ID |
| [安装](docs/zh-CN/install.md) | 安装、热安装、更新、卸载、dry-run |
| [WebUI](docs/zh-CN/webui.md) | 首页、应用、设置标签页 |
| [说明](docs/zh-CN/notes.md) | Pixel 相机、严格的银行 / UPI 应用 |
| [故障排查](docs/zh-CN/troubleshooting.md) | WebUI 中每个错误代码的含义与处理方法 |
| [路线图](docs/roadmap.md) | 计划内容与原因（英文） |

<!-- rec-note:start -->
## 配套 WebUI

这里原本推荐一个用于原版 Oh My Keymint 的独立 WebUI 配套模块。由于针对本项目及其作者的不尊重，它已**暂时设为私有**，**没有时间表，也不承诺**会重新公开。

RKP Manufacturer Auto-Match 本身即为完整功能，无需任何配套模块即可工作。已安装配套模块的用户，一切照常运作。
<!-- rec-note:end -->

## 路线图

由易到难，详情见 [docs/roadmap.md](docs/roadmap.md)。

- [x] 从密钥库自动读取 `map[3]` 厂商
- [x] WebUI（首页 / 应用 / 设置，主题）
- [x] Zygisk 按应用恢复、Pixel 相机检测、可编辑白名单
- [x] 调试日志和预填的问题反馈按钮（开发者日志工具已隐藏）
- [x] 热安装以及 KernelSU / Next 更新支持
- [x] WebUI 内置更新器，含正式版 / 预发布 / Canary 通道（CI 滚动 Canary 构建）
- [x] Oh My Keymint / TrickyStore / TrickyStore OSS / TEESimulator / TEESimulator-RS 检测与密钥库发现
- [x] 跟随系统语言的英文 + 简体中文 WebUI
- [x] 带预填字段的问题报告按钮
- [x] WebUI 属性健康检查
- [ ] 仅认证测试模式
- [ ] 只读密钥库 / OMK 审计助手
- [ ] Zygisk Next（ZN）API 模式
- [ ] 跟进检测器变化

## 致谢

- [dlagia](https://github.com/dlagia)：最初的想法与 RKP 厂商修复脚本（[`archive/fix-rkp.sh`](archive/fix-rkp.sh)），本模块由此发展而来。
- [qwq233/OhMyKeymint](https://github.com/qwq233/OhMyKeymint)：原版 Oh My Keymint，首选的密钥库模块。
- [ITxiao6666/OhMyKeymint](https://github.com/ITxiao6666/OhMyKeymint)：它的分支版本，最初测试所用的环境，仍受支持。
- [5ec1cff/TrickyStore](https://github.com/5ec1cff/TrickyStore)、[beakthoven/TrickyStoreOSS](https://github.com/beakthoven/TrickyStoreOSS)、[JingMatrix/TEESimulator](https://github.com/JingMatrix/TEESimulator)、[Enginex0/TEESimulator-RS](https://github.com/Enginex0/TEESimulator-RS)：受支持的密钥库提供者。
