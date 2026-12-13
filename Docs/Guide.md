# Orbit 使用指南

[返回项目首页](../README.md)

Orbit 是基于 Cisco Secure Client 5.x 的原生 VPN 图形前端，适用于 macOS 13 及以上版本。首次启动没有预设机构或网关。连接前请确认本机的 Cisco VPN 核心能正常工作。

![Orbit 首次启动示例](Orbit.png)

## 使用

1. 按下方[构建步骤](#构建)打开 Orbit，点 **添加配置**，填写机构名称和 VPN 地址。可以填写域名或 IPv4 地址，支持端口和用户组路径，例如 `vpn.example.org:443/group`。示例地址只用于说明格式。
2. 可选填机构公开的 Mac 下载页或安装包直链，以及使用条款页。地址应使用 HTTPS，不含账号、密码、令牌或查询参数。
3. 保存后，若缺少 Cisco VPN 核心，按弹窗提示确认下载和安装。已有 Cisco 的用户直接进入连接界面。
4. 点 **连接**，在应用内依次输入机构账号、密码及二次验证信息。有些机构还需要在手机上批准推送，或在浏览器完成单点登录。若无法验证服务器证书，应用会终止登录。
5. 回到 Orbit 查看状态。点 **断开连接** 会要求确认。退出 Orbit 不会自动断开 Cisco 隧道。

**更换机构** 时，点主窗口的 **配置**。应用只保留一份当前配置。名称、地址或来源页面变化后，程序会切换到该组合独立的授权和更新记录。改配置不会迁移或断开正在使用的隧道。

**星球交互** 支持拖动旋转、松手后的惯性减速和点击波纹。开启系统的“减少动态效果”后，只保留直接拖动。

<details>
<summary>应用内登录面板示例</summary>

![原生登录面板，使用示例机构](Login.png)

</details>

## 首次安装 Cisco

安装前请[核对系统兼容性](#兼容范围)。Orbit 可以在 macOS 13 上启动，Cisco 组件有单独的系统要求。

![首次安装确认弹窗，示例地址](Install.png)

- 点 **确认下载** 才会访问来源。弹窗沿用配置里的下载地址，也可以临时输入其他机构授权的地址。临时输入不会写回配置。点 **稍后** 可跳过，本次运行中可以点主窗口的 **安装 Cisco** 再次打开。
- Orbit 在公开页面中查找唯一可识别的 Cisco Secure Client 5.x Mac 安装包。若文件使用另一个域名，确认目标后才会下载。也支持直接填写 `.pkg` 或 `.pkg.zip` 的 HTTPS 直链。下载过程中可以取消。
- 验证成功后，弹窗显示实际 VPN 版本、来源和包内 Cisco 软件许可。请核对机构要求和系统兼容性。点 **同意并安装** 后，macOS 会请求管理员授权，随后自动执行系统安装器并复核客户端签名及版本。如系统提示，请批准 Cisco 网络扩展和后台项目。详见 [Cisco 对 macOS 的部署说明](https://www.cisco.com/c/en/us/td/docs/security/vpn_client/anyconnect/Cisco-Secure-Client-5/release/notes/release-notes-cisco-secure-client-5-1.html)。
- 软件许可每次独立确认。退出、取消或拒绝许可不会开启自动确认。若本机已有 Cisco VPN 文件但签名或服务异常，Orbit 会显示故障，不会自动覆盖安装。

仅支持机构授权的 Cisco VPN 核心包及可选配套界面，文件上限 512 MiB。压缩包必须含单个顶层安装包。若下载需要登录、网页有多个候选版本、只能获取 DMG 或需要其他模块，请按机构说明手动安装。Orbit 没有内置任何机构的下载站，也不代办 Cisco 下载权限。

### 安装校验与权限

Orbit 将文件暂存到当前用户独有的临时目录。它调用 `pkgutil` 和 `spctl` 检查 Cisco 安装证书、Apple 公证与系统信任，限定 VPN 组件和安装包中的许可文件。授权后，系统在独立的管理员目录中再次检查安装包的签名、公证以及安装包、组件清单和许可原文的 SHA-256 摘要，再运行 `/usr/sbin/installer`。正常结束或取消时清理临时文件。Orbit 不读取管理员密码，也不安装自己的常驻特权服务。

在开发环境中已验证机构页面解析、安装包下载和签名检查。管理员授权后的安装结果使用模拟测试覆盖，尚未在空白 Mac 上执行完整安装。

## 更新与条款

| 项目 | 检查方式 |
| --- | --- |
| 本机版本 | 从 Cisco 安装清单中读取 VPNCore 版本。 |
| Cisco 推荐版本 | 在 [Cisco 5.1 发行说明](https://www.cisco.com/c/en/us/td/docs/security/vpn_client/anyconnect/Cisco-Secure-Client-5/release/notes/release-notes-cisco-secure-client-5-1.html) 中查找明确标记的推荐版本。 |
| 机构版本 | 从自填页面的 Mac 安装包链接中识别唯一版本。固定安装包直链只能显示文件名中的版本。 |
| 政策页面 | 首次建立正文与链接的 SHA-256 基线，以后比较变化。页面变化时撤销该配置的自动确认。不会逐个跟进链接，也无法证明政策实质是否变更。 |
| 登录条款 | 每次登录时在本机核对实际提示，仅处理英文 Cisco 终端的标准条款确认格式。 |

在主窗口点 **检查更新** 后，点 **查看详情** 可访问各自来源。检查更新不会触发安装或静默升级。公开页面如果需要登录、依赖 JavaScript、使用跨域重定向或更改了结构，可能显示无法核验。请以机构和 Cisco 的原始说明为准。

### 选择是否自动确认

自动确认默认关闭。请先核对所在机构是否允许此功能。登录时阅读当前条款，按需勾选 **以后自动确认相同条款**，再点 **同意并连接**。不勾选时仅确认本次登录。可以在 **使用条款 → 设置** 查看已授权的条款并撤销授权。

只有机构名称、网关、两个可选页面均匹配，且收到的条款全文与授权内容一致时才会自动确认。比对时会合并排版空白，其他内容必须一致。每次登录最多自动回复一次。条款正文发生变化时，需要重新阅读和确认。未识别的确认请求及证书警告均不会自动通过。

## 本地数据

- 配置位于 `~/Library/Application Support/OrbitVPN/Profile.plist`。各组配置的授权正文与匹配状态存储在同目录下以摘要命名的子目录中。配置和条款正文为本地明文，同一 macOS 账号下各副本共用。
- 检查结果、公开来源地址和摘要保存在 `community.orbitvpn.desktop` 用户偏好中。卸载时如需清除历史配置，可退出应用后移除上述本机数据。
- 账号和密码通过应用内输入框送到本机 Cisco 进程的私有伪终端。密码和二次验证使用安全输入框，提交后即清空。Orbit 不写入会话日志，不把账号、密码或验证码放入命令参数、环境变量或偏好文件。Cisco 自身的记录和默认账号由它管理。
- 只向你配置的网关发起登录。下载和更新检查使用独立的 HTTPS 会话，不携带用户 Cookie。下载站与更新站可见请求来源 IP 和所请求的文件。Cisco 客户端、机构网关及认证服务有各自的数据处理方式。请勿把本机配置目录、含身份信息的截图或真实登录内容提交到仓库。

## 构建

需要 macOS 13 或更高版本、Swift 5.8 或更高版本，以及 Apple 命令行工具。若尚未安装命令行工具，先运行 `xcode-select --install`。解压后在含 `Makefile` 的目录执行以下命令，按本机架构编译。实际 VPN 可用性还取决于 Cisco 对系统版本和机构认证方式的支持。

```sh
make build
open dist/Orbit.app
```

构建后可将 `dist/Orbit.app` 拖入“应用程序”。构建脚本使用 AppKit、Core Animation、CryptoKit 和系统工具，无第三方运行库。默认采用本机临时签名。面向其他用户分发预编译版本时，请自行完成 Developer ID 签名与公证。

## 测试

```sh
swift test
```

运行 XCTest 用例需要完整 Xcode。测试使用示例文本和临时目录，不会连接网关。覆盖主机校验、状态解析、断开目标复核、分段输入、条款匹配、证书告警、更新识别、页面摘要、重定向限制、授权隔离、安装来源识别、压缩包成员、安装者身份、组件范围和临时文件清理。

## 兼容范围

| 项目 | 系统要求与实测结果 |
| --- | --- |
| Orbit | 最低系统版本为 macOS 13.0 Ventura。 |
| Cisco Secure Client 5.1.20.333 | [Cisco 官方支持表（表 2）](https://www.cisco.com/c/en/us/td/docs/security/vpn_client/anyconnect/Cisco-Secure-Client-5/release/notes/release-notes-cisco-secure-client-5-1.html#os-support-5-0)列出的最低系统版本是 macOS 14 Sonoma，未列入 macOS 13 Ventura。 |
| macOS 13.7.8 上的实测 | [图形客户端 5.1.20.2493 和 VPN 核心 5.1.20.333](https://www.cisco.com/c/en/us/td/docs/security/vpn_client/anyconnect/Cisco-Secure-Client-5/release/notes/release-notes-cisco-secure-client-5-1.html#secure-client-5-1-20-xxx-new-features)来自同一套发行包。图形客户端无法正常启动，Orbit 通过 Cisco 命令行工具成功连接。 |

Orbit 调用 Cisco Secure Client 5.x 提供的 `/opt/cisco/secureclient/bin/vpn`，启动前会验证其 Cisco 签名。若 VPN 核心或后台服务本身无法运行，Orbit 也无法建立连接。上述实测只覆盖这一组版本，请按机构要求选用受支持的系统与客户端。

当前支持 Cisco 5.x 命令行客户端的常见英文提示，包括登录账号、密码、连接组、二次密码、验证码和标准使用条款。非标准挑战、本地化提示、依赖专用图形组件的认证方式可能无法识别。遇到这类情况请联系机构 IT，不要在问题报告中提交认证信息。

## 代码结构

- `Sources/OrbitApp` 包含原生窗口、粒子轨迹、配置表单和应用控制器。
- `Sources/OrbitCore` 负责配置校验、Cisco 进程、发布页解析和授权状态。
- `TerminalSession.swift` 通过系统 API 直接启动 Cisco 进程。`LoginProtocol.swift` 解析输出，`LoginFlow.swift` 把当前步骤交给原生面板。
- `InstallerFlow.swift` 负责安装确认和界面。`InstallerDownload.swift` 负责来源和下载，`CiscoPackage.swift` 负责文件校验，`PackageInstallation.swift` 负责经系统授权的安装与复检。
- `Scripts` 包含应用打包和图标生成脚本。

## 许可与归属

项目源代码采用 [MIT 许可](../LICENSE)。Cisco Secure Client 需单独获取，专有程序、商标和机构政策不在项目许可范围内。本项目与 Cisco 及使用本工具的机构无隶属关系。
