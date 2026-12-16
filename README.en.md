# CarWithin

**English** · [简体中文](README.md) · [Supported devices](#supported-devices) · [Website & Compatibility](https://www.carwithin.top/) · [NIU dashboard guide](docs/小牛GO投屏与仪表适配.md)

[![iOS 16.0+](https://img.shields.io/badge/iOS-16.0%2B-blue)](https://github.com/LuoJuly/Carwithin_NIU/releases) [![Android 8.0+](https://img.shields.io/badge/Android-8.0%2B-brightgreen)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.5-niu.6) [![IPA 1.2.0](https://img.shields.io/badge/IPA-Releases-007ec6)](https://github.com/LuoJuly/Carwithin_NIU/releases) [![APK 1.1.5](https://img.shields.io/badge/APK-v1.1.5-007ec6)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.5-niu.6)

CarWithin runs CarPlay on an iPhone and receives local CarLife on Android. Use navigation or music on your phone and send the picture to a compatible head unit or dashboard. This community fork of [CarWithin](https://github.com/xmz28/CarWithin/commit/75d6b348406041adefd43aeea2d4b73543571dc9) adds NIU Wi-Fi video, Bluetooth connection checks and Bluetooth image projection. Use the phone for touch input when projecting to a NIU dashboard.

> ChatGPT 6.3 Astra assisted with protocol analysis, implementation and documentation for this fork. The project maintainer handles vehicle testing, parameter selection and releases.

![CarWithin connections between the phone, browsers, wireless CarLife and compatible dashboards](docs/images/carwithin-connections-en.png)

## Supported devices

Local CarPlay requires an iPhone running iOS 16 or later. On Android, use a phone running Android 8.0 or later with a compatible local CarLife service.

### NIU Wi-Fi projection

Under Current Output → 小牛 → Wi-Fi 投屏, select the **dashboard installed on the vehicle**, especially after a retrofit. The tables use the Chinese model names and order shown in the app. Test results apply only to the combinations listed.

| Dashboard profile | Video size | Default output | Vehicle testing |
| --- | --- | --- | --- |
| 小牛 NXT Hyper 2024 5 寸 | 800×260 | 60 FPS · 6 Mbps | **Video confirmed on iPhone** over dashboard Wi-Fi on a U MAX fitted with this dashboard |
| 小牛 NX 风速 Pro 2026 5 寸 | 800×480 | 60 FPS · 6 Mbps | **Wi-Fi tested on Android**. Android defaults to Wi-Fi Direct |
| 小牛 NX Pro 2025 5 寸 | 800×480 | 20 FPS · 2 Mbps | Dashboard Wi-Fi, 30 FPS source, High 3.1, separate SPS/PPS packet. Awaiting vehicle testing. |
| 小牛 FX Pro 2025 顶配版 | 800×480 | 10 FPS · 1 Mbps | Phone hotspot, 30 FPS source. Awaiting vehicle testing |
| 小牛 NXT Ultra 2025 5 寸 | 800×336 | 15 FPS · 1 Mbps | Trial profile, awaiting vehicle testing |
| 小牛 U3 Pro 2026 4.3 寸 | 480×192 | 15 FPS · 1 Mbps | Trial profile, awaiting vehicle testing |

Wi-Fi projection requires a dashboard that accepts video on TCP port 11119. See [connection modes](docs/小牛GO投屏与仪表适配.md#连接方式) and [video settings](#niu-video-settings).

### NIU Bluetooth image projection (experimental)

Select **蓝牙投屏（实验）** under Current Output → 小牛, then open 蓝牙输出设置 → 车型预设. The standard NX Wind uses Bluetooth images. The NX Wind Pro appears in the Wi-Fi table above.

| Dashboard profile | Image size | Minimum interval | Image size limit | First / subsequent JPEG quality |
| --- | --- | --- | --- | --- |
| 小牛 NX 风速 2025 | 345×255 | 300 ms | 9216 bytes | 40% / 30% |
| 小牛 NXT Play 2024（玩家版） | 345×255 | 300 ms | 3500 bytes | 50% / 30% |

An NX Wind rider has confirmed that images appeared on the dashboard. NXT Play and the new pacing and quality settings still need vehicle testing. While parked, connect and authorize the dashboard, then tap 测试发送一张图片 in 蓝牙输出设置. Each image must be acknowledged before the next one can be sent.

### Other displays

- **Head units and browsers** include compatible wireless CarLife head units and browsers on phones, tablets and computers on the same local network.
- **Electric scooters** include Ninebot 4.3-, 5- and 7-inch dashboards, TAILG 4.3-inch dashboards, ZEEHO AE and SE+ models, and selected Shouqu dashboards.
- **Motorcycles** include the CFMOTO 800MT-X, KOVE 450RR, Honda NWG150, Voge SR250GT Gen 2 Pro and ZXMOTO 500RR.

Some profiles are experimental. See the [iOS dashboard guide](docs/dashboards/README.en.md) and [Android device list](android/README.en.md) for model, connection and testing details.

## Download and install

| Platform | Release | Which file to use |
| --- | --- | --- |
| iPhone | [iOS Releases](https://github.com/LuoJuly/Carwithin_NIU/releases) | Sign the `unsigned.ipa` yourself. Local CarPlay also requires an authorized MFi identity. The build contains no identity files. |
| Android | [Android 1.1.5 (11)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.5-niu.6) | Use `release-test-signed.apk` for testing or sign `release-unsigned.apk` with your own key. |

Each test APK uses a fresh temporary key. Android requires a matching signing key to update an installed app. For ongoing updates, sign each unsigned APK with the same private key.

In-app update checks and version history use this repository’s published releases for each platform. Releases without an update manifest remain available for manual download on GitHub and do not trigger automatic upgrade prompts.

New installations default to NIU Wi-Fi projection. Upgrades keep the saved output and settings.

## Quick start

On iOS, sign and install the IPA. In Settings → MFi 身份, select your authorized `certificate.p7b`, `leaf.cer` and `private.x963` together. The app saves the identity in the device Keychain after local checks. Stop projection to replace or remove the stored identity. Your original files stay intact. Keep the private key out of public repositories and logs.

In the Wi-Fi form, tap 读取当前 Wi-Fi 名称 to read the network name. 打开系统设置 opens the app’s iOS settings. On return the app tries to fill in the name if both fields are empty. This requires the Wi-Fi information entitlement and precise location permission. You can also enter the name manually.

For local CarPlay on a protected network, enter the password once even when already connected. Copy it from iPhone Settings after authentication and paste it into the app. The app can reuse passwords saved in its own Keychain. If your signature only supports temporary storage, enter it again on the next launch. Choose an open network only for a hotspot without a password.

1. Park the vehicle, open the dashboard's projection screen, close any app using the connection and join the dashboard Wi-Fi network.
2. On iOS select the NIU Wi-Fi output. On [Android](android/README.en.md) select a NIU dashboard under Current Output, then use the current Wi-Fi hotspot (AP). Leave the dashboard IP blank for gateway selection or enter the dashboard's local IPv4 address. The receiver must support TCP port 11119.
3. With projection stopped, choose a size and adjust the options below. Start local CarPlay or CarLife. For a target of 60 FPS set the source rate to 60 as well.
4. If a status bar covers the image, increase the top margin in Display Area. On iOS the source canvas must retain at least 320 pixels on each side. A 480×192 stream uses a 960×384 CarPlay source canvas. Restart projection after changes.

To request a network when projection starts, select **启动时加入 Wi-Fi** in NIU output settings. iOS uses a saved Wi-Fi preset and requires Hotspot Configuration and Access Wi-Fi Information in the signing profile. Android 10 or later can request an open or WPA2 network by name. The system may ask for confirmation. The original manual flow remains the default.

For a phone hotspot or a shared network, connect the dashboard first. A manual IPv4 address takes priority. If the field is blank, the app asks the authorized vehicle session first. With no address provider, it tries local discovery. Confirm the candidate IP for this session only. If none appears, enter the address manually. Android can also use a Wi-Fi Direct group owner. On iOS, enter the peer address on an existing connection. Public builds do not include a vehicle session for automatic provisioning.

## NIU video settings

### Dashboard profiles and connection settings

Park first and confirm that the dashboard supports Wi-Fi projection. Choose a [dashboard profile](#supported-devices) before adjusting the settings. NXT Hyper 2024 also offers 800×336. The NX Wind Pro 2026 profile uses timestamp and countdown framing with CRC16 in Wi-Fi Direct mode.

The NXT Ultra 2025 and U3 Pro 2026 trial profiles follow [riczs2022’s U3 implementation](https://github.com/riczs2022/CarWithNIU-U3Pro). They request a 30 FPS source, use timestamp and countdown framing, and enable navigation confirmation, a three-second heartbeat and a ten-second timeout.

| Connection setting | Behavior |
| --- | --- |
| Navigation start confirmation | Wait up to ten seconds for a successful reply before sending video. Leave it off for older dashboards that display video without a standard reply. |
| Periodic heartbeat | Send a heartbeat even while the image stays still. |
| Heartbeat interval | Choose 1, 2, 3 or 5 seconds. |
| Heartbeat timeout | Off, 10, 15 or 30 seconds. Leave it off if the dashboard never replies to heartbeats. |
| Dashboard reply log | Enable to inspect reply types, lengths and checksum status in the app log. Off by default. |

If the dashboard accepts navigation but stays blank, check the video dimensions first, then try another packet format. A Wi-Fi acknowledgment does not establish a Bluetooth vehicle session.

### Video and packet settings

The four standard sizes are 800×336, 800×480, 480×192 and 1024×600. New profiles request **H.264 at 60 FPS, 6 Mbps, with a one-second keyframe interval**. Actual performance depends on source frames, hardware, Wi-Fi and dashboard firmware. Existing saved rates are retained. Select the standard preset again to apply its defaults before customizing.

**Map cadence (2–6 FPS)** uses speed while the app is in the foreground with an existing location grant. It schedules frames every 500 ms when speed is unavailable.

Select **Dynamic (10–60 FPS)** and restart projection. The app reduces the target rate when the picture stays still and raises it during sustained changes. With the source rate set to **Auto**, the app requests 30 FPS for fixed output up to 30 FPS and 60 FPS for higher or dynamic output.

| Independent control | Options |
| --- | --- |
| Output frame rate | 10, 13, 15, 20, 30, 40, 50 or 60 FPS, Map cadence (2–6 FPS), or Dynamic (10–60 FPS) |
| Bitrate | Fixed 1–6 Mbps or automatic. Quality affects automatic mode only. |
| Top margin | Adjust independently under Display Area. New sizes start full screen. |
| Keyframe interval | 1 or 2 seconds. A refresh can trigger a keyframe sooner. |
| H.264 level | Auto keeps the encoder's declaration. Manual 2.2, 3.0, 3.1, 3.2, 4.0 or 4.2 changes only the SPS level declaration. Decoder capabilities stay the same. |
| Packet format | Countdown, timestamp with byte offset, or timestamp with countdown |
| Fragment checksum | Countdown supports CRC16 or `00 00`. Timestamp with byte offset omits the checksum. Timestamp with countdown always uses CRC16. |

Android Wi-Fi projection has been tested on the **NX Wind Pro 2026**. Select this model in the vehicle presets. Changing the resolution to 800×480 alone leaves the selected vehicle unchanged. In Wi-Fi Direct mode the app waits for navigation confirmation and listens for dashboard heartbeats without sending its own. Keep the H.264 level on Auto. If Android has a different connection mode saved for this model, select Wi-Fi Direct in connection settings.

**Former 2025 NX experimental profile** users can select 800×480 with timestamp and byte offset. The original trial used 15 FPS and 1 Mbps. All three formats carry up to 4096 bytes of video per fragment.

Both platforms offer per-fragment writes, an adjustable delay of 0–100 ms, scheduled refresh, refresh after large changes, manual refresh and TCP reconnection. For a stalled picture, try a manual refresh first. For stutter, try 30 FPS while keeping the other controls unchanged. If the TCP connection works but the screen stays blank, check the size and packet format.

## NIU Bluetooth

On iOS and Android, open Settings → 诊断与实验 → 蓝牙连接与调试 to scan and inspect devices. For supported profiles, see [NIU Bluetooth image projection](#niu-bluetooth-image-projection-experimental).

**iPhone dashboard diagnostics**  While parked, connect to your dashboard and check the NIU service and characteristic pair. With notifications off, tap 仪表通知配置测试 to request notifications, observe traffic and restore the off state. A quiet dashboard may send no packets during this interval.

**Navigation write test**  Both apps include NIU sign-in and vehicle authentication. Sending a sample image requires a ready Bluetooth image channel and acknowledgments from the dashboard. A CarPlay MFi identity applies only to CarPlay. Check the GATT write result, dashboard acknowledgment and visible image separately.

**Export**  Tap 导出蓝牙日志 to save a TXT report before leaving the diagnostics screen. It records connection events, notification counts, lengths, write results and errors. Raw data, device names and credentials are excluded.

Open the NIU Bluetooth connection screen, allow scanning and choose your own device. The screen lists GATT services and characteristics. It infers protocol version 10, 20 or 21 from matching service UUIDs and checks the characteristic pair. Leaving the screen disconnects the session.

**Live notifications**  While parked, check the characteristic pair and tap 开启通知 to start counting incoming packets and bytes. Tap 停止通知 to stop. An incoming packet confirms that the dashboard sent data. It does not establish authorization or support for receiving navigation images.

Open Bluetooth settings (蓝牙参数) without scanning. All 16 fields are independent. Tap Save to keep edits or restored defaults across restarts. Cancel discards changes.

| Group | Editable fields | Used for |
| --- | --- | --- |
| Connection | Scan duration, connection timeout, discovery timeout, device limit | Next scan or connection |
| Image | Width, height, first and subsequent JPEG quality, minimum file size, low and high speed intervals, busy timeout | Local preview and timing estimates |
| Transfer | Protocol version, MTU, payload limit, fragments per acknowledgement | Fragment and acknowledgement estimates |

**Local dashboard profile** Once the app detects a NIU service and both matching characteristics, tap 记住当前仪表 to remember it. On the next scan, tap the marked device to reconnect. The phone stores one profile with a hashed local device identifier, the inferred version and a navigation preference. The preference only changes guidance. Replace the profile when switching dashboards or tap 忘记仪表 to clear it.

The preview defaults to a 345×255 JPEG. A manual version overrides automatic selection. Auto uses live detection and can use the saved version while disconnected. Version 21 is the fallback example. Preview overrides leave the actual MTU and device protocol unchanged. Wi-Fi projection works independently. See the [Bluetooth test notes](docs/小牛蓝牙图片本地验证.md) and [dashboard setup guide](docs/小牛GO投屏与仪表适配.md) in Chinese.

In the image preview, tap 本地文件传输测试 to run a local file transfer test. The receiver deliberately drops a JPEG fragment, requests a retry, reassembles the file and compares every byte. A passing test verifies the in-app sender and receiver only.

## Diagnostics

- Android offers viewing, copying and text export of the latest 200 entries under Settings → Diagnostics and Experiments → Connection Log. Review the export before sharing, even with common network identifiers masked.
- On iOS, open Settings → Logs to copy diagnostics. Debug mode provides longer log history and sharing.
- Record the time, dashboard firmware, output size, packet format and checksum. Keep private vehicle identifiers and keys out of reports.

## Build from source

For a local build, open `TDSCarKit.xcodeproj` on macOS with Xcode or open `android/` in Android Studio with JDK 21 and Android SDK 37. See the [iOS build and signing guide in Chinese](README.md#从源码构建), [Android guide](android/README.en.md), [upstream guide](README.upstream.en.md) and [NIU changelog](CHANGELOG-NIU.md).

## Credits and license

Thanks to [xmz28](https://github.com/xmz28/CarWithin) for CarWithin, [DestroyerNo18](https://github.com/DestroyerNo18/Carwithin-NX2026pro5inch) for the NX Wind Pro 5-inch implementation and road-test notes, and [SakanaToT](https://github.com/SakanaToT/Carwithin-NX2025pro5inch) for the timestamp and offset format.

Thanks to [riczs2022](https://github.com/riczs2022) for sharing the [CarWithNIU-U3Pro](https://github.com/riczs2022/CarWithNIU-U3Pro) source and test notes. They helped us compare how NIU dashboards acknowledge navigation requests, handle heartbeats and reassemble video frames.

Thanks to [BaesTheorem/niu-kqi](https://github.com/BaesTheorem/niu-kqi) (MIT) for the NIU KQi/Link BLE credential retrieval and two-step AES-128-ECB + MD5 handshake that this fork ports. Only the protocol and read-only credential retrieval are reused; no vehicle control commands are included.

This unofficial community fork is distributed under [AGPL-3.0](LICENSE). See the [third-party notices](THIRD_PARTY_NOTICES.txt) and [disclaimer](DISCLAIMER.md). Test while parked. Incompatible settings may cause corruption, a blank screen, overheating or a dashboard restart. Use only devices and software you are authorized to use.
