<div align="center">

<img src="./docs/public/clashbar-logo.png" width="220" alt="Airvane Logo" />

# Airvane

原生 macOS 菜单栏 `mihomo` / `Concord` 代理客户端，基于 `SwiftUI + AppKit`。  
轻量顺滑，支持 **Mihomo（Release / Alpha）与 Concord（Rust）双核切换**、**macOS 26 Liquid Glass**、故障自动断连、内存守护与远程主机管理。

<p>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-13%2B-111111?style=flat-square&logo=apple" />
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift" />
  <img alt="Build" src="https://img.shields.io/badge/Build-SwiftPM-0A84FF?style=flat-square" />
  <img alt="Core" src="https://img.shields.io/badge/Core-mihomo%20%7C%20Concord-6366F1?style=flat-square" />
  <img alt="i18n" src="https://img.shields.io/badge/i18n-zh--Hans%20%7C%20en-34C759?style=flat-square" />
  <a href="https://github.com/iridite/Airvane/releases" target="_blank" rel="noopener noreferrer">
    <img alt="Version" src="https://img.shields.io/github/v/release/iridite/Airvane?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/Airvane/stargazers" target="_blank" rel="noopener noreferrer">
    <img alt="Stars" src="https://img.shields.io/github/stars/iridite/Airvane?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/Airvane/issues" target="_blank" rel="noopener noreferrer">
    <img alt="Issues" src="https://img.shields.io/github/issues/iridite/Airvane?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/Airvane/commits" target="_blank" rel="noopener noreferrer">
    <img alt="Last Commit" src="https://img.shields.io/github/last-commit/iridite/Airvane?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/iridite/Airvane/blob/main/LICENSE" target="_blank" rel="noopener noreferrer">
    <img alt="License" src="https://img.shields.io/github/license/iridite/Airvane?style=flat-square" />
  </a>
</p>

<p>
  <img src="./docs/public/not-backed-by-y.png" alt="Not Backed by Y" height="30" />&nbsp;&nbsp;
  <img src="./docs/public/human-coded-tab.png" alt="Tab Human Coded" height="38" />
</p>

<p>
  📦 <a href="https://github.com/iridite/Airvane/releases"><strong>Releases</strong></a>
  ·
  📝 <a href="./CHANGELOG.md"><strong>更新日志</strong></a>
  ·
  🍺 <a href="./packaging/homebrew/airvane.rb"><strong>Homebrew Cask</strong></a>
  ·
  🔗 <a href="https://github.com/Sitoi/ClashBar"><strong>上游 ClashBar</strong></a>
</p>

</div>

<p>
  <img src="./docs/public/clashbar-black.png" width="49%" alt="Airvane Dark" />
  <img src="./docs/public/clashbar-light.png" width="49%" alt="Airvane Light" />
</p>

## ✨ 特性亮点

- 🪶 **极致轻量 & 低占用**：无内核版仅约 `3 MB`，静默离屏预热、分 Store 细粒度刷新，空载 CPU `~0.2%`，常驻物理内存 `~45 MB`
- 🪟 **macOS 26 Liquid Glass**：在 macOS 26+ 原生启用 `NSGlassEffectView` 液态玻璃面板，macOS 13–15 自动回退标准毛玻璃
- 🚀 **Mihomo Release / Alpha 深度适配**：
  - 支持切换 `Release` / `Alpha` 内核更新通道，升级与重载配置后自动恢复 TUN、模式与端口设置
  - 完整兼容 `alpha-*` 版本号与 `mips` TUN 协议栈、`smart` / `load-balance` 代理组，集成远程 `POST /restart`、`POST /upgrade/ui` 与 `PUT /debug/gc`
- 🦀 **Concord Rust 内核可选支持（`ProxyHelper` v3 托管 TUN）**：
  - 默认保留 `Mihomo` 零回归，同时支持在「系统」页一键切换至 Rust 内核 `Concord`（更低内存占用与更高并发吞吐）
  - 通过升级后的 `com.airvane.helper` v3 守护进程以 root 权限直接托管启动（无需 setuid），内置路径白名单、属主与防篡改校验，原生兼容 TUN 模式
  - 按内核能力自动适配运行时配置合成、`PATCH /configs` 字段过滤、测速超时下限与 `--memory-limit` 内存上限
- 🔌 **切点与故障自动断连**：手动切换节点/模式，或 `fallback` / `url-test` / `smart` 发生故障切换时，自动清理残留长连接（跳过 `DIRECT`/`REJECT` 与健康延迟波动）
- 🛡️ **稳定性守护**：内核内存守护（`debug` 模式下优先触发 Go GC，超限自动阶梯重启 + 熔断保护）、内核崩溃退避自启、`lsof` 端口冲突诊断、非阻塞异步告警窗口
- 🧭 **高效交互**：状态栏右键快捷菜单、面板快捷键（`Esc` / `⌘1~⌘5` / `⌘F`）、多屏点击跟随、连接/日志暂停刷新与全历史日志检索、本机出口 IP 与 AI 地区可用性检测
- 🧩 **独立隔离 & 无痛迁移**：独立 Bundle ID（`com.airvane`）、独立系统代理 Helper（`com.airvane.helper`）与独立数据目录（`~/Library/Application Support/airvane`），首次启动自动从旧版 `clashbar` 迁移订阅与偏好，可与上游 ClashBar 和睦共存

## 📦 安装

**系统要求：** macOS 13+（推荐 macOS 15 / 26 Apple Silicon）

从 [Releases](https://github.com/iridite/Airvane/releases) 下载对应架构的 `.dmg`，将 `Airvane.app` 拖入 `/Applications`：

- `Airvane-<version>-apple-silicon.dmg` — Apple Silicon（内置最新 mihomo 内核，默认推荐）
- `Airvane-<version>-apple-silicon-no-core.dmg` — Apple Silicon（无内核纯净版，约 3 MB）
- `Airvane-<version>-intel.dmg` / `Airvane-<version>-intel-no-core.dmg` — Intel x86_64

仓库同时提供面向独立 Homebrew Tap 的 Cask 模板：[packaging/homebrew/airvane.rb](./packaging/homebrew/airvane.rb)。

> [!IMPORTANT]
>
> - 同一时间请只让一个 mihomo / Clash 系客户端接管系统代理或 TUN。
> - 系统代理依赖打包后的 `.app`，请先移入 `/Applications` 后再启用；若系统提示“无法验证开发者”，可执行 `xattr -dr com.apple.quarantine /Applications/Airvane.app`。
> - 首次从旧版 ClashBar 迁移时，Airvane 会自动复制 `~/Library/Application Support/clashbar` 下的配置、内核与偏好设置到 `~/Library/Application Support/airvane`（不会删除旧目录）。

## 🗺️ 功能一览

| 页面 | 内容 |
| --- | --- |
| **Proxy** | 配置切换/远程订阅自动更新、模式、系统代理、TUN 协议栈（含 `mips`）、代理组与节点测速 |
| **Rules** | 规则统计、类型/策略筛选、按策略分组、Rule Provider 刷新 |
| **Connections** | 实时连接监控、关键词检索、暂停刷新、单条/全量断连 |
| **Logs** | 来源/级别过滤、内核日志等级切换、暂停刷新、全历史关键词检索 |
| **System** | 内核引擎切换（Mihomo / Concord）、自动断连、内存守护、内核升级通道（Release/Alpha）、端口与核心参数、出口与 AI 地区检测 |

📁 运行时数据目录：`~/Library/Application Support/airvane`  
🧩 内核二进制位置：`~/Library/Application Support/airvane/core/mihomo`（可选 Rust 内核：`~/Library/Application Support/airvane/core/concord`，TUN 托管副本位于 `/Library/Application Support/Airvane/core/concord`）

## 🛠️ 本地开发与构建

```sh
# 依赖：Xcode / Swift 6.2+、macOS 13+
make build                 # 产出 dist/Airvane.app（默认不含 Core）
make build WITH_CORE=1     # 打包内置 mihomo
make dist WITH_CORE=1      # 产出 Airvane.app + .dmg + .sha256
```

## 🙏 致谢

- 基于 [Sitoi/ClashBar](https://github.com/Sitoi/ClashBar) 二次开发与持续演进，感谢原作者的架构设计。
- 感谢 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo) 与 [concord-net/concord](https://github.com/concord-net/concord) 提供强大的代理内核。
- 感谢社区各开源分支在性能优化、macOS 26 适配与稳定性实践上的启发。
