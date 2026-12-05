<div align="center">

<img src="assets/images/icon.png" alt="Myntra NaiveProxy 客户端图标" width="88">

# Myntra

**防泄露的 NaiveProxy 客户端，支持 Windows 和 macOS。** 所有连接要么走隧道，要么不出去，
不守规矩的程序和 AI Agent 都没法暴露你的真实 IP。

**禁止在中国大陆使用，禁止用于任何黑灰产。** 详见[禁止用途](#禁止用途)。

[English](README.md) · **简体中文**

[![License](https://img.shields.io/github/license/Link2theWorld/Myntra?style=flat-square)](LICENSE)
[![Platforms](https://img.shields.io/badge/platform-Windows%20%7C%20macOS-555?style=flat-square)](#下载)
[![Core](https://img.shields.io/badge/core-mihomo-555?style=flat-square)](https://github.com/MetaCubeX/mihomo)

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/myntra-home-dark.png">
    <img alt="Myntra 首页：已保护、出口 IP、UDP 经 hy2 节点、全局模式和服务器列表" src="snapshots/myntra-home.png" width="80%">
  </picture>
</p>

## 为什么做 Myntra

系统代理只对愿意遵守它的程序生效。普通的 TUN 客户端也会漏：程序直接绑定物理网卡、解析器去问运营商的 DNS、
走 IPv6，或者用 UDP 发 WebRTC / STUN 请求，任何一条都能暴露本机的真实 IP。

Myntra 面向那些没法逐个信任进程的机器，比如跑着 AI 编程 Agent、脚本和各种自动化工具的电脑。它不指望程序配合，
而是直接锁住网络：不经隧道的流量，由操作系统防火墙拦下。

## 功能

- **NaiveProxy 客户端。** 通过 HTTPS（HTTP/2）或 QUIC 连接 NaiveProxy 服务端，底层是经
  [cronet-go](https://github.com/SagerNet/cronet-go) 调用的 Chromium 网络栈，流量特征和浏览器一致。
- **防火墙级断网保护（Kill Switch）。** Windows 用 WFP，macOS 用 pf，拦截 TUN 之外的一切流量。核心崩溃时拦截照样生效，
  只有断开连接或退出 Myntra 才会解除。
- **强制 TUN 模式和严格路由。** 没有只开系统代理的退路。
- **禁用 IPv6。** 不给流量留 IPv6 这条出口。
- **DNS 在服务端解析。** 查询进隧道；TCP 连接把域名交给服务端解析，隧道外的 53 端口 DNS 一律拦截。
- **WebRTC 不泄露。** NaiveProxy 不支持 UDP，Myntra 会把 UDP（QUIC、WebRTC、游戏）交给同一台服务器上的
  Hysteria2、TUIC 或 Hysteria 节点，出口 IP 一致。没有这样的节点时，UDP 直接拒绝，绝不直连。
- **一个开关切两种分流。** 全局（默认）全部走服务器；国内直连让中国大陆的目标（包括微信在海外连的腾讯服务器）直接访问，
  其余走服务器。全局模式下国内网站打不开，多半是服务器拦截了国内网站（很多服务端会拦 `geosite:cn`），切到国内直连即可。
- **按钮越少越好。** 一张状态卡加一个连接按钮、一个分流开关、一个服务器列表。粘贴分享链接就能添加服务器。

## 防泄露是怎么做到的

| 程序可能尝试的路径 | Myntra 的处理 |
| --- | --- |
| 无视系统代理 | 所有流量都被 TUN 接管，严格路由保证 TUN 说了算。 |
| 绑定物理网卡或开原始套接字 | 不从 TUN 出去的包都被防火墙拦下。 |
| 去问运营商的 DNS | 隧道外的 53 端口被拦截。TUN 用 fake-ip 应答，真正的解析在服务端完成，或经隧道内的 DoH 完成。 |
| IPv6 | 拒绝。 |
| WebRTC、STUN 等 UDP | 交给同一服务器上配对的 UDP 节点，否则拒绝。 |
| 核心崩溃 | 防火墙规则比核心活得久，机器保持断网，不会裸奔。 |

仍允许在隧道外通行的只有：本机回环、局域网（私有地址和链路本地地址、DHCP），以及核心自己连服务器的连接。

## 支持的链接

在添加服务器的面板里粘贴分享链接，或者在「订阅」页导入订阅。

```text
naive+https://user:password@example.com:443#东京
naive+quic://user:password@example.com:443#东京
hysteria2://password@example.com:443#东京-UDP
```

Hysteria2（`hy2://`、`hysteria2://`）、TUIC、VLESS、VMess、Trojan、Shadowsocks、AnyTLS 和 SOCKS 链接也都能用。
NaiveProxy 节点和它的 UDP 节点填同一个服务器地址，Myntra 会自动配对。

## 禁止用途

Myntra 只为个人在自己的电脑上保护隐私而做。以下用途一律禁止：

- 在中国大陆使用。
- 批量注册、养号、囤号，或运营号池。
- 买卖、出租、共享账号，或者转售、中转 API。
- 规避服务商的封禁或风控，包括被封之后换号、换 IP 继续使用。
- 刷量、刷单、薅羊毛、撞库、恶意爬取等自动化滥用。
- 诈骗、赌博、洗钱、传播违法信息，以及其他违反当地法律的活动。

对这些用途，本项目不提供任何帮助。相关的 Issue、Pull Request 和咨询一律直接关闭，不作回复。Myntra 也不会为批量和多账号做任何功能：多开、按进程分配不同出口、IP 轮换、命令行版，这类需求一概不接受。把 Myntra 用于上述用途的人，自行承担全部法律责任，与本项目和开发者无关。

## 下载

目前还没有发布正式版本，请按下面的步骤从源码构建。正式版本发布后会出现在
[GitHub Releases](https://github.com/Link2theWorld/Myntra/releases)。

| 平台 | 状态 |
| --- | --- |
| Windows 10 及以上，x64 | 可构建安装包（`.exe`）和便携版（`.zip`）；正在用真实服务器测试。 |
| macOS 12 及以上 | 已用 pf 实现断网保护；构建尚未验证。 |

## 从源码构建

需要 [Flutter](https://docs.flutter.dev/get-started/install) 3.50、[Go](https://go.dev/dl/) 1.27，以及通过 rustup
安装的 [Rust](https://rustup.rs/)。每个平台都在对应系统上构建。

```bash
git clone --recursive https://github.com/Link2theWorld/Myntra.git
cd Myntra
flutter pub get
dart tool/package.dart                    # Windows 出安装包和便携版，macOS 出 dmg
dart tool/package.dart --targets=zip      # 只出 Windows 便携版，不需要 Inno Setup
```

产物在 `dist/` 目录。Go 核心、NaiveProxy 库和 Rust Helper 会在 Flutter 构建时一起编译。Windows 安装包需要
[Inno Setup](https://jrsoftware.org/isinfo.php) 6；macOS 需要 Xcode 和 Node.js。

## 局限

- 安装防火墙规则需要管理员权限，拥有同样权限的进程也能删掉它们。请用普通用户身份运行 Agent 和不可信的工具。
- macOS 上的 pf 规则会放行 root 拥有的连接，因为核心以 root 运行。所以以 root 运行的程序能绕过断网保护。
- 国内直连模式下，中国大陆的目标会看到你的真实 IP，这是这个模式本来的设计。介意的话请用全局模式。

## 致谢

Myntra fork 自 [FlClash](https://github.com/chen08209/FlClash)，内核是 [mihomo](https://github.com/MetaCubeX/mihomo)。
NaiveProxy 支持来自 [NaiveProxy](https://github.com/klzgrad/naiveproxy) 和
[cronet-go](https://github.com/SagerNet/cronet-go)。

## 许可证

Myntra 以 [GPL-3.0 许可证](LICENSE) 发布。
