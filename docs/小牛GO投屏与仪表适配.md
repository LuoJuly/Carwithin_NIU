# 小牛 GO 投屏、蓝牙与 Wi-Fi 仪表适配

核对时间为 2026-12-13。Android 样本为小牛中国官网分发的 `com.niu.cloud` 5.20.8。实车验证记录来自本项目此前对 NX 风速 Pro 5 寸的测试，本次核对了静态资源、可见代码标识、产品参数表和本地实现。

## Android 5.20.8 官方 Wi-Fi 投屏参数

**编码器请求 H.264、15 FPS、1,000,000 bit/s，地图发送频率按速度分档。** 这些数据来自 Android 安装包内可读的业务方法。iPhone 与实车的实际出帧率需要分别测量。

### 如何选视频宽高

骑行页面根据当前车辆的 `CarManageBean` 选择宽高。按下表从上往下匹配，命中后立即返回。左列是车辆配置，右列是传给视频编码器的画面尺寸。

| 依次检查的条件 | Wi-Fi 视频宽高 |
| --- | --- |
| `screenResolution` 等于 `480x272` | **480×192** |
| `screenResolution` 等于 `1024x600` | **1024×600** |
| 未命中前两项，且 `NIU_OS_dashboard` 功能开启 | **800×480** |
| 其余情况，包括缺少车辆配置 | **800×336** |

配置为 `800x480` 时也要看 `NIU_OS_dashboard`。初始化宽高为 800×336，进入地图投屏初始化流程时再根据上表选择。480×192 与 800×336 都是直接编码的尺寸，单靠设置画面上边距不会改变编码尺寸。没有证据说明差出的像素全部位于顶部。

确认支持 Wi-Fi 导航还要另外检查 `wifi_navigation`、蓝牙可用性、产品类型和应用状态。功能判断遍历车辆 `features`，按 `featureName` 检查 `isSupport`。仅凭车系、屏幕对角线或固件前缀，无法查到改装车当前的这两个功能值。若可查看本人设备的官方 App 诊断记录，搜索 `BaseScreenManager` 的 `initMediaHelper`，日志格式为「蓝牙宽,高/Wi-Fi宽,高」。斜线后是编码器收到的宽高。这条日志受日志开关限制。

### 车辆配置从哪里来

在 Android 5.20.8 的可见调用链中，车辆详情接口 `v5/scooter/detail/` 返回的数据经 `s4.m.O2`、`s4.m$m.e` 和 `s4.m.y` 处理，填入屏幕分辨率和功能列表。选档时按车辆标识从本地车辆记录取值，检查 `NIU_OS_dashboard`。这条路径不会在连接仪表 Wi-Fi 时从仪表读取该标志。改装车的记录可能仍描述原车，所以本项目允许手动换档，不需要登录小牛账号。

在本样本中，`wifi_navigation`、`bluetooth_pic_navigation`、`bluetooth_navigation` 与 `p2p_navigation` 是不同功能项。`isSupportBleImgNavi` 判断已支持 Wi-Fi 导航时会返回假。界面只出现一种导航入口，不能据此判断仪表所有硬件能力。

### 实现与可验证范围

| 选择 | 视频分片 | 适用范围 |
| --- | --- | --- |
| 倒计数（默认） | 13 字节头含整帧大小和剩余分片数，随后是视频数据、CRC16 或 `00 00`、`96` | 两端各分辨率可选，分片校验单独设置 |
| 时间戳＋字节偏移 | 15 字节头含时间戳低 32 位、`4C`、整帧长度和字节偏移，视频数据后直接跟 `96` | 参考 [SakanaToT 的改动](https://github.com/SakanaToT/Carwithin-NX2025pro5inch/commit/bd76a3a0)，两端各分辨率可选。原 2025 NX 试用值为 800×480、15 FPS、1 Mbps，尚无该车实测 |

本项目四个标准预设默认 60 FPS、固定 6 Mbps、关键帧间隔 1 秒。下面记录的是小牛 Android 5.20.8 的原始参数。两种分片格式各有 20 字节开销，切换时不改变分辨率和编码设置。

每片最多携带 4096 字节。两种格式外层均为 `5A A5` 和两字节大端长度，长度包含结尾字节，等于该包总字节数减 4。标准 CRC16 对从帧头到分片数据末尾的内容计算，初值 `FFFF`，低位优先，多项式 `E32A`，无最终异或，校验值高字节在前。可用开始、结束、握手三个控制帧分别核对 `3468`、`60B2`、`1CD3`。

静态分析定位点均为本次 APK 的方法偏移。车辆详情和写入分别见 `0x1E57D44`、`0x1E51E94`、`0x1E53800`，本地查找见 `0x1E52954`。TCP 端口、切片、封包与校验分别见 `c3.l.C`、`r2.i.R`、`i3.h.b`、`s2.a.f`。图片通道见 `i2.d.g0/b0/c0`。项目提供[蓝牙图片离线验证](小牛蓝牙图片本地验证.md)，尚未接入授权车辆会话。

### 帧率、码率和关键帧

| Android 编码选项 | 方法中传入的值 |
| --- | --- |
| MIME | `video/avc`（H.264） |
| `frame-rate` | 15 FPS |
| `bitrate` | 1,000,000 bit/s |
| `i-frame-interval` | 2 秒 |
| `profile` / `level` | 8 / 512，对应 High / Level 3.1 |

这些是应用向 MediaCodec 请求的设置。[Android MediaFormat](https://developer.android.com/reference/android/media/MediaFormat) 将编码帧率定义为预期输入速率，关键帧间隔单位为秒。[ProfileLevel 常量表](https://developer.android.com/reference/kotlin/android/media/MediaCodecInfo.CodecProfileLevel)可核对编码档次。实发流的档次和关键帧间距需实测。

地图截图回调先调用发送判断，再合成地图和导航信息、提交编码。Wi-Fi 分支按 `GoPoint.v` 选择下列数值。定位分支将 [Android 定位速度](https://developer.android.com/reference/android/location/Location#getSpeed())换算为 km/h，另有车辆速度输入。

| 速度 v（km/h） | 节流计算采用的帧率 | 距上次放行需超过 |
| --- | ---: | ---: |
| v ≤ 10 | 10 FPS | 100 ms |
| 10 < v ≤ 15 | 7 FPS | 142 ms |
| 15 < v ≤ 20 | 5 FPS | 200 ms |
| 20 < v ≤ 25 | 4 FPS | 250 ms |
| 25 < v ≤ 30 | 3 FPS | 333 ms |
| v > 30 | 2 FPS | 500 ms |

判断使用整数除法 `1000 / 档位`，比较符为严格大于。另有 40 ms 最短间隔、发送忙标志和超过 5 秒时的放行分支。5 秒分支也需要截图回调触发。实际帧率受回调频率和上一帧处理状态影响。项目原来记录的约 13 FPS 来自 iPhone 动画片段，不能用于推导 Android 的固定送帧率。

### 蓝牙连接与授权

本地样本 `com.niu.cloud` 5.20.8 的 APK SHA-256 为 `d91b5d540edd49599de612dee8b7df9073794add3ff6809452f3bbc6fb0dea49`。以下偏移来自 `classes.dex` 可见字符串，仅用于区分连接、配对和业务授权。字符串未必来自同一条执行路径。

| 证据 | 能说明什么 |
| --- | --- |
| `connectGatt`（0x1676E42）、`discoverServices`（0x1682F65）、`CarBleService` | APK 中有本地 BLE 链路和服务发现相关标识 |
| `localBleInfo`（0x1FE53C3）、`getBlePairedRecord`（0x1FCD8AA）、`checkPairedStateWhenBleConnectReady`（0x1FB5C5D） | 有本地信息与配对状态检查的线索，缓存内容、复用条件和有效期未知 |
| `requestCarBleConnectInfo`（0x200E5A1）、`v5/ble/bleinfo`（0x1725AAC）、`v5/users_bind/permission`（0x17276B4） | 存在按车辆序列号请求信息的日志和在线接口路径。没有证据证明这些路径专用于导航授权或每次连接都要访问 |
| `initNiuBleFileSender`（0x20140EB）、`sendMapBitmapByBle`（0x2013E92） | 存在蓝牙图片发送路径，仍需确认此仪表是否支持 |

本项目的「小牛蓝牙连接」支持前台扫描、手动连接、服务发现和按需订阅通知。开启和停止通知会改变本次连接的订阅状态。应用不调用上述在线接口，默认没有授权会话，不会向仪表发送导航图片。若要区分缓存与实时联网，可在停车状态下，用同一台已授权手机对比官方 App 联网与关闭互联网后重新连接的表现。保留原有配对和应用数据。即使离线重连成功，也只说明当前状态可复用，无法证明首次授权离线可用。

#### 5.20.8 方法核对

继续按 DEX 方法表定位指令后，能确认以下调用关系。地址是该 APK 内 `classes.dex` 的字节偏移，其他版本可能不同。

| 入口 | 代码中的行为 | 对改装仪表的意义 |
| --- | --- | --- |
| `CarManageBean.isSupportWifiNavi` · `0x144AB6C` | 检查应用状态、车型、`isCanUseBle()` 和 `wifi_navigation` | 官方 App 的入口有前置检查。当前项目通过本地 TCP 建连，不以官方 App 的功能开关作为条件 |
| `CarManageBean.isSupportBleImgNavi` · `0x144A2E8` | Wi-Fi 导航已支持时直接返回 false。否则经过车型、蓝牙可用性检查再判断 `bluetooth_pic_navigation` | 官方 App 会优先用 Wi-Fi。蓝牙图片、蓝牙转向提示和 Wi-Fi 视频是不同能力 |
| `CarManageBean.isSupportBleNavi` · `0x144A3EC` | 另一组车型检查后判断 `bluetooth_navigation` | 仅有此标记不能推出仪表能接收 JPEG |
| `BaseRidingActivity.naviScreenStateChange` · `0x1D7AB20` | 调用蓝牙方向导航、Wi-Fi 导航、蓝牙图片导航三项判断 | 蓝牙已经连接不代表画面会经蓝牙发送 |
| `q4/b.k` · `0x1E401F0`，`s4/m.g0` · `0x1E54A44` | 有请求蓝牙连接信息的分支，后者引用 `v5/ble/bleinfo` 并调用 HTTP 模块。回调 `s4/m$p.e` · `0x1E52214` 验证并比较 `BleConnectInfo` | 能确认存在联网取连接信息的路径。尚不能确认每次重连是否都需联网，更不能把它视为已验证的独立投屏授权接口 |
| `carble/a$c.b` · `0x1B36818` | 从已连接设备枚举服务并依次匹配以下三组 UUID，再查找两项特征 | 能用蓝牙服务列表推断协议版本。此处没有具体车款或屏幕像素映射 |
| `riding/base/b.C1` · `0x1D800B0` | 调用 JPEG 压缩 `i3/b.b`，检查大小，再调用文件发送器 `i2/d.g0`。Wi-Fi 图片另走 `b.D1` · `0x1D80220` | 蓝牙走低频图片。Wi-Fi 的 H.264 帧率和码率设置不适用于它 |

| 按顺序匹配的 BLE 服务 | 推断的协议版本 | 配套特征前缀 |
| --- | --- | --- |
| `8ec94e30-f315-4f60-9fb8-838830daea50` | 10 | `8ec94e31`、`8ec94e32` |
| `8ec94e30-f315-4f60-9fb8-838830daea51` | 20 | 同上 |
| `8ec94e30-f315-4f60-9fb8-838830daea52` | 21 | 同上 |

两项特征的后四段 UUID 必须与所属服务一致。仅发现通用 HID 服务 `1812` 不能认定是小牛。版本来自服务匹配分支，与固件页的 `NTQ4BV39` 等编号没有已证实的换算关系。即使配套特征齐全，也只能确认该设备公布了对应服务，不能推断它已授权本机或支持蓝牙导航图片。

`i2/d.g0`（`0x15174C8`）和 `i2/d$b.l`（`0x1513330`）在协议版本 ≥21 时从 MTU 扣 15，否则扣 8。MTU >23 时再扣 3。`i2/d.c0`（`0x1516FDC`）按 30 片分组并处理末组。客户端预览若显示示例 MTU，仅用于估算分片数。没有与实车核对协商结果、图片写入或 ACK。

文件发送器初始化时从控制器读取 MTU。`b2/c.L` 固定返回 23，`b2/r.L` 转至 `d2/r.c1`，取协商值与 512 中较小的一个。以协议 21 为例，对应分片有效载荷为 8 字节或最多 494 字节。预览允许输入 23–517，超过 512 的值仅用于本地边界测试。两端文件传输测试都使用内存接收端，不能用来验证仪表支持哪一种控制器。

### 蓝牙地图补充

蓝牙地图分支把位图压成 JPEG，发送对象的宽高为 345×255。开始导航时质量值为 50，文件成功回调清除初始标志后用 70。小于 2,048 字节的压缩结果被跳过。常规发送间隔参数在速度低于 30 km/h 时为 2,000 ms，达到 30 km/h 时为 3,000 ms，另有首次发送、状态和超时判断。这是一条低频图片通道，未实测自定义图片或连续 CarPlay 画面。

`riding/base/b.k1` 另有约 4 秒的忙碌超时放行分支，仍要等截图回调触发。`y9/c` 中有 230×170 的回退值，无法据此确定改装仪表实际接收的尺寸。

### 蓝牙控制器与本地文件传输

1. `b2/r.onDeviceConnected` 通常进入状态 4。服务发现、通知准备和设备就绪回调在 `d2/r` 中。设备准备成功后，部分分支直接就绪，另一些分支进入状态 5 进一步校验。`b2/c.K()` 和 `b2/r.K()` 都用状态 8 判定业务就绪。不能用扫描结果推断具体分支。
2. `riding/base/b.C1` 先取得就绪的蓝牙控制器，再让 `i2/d` 处理本地文件。控制器通过 `b2/b.C()` 接收排队命令。文件发送器检查回执序号，有缺片补发和错误终止分支。某个补发响应分支限制为 1 至 6 个缺片，不能推广到全部响应。
3. 在已核对的路径里，图片从手机经蓝牙传给车辆，未见经云端中转。连接信息有云端更新路径。官方 Android 的 `CarBleService` 未对其他应用导出，无法直接绑定它来复用官方会话。
4. Wi-Fi 的 `c3/g.u0` 逐帧分片发送视频，未见调用蓝牙文件发送器。本项目的 Wi-Fi 连接也不提供该控制器。两端「蓝牙参数」前 4 项影响下次连接或扫描，其他 12 项只供本地预览和估算。尚未验证真实仪表回执。

## 2024 款 NXT Hyper（赛道版）5 寸仪表

实车为 U MAX 改装 [NXT Hyper](https://www.niu.com/product/nxt-hyper) 仪表。车主提供的 iOS「互联骑行」弹窗同时显示「仅记录骑行」与「投屏导航」，明确要求「通过手机连接车辆WiFi」。这确认了该组合的官方 App 入口和连接方向。尚无本车出画记录或网络样本，原厂 U MAX 的能力也要另行核对。

| 固件升级页 | 版本 |
| --- | --- |
| 显示系统 | `NTQ02B18` |
| 仪表 | `NTC02B03` |
| 蓝牙 | `NTQ4BV39` |

逐项搜索 APK 的 9,827 个 ZIP 条目，以上三个版本号及 `NTQ02`、`NTC02`、`NTQ4B` 前缀均无明文匹配（ASCII、UTF-16LE、UTF-16BE，忽略大小写）。在可读代码和资源中也没有找到 NXT Hyper 对应的视频参数表。现阶段用这组版本号记录测试对象，不能据此自动选择分辨率或端口。

### Wi-Fi 证据分级

| 车型或实际组合 | 已有证据 | 仍需核对 |
| --- | --- | --- |
| U MAX 改装 2024 款 NXT Hyper 5 寸 | 本车 iOS 弹窗明确写手机连接车辆 Wi-Fi。[赛道版车主体验](https://www.yoojia.com/dongtai/1882177002)也提到 Wi-Fi 投屏 | 端口、协议、视频宽高、帧率、遮挡区域 |
| NX 风速 Pro 5 寸 | [项目实车记录](小牛5寸仪表适配-调研报告-20261210.md)有官方视频抓包及回放结果 | 其他固件能否沿用 |
| 2025 款 NXT Ultra（大师）、FXT 大师 | [试驾资料](https://post.smzdm.com/zz/p/a2qnr3rn/)称两车配备 NXT Hyper 同款仪表，支持 Wi-Fi 投屏。[NXT Ultra 车主对比](https://4311346.com/post/2025/1115-nxtultra.html)也明确写 Wi-Fi 全屏导航，旧车 2024 款 NXT 玩家版为蓝牙方向导航 | 各自连接方向、固件及视频流参数 |
| 2025 款 NXT Pro ABS | [新旧款对比](https://post.m.smzdm.com/zz/p/avdxvlqp/)提到 5 寸 TFT 和 Wi-Fi 投屏 | 同上，暂不推广到其他配置 |

同款仪表是优先测试的依据。第三方资料没有提供各车型的 App 弹窗原文或视频流。官网参数表也未覆盖所有旧款特性，例如 NXT Hyper 页面未列出「汽车级全屏导航」一行，因此下方 51 个配置不能作为 Wi-Fi 白名单。

### 视频参数和首次试投

以下测量来自 NX 风速 Pro 的[原始调研记录](小牛5寸仪表适配-调研报告-20261210.md)。本次没有重新采集实车数据。

| 项目 | NX 风速 Pro 5 寸的记录 |
| --- | --- |
| 连接与封装 | 手机加入仪表热点，连接 `192.168.1.1:11119`（TCP），自定义分片承载 H.264 Annex-B，分片大小 4096 字节 |
| 视频 | 800×480，High@2.2，含导航卡片，约每 10 帧重复 SPS/PPS/IDR。回放配置禁用 B 帧及 AUD |
| 按需发送 | iPhone 官方 App 的一次会话记录为 119 秒、487 帧、4.3 MB。未持续拖图，平均 487 ÷ 119 ≈ 4.09 FPS，最高 3 秒窗口约 6.7 FPS。另有动画阶段约 13 FPS 的记录，按 7.5 KB/帧估算约 0.8 Mbps |
| 回放压力测试 | 自制视频 10、15、20 FPS 分别连续测试 10、5、1 分钟。回放结果不能代替官方导航帧率 |

请停车后测试。先用官方 App 确认仪表出图，结束官方投屏并让手机保持连接仪表热点。iOS 选「小牛 Wi-Fi 投屏」，仪表地址可留空尝试网关。Android 在[仪表列表](../android/README.md)选小牛，用本机 CarLife 作为画面源。两端先选 800×336，能连上但没有画面再试 800×480。确认功能标志和分辨率时按上表选档。新装 iOS 优先用 800×336，升级用户保留已有选择。预设默认全屏，顶部留白可在显示区域单独调整。两端均未实现上表的按车速降帧。

若 TCP 连接失败，应先核实官方会话的地址、端口和建链方向。若能连接但无画面，再查封包及编码。要确定本车参数，建议采集本人设备上官方导航静止和连续移动地图各 30 秒的带时间戳视频流。先识别编码，若为 H.264，按 SPS 和裁切信息读出视频宽高，按完整视频帧的时间戳分段统计帧率与码率。TCP 包、分片和单个 NAL 单元都不能直接按帧计数。对外只需提供脱敏统计，避免分享位置、网络凭据和设备标识。

## 选择输出方式

先看官方 App 在这辆车上实际提供的投屏方式。同一车系的仪表、年款、地区和固件可能不同。屏幕能显示地图、仪表有 Wi-Fi、车辆支持 Wi-Fi OTA 这三项都不足以证明兼容视频投屏。

| 官方功能与证据 | 手机发什么 | 能否用于 CarPlay 画面 |
| --- | --- | --- |
| 简易导航（蓝牙） | 与转向、剩余距离等导航信息同步相符。APK 中有 `BleNavigationInfo`、`isSupportBleNavi`、`startBleNaviMode`、`naviTurn` 和 `remaindistance` | 没有发现可用来发送任意画面的证据 |
| 地图导航（蓝牙图片） | Android 的 `sendMapBitmapByBle` 路径发送 JPEG 图片 | 自定义静态图或低频画面值得验证，尚未确认单帧上限、可持续频率或仪表是否接受任意图片 |
| Wi-Fi 导航 | `isSupportWifiNavi`、`startWifiNaviMode tcpReady=` 和 `sendMapBitmapByWifi`。NX 风速 Pro 上的抓包和回放确认 TCP 11119 传输 H.264 Annex-B | 当前项目的画面通道。其他仪表需兼容相同的会话、封包和解码方式 |

Android 的 `GO Play`、`LinkRidingActivity` 和 `MapProjectionHelp` 指向互联骑行的界面与投屏功能。App 同时包含蓝牙简易导航、蓝牙地图导航和热点连接提示。蓝牙还可传递投屏设备信息。仅观察到蓝牙已连接，无法判断画面是否走蓝牙。小牛官方也介绍了转向、道路名、剩余距离及到达时间等显示内容。[官方蓝牙导航介绍](https://www.niu.com/newsroom/131)

`WIFI_CONNECT_TYPE_HOTSPOT`、`WIFI_CONNECT_TYPE_P2P`、`HotspotService`、`P2PBroadcastReceiver` 和手机热点提示表明 Android 存在多种建链路径。iOS 项目使用已连通的网络，由手机主动连接仪表 TCP 服务。对要求手机开热点、Wi-Fi Direct 专用协商、其他端口或仪表反向连接的固件，仅改变分辨率不能建立会话。已有代码支持手填仪表 IP，留空时尝试网关。详见 [NativeReceiver.swift](../App/NativeReceiver.swift) 与 [NiuOutput.swift](../App/NiuOutput.swift)。

## 屏幕与分辨率

在 APK 中查到的 5 组星号与 x 写法的尺寸由 `DbUiSize.c` 解析。投屏视频宽高另由 `MapProjectionHelp` 选择。以下按实际用途区分。

| 像素尺寸 | 证据与用途 |
| --- | --- |
| 800×480 | NX 风速 Pro 5 寸官方视频已验证，原项目默认。实车约有 48 px 顶栏遮挡 |
| 800×336、1024×600、480×192 | Android 明确的 Wi-Fi 编码尺寸。两端均可直接选择，480×192 在 iOS 使用 960×384 源画布 |
| 480×272、360×360、320×240 | 属于界面尺寸枚举，未出现在上述 Wi-Fi 视频输出分支中。480×272 配置对应 480×192 视频 |
| 720×432、640×384 | 项目已有的 5∶3 降采样档，接收端可能无法铺满 |

同样的尺寸可以由不同传输方式驱动。优先按实际仪表接收的视频分辨率选档。分辨率调整后重新启动 CarPlay。小屏的短边低于 320 时，CarPlay 源画布需要放大，再按目标尺寸缩小编码。[接收配置](../App/ReceiverConfiguration.swift) · [原实车记录](小牛5寸仪表适配-调研报告-20261210.md)

## 官网车型清单

从[中国官网](https://www.niu.com/cn)提取 52 个不同产品链接，33 页有“汽车级全屏导航”一行。只统计首张配置表内的勾选图标，排除叉号和“无”，得到 27 页、51 个配置列。联名版单列。下表是筛查范围，Wi-Fi 兼容车型总数仍未知。未标尺寸表示该配置表未直接给出“智慧仪表”尺寸。

| 官网与勾选的配置 | 数量 | 官网标注的仪表尺寸 | Wi-Fi 视频证据 |
| --- | ---: | --- | --- |
| [NX 风速 Pro](https://www.niu.com/products/nx-wind-pro) | 1 | 5 寸 | 项目已有 800×480 实车记录 |
| [NX 马拉松](https://www.niu.com/products/nx-marathon) | 1 | 5 寸 | [车主讨论](https://github.com/xmz28/CarWithin/issues/209)有不同反馈，需按具体仪表确认 |
| [FX 马拉松 Plus](https://www.niu.com/products/fx-marathon-plus) | 1 | 5 寸 | 待验证 |
| [NX 100、NX 70](https://www.niu.com/products/nx100) | 2 | 4.3 寸 | 待验证 |
| [NXT2 Ultra、Sport ABS、Citi](https://www.niu.com/products/nxt2) | 3 | 依次为 7 寸触控、5 寸、5 寸 | 待验证 |
| [NX Pro](https://www.niu.com/product/nx-pro)、[NX Ultra](https://www.niu.com/product/nx-ultra)、[NX 风速款](https://www.niu.com/products/nx-wind)、[NX 风速 Plus](https://www.niu.com/products/nx-wind-plus) | 4 | — | 待验证 |
| [NXL Sport ABS、Sport](https://www.niu.com/product/nxl)、[NXT 2025 Ultra、Pro](https://www.niu.com/product/nxt-2025) | 4 | — | 待验证 |
| [NL Pro、Sport、Citi](https://www.niu.com/products/nl)、[NLT Citi ABS (Li)、Citi (Li)、Citi (La)](https://www.niu.com/product/nlt) | 6 | — | 待验证 |
| [NS Citi](https://www.niu.com/product/ns)、[NST Sport](https://www.niu.com/product/nst) | 2 | — | 待验证 |
| [FX Pro、Sport、Citi](https://www.niu.com/product/fx-pro)、[FX 风速款 ABS、标准款](https://www.niu.com/product/fx-wind)、[FX 风速款 Plus ABS、Plus](https://www.niu.com/products/fx-wind-plus) | 7 | — | 待验证 |
| [FXT 2025 Ultra、Citi ABS、Citi (Li)、Sport ABS、Sport、Citi (La)](https://www.niu.com/product/fxt-2025) | 6 | — | 待验证 |
| [FS 风驰](https://www.niu.com/products/fs-sprint)、[FS、FS Citi](https://www.niu.com/products/fs-wind)、[K Citi、K Sport](https://www.niu.com/products/k-sport) | 5 | — | 待验证 |
| [O2 氧气 Pro、Sport](https://www.niu.com/products/o2-oxygen)、[Sport 心动小镇联名款](https://www.niu.com/products/o2-oxygen-heartopia)、[Pro、Sport 宋雨琦联名款](https://www.niu.com/products/o2-oxygen-yuqi) | 5 | — | 待验证 |
| [U3 Citi、Sport、Pro](https://www.niu.com/products/u3)、[Y 果冻 Citi](https://www.niu.com/products/y-jelly) | 4 | — | 待验证 |

## 在本地项目中选档

在「设置 → 当前输出」选择「小牛 Wi-Fi 投屏」，停止 CarPlay 后进入「仪表与分辨率」。仪表能接收原协议时，选择已知的接收宽高或使用自定义宽高。单边范围为 240–1920 的偶数，最长边与最短边之比不超过 3，总面积上限是 1920×1080。这些是当前实现的输入范围。

| 目标视频 | CarPlay 源画布 | 初始显示区域 |
| --- | --- | --- |
| 800×480、720×432、640×384 | 与目标相同 | 共享原有设置，默认上边距 48 px |
| 480×272 | 960×544 | 全屏 |
| 320×240 | 640×480 | 全屏 |
| 1024×600、360×360 | 与目标相同 | 全屏 |

例如 480×272 的目标需要避开顶部 20 像素时，在 960×544 的源画布上应填写 40 像素。新尺寸单独保存显示区域。此输出传输画面，操作仍在手机端。仓库中已有的 1.5.31 安装包早于本次源码更新。

## 实车核对

1. 记录年款、配置、仪表型号和固件。停车时用官方 App 发起导航，确认界面是简易导航、蓝牙地图还是 Wi-Fi 投屏，并记录热点由哪端建立。
2. 对能连接仪表热点的车型，先验证仪表地址和投屏服务。TCP 连不上时先核对连接方式。连上后黑屏，再核对视频格式、宽高和帧率。只看到“正在发送”仍需观察仪表实际出画。
3. 以屏幕四角标记、圆形和文字检查裁切与变形。记录可见区域、连续播放、锁屏和断线重连表现，再将测试通过的组合列为已验证。
4. 蓝牙图片能力可用本人设备的官方导航会话核对。比较静止地图、地图平移和转向提示时的单次有效负载、频率及回执。当前没有蓝牙会话样本，因此不能给出可靠帧率、编码格式或图片尺寸上限。

## APK 复核位置

### 反编译结果与限制

复查覆盖外层和 7 份内部 DEX 分析副本，共 48,099 个类定义。SDK dexdump 对其中 6 份校验通过，另两份有指令大小或调试信息偏移错误。JADX 1.5.7 的高层和简化输出分别报告 310、185 个错误。指令级输出完成，但部分服务仍有 native 入口，无法保证完整还原。以下结论只适用于可核对的调用链。

首次用 Androguard 4.1.3 的 DAD 反编译器读取外层 DEX 时，类表只有 30 个类和 143 个有代码的方法，主要属于加固启动层。复查时在同一文件后部找到了 7 组附加区段表，使用 Androguard 指令解析器对其中可读的投屏方法做定向反汇编，按寄存器、字段和分支核对调用关系。未生成完整脱壳 APK，也未运行官方 App。方法偏移均相对本次样本解压出的 `classes.dex` 文件开头，指向 `code_item`。

| 核对项 | 方法和偏移 |
| --- | --- |
| Wi-Fi 与系统能力 | `CarManageBean.isSupportWifiNavi` @ `0x144AB6C`、`isSupNiuOsDashboard` @ `0x1449FC0`、`isSupportFeature` @ `0x144A698` |
| 定义和选择尺寸 | `c3.g.<clinit>` @ `0x12EC568` 和 `c3.g.N` @ `0x12EB64C`，日志名 MapProjectionHelp |
| 选择尺寸后构造编码器 | `riding.base.b.j1` @ `0x1D7FBAC` 写入 Y、Z，`g1` @ `0x1D7FA38` 将 Y、Z 传入 `c3.h.<init>` @ `0x12EE070` |
| 编码参数 | `c3.h.c` @ `0x12EE20C`，读取宽高字段并设置 MediaFormat 后调用 MediaCodec.configure |
| 截图回调与发送 | `onMapScreenShot` @ `0x1D7CB64` → `A1` @ `0x1D7FFE4` → Wi-Fi 路径 `D1` @ `0x1D80220` → `U1` @ `0x1D80474` → `c3.h.f` @ `0x12EE41C` |
| 速度与发送判断 | `z9.j.onLocationChanged` @ `0x1E7E670`、`riding.base.b.k1` @ `0x1D7F59C`、`y9.c.e` @ `0x1E78F90`（Wi-Fi）、`y9.c.d` @ `0x1E78F68`（蓝牙） |
| 蓝牙图片 | `riding.base.b.C1` @ `0x1D800B0` 调用 `i3.b.b` @ `0x15189AC` 执行 JPEG 压缩 |

以上是该版本的 Android App 请求值及调度逻辑。当前车辆实际下发的配置、仪表解码能力、iOS 的选档和发送策略均需独立核对。

### 互联骑行弹窗与连接提示

Android 资源表中 `layout/link_riding_connect_guide_dialog`（`0x7f0d0342`，`res/RkJ.xml`）对应「互联骑行」。其中 `tvFirstHint` 的布局默认文案是手机创建热点。车辆 Wi-Fi 与蓝牙提示另有资源，无法按这个默认值推断某一车款。iOS 截图和 Android 资源在措辞上有差异。

| 资源 | 含义 |
| --- | --- |
| `0x7f120f00` / `Text_3115_L`、`0x7f120ef3` / `Text_3099_L` | 投屏导航（英文 GO Play）、仅记录骑行 |
| `0x7f12113f` / `Text_3760_L` | 手机连接车辆 Wi-Fi，提示关闭手机个人热点并靠近车辆 |
| `0x7f1207cf` / `Text1_3582_L` | 手机端创建投屏热点，需要先关闭现有个人热点 |
| `0x7f120f93` / `Text_3300_L` | 手机连接车辆蓝牙后发起导航 |
| `0x7f121102` / `Text_3699_L` | 投屏 WiFi |

测试布局 `layout/test_screen_projection`（`0x7f0d0637`，`res/QpJ.xml`）的 `etConnectType` 提示列出创建热点 1、配置热点 2、P2P 3。它同时提供开启 TCP 服务、连接 TCP、获取 TCP 端口等操作。`etIpPort` 预填的 20010 是测试值，不能认定为 Hyper 端口。`etNaviSpeed` 的 25 表示模拟车速（km/h）。界面示意图片的像素尺寸也不能用于推断输出视频尺寸。

### 可读代码标识

以下位置是本次 APK 解压后 `classes.dex` 内的十六进制字节偏移，指向可读字符串。它们便于核对功能名称，无法单独证明方法调用顺序、图片压缩格式或车型列表。

| 功能 | 样本中的位置 |
| --- | --- |
| 互联骑行与 Wi-Fi | `goLinkRiding` @ `0x1FD922B`、`isSupportWifiNavi` @ `0x1676D26`、`startWifiNaviMode tcpReady=` @ `0x20259D7`、`sendMapBitmapByWifi` @ `0x2013EA6` |
| 两种 Wi-Fi 连接标识 | `WIFI_CONNECT_TYPE_HOTSPOT` @ `0x2D9A634`、`WIFI_CONNECT_TYPE_P2P` @ `0x2D9A64F` |
| 连接与能力字段 | `isSupP2PNavi` @ `0x16B054D`、`connectCarWifi onTcpIpChange tcpIp=` @ `0x1676DE3`、`parseWiFiProjectionField dataMap=` @ `0x2007FDB` |
| 屏幕字段 | `screenInches` @ `0x159394C`、`isCanUseScreenResolution` @ `0xFEE213`、`big_screen_resolution` @ `0x1FAF8AE`、`screen_resolution` @ `0x16F50E7` |
| 蓝牙 | `BleNavigationInfo` 所在类路径 @ `0x1EED41F`、`isSupportBleImgNavi` @ `0x16B071F`、`sendMapBitmapByBle` @ `0x1FB0245` |
| 分辨率 | 320×240 @ `0x159C785`、360×360 @ `0x159C81C`、480×272 @ `0x159CD49`、800×480 @ `0x159D159`、1024×600 @ `0x159BF00` |

## 样本信息

- [小牛下载页](https://www.niu.com/download-app) · [Android 官方入口](https://www.niu.com/download/qrcode?platform=android) · [本次 APK](https://download.niucache.com/tsp/2026/1207/1796606952859niu_v5.20.8_64_2026111919_r.apk)
- APK 为 105,205,532 字节，SHA-256 为 `D91B5D540EDD49599DE612DEE8B7DF9073794ADD3FF6809452F3BBC6FB0DEA49`。
- V1 签名的 CMS 数据、清单摘要及 9,824 个内容条目摘要校验通过。签名证书 SHA-256 为 `8148BFC27A7E15A36AB137DA007F870E7E0E60489F9EB3E756B16F7061A4E9AC`。未独立校验 v2/v3 或与历史签名做比对。
- [iOS 官方入口](https://www.niu.com/download/qrcode?platform=ios) 指向 [App Store](https://apps.apple.com/cn/app/id1254300620)，版本记录提及 Wi-Fi 投屏连接优化和 5 寸 NIU AiOS 投屏优化。iOS 侧只核对了公开说明。
