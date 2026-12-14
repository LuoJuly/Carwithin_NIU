# CarWithin

[English](README.en.md) · **简体中文** · [官网与车型查询](https://www.carwithin.top/) · [小牛仪表适配表](docs/小牛GO投屏与仪表适配.md)

[![iOS 16.0+](https://img.shields.io/badge/iOS-16.0%2B-blue)](https://github.com/LuoJuly/Carwithin_NIU/releases) [![Android 8.0+](https://img.shields.io/badge/Android-8.0%2B-brightgreen)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.4-niu.3) [![IPA 1.5.32](https://img.shields.io/badge/IPA-Releases-007ec6)](https://github.com/LuoJuly/Carwithin_NIU/releases) [![APK 1.1.4](https://img.shields.io/badge/APK-v1.1.4-007ec6)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.4-niu.3)

CarWithin 可以在 iPhone 上运行 CarPlay，在 Android 手机上接收本机 CarLife。你可以在手机上操作导航和音乐，也能把画面投到兼容的车机或仪表。本分支在 [CarWithin 原版](https://github.com/xmz28/CarWithin/commit/8faf3c24660531b9c709c57cec6bbb25a9d1f545) 的基础上增加了小牛 Wi-Fi 投屏、蓝牙连接检查和导航图片预览。小牛仪表只接收画面，操作仍在手机上完成。

> 本修改版由 ChatGPT 6.3 Astra 辅助开发（协议分析整理、代码实现与文档编写）；实车测试、参数取舍与发布由项目维护者完成。

![CarWithin 连接示意图，展示手机、浏览器、无线 CarLife 与兼容仪表的连接方式](docs/images/carwithin-connections-zh.png)

## 下载与安装

| 平台 | 本分支发布包 | 选择文件 |
| --- | --- | --- |
| iPhone | [iOS Releases](https://github.com/LuoJuly/Carwithin_NIU/releases) | `unsigned.ipa` 需自行签名。使用本机 CarPlay 还需要合法授权的 MFi 身份，构建包不含身份文件 |
| Android | [Android 1.1.4（10）](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.4-niu.3) | `release-test-signed.apk` 可试装，`release-unsigned.apk` 供自行签名 |

> **首次设置**　新版测试包在全新安装时默认选择小牛 Wi-Fi 投屏。升级保留已选输出和已有设置。请根据实际安装的仪表选择车型。U MAX 换装 2024 款 NXT Hyper 5 寸仪表时，iPhone Wi-Fi 投屏的 800×260 已实车出图，也可以试用标准尺寸 800×336。

## GitHub Actions 构建产物

下载区仍指向 Releases。双端的新车型、动态帧率和连接调试功能请使用下方的 Actions 测试包。应用内「检查更新」和「版本记录」按平台读取本仓库的正式发布。缺少更新清单的版本可在 GitHub 查看和下载，应用不会据此自动提醒升级。

在 GitHub 登录后打开下列工作流，选择成功的运行记录，在页面底部的 Artifacts 下载压缩包。每次构建都附有 `SHA256SUMS.txt`，产物保留 14 天。两项工作流均可在 Actions 中手动运行。

| 工作流 | 内容与用途 |
| --- | --- |
| [iPhone IPA](https://github.com/LuoJuly/Carwithin_NIU/actions/workflows/build-ipa.yml) | `CarWithin-NIU-unsigned-ipa` 包含未签名的 Release IPA。需要自行签名安装。本机 CarPlay 认证还需要合法授权的 MFi 身份，CI 不包含身份材料。 |
| [Android Release](https://github.com/LuoJuly/Carwithin_NIU/actions/workflows/build-apk.yml) | `CarWithin-NIU-release-apk` 包含供自行签名的 `release-unsigned.apk` 和可直接试装的 `release-test-signed.apk`。两者均由同一次 Release 构建生成。 |

Android 试装包每次使用新生成的临时密钥，无法直接覆盖使用其他密钥签名的同包名应用。需要长期覆盖升级时，请对未签名包使用自己保管的固定密钥。

## Android 使用方法

1. 手机加入仪表 Wi-Fi，退出占用投屏的其他应用。
2. 在 [Android 端](android/README.md) 选择小牛和对应仪表，使用当前 Wi-Fi 热点（AP），启动本机 CarLife 投屏。通过仪表网关连接 TCP 11119。
3. 选择分辨率后，打开小牛投屏设置。输出帧率与 CarLife 源帧率分开设置。要试 60 FPS，请把源帧率也设为 60 FPS。

以上是仪表热点的连接步骤。手机热点、已配置网络和直连的使用条件见[连接方式](docs/小牛GO投屏与仪表适配.md#连接方式)。两端都需要仪表提供兼容的视频接收服务。仅支持蓝牙导航的仪表尚不能使用此功能。[蓝牙图片模块](docs/小牛蓝牙图片本地验证.md)只做离线验证。

## 小牛蓝牙连接

iPhone 进入「设置 → 当前输出 → 小牛」，选择「蓝牙连接与调试」。安卓选择小牛输出后打开「小牛蓝牙连接」。允许扫描后点选自己的仪表。设备名称可能重复，请核对短标识。退出此页面会断开本次连接。

iPhone 的「蓝牙投屏（实验）」提供离线图片预览、蓝牙参数和本地文件传输测试。两个蓝牙入口都会保留当前输出选择。实车视频投屏请选「Wi-Fi 投屏」。

**iPhone 实车调试**　停车后打开「蓝牙连接与调试」，连接自己的仪表并核对小牛服务与收发特征。保持通知关闭，点「仪表通知配置测试」，查看开启和恢复关闭的结果。仪表可能在观察期间没有主动发送数据。

**仪表写入测试**　向导航通道发送样图需要小牛授权会话。当前公开 IPA 没有该会话，不能发送样图。导入 CarPlay 的 MFi 身份也无法提供小牛蓝牙授权。系统确认一次写入、仪表确认图片分片、仪表实际显示是三个不同的结果。

**导出蓝牙日志**　测试后留在当前页面，点「导出蓝牙日志」保存 TXT。日志记录连接、通知、数据长度、写入结果和错误等信息，省略原始报文、设备名称及身份凭据。离开页面前请先导出。

**实车通知**　停车后连接自己的仪表，确认收发特征匹配，再点「开启通知」。页面只统计收到的通知包数和字节数。完成后点「停止通知」。收到通知能确认仪表向手机发过数据，无法据此判断它是否支持接收导航图片。

无需扫描即可打开「蓝牙参数」。16 项参数可分别修改，点「保存」后下次启动仍会保留。取消会放弃修改，恢复默认也需保存。

| 分组 | 可单独调整的参数 | 生效范围 |
| --- | --- | --- |
| 连接 | 扫描时长、连接超时、服务发现超时、最多显示设备数 | 下次扫描或连接 |
| 导航图片 | 宽、高、首帧 JPEG 质量、后续 JPEG 质量、最小文件长度、低速间隔、高速间隔、忙碌超时 | 本地样例和刷新时机估算 |
| 传输 | 协议版本、MTU、分片载荷上限、每组确认片数 | 估算分片数和确认次数 |

**本地仪表**　连接后，确认小牛服务和配套特征齐全，再点「记住当前仪表」。下次扫描可点标有「已记住」的设备重连。每台手机只保留一份档案，保存设备标识的摘要、推断的协议版本和手选的导航能力。更换仪表时请点替换，或先点「忘记仪表」。手选能力只供本机提示，不能证明车辆支持该功能。

客户端按服务 UUID 推断协议版本 10、20 或 21。预览和本地文件测试优先采用手动指定的版本，自动模式优先用本次检测值。未连接时可使用已保存档案，无可用值时以 21 为例。默认样图是 345×255 JPEG。手动修改预览参数不会改变真实 MTU 或设备协议。Wi-Fi 投屏无需先连接蓝牙。

在导航图片预览中点「本地文件传输测试」，手机会用样例 JPEG 模拟丢失一片、请求补发、重组图片，并逐字节比较结果。即使通过测试，也只能确认手机内的收发逻辑。当前版本没有可用的车辆授权会话，无法通过蓝牙把图片发到仪表。实车投屏请继续使用 Wi-Fi。

## 两端的小牛投屏设置

### NXT 大师与 U3 试用预设

以下选项随本次 Actions 测试包提供。先停车，用小牛官方 App 确认仪表支持 Wi-Fi 投屏，并按车辆要求完成连接准备。选择车型后再调整具体参数。试用尺寸按导航区域填写，改装仪表请以实际显示效果为准。

| 车型 | 建议起始尺寸 | 发送设置 |
| --- | --- | --- |
| NXT Hyper 2024 · 5 寸（U MAX 换装） | 800×260，iPhone Wi-Fi 已实车出图 | 默认 60 FPS，6 Mbps，标准倒计数（非实测） |
| NX 风速 Pro 2026 · 5 寸 | 800×480 | 60 FPS，6 Mbps，Wi-Fi 直连，时间戳＋倒计数，CRC16 |
| NXT 大师 2025 · 5 寸 | 800×336，待验证 | 15 FPS，1 Mbps，时间戳＋倒计数 |
| U3 全系 2026 · 4.3 寸 | 480×192，待验证 | 15 FPS，1 Mbps，时间戳＋倒计数 |

后两款参考 [riczs2022 的 U3 适配](https://github.com/riczs2022/CarWithNIU-U3Pro)，默认请求 30 FPS 画面源，开启导航启动确认、3 秒周期心跳和 10 秒超时检测。旧车型沿用各平台原有连接方式。

| 连接设置 | 作用 |
| --- | --- |
| 导航启动确认 | 开启后最多等待 10 秒，仪表接受导航才开始发送视频。旧仪表能显示画面却不回复标准确认时可关闭 |
| 周期心跳 | 定时向仪表发送连接心跳，画面静止时也会发送 |
| 心跳发送间隔 | 可选 1、2、3、5 秒 |
| 心跳超时检测 | 关闭或选 10、15、30 秒。仪表从不回心跳时建议关闭，避免误报超时 |
| 仪表回包日志 | 调试时开启，在现有日志中查看回复类型、长度与校验状态。默认关闭 |

仪表确认导航表示它接受了请求。若收到确认但仍黑屏，先核对导航区域，再单独切换分片格式。Wi-Fi 回包与蓝牙车辆授权相互独立。

### 视频与分片

四档标准尺寸为 800×336、800×480、480×192 和 1024×600。默认请求 **H.264、60 FPS、6 Mbps、1 秒关键帧**。这些是本项目的目标值。实际帧率取决于画面源、编码器、网络和仪表。

| 可单独调整 | 可选值或用途 |
| --- | --- |
| 帧率 | 10、13、15、20、30、40、50、60 FPS 或动态（10–60 FPS）。动态档在画面静止时降低发送频率，连续变化时提高，实际帧率受画面源限制 |
| 源帧率 | 自动、30 或 60 FPS。自动档在启动时根据发送设置选择，固定 30 FPS 及以下请求 30，其他情况请求 60 |
| 码率 | 固定 1–6 Mbps 或自动，画质选项只影响自动码率 |
| 顶部留白 | 在显示区域调整上边距，默认全屏。可调范围取决于源画布大小 |
| 关键帧间隔 | 1 秒或 2 秒。手动刷新可能提前触发关键帧 |
| H.264 等级 | 默认自动。手动设为 2.2、3.0、3.1、3.2、4.0、4.2 只改 SPS 中的等级声明，不会提高仪表解码能力 |
| 分片格式 | 倒计数、时间戳＋字节偏移、时间戳＋倒计数，可独立切换 |
| 分片校验 | 倒计数可选 CRC16 或 `00 00`。时间戳＋字节偏移没有校验字段。时间戳＋倒计数固定使用 CRC16 |

**NX 风速 Pro 2026** 请在「车型预设」里选择对应车型。只改成 800×480 不会切换车型。使用 Wi-Fi 直连时，应用等待仪表确认导航启动，接收仪表心跳，手机不主动发心跳。建议保留 H.264 自动等级。已保存其他连接方式的 Android 用户可在连接设置中切换到 Wi-Fi 直连。

**原 2025 NX 实验档**可用 800×480 加「时间戳＋字节偏移」复现分片方式，原试用参数为 15 FPS、1 Mbps。参考 [SakanaToT 的分片实现](https://github.com/SakanaToT/Carwithin-NX2025pro5inch/commit/bd76a3a0c0da2524beff68198b3af43d876e7449)。三种格式每片最多承载 4096 字节视频。请按仪表能识别的格式选择。

## iOS 功能

- 本机 CarPlay 画面投到小牛 Wi-Fi 仪表。NX 风速 Pro 5 寸与 U MAX 换装的 2024 NXT Hyper 5 寸有实车记录，NXT 大师 2025 和 U3 2026 的试配尺寸待验证。[车型与投屏能力清单](docs/小牛GO投屏与仪表适配.md)
- TCP 11119 协议：`05 09/07/08` 控制帧、4096 字节分片、H.264 Annex-B
- H.264 High，无 B 帧，关键帧携带 SPS/PPS
- 四个标准尺寸和 2024 NXT Hyper 的 800×260 均可一键套用
- 支持手动输入宽高，保留已保存的自定义尺寸
- CarPlay 源帧率可选自动、30 或 60 FPS。自动档在启动时按输出设置选择源帧率。固定输出不超过 30 FPS 时请求 30，其余情况请求 60。480×192 使用 960×384 源画布
- 静止画面去重，按关键帧间隔补发 IDR
- 逐片发送与 0–100 ms 分片间隔，缓解仪表解码花屏
- 内部刷新（不重连 TCP）、深度刷新、定时自动刷新、大变化后自动刷新
- 可在「CarPlay 显示区域」为不同画布分别设置边距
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

1. 签名安装 IPA。首次使用本机 CarPlay 时，在「设置 → MFi 身份」导入自己获授权使用的三件套。
2. 仪表通电，手机在系统设置加入仪表热点。
3. 打开 CarWithin，点右上角设置，选择「当前输出 → 小牛 → Wi-Fi 投屏」。在「输出设置」填写仪表 IP。地址留空时会尝试手机所在网段的 `.1` 地址。
4. 停止 CarPlay 后在「仪表与分辨率」中选择尺寸，再调整上表的选项。短边不足 320 像素时，应用会放大源画布，再按选定尺寸缩小编码。
5. 返回首页点击「启动本机 CarPlay」。查看仪表是否出画，按实际遮挡调整「CarPlay 显示区域」。边距以源画布像素为单位，重新启动 CarPlay 后生效。

在「添加 Wi-Fi」中点「读取当前 Wi-Fi 名称」，或用「打开系统设置」进入本应用的权限页。返回时，若名称和密码仍为空，App 会尝试读取当前名称。重签时需具备 Wi-Fi 信息权限并允许精确定位，否则请手动输入。

本机 CarPlay 首次使用加密网络时，即使 iPhone 已连接也需提供密码。可在 iPhone「设置 → 无线局域网 → ⓘ → 密码」验证身份后复制，回到 App 粘贴。App 可复用自己保存在钥匙串中的密码。若签名只支持临时保存，退出应用后需重新填写。「开放网络」仅适用于实际无密码的热点。

### 默认参数（全新安装）

| 设置 | 默认值 |
|---|---|
| 预设 | 2024 NXT Hyper 5 寸 |
| 分辨率 | 800×260，iPhone 使用 1600×520 的 CarPlay 源画布，缩小后发送到仪表 |
| 输出帧率 | 60 FPS |
| 编码 | H.264 High · 1 秒关键帧 · SPS 等级自动 |
| 码率 | 固定 6 Mbps |
| 画质 | 极清（仅自动码率时生效） |
| CarPlay 源帧率 | 60 FPS |
| 逐片发送 | 开 |
| 逐片发送间隔 | 1 ms |
| 自动刷新画面 | 3 秒 |
| 大变化后刷新画面 | 开 |
| CarPlay 显示区域 | 全屏 |

已有安装会保留已保存的帧率和码率。如需切换到新版默认值，请重新选择标准预设，再调整其他选项。

---

## 设置说明

| 设置 | 作用 |
|---|---|
| 帧率 | 固定档或「动态（10–60 FPS）」。动态档按画面变化调整发送频率，最高不超过 CarPlay 源帧率。下次启动 CarPlay 生效 |
| 仪表与分辨率 | 四个标准预设、其他尺寸与自定义分辨率 |
| 画质 | 自动码率下的 bit/px：省流 0.10 / 标准 0.16 / 清晰 0.24 / 超清 0.32 / 极清 0.40 |
| 码率 | 自动或固定 1–6 Mbps |
| CarPlay 源帧率 | 自动、30 或 60 FPS。动态输出配合自动源帧率时请求 60 FPS |
| 逐片发送 | 每个 4096 字节分片单独 write，缓解仪表大突发写入花屏 |
| 逐片发送间隔 | 0–100 ms；越大越稳，但帧率会下降 |
| 自动刷新画面 | 每 N 秒重建编码器并补新 IDR，不重连 TCP |
| 大变化后刷新画面 | 拖动/大幅重绘结束约 0.3 秒后自动刷新一次 |
| 刷新画面（不重连） | 暂停 1 秒、重建编解码器、请求新关键帧；不重连 |
| 重连仪表（深度刷新） | 额外重连 NIU TCP，约 1.5 秒黑屏，最后手段 |
| CarPlay 显示区域 | 上下左右分别留黑，避让仪表自带状态栏或浮窗 |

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
zip -qry -X CarWithin-1.5.32-niu-unsigned.ipa Payload
```

首次使用 Xcode 16.2 可能需要：

```bash
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
xcodebuild -downloadPlatform iOS -buildVersion 18.2
```

---

## MFi 身份文件（必须自己提供）

iOS 开发版支持在签名安装后打开「设置 → MFi 身份」，一次选中以下三个配套文件。

```text
certificate.p7b
leaf.cer
private.x963
```

通过本地检查后，App 自动将身份保存到这台设备的钥匙串。下次启动会自动读取。导入或更换身份无需重新打包、签名。通过本地检查不保证 CarPlay 认证成功。

先停止投屏，再到同一页面移除已导入的身份。移除操作保留原始文件。仅使用你获授权使用的身份，妥善保管私钥，切勿上传到仓库或公共日志。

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

## 调试日志

- Android 打开「设置 → 诊断与实验 → 连接日志」，可查看、复制或导出最近 200 条记录。导出文本会遮盖常见网络地址和标识，分享前仍请检查内容。
- iOS 打开「设置 → 日志」复制诊断记录。打开调试模式可保存和分享更长的历史记录。
- 排查时记下仪表型号、固件、画面尺寸、分片格式、校验方式和问题发生时间。蓝牙只需记录协议版本及配套特征匹配状态，无需公开车辆序列号。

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
5. 仍花可手动输入 720×432，或降低帧率、码率。
6. 只有「重连仪表」能恢复时，说明仪表需要 TCP 层复位。

### 顶部被仪表状态栏遮挡

在「设置 → 输出设置 → 小牛 → CarPlay 显示区域」调整顶部留白。800×480 可先试 48 px，其他尺寸以界面允许的范围为准。

---

## 文档

- [小牛仪表与投屏设置](docs/小牛GO投屏与仪表适配.md)
- [上游说明（中文）](README.upstream.md) · [Upstream guide (English)](README.upstream.en.md)
- [1.5.31 历史使用说明](docs/使用说明.md)
- [开发记录与版本历史](docs/小牛5寸仪表适配-开发记录与版本历史.md)
- [历史协议与性能测试记录](docs/小牛5寸仪表适配-调研报告-20261210.md)
- 上游 CarWithin 文档：`README.upstream.md`

## 历史版本 1.5.31

```text
Release/CarWithin-1.5.31-niu-unsigned-sanitized.ipa
SHA-256: cd8bc5d8ccae077a3e8dceeb6d4192ea4ba02de0ee7f556be07e2969068346f7
```

这个历史版本没有应用内身份导入菜单。需要在安装后导入身份时，请使用支持该功能的新构建。

## 致谢

- 感谢 **xmz**（GitHub: [xmz28](https://github.com/xmz28)）开源 **CarWithin**。本项目的本机 CarPlay 接收、输出框架、工程结构与大量基础能力都来自该项目；没有原作者的工作，就没有这个修改版。
- 感谢 [DestroyerNo18](https://github.com/DestroyerNo18) 开源 [Carwithin-NX2026pro5inch](https://github.com/DestroyerNo18/Carwithin-NX2026pro5inch)。本项目的小牛 Wi-Fi 投屏基于其为 NX 风速 Pro 5 寸仪表实现的 TCP 11119 视频传输方案，并参考了其公开的协议分析和实车测试记录。
- 感谢 [SakanaToT](https://github.com/SakanaToT/Carwithin-NX2025pro5inch) 提供时间戳和字节偏移分片的实现参考。
- 感谢 [riczs2022](https://github.com/riczs2022) 分享 [CarWithNIU-U3Pro](https://github.com/riczs2022/CarWithNIU-U3Pro) 的适配源码和测试记录，为分析小牛仪表的导航启动应答、心跳兼容性和视频分片格式提供了参考。
- 感谢 [BaesTheorem](https://github.com/BaesTheorem/niu-kqi) 开源 [niu-kqi](https://github.com/BaesTheorem/niu-kqi)。本项目的车辆凭据获取与两轮 AES-128-ECB + MD5 蓝牙握手协议移植自该项目（MIT）；仅移植协议与只读凭据读取，不包含其车辆控制命令。
- 感谢 CarWithin 的所有贡献者与提交 issue / 测试反馈的机友。

## 许可证

- 本项目基于 CarWithin（AGPL-3.0）修改，遵循 AGPL-3.0；
- 原始版权与第三方声明见 `LICENSE`、`LICENSES/`、`THIRD_PARTY_NOTICES.txt`；
- 投屏协议实现仅用于设备互操作与个人使用。

## 免责声明

本项目是非官方社区修改版，与 **小牛（NIU）**、**Apple** 及 CarWithin 原作者无隶属、授权或背书关系。向仪表推送自定义 H.264、修改显示区域、长时间投屏可能导致仪表发热、花屏、黑屏、重启或保修受影响；请在合法持有的设备与软件范围内使用，并自行承担全部风险。MFi 身份文件请勿公开传播。

**完整条款（使用即表示同意）：[DISCLAIMER.md](DISCLAIMER.md)**
