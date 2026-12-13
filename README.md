<p align="center">
  <img src="Docs/Orbit-Cisco-VPN.png" width="100%" alt="Orbit · Cisco VPN 图形前端 · macOS 13+ · 基于 Cisco Secure Client 5.x">
</p>

<p align="center">
  <strong>Orbit 是基于 Cisco Secure Client 5.x 的 macOS 原生 VPN 图形前端。</strong><br>
  Orbit 需要 macOS 13 或更高版本，连接由 Cisco 的 AnyConnect VPN 核心组件和命令行工具完成。
</p>

<p align="center">
  <a href="Docs/Orbit.png">主界面</a>　·　<a href="Docs/Login.png">登录面板</a>　·　<a href="Docs/Install.png">安装向导</a>　·　<a href="Docs/Guide.md">使用指南</a>
</p>

## 为什么做 Orbit

**macOS 13 Ventura 不在 Cisco Secure Client 5.1.20.333 的官方支持范围内。** [Cisco 的系统支持表](https://www.cisco.com/c/en/us/td/docs/security/vpn_client/anyconnect/Cisco-Secure-Client-5/release/notes/release-notes-cisco-secure-client-5-1.html#os-support-5-0)列出的最低版本为 macOS 14 Sonoma。

在 macOS 13.7.8 上实测，[该版本随附的图形客户端 5.1.20.2493](https://www.cisco.com/c/en/us/td/docs/security/vpn_client/anyconnect/Cisco-Secure-Client-5/release/notes/release-notes-cisco-secure-client-5-1.html#secure-client-5-1-20-xxx-new-features)无法正常启动，命令行工具却仍能建立 VPN 连接。为此，我们做了 Orbit，把登录、二次验证和连接管理放回原生窗口，底层继续使用 Cisco 的 VPN 核心。

## 快速开始

需要 Swift 5.8 或更高版本。尚未安装 Apple 命令行工具时，先运行 `xcode-select --install`。

```sh
git clone https://github.com/xuanjin315/Orbit.git
cd Orbit
make run
```

首次构建后，可将 `dist/Orbit.app` 拖入“应用程序”。以后直接打开 Orbit，无需终端。

## 第一次连接

1. **添加配置**　填写机构名称和 VPN 地址。Orbit 没有预设机构或网关。
2. **安装 Cisco**　已有客户端可跳过。首次安装时，先[核对系统兼容性](Docs/Guide.md#兼容范围)，再提供机构授权的 HTTPS 下载页或安装包直链。Orbit 会验签，待你同意许可并完成 macOS 授权后安装。
3. **连接**　在窗口中完成登录和二次验证。退出 Orbit 会保留 VPN 连接，需要断开时请点 **断开连接**。

可在 **检查更新** 中核对 Cisco 推荐版本和机构政策页面。Orbit 不保存密码或验证码，配置和已授权的条款正文以明文保存在本机。[查看本地数据说明](Docs/Guide.md#本地数据)

## 开发与许可

使用 Swift 和 AppKit 开发，由 OpenAI Codex（GPT-6）辅助完成界面设计、编码和测试。运行时无需 AI 模型或 API 密钥。

[MIT 许可](LICENSE) 适用于 Orbit 源码。Cisco Secure Client 需单独获取，本项目与 Cisco 无隶属关系。
