# CarWithin · 小牛 Wi-Fi 仪表投屏

> 基于 [CarWithin 8faf3c2](https://github.com/xmz28/CarWithin/commit/8faf3c24660531b9c709c57cec6bbb25a9d1f545)，支持 iPhone 本机 CarPlay 与 Android 本机 CarLife 向小牛仪表发送 H.264。新功能需要从源码构建。仓库已有的 1.5.31 IPA 仍是此前的 5 寸版本。
>
> iOS 保留分支版本 **1.5.31（35）**，Android 基于上游 **1.1.3**。
> 许可证：**AGPL-3.0**（见 `LICENSE`）
> 上游说明：原始 `README.md` / `README.en.md` 保留为 `README.upstream.md` / `README.upstream.en.md`
>
> **2024 NXT Hyper 5 寸** 建议先试 800×336，再试 800×480。**2025 NX 5 寸（实验）** 使用独立的分片格式。两款都需要实车验证。
>
> 本修改版由 **DeepSeek V4.1 Flash** 辅助开发（协议分析整理、代码实现与文档编写）；实车测试、参数取舍与发布由项目维护者完成。

---

## 下载当前源码的构建产物

在 GitHub 登录后打开下列工作流，选择成功的运行记录，在页面底部的 Artifacts 下载压缩包。每次构建都附有 `SHA256SUMS.txt`，产物保留 14 天。两项工作流均可在 Actions 中手动运行。

| 工作流 | 内容与用途 |
| --- | --- |
| [iPhone IPA](https://github.com/LuoJuly/Carwithin_NIU/actions/workflows/build-ipa.yml) | `CarWithin-NIU-unsigned-ipa` 包含未签名的 Release IPA。需要自行签名安装。本机 CarPlay 认证还需要合法授权的 MFi 身份，CI 不包含身份材料。 |
| [Android Release](https://github.com/LuoJuly/Carwithin_NIU/actions/workflows/build-apk.yml) | `CarWithin-NIU-release-apk` 包含供自行签名的 `release-unsigned.apk` 和可直接试装的 `release-test-signed.apk`。两者均由同一次 Release 构建生成。 |

Android 试装包每次使用新生成的临时密钥，无法直接覆盖使用其他密钥签名的同包名应用。需要长期覆盖升级时，请对未签名包使用自己保管的固定密钥。

## Android 使用方法

1. 手机加入仪表 Wi-Fi，退出占用投屏的其他应用。
2. 在 [Android 端](android/README.md) 选择小牛和对应仪表，使用当前 Wi-Fi 热点（AP），启动本机 CarLife 投屏。通过仪表网关连接 TCP 11119。
3. 四档可选 800×336、800×480、480×192、1024×600。2025 NX 另有同为 800×480 的实验选项，参考 [SakanaToT 的分片实现](https://github.com/SakanaToT/Carwithin-NX2025pro5inch/commit/bd76a3a0)。该格式也可在 iOS 单独选择。

两端都需要仪表提供兼容的视频接收服务。仅支持蓝牙导航的仪表尚不能使用此功能。[蓝牙图片模块](docs/小牛蓝牙图片本地验证.md)只做离线验证。

## iOS 功能

- 本机 CarPlay 画面投到小牛 Wi-Fi 仪表。NX 风速 Pro 5 寸有实车记录，2024 NXT Hyper 5 寸等仍待实车验证。[车型与投屏能力清单](docs/小牛GO投屏与仪表适配.md)
- TCP 11119 协议：`05 09/07/08` 控制帧、4096 字节分片、H.264 Annex-B
- H.264 High、无 B 帧、无 AUD；旧 NX 约 1 秒 IDR 并重复 SPS/PPS，Android 官方预设为 2 秒 IDR 且保留原始 SPS
- Android 官方预设按顺序提供 800×336（2024 NXT Hyper 优先试用）、800×480、480×192、1024×600，一键套用 15 FPS / 1 Mbps / High 3.1 / 2 秒关键帧
- 保留旧 NX 的 800×480 / 720×432 / 640×384、实验尺寸与自定义；帧率 10–60 FPS，码率 1–6 Mbps 或自动
- CarPlay 源帧率 30/60 FPS；480×192 自动使用 960×384 源画布
- 静止画面去重；静止时按模式每 1–2 秒补 IDR
- 逐片发送与 0–100 ms 分片间隔，缓解仪表解码花屏
- 内部刷新（不重连 TCP）、深度刷新、定时自动刷新、大变化后自动刷新
- 旧 NX 三档共享顶部 48 px 的默认避让设置；Android 官方预设和其他尺寸默认全屏，按宽高分别保存边距
- 断线自动重连；本机 Wi-Fi 地址变化自动重新解析
- 不请求 GPS，也不在缺少车速数据时实现按速度降帧

## iOS 兼容性

| 项 | 要求 |
|---|---|
| iPhone | iOS 16.0 及以上（实车验证 iPhone 16 Pro / iOS 27） |
| 仪表 | 提供与 NX 风速 Pro 相同的 TCP 11119 视频接收服务。仅支持蓝牙导航的仪表无法使用此模式 |
| 热点 | 仪表热点，手机地址通常为 `192.168.1.x`，仪表 `192.168.1.1` |
| 构建 | macOS + Xcode 16.2 + iOS 18.2 SDK（当前工程配置） |

> 本项目的小牛输出仅传画面，导航操作在 iPhone 上完成。

---

## iOS 快速开始

1. 安装 App（见「签名与安装」）。
2. 仪表通电，手机在系统设置加入仪表热点。
3. 打开 CarWithin，选择「小牛 Wi-Fi 投屏」。在输出设置中填写仪表 IP。使用仪表热点时，可留空尝试网关。
4. 停止 CarPlay 后在「仪表与分辨率」中先试 2024 NXT Hyper 的 800×336 预设；无画面再试 800×480。旧 NX 仪表继续选「旧 NX 模式」。点选 Android 预设会同时套用 15 FPS、1 Mbps、High 3.1、2 秒关键帧。短边不足 320 像素时，应用会放大源画布，再按选定尺寸缩小编码。
5. 查看仪表是否出画，按实际遮挡调整「CarPlay 显示区域」。边距以源画布像素为单位，重新启动 CarPlay 后生效。

### 默认参数（全新安装）

| 设置 | 默认值 |
|---|---|
| 预设 | 800×336 · 2024 NXT Hyper 5 寸（优先试用） |
| 分辨率 | 800×336 |
| 输出帧率 | 15 FPS（Android 官方） |
| 编码 | H.264 High 3.1 · 2 秒关键帧 · 保留原始 SPS |
| 码率 | 1 Mbps |
| 画质 | 极清（仅自动码率时生效） |
| CarPlay 源帧率 | 60 FPS |
| 逐片发送 | 开 |
| 逐片发送间隔 | 1 ms |
| 自动刷新画面 | 3 秒 |
| 大变化后刷新画面 | 开 |
| CarPlay 显示区域 | 全屏 |

只有完全没有保存过 NIU 设置的全新安装才会写入以上默认值。已有安装会保留原来的尺寸、帧率、码率和旧 NX 行为（含顶部 48 px 与 SPS 改写），不会被新预设覆盖。

---

## 设置说明

| 设置 | 作用 |
|---|---|
| 帧率 | 发送到仪表的输出帧率；Android 官方预设为 15 FPS，源只有 30 FPS 时 >30 不会产生更多新画面 |
| 仪表与分辨率 | 四个 Android 官方预设一键套用；旧 NX 与自定义单独选择 |
| 画质 | 自动码率下的 bit/px：省流 0.10 / 标准 0.16 / 清晰 0.24 / 超清 0.32 / 极清 0.40 |
| 码率 | 自动或固定 1–6 Mbps；Android 官方预设为固定 1 Mbps，固定后「画质」不再生效 |
| CarPlay 源帧率 | 30/60 FPS；60 FPS 让每帧运动量减半，P 帧更小 |
| 逐片发送 | 每个 4096 字节分片单独 write，缓解仪表大突发写入花屏 |
| 逐片发送间隔 | 0–100 ms；越大越稳，但帧率会下降 |
| 自动刷新画面 | 每 N 秒重建编码器并补新 IDR，不重连 TCP |
| 大变化后刷新画面 | 拖动/大幅重绘结束约 0.3 秒后自动刷新一次 |
| 刷新画面（不重连） | 暂停 1 秒、重建编解码器、请求新关键帧；不重连 |
| 重连仪表（深度刷新） | 额外重连 NIU TCP，约 1.5 秒黑屏，最后手段 |
| CarPlay 显示区域 | 上/下/左/右留黑，避让仪表自带状态栏或浮窗；仅旧 NX 默认上 48 px |

---

## 从源码构建

```bash
python3 Tools/generate_project.py

xcodebuild -project TDSCarKit.xcodeproj \
  -target TDSCarKit -configuration Release -sdk iphoneos18.2 \
  CODE_SIGNING_ALLOWED=NO \
  SYMROOT=/tmp/cw/products OBJROOT=/tmp/cw/obj build
```

打包未签名 IPA：

```bash
cd /tmp/cw/products/Release-iphoneos
xattr -cr TDSCarKit.app
find TDSCarKit.app -name "._*" -delete
mkdir Payload && cp -R TDSCarKit.app Payload/
xattr -cr Payload
zip -qry -X CarWithin-1.5.31-niu-unsigned.ipa Payload
```

首次使用 Xcode 16.2 可能需要：

```bash
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
xcodebuild -downloadPlatform iOS -buildVersion 18.2
```

---

## MFi 身份文件（必须自己提供）

App 运行 CarPlay 接收端需要 MFi 身份三件套：

```text
certificate.p7b
leaf.cer
private.x963
```

本仓库**不包含**这些文件（它们是私钥/证书，不应公开）。请从你合法持有的 CarWithin 发布包中提取，放到：

```text
App/BundledIdentity/
```

再运行 `Tools/generate_project.py` 打包；或直接注入到已构建 App 的根目录后重签。

`App/BundledIdentity/` 已在 `.gitignore` 中忽略，请不要提交。

---

## 签名与安装

本仓库的 Release IPA 是**未签名**的，且已移除 MFi 身份文件，不能直接安装使用。

### 推荐：Sideloadly + 自己的 Apple ID

1. 删除手机上旧的 CarWithin（换证书覆盖常失败）。
2. Mac/Windows 下载 [Sideloadly](https://sideloadly.io)。
3. 数据线连接 iPhone，信任电脑。
4. 拖入 IPA，输入 Apple ID，Start。
5. 手机：设置 → 通用 → VPN 与设备管理 → 信任；设置 → 隐私与安全性 → 打开「开发者模式」。

免费 Apple ID：7 天有效、最多 3 个 App；付费开发者账号：1 年、无 3 个限制。

### 小白签 / 企业证书

企业证书必须包含本机 UDID；如果签名日志出现：

```text
警告：本机 UDID 未包含在证书！可能无法安装
```

则无论签多少次都会安装失败，需换证书或改用个人 Apple ID。

---

## 常见问题

### 仪表连接失败：`bind 192.168.x.x:0 失败 (49)`

errno 49 = `EADDRNOTAVAIL`，当前 Wi-Fi 地址不可用或不是仪表热点。

- 确认手机连的是仪表热点，地址为 `192.168.1.x`；
- 不要连 `192.168.2.x` 等其它网络；
- 1.3.1 起会重新解析地址并做网段检查。

### CarPlay 一直「正在连接」

- 先确认 Wi-Fi 已连接且地址可用；
- 查看日志 `本机 CarPlay 启动参数`、`CarPlay 连接阶段`；
- 地址失效时 App 会等待 Wi-Fi，而不是带旧地址启动。

### 仪表花屏 / 彩色噪点

按顺序尝试：

1. 点「刷新画面（不重连）」；
2. 开启「大变化后刷新画面」；
3. 开启「逐片发送」，间隔从 1 → 5 → 10 → 20 ms 逐档试；
4. 提高码率/画质，或把 CarPlay 源帧率改为 60；
5. 仍花可试旧 NX 的 720×432，或降低帧率/码率；
6. 只有「重连仪表」能恢复时，说明仪表需要 TCP 层复位。

### 顶部被仪表状态栏遮挡

设置 → 输出设置 → 小牛 → CarPlay 显示区域。旧 NX 模式默认已设上边距 48 px；不够可加到 56/64。Android 官方预设和其他尺寸默认全屏，需要时单独调整。

---

## 文档

- [使用说明](docs/使用说明.md)
- [开发记录与版本历史](docs/小牛5寸仪表适配-开发记录与版本历史.md)
- [协议抓包与压测报告](docs/小牛5寸仪表适配-调研报告-20261210.md)
- 上游 CarWithin 文档：`README.upstream.md`

## Release

```text
Release/CarWithin-1.5.31-niu-unsigned-sanitized.ipa
SHA-256: cd8bc5d8ccae077a3e8dceeb6d4192ea4ba02de0ee7f556be07e2969068346f7
```

该包已移除 MFi 身份文件；使用前需自行注入并重签，详见 `Release/README.md`。

## 致谢

- 感谢 **xmz**（GitHub: [xmz28](https://github.com/xmz28)）开源 **CarWithin**。本项目的本机 CarPlay 接收、输出框架、工程结构与大量基础能力都来自该项目；没有原作者的工作，就没有这个修改版。
- 感谢 [DestroyerNo18](https://github.com/DestroyerNo18) 开源 [Carwithin-NX2026pro5inch](https://github.com/DestroyerNo18/Carwithin-NX2026pro5inch)。本项目的小牛 Wi-Fi 投屏基于其为 NX 风速 Pro 5 寸仪表实现的 TCP 11119 视频传输方案，并参考了其公开的协议分析和实车测试记录。
- 感谢 CarWithin 的所有贡献者与提交 issue / 测试反馈的机友。
- 本修改版（小牛 NX 风速 Pro 5 寸输出）的协议分析整理、代码实现与文档由 **DeepSeek V4.1 Flash** 辅助开发；实车测试、参数取舍、签名与发布由项目维护者完成。

## 许可证

- 本项目基于 CarWithin（AGPL-3.0）修改，遵循 AGPL-3.0；
- 原始版权与第三方声明见 `LICENSE`、`LICENSES/`、`THIRD_PARTY_NOTICES.txt`；
- 协议逆向仅用于设备互操作与个人使用。

## 免责声明

本项目是非官方社区修改版，与 **小牛（NIU）**、**Apple** 及 CarWithin 原作者无隶属、授权或背书关系。向仪表推送自定义 H.264、修改显示区域、长时间投屏可能导致仪表发热、花屏、黑屏、重启或保修受影响；请在合法持有的设备与软件范围内使用，并自行承担全部风险。MFi 身份文件请勿公开传播。

**完整条款（使用即表示同意）：[DISCLAIMER.md](DISCLAIMER.md)**
