<div align="center">

<img src="./docs/public/clashbar-logo.png" width="220" alt="MihomoBar Logo" />

# MihomoBar

原生 macOS 菜单栏 `mihomo` 客户端，基于 `SwiftUI + AppKit`。  
轻量顺滑，支持 **Mihomo Release / Alpha**、**macOS 26 Liquid Glass**、故障自动断连、内存守护与远程节点管理。

<p>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-13%2B-111111?style=flat-square&logo=apple" />
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift" />
  <img alt="Build" src="https://img.shields.io/badge/Build-SwiftPM-0A84FF?style=flat-square" />
  <img alt="Core" src="https://img.shields.io/badge/Core-mihomo%20%7C%20Alpha-6366F1?style=flat-square" />
  <img alt="i18n" src="https://img.shields.io/badge/i18n-zh--Hans%20%7C%20en-34C759?style=flat-square" />
  <a href="https://github.com/iridite/MihomoBar/releases" target="_blank" rel="noopener noreferrer">
    <img alt="Version" src="https://img.shields.io/github/v/release/iridite/MihomoBar?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/MihomoBar/stargazers" target="_blank" rel="noopener noreferrer">
    <img alt="Stars" src="https://img.shields.io/github/stars/iridite/MihomoBar?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/MihomoBar/issues" target="_blank" rel="noopener noreferrer">
    <img alt="Issues" src="https://img.shields.io/github/issues/iridite/MihomoBar?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/MihomoBar/commits" target="_blank" rel="noopener noreferrer">
    <img alt="Last Commit" src="https://img.shields.io/github/last-commit/iridite/MihomoBar?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/MihomoBar/blob/main/LICENSE" target="_blank" rel="noopener noreferrer">
    <img alt="License" src="https://img.shields.io/github/license/iridite/MihomoBar?style=flat-square" />
  </a>
</p>

<p>
  📦 <a href="https://github.com/iridite/MihomoBar/releases"><strong>Releases</strong></a>
  ·
  📝 <a href="./CHANGELOG.md"><strong>更新日志</strong></a>
  ·
  🔗 <a href="https://github.com/Sitoi/ClashBar"><strong>上游 ClashBar</strong></a>
</p>

</div>

<p>
  <img src="./docs/public/clashbar-black.png" width="49%" alt="MihomoBar Dark" />
  <img src="./docs/public/clashbar-light.png" width="49%" alt="MihomoBar Light" />
</p>

## ✨ 特性亮点

- 🪶 **极致轻量 & 低占用**：无内核版仅约 `3 MB`，静默离屏预热、分 Store 细粒度刷新，空载 CPU `~0.2%`，常驻物理内存 `~45 MB`
- 🪟 **macOS 26 Liquid Glass**：在 macOS 26+ 原生启用 `NSGlassEffectView` 液态玻璃面板，macOS 13–15 自动回退标准毛玻璃
- 🚀 **Mihomo Release / Alpha 深度适配**：
  - 支持在设置中切换 `Release` / `Alpha` 内核更新通道，升级与重载配置后自动恢复 TUN、模式与端口设置
  - 完整兼容 `alpha-*` 版本号与 `mips` TUN 协议栈、`smart` / `load-balance` 代理组，集成远程 `POST /restart`、`POST /upgrade/ui` 与 `PUT /debug/gc`
- 🔌 **切点与故障自动断连**：手动切换节点/模式，或 `fallback` / `url-test` / `smart` 发生故障切换时，自动清理残留长连接（跳过 `DIRECT`/`REJECT` 与健康延迟波动）
- 🛡️ **稳定性守护**：内核内存守护（`debug` 模式下先触发 Go GC，超限自动阶梯重启 + 熔断保护）、内核崩溃退避自启、`lsof` 端口冲突诊断、非阻塞异步告警窗口
- 🧭 **高效交互**：状态栏右键快捷菜单、面板快捷键（`Esc` / `⌘1~⌘5` / `⌘F`）、多屏点击跟随、连接/日志暂停刷新与全历史日志检索、本机出口 IP 与 AI 地区可用性检测
- 🌍 **中英双语 & 远程管理**：完整简体中文 / English 本地化，支持多台远程 Mihomo 主机状态探活与切换

## 📦 安装

**系统要求：** macOS 13+（推荐 macOS 15 / 26 Apple Silicon）

从 [Releases](https://github.com/iridite/MihomoBar/releases) 下载对应架构的 `.dmg`，将 `MihomoBar.app` 拖入 `/Applications`：

- `MihomoBar-<version>-apple-silicon.dmg` — Apple Silicon（内置最新 mihomo 内核，默认推荐）
- `MihomoBar-<version>-apple-silicon-no-core.dmg` — Apple Silicon（无内核纯净版，约 3 MB）
- `MihomoBar-<version>-intel.dmg` / `MihomoBar-<version>-intel-no-core.dmg` — Intel x86_64

> [!IMPORTANT]
>
> - **无缝迁移**：MihomoBar 保留原有底层数据目录（`~/Library/Application Support/clashbar`）与系统代理 Helper 标识，从上游 ClashBar 迁移时无需重新导入订阅或重新授权。
> - 同一时间请只让一个 mihomo / Clash 系客户端接管系统代理或 TUN。
> - 系统代理依赖打包后的 `.app`，请先移入 `/Applications` 后再启用；若系统提示“已损坏/无法验证开发者”，可执行 `xattr -dr com.apple.quarantine /Applications/MihomoBar.app`。

## 🗺️ 功能一览

| 页面 | 内容 |
| --- | --- |
| **Proxy** | 配置切换/远程订阅自动更新、模式、系统代理、TUN 协议栈（含 `mips`）、代理组与节点测速 |
| **Rules** | 规则统计、类型/策略筛选、按策略分组、Rule Provider 刷新 |
| **Connections** | 实时连接监控、关键词检索、暂停刷新、单条/全量断连 |
| **Logs** | 来源/级别过滤、内核日志等级切换、暂停刷新、全历史关键词检索 |
| **System** | 自动断连、内存守护、内核升级通道（Release/Alpha）、端口与核心参数、出口与 AI 地区检测 |

📁 运行时数据目录：`~/Library/Application Support/clashbar`  
🧩 内核二进制位置：`~/Library/Application Support/clashbar/core/mihomo`

## 🛠️ 本地开发与构建

```sh
# 依赖：Xcode / Swift 6.2+、macOS 13+
make build                 # 产出 dist/MihomoBar.app（默认不含 Core）
make build WITH_CORE=1     # 打包内置 mihomo
make dist WITH_CORE=1      # 产出 MihomoBar.app + .dmg + .sha256
```

## 🙏 致谢

- 基于 [Sitoi/ClashBar](https://github.com/Sitoi/ClashBar) 二次开发与持续演进，感谢原作者的优雅架构设计。
- 感谢 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo) 提供强大的代理内核。
- 感谢社区各开源分支在性能优化、macOS 26 适配与稳定性实践上的启发。
