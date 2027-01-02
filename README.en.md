![CarWithin · iOS and Android](docs/images/carwithin-niu-banner.webp)

**English** · [简体中文](README.md) · [CarPlay Ultra cluster](#carplay-ultra-cluster) · [Supported devices](#supported-devices) · [Website & Compatibility](https://www.carwithin.top/) · [NIU dashboard guide](docs/小牛GO投屏与仪表适配.md)

[![iOS 16.0+](https://img.shields.io/badge/iOS-16.0%2B-blue)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/ios-v1.2.0-niu.8) [![Android 8.0+](https://img.shields.io/badge/Android-8.0%2B-brightgreen)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.5-niu.8) [![IPA 1.2.0](https://img.shields.io/badge/IPA-Releases-007ec6)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/ios-v1.2.0-niu.8) [![APK 1.1.5](https://img.shields.io/badge/APK-v1.1.5-007ec6)](https://github.com/LuoJuly/Carwithin_NIU/releases/tag/android-v1.1.5-niu.8)

CarWithin runs CarPlay on an iPhone and receives local CarLife on Android. Use navigation or music on your phone and send the picture to a compatible head unit or dashboard. This community fork of [CarWithin](https://github.com/xmz28/CarWithin/commit/9804af09a3f9492aaf2f56a34fdd76389f7b07d7) adds NIU Wi-Fi video, Bluetooth connection checks and Bluetooth image projection. Use the phone for touch input when projecting to a NIU dashboard.

iOS 1.5.1 (51) adds optional full screen on the first video frame on iPhone, an Extra Large (Experimental) CarPlay icon size, and improved background recovery after audio interruptions.

iOS 1.4.2 (50) adds power and auto-lock controls under Background & Automation, lets Shortcuts stop a pending connection, and falls back to another HTTP port when port 80 is busy.

Android 1.5.1 (build 18) adds portrait screen cropping for Bluetooth image projection and separate H.264 level and static animation controls for Wi-Fi projection. You can now set the browser resolution and tap the status at the top right of Home during CarLife projection to see connection details. This build also improves ColorOS media playback and HONOR Connect startup.

Android 1.4.2 (build 17) improves preview recovery and short navigation prompts on Android 8–11. See [Android setup](android/README.en.md) for new experimental profiles and background settings.

This fork incorporates general fixes and other vehicle profiles from [the upstream changes](https://github.com/xmz28/CarWithin/compare/e5d6dc52...ec059144). NIU uses this fork’s existing connection settings and protocols. Download links point to published builds, which may be older than the source versions above.

## Home and settings

iOS has four tabs, Home, Map, Dashboard and Settings. Android adds Cast between Dash and Settings. On Home, tap the vehicle card to select a NIU dashboard. Its profile determines whether projection uses Wi-Fi or Bluetooth. You can also choose a model in Settings → Vehicle & Connection → Projection Mode. Tap a map or dashboard preview on Home, or open its settings from the menu or search, to switch directly to that tab. On Android, screen mirroring settings open the Cast tab. Switching tabs leaves an active projection unchanged.

Open **Settings → Vehicle & Connection → Projection Mode → General Projection**. iOS offers LAN Browser, CarLife, CarLink (experimental) and AirPlay. Android offers LAN Browser and uses CarLife as the video source. Connect the receiver to the same network, then open the address shown on Home in its browser. For browser audio, choose **Audio & Controls → Sound** on iOS or **Audio & Controls → Audio Output** on Android, then enable Wi-Fi audio.

The vehicle card shows your dashboard preset and connection type. Home caches one angled photo of the selected scooter for both light and dark mode. If the new scooter has no available angled photo, Home uses the built-in mountain road cover. When signed out, Home reuses the last cached photo if available. The artwork never changes the preset. Home shows local map and dashboard previews without sample images. Choose a source, then open **Settings → Display & Layout** to adjust its options. CarPlay and CarLife show video only after connection. Choose a source and tap **Start projection** below it. Use the same button to cancel the connection or stop projection. The preview appears below the button, and the selected source stays visible. Stop projection before changing sources.

iPhone uses the system tab bar with Liquid Glass on iOS 26 and later. Earlier versions use the standard tab bar.

On Android, open **Cast** for the phone screen preview, start and stop button, and output settings. Opening the tab leaves the current source unchanged. Wi-Fi and Bluetooth share the same full-screen, automatic detection and manual crop settings. Cropping applies to portrait screens. Landscape or unsuccessful detection shows the full screen, which can include notifications. For Bluetooth, connect on Home and confirm screen sharing there. Each new screen sharing session requires system consent. Tap the image during sharing to refresh a single frame without requesting permission again.

The floating tabs use [Kyant0’s AndroidLiquidGlass](https://github.com/Kyant0/AndroidLiquidGlass) (Apache 2.0) with refraction on Android 13+ and blur on Android 12 when hardware acceleration is available. Other devices use a solid floating bar.

For Bluetooth projection, choose a preset under **Settings → Vehicle & Connection** and adjust the image in **Settings → Display & Layout** or **Bluetooth Images**. Home shows connection controls and transfer details only during a session.

| Task | Where to go in Settings |
| --- | --- |
| Choose a vehicle, network or cluster | Vehicle & Connection → Projection Mode, Wi-Fi Presets or Bluetooth Presets |
| Refresh or reconnect during Wi-Fi projection | On iOS, open Wi-Fi Video → Manual refresh and reconnect. On Android, open Vehicle & Connection → Connection & Tests → NIU Projection. |
| Set Bluetooth navigation actions for Wi-Fi projection | Vehicle & Connection → Bluetooth Assist |
| Select the source, fit or dashboard layout | Display & Layout |
| Adjust transmission | Wi-Fi Video or Bluetooth Images, depending on the active output |
| Configure the Magic Wheel | Audio & Controls → Magic Wheel & Buttons |
| Check rotation counts, capture or export notifications | Diagnostics & Logs → Magic Wheel capture |
| Set startup behavior and background permissions | Auto Start & Background |
| Check battery data | Battery & BMS |
| Follow the developer on Douyin | Follow the Developer |
| Support the project or view supporters and contributors | Buy Me a Coffee |
| Read the setup and projection instructions | User Guide |
| Export logs or send feedback | Diagnostics & Logs |
| Check the version or look for updates | About CarWithin |

In **Magic Wheel capture**, the same button starts and stops recording. Scroll through the latest 200 entries. Starting a new session clears previous records, so tap **Export capture text** first to keep them. The export includes raw bytes and may contain sensitive data.

Use **Search settings** to jump to an option. Previous names still work. Bluetooth Output Settings leads to Bluetooth Assist for Wi-Fi projection and Bluetooth Images for image projection. Use Bluetooth Presets to select the cluster and protocol, or device management to scan, add or remove devices.

- Review the sample layout and crop area before adjusting the dials. The riding dashboard groups tire readings, refresh and display options together.
- If an issue just occurred, export the standard log from Diagnostics & Logs. The full log contains raw Bluetooth and network traffic. Check what you are sharing before exporting it.
- On Android, save or discard Wi-Fi changes when leaving. Bluetooth Images keeps separate drafts for protocols 20 and 21 while editing and saves only the selected protocol.
- On iOS, select a local vehicle from its imported profile. Check the device name in the confirmation dialog before forgetting a BMS.

## Projection previews

CarPlay and CarLife show local previews on iOS and Android. The Android screen mirroring photo shows a real dashboard. Map and dashboard illustrations use fictional routes and sample data.

<table>
  <tr>
    <td width="50%"><strong>CarPlay · iOS preview</strong><br><img src="docs/images/projection/carplay-home.png" width="460" alt="CarPlay · iOS preview"></td>
    <td width="50%"><strong>CarLife · Android preview</strong><br><img src="docs/images/projection/carlife-home.png" width="460" alt="CarLife · Android preview"></td>
  </tr>
  <tr>
    <td width="50%"><strong>Apple Maps · Day routes</strong><br><img src="docs/images/projection/apple-day.svg" width="460" alt="Apple Maps · Day routes"></td>
    <td width="50%"><strong>Apple Maps · Night routes</strong><br><img src="docs/images/projection/apple-night.svg" width="460" alt="Apple Maps · Night routes"></td>
  </tr>
  <tr>
    <td width="50%"><strong>AMap · Day navigation</strong><br><img src="docs/images/projection/amap-day.svg" width="460" alt="AMap · Day navigation"></td>
    <td width="50%"><strong>AMap · Night navigation</strong><br><img src="docs/images/projection/amap-night.svg" width="460" alt="AMap · Night navigation"></td>
  </tr>
  <tr>
    <td width="50%"><strong>Ride dashboard · Snow</strong><br><img src="docs/images/projection/dash-snow.svg" width="460" alt="Ride dashboard · Snow, showing front and rear tire pressure"></td>
    <td width="50%"><strong>Ride dashboard · Sunset</strong><br><img src="docs/images/projection/dash-sunset.svg" width="460" alt="Ride dashboard · Sunset, showing front and rear tire pressure"></td>
  </tr>
  <tr>
    <td width="50%"><strong>Ride dashboard · Black</strong><br><img src="docs/images/projection/dash-black.svg" width="460" alt="Ride dashboard · Black, showing front and rear tire pressure"></td>
    <td width="50%"><strong>Android screen mirroring · Photo</strong><br><img src="docs/images/projection/android-mirror-gold.png" width="460" alt="Android screen mirroring"></td>
  </tr>
</table>

## CarPlay Ultra cluster

During Ultra projection, you can change the theme, dial, colors and scale. The current dial stays visible until the first new frame is ready, including if loading fails. The map keeps its aspect ratio at the current video resolution. The next connection requests a size for the new layout. Tire pressure may show a previous reading without a tilde.

For NIU Wi-Fi projection, Bluetooth Assist shows the current Wi-Fi model, selected dashboard and Bluetooth protocol. Bluetooth 21 provides three independent switches for image navigation entry (12), regular navigation end (13) and image navigation exit (14). All three start enabled and are saved separately for each Wi-Fi model and custom preset. Bluetooth 20 hides these switches. Image encoding, chunking, test images and transfer strategies remain available in Bluetooth image projection, with existing settings preserved.

Wi-Fi projection reuses an authorized Bluetooth 21 connection matching the selected preset and a known bus. It skips these commands on Bluetooth 20 or without a matching link. Entry is attempted once per session. Manual stop requires a written first frame and, if enabled, confirmed entry. With both exit options enabled, 14 follows only a successful reply to 13. Disconnection does not trigger extra writes. Vehicle support still needs verification on some models.

Android supports [CarLife Ultra](android/README.en.md#carlife-ultra-experimental) on NIU Wi-Fi and Bluetooth displays. Download Single 547 for all nine layouts.

All nine layouts from theme 547 use the Golden Ratio setting at 800 × 480. The bottom row shows front and rear tire pressure in bar, from left to right. The map and readings are simulated. Select a preview to view it at full size.

<table>
  <tr>
    <td width="50%"><strong>Classic</strong><br><a href="docs/images/projection/ultra-classic.png"><img src="docs/images/projection/ultra-classic.png" width="460" alt="Ultra · Classic"></a></td>
    <td width="50%"><strong>Modular</strong><br><a href="docs/images/projection/ultra-modular.png"><img src="docs/images/projection/ultra-modular.png" width="460" alt="Ultra · Modular"></a></td>
  </tr>
  <tr>
    <td width="50%"><strong>Twin Rings</strong><br><a href="docs/images/projection/ultra-ring.png"><img src="docs/images/projection/ultra-ring.png" width="460" alt="Ultra · Twin Rings"></a></td>
    <td width="50%"><strong>Single Ring</strong><br><a href="docs/images/projection/ultra-single-ring.png"><img src="docs/images/projection/ultra-single-ring.png" width="460" alt="Ultra · Single Ring"></a></td>
  </tr>
  <tr>
    <td width="50%"><strong>Twin Scales</strong><br><a href="docs/images/projection/ultra-ticks.png"><img src="docs/images/projection/ultra-ticks.png" width="460" alt="Ultra · Twin Scales"></a></td>
    <td width="50%"><strong>Single Scale</strong><br><a href="docs/images/projection/ultra-single-ticks.png"><img src="docs/images/projection/ultra-single-ticks.png" width="460" alt="Ultra · Single Scale"></a></td>
  </tr>
  <tr>
    <td width="50%"><strong>Twin Bands</strong><br><a href="docs/images/projection/ultra-band.png"><img src="docs/images/projection/ultra-band.png" width="460" alt="Ultra · Twin Bands"></a></td>
    <td width="50%"><strong>Single Band</strong><br><a href="docs/images/projection/ultra-single-band.png"><img src="docs/images/projection/ultra-single-band.png" width="460" alt="Ultra · Single Band"></a></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><strong>Maps &amp; Media</strong><br><a href="docs/images/projection/ultra-maps-media.png"><img src="docs/images/projection/ultra-maps-media.png" width="48%" alt="Ultra · Maps &amp; Media"></a></td>
  </tr>
</table>

- CarPlay Ultra uses standard CarPlay video and renders gauges locally on iOS. It does not require native Ultra support.
- Phone main with vehicle cluster is the default, keeping touch input on the phone and sending only the cluster to the vehicle display. You can also choose the main display, secondary display or instrument cluster, adjust the speedometer scale, and switch the right dial or Modular readout between battery, power and tire pressures. The battery level source can be set to BMS or Cloud and is shared with the ride dashboard.
- To enable it, open Settings → Display & Layout → CarPlay Mode, choose CarPlay Ultra, then pick a theme in Ultra Cluster Theme → Theme Library or import an original ZIP. Restart CarPlay when first enabling Ultra. Cluster content can show the factory map, music card or switch automatically. With the factory bottom bar, each display is handled independently so the main screen stays visible while the cluster retries.

See [CarPlay mode on iOS](#carplay-mode-on-ios) for the full details.

## Supported devices

Local CarPlay requires an iPhone running iOS 16 or later. On Android, use a phone running Android 8.0 or later with a compatible local CarLife service.

### NIU Wi-Fi projection

Open Settings → Vehicle & Connection → Projection Mode and select the **dashboard installed on the vehicle**, especially after a retrofit. Wi-Fi and Bluetooth presets are each listed by model year, newest first. Test results apply only to the combinations listed.

| Dashboard profile | Connection | Bluetooth protocol | Video size | Default output | Vehicle testing |
| --- | --- | --- | --- | --- | --- |
| 小牛 NX 风速 Pro 2026 5 寸 | iOS dashboard Wi-Fi / Android Wi-Fi Direct | Bluetooth 21 | 800×480 | 60 FPS · 6 Mbps | iOS verified / Android verified |
| 小牛 U3 Pro 2026 4.3 寸 | Dashboard Wi-Fi | Bluetooth 21 | 480×192 | 60 FPS · 6 Mbps | iOS verified |
| 小牛 NX Pro 2025 5 寸 | iOS compatible Wi-Fi / Android phone hotspot | Bluetooth 21 | 800×336 | 60 FPS · 6 Mbps | iOS verified / Android verified |
| 小牛 FX Pro 2025 5 寸 | iOS compatible Wi-Fi / Android phone hotspot | Bluetooth 21 | 800×336 | 60 FPS · 6 Mbps | iOS verified / Android verified |
| 小牛 NXT Ultra 2025 5 寸 | iOS compatible Wi-Fi / Android phone hotspot | Bluetooth 21 | 800×336 | 60 FPS · 6 Mbps | Android verified |
| 小牛 FXT Ultra 2025 5 寸 | iOS compatible Wi-Fi / Android phone hotspot | Bluetooth 21 | 800×336 | 60 FPS · 6 Mbps | Unverified |
| 小牛 NXT Hyper 2024 5 寸 | iOS dashboard Wi-Fi / Android phone hotspot | Bluetooth 20 | 800×260 | 60 FPS · 6 Mbps | iOS verified / Android verified |
| 小牛 NX Hyper 2024 5 寸 | iOS dashboard Wi-Fi / Android phone hotspot | Bluetooth 21 | 800×480 | 60 FPS · 6 Mbps | iOS verified / Android verified |

> On Android, NX Pro was verified with both phone hotspot and compatible Wi-Fi. NXT Ultra was verified with phone hotspot only. Compatible Wi-Fi remains unverified on NXT Ultra.

The Bluetooth protocol column lists reference versions. FX Pro and FXT Ultra are listed as Bluetooth 21 pending confirmation on the dashboard. Connections use the Bluetooth services detected on the dashboard.

In Bluetooth Presets, NXT Hyper 2024 defaults to Bluetooth 20. The other seven NIU Wi-Fi models default to Bluetooth 21. Selecting 21 in Bluetooth Presets shows the three navigation switches in Bluetooth Assist. Selecting 20 hides them and retains their values. Without a manual choice, the menu uses the detected version or the model reference. Connections still detect the protocol automatically.

> For NXT Hyper and NX Hyper, use dashboard Wi-Fi on iOS and a phone hotspot on Android. U3 Pro uses dashboard Wi-Fi. NX Wind Pro 2026 uses dashboard Wi-Fi on iOS and native Wi-Fi Direct on Android.

Wi-Fi projection requires a dashboard that accepts video on TCP port 11119. See [connection modes](docs/小牛GO投屏与仪表适配.md#连接方式) and [video settings](#niu-video-settings).

### NIU Bluetooth image projection

Select a Bluetooth model in Settings → Vehicle & Connection → Projection Mode. You can also switch Bluetooth models in Bluetooth Images. The standard NX Wind and FX Wind use Bluetooth images. The NX Wind Pro appears in the Wi-Fi table above.

The map overview shows travel times, the first route as suggested, and the fastest and shortest options when distinct. The chosen route is green with a blue outline and white arrows. Alternatives are light blue with a blue outline. Navigation hides the traveled section while on route. Speed is visible by default. Turn off “Show speed” to move the turn card to the speed badge’s position. Use − and + below the preview to zoom and tap the middle button to reset. Weather offsets are saved per model. The NX Wind Pro 2026 weather badge starts 96 px lower to clear the gear indicator.

On Android, Bluetooth projection works without joining Wi-Fi or starting a hotspot. On iOS, only local CarPlay requires the iPhone to join an external Wi-Fi network. Maps and the ride dashboard can use Bluetooth alone.

Bluetooth image projection requests the dashboard aspect ratio from CarLife or CarPlay. A 345×255 display requests 736×544, both 23∶17. Bluetooth output automatically corrects the aspect ratio for all Bluetooth models. The full frame remains visible, with blurred padding when needed. Horizontal and vertical trim each default to 100% and range from 50% to 150%. Turn correction off to access Stretch to fill. These settings are saved per model and included in parameter snapshots. The phone preview and dashboard use the same JPEG. If Bluetooth audio stutters, try a minimum send interval of 2000 ms. This slows map updates.

| Dashboard profile | Connection | First strategy | Image size | Minimum interval | Image limit | First / subsequent JPEG quality | Verification |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 小牛 MT Sport 2026 4.3 寸 | Auto (Bluetooth 20) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Android verified |
| 小牛 NST Citi 2026 4.3 寸 | Auto (Bluetooth 21) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Unverified |
| 小牛 U3 Citi 2026 4.3 寸 | Auto (Bluetooth 21) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Unverified |
| 小牛 FS Citi 2026 4.3 寸 | Auto (Bluetooth 21) | Standard | 345×255 | 300 ms | 9216 bytes | 40% / 30% | Unverified |
| 小牛 NX 风速 Plus 2026 4.3 寸 | Auto (Bluetooth 21) | Standard (21) / Compatibility (20) | 345×255 | 300 ms (21) / 450–650 ms (20 compatibility) | 3500 bytes | 50% / 30% | Unverified |
| 小牛 FX 风速 Plus 2026 4.3 寸 | Auto (Bluetooth 21) | Standard (21) / Compatibility (20) | 345×255 | 300 ms (21) / 450–650 ms (20 compatibility) | 3500 bytes | 50% / 30% | Unverified |
| 小牛 NXT2 Citi 2026 5 寸 | Auto (Bluetooth 21) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Unverified |
| 小牛 NXT2 Sport 2026 5 寸 | Auto (Bluetooth 21) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Unverified |
| NIU NX Marathon 2026 5-inch | Auto (Bluetooth 21) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Android verified |
| 小牛 NX 风速 2025 4.3 寸 | Auto (Bluetooth 20) | Standard | 345×255 | 300 ms | 9216 bytes | 40% / 30% | Android verified |
| 小牛 FX 风速 2025 4.3 寸 | Auto (Bluetooth 20) | Standard | 345×255 | 300 ms | 9216 bytes | 40% / 30% | Unverified |
| 小牛 NL Citi 2025 4.3 寸 | Auto (Bluetooth 21) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Unverified |
| 小牛 NLT Citi 2025 4.3 寸 | Auto (Bluetooth 20) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Android verified |
| 小牛 NST Sport 2025 4.3 寸 | Auto (Bluetooth 20) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 70% | Android verified |
| 小牛 FXT Sport 2025 5 寸 | Auto (Bluetooth 20) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 30% | iOS verified |
| 小牛 NXT Sport 2025 5 寸 | Auto (Bluetooth 20) | Standard | 345×255 | 300 ms | 9216 bytes | 50% / 30% | Android verified |
| 小牛 NXT Play 2024 5 寸 | Auto (Bluetooth 20) | Compatibility | 345×255 | 450–650 ms | 3500 bytes | 50% / 30% | Android verified |

**Output settings** · Open Bluetooth → Image settings to adjust the per-image limit (1024–9216 bytes). Timing, keepalive and receipt timeouts are under Connection and keepalive. In Wi-Fi output settings, open Video transmission for large-frame protection and fragment delay.

> The version in parentheses is the model's reference Bluetooth version. FX Wind 2025 defaults to Bluetooth 20 and automatically uses the detected GATT version (20 or 21) when connected. FXT Sport references 20 and follows the measured 20 or 21. Both Wind Plus profiles reference 21: when measured 20 they use Compatibility (450–650 ms), and when measured 21 they try Standard first (300 ms base interval). FXT Sport verification on iOS covers maps and the ride dashboard.

In BLE 20 Compatibility, NXT Play and both Wind Plus presets use a minimum of 450 ms for up to 6 chunks, 550 ms for 7–8 chunks and 650 ms for 9 or more. Longer user intervals and queue delays still apply.

The built-in NXT Sport 2025 preset supports Bluetooth 20 only. Standard sends data chunks at least 22 ms apart. Consecutive images start at least 300 ms apart during continuous projection. Longer user intervals still apply. HD images default to on and retain your saved choice.

During continuous projection, if a system write succeeds but the dashboard times out on the start, image metadata or regular final chunk receipt, the app waits at least 500 ms and sends the latest complete image from the start. It keeps the frame interval and checks that the same authorized connection is still active. It retries once per failure streak and at most twice per projection. Stopping, disconnecting or a write failure cancels the retry. Custom presets and Compatibility keep their existing behavior.

When you select a vehicle profile with its dashboard already connected, the app prompts you immediately if the detected Bluetooth version differs from your selection. Confirm to save a custom profile with the detected version and Auto, or choose **Keep current selection** to keep the profile you just selected. The app also checks before sending images. Declining at that point stops the current attempt.

While parked, select the Bluetooth preset and start projection. All Bluetooth profiles start streaming automatically once vehicle authorization succeeds, the image channel is bound and a frame is available. Stopping the stream keeps it stopped for that session. The single-image test in Bluetooth Images still sends only one image.

Select your vehicle in Vehicle Presets and open Bluetooth Presets. The matching Bluetooth 20 or 21 group expands automatically. Tap Edit Bluetooth to manage dashboard devices. Changing the Bluetooth version or projection protocol switches to a custom vehicle profile and keeps the original preset intact. Under Wi-Fi projection, the Current Model row shows the current Wi-Fi vehicle or custom preset name; under Bluetooth photo projection it shows the current Bluetooth model.

**HD images** is on by default for all Bluetooth projection models. Under **Bluetooth Images**, turn it on to select an **Image encoder**. Each model remembers its own settings.

- **sjpeg** is the default for HD images. Saved choices are preserved. You can also select **System JPEG**, **libjpeg-turbo** or **MozJPEG**. If the selected encoder cannot produce a compatible frame within the size limit, the app falls back to system JPEG.
- HD can raise the first or subsequent frame quality by up to 20 percentage points. Adaptive transfer takes priority when active. With HD off, the app uses ordinary system JPEG at the configured quality or lower. Resolution, image size limits and Wi-Fi video settings stay unchanged.
- For a useful comparison, keep the model, image source and size limit unchanged. Compare text, route edges, color blocks and update delays. Equal quality numbers across encoders do not guarantee equal file sizes or detail.

Built-in profiles use Auto and try the first strategy listed above. On Bluetooth 20, NXT Play 2024, NX Wind Plus and FX Wind Plus try Compatibility first; both Wind Plus profiles reference Bluetooth 21 and try Standard first (300 ms base interval) when measured 21. The others try Standard first. Selecting Standard or Compatibility manually locks the strategy. NX Wind and FX Wind skip identical frames by default.

**Magic Wheel** settings under Handlebar Controls include rotation direction, independent map zoom and rotation action mapping on models that support wheel notifications. Knob double-click is fixed to Next Track with no mapping and no media-key interception by this app; In Custom key mapping, rotating twice clockwise defaults to Select and twice counterclockwise defaults to Back; both can be remapped. They trigger only when exactly two same-direction rotations occur within a short window with no further rotation, not for continuous spinning, a long pause between rotations, or mixed directions. whether a rotation event arrives depends on the dashboard and firmware. With NIU Magic Wheel enabled, Bluetooth 20 and 21 automatically recognize standard notifications (ordinary or CAN) and two known 20-byte formats on any model. The first valid rotation after authorization selects the format for that connection. Reconnecting resets detection. Unknown or mismatched notifications do not trigger rotation actions. The ride dashboard displays 0 km/h when speed is unavailable. Distance and average speed still use valid location data. Under Bluetooth 20, NIU BLE vehicle authorization waits 125 ms after notification subscription confirmation before the first authentication frame and at least 10 ms after the first valid reply before the second frame (including NXT Hyper Magic Wheel auxiliary connections); the Bluetooth diagnostic log records versions, vehicle/BLE binding, phases, whitelisted reply kinds and timings without payloads, keys or identifiers. Manual Magic Wheel capture records real Bluetooth notifications only after manual start. The UI keeps a redacted preview of the latest 200 entries. The exported UTF-8 text file includes every notification in this session up to the tap and appends complete raw bytes to each known or unknown Bluetooth notification's timestamped line (uppercase, space-separated HEX, not truncated). A final EOF line records the notification count and total raw bytes only. The file may contain sensitive information. View and share only in private. Nothing is uploaded automatically.

Standard waits for dashboard receipts and can resend missing chunks. Compatibility schedules frames without requiring a receipt, so a successful write does not prove the display updated. The BLE 20 compatibility interval starts at 450, 550 or 650 ms depending on chunk count. BLE 21 compatibility defaults to 2000 ms. Under Bluetooth Images → 车型默认参数 you can set the projection strategy, automatic same-version fallback on failure, static frame keepalive, 21 automatic image-navigation entry, automatic ordinary-navigation end, automatic image-navigation exit, overlay cleanup, compatible JPEG limit and timing, and business receipt timeout separately per model and Bluetooth version. Device-level overrides under Bluetooth Images → 投屏配置 → 蓝牙 20/21 take precedence; clearing an override follows the model defaults again. During continuous Auto projection, if an image write succeeds but Standard times out waiting for its receipt, the app tries Compatibility on the same Bluetooth version. For profiles that start in Compatibility, a confirmed transfer failure can trigger a switch to Standard on the same Bluetooth version. It can switch once per start while the device remains connected and authorized. Disconnection, authorization failure, manual stop and single-image tests never trigger a switch. All Bluetooth 21 models default all three independent switches on (entry/end/exit; fields 12/13/14), Bluetooth 20 ignores all three; overlay cleanup stays off by default. Automatic entry sends one entry request using the known vehicle bus before the first image, falls back to a manual prompt when the bus is unknown or no dashboard receipt arrives within 1500 ms after a successful write, and stops if rejected. On a normal manual stop, enabled end/exit actions run while the connection, authorization and this session remain valid: when automatic entry is enabled, this session must have confirmed automatic entry; otherwise at least one photo in this session must have a full confirmation receipt and the bus must be known. End-only sends one 13; exit-only sends one 14; with both enabled, 14 is sent serially only after a successful dashboard business reply to 13; any rejection, timeout, cancellation or invalidation suppresses later fields, and disconnect, failure or cancellation never writes. Older combined switches migrate to all three with the same saved value (on → all on, off → all off); older split profiles missing 13 mirror the saved exit switch. Overlay cleanup still applies only after this session's automatic entry is confirmed by the dashboard.

On iOS, once a continuous Bluetooth photo stream has completed its initial full authorization and credential check, it keeps using that in-memory verification while the phone is locked or in the background instead of reading the Keychain for every frame; credential protection is unchanged. The next send after unlock revalidates fully. Stop, disconnect, rebinding, reauthorization or a credential or binding change also requires fresh validation. First authorization, single-image tests, new image channels, other outputs and Android behavior are unchanged.

On iOS, after a Bluetooth connection is authorized and bound, repeated BLE status checks for Compatible Wi-Fi and External Wi-Fi (phone hotspot) reuse the in-memory grant for that same connection instead of reading the Keychain every time, including while locked. Changing the route, credential or binding, disconnecting, and sensitive setup or credential writes still require fresh validation on an unlocked device. Ordinary Dashboard Wi-Fi and Wi-Fi Direct flows are unchanged. Android phone-hotspot status checks already use in-memory credentials only and are unchanged.

**MT Sport 2026 (4.3-inch display)** is available under 设置 → 车辆与连接 → 投屏方式 → 小牛蓝牙投屏 on iOS and Android. It uses automatic protocol detection and needs no dashboard Wi-Fi setup. A capture from the official NIU app 5.14.0 showed BLE v20, up to 501 JPEG bytes per chunk and approximately 2.17 seconds between stationary frames. CarWithin uses a 300 ms minimum interval and a 9 KiB image cap. Actual refresh times depend on image size and dashboard acknowledgments.

**NLT Citi 2025 (4.3-inch display)** is available under 设置 → 车辆与连接 → 投屏方式 → 小牛蓝牙投屏 on iOS and Android. It uses automatic protocol detection and needs no dashboard Wi-Fi setup. Its defaults match MT Sport 2026 (345×255, 50% first-frame quality, 70% subsequent quality, 300 ms minimum interval, 501-byte chunks, 9216-byte image cap and repeated frames enabled), with settings stored separately per model. Verified on Android.

**NST Sport 2025** has a [4.3-inch TFT display](https://finance.sina.cn/tech/2025-06-19/detail-infaqrfq5117482.d.html?vt=4) and uses the NLT Citi 2025 defaults with separate settings. Verified on Android.

**U3 Citi 2026 (4.3-inch display)** uses Bluetooth without Wi-Fi setup. All Bluetooth 21 models now send turn, distance, progress, remaining distance, ETA and road name in one 66-byte write, as observed in two U3 Citi captures. An MTU below 69 skips the prompt. Bluetooth 20 retains the four-write format captured on MT Sport. The U3 Citi preset enables entry (12), end (13) and exit (14) by default. The captures do not establish image transfer. The 345×255 JPEG settings are provisional.

**NST Citi 2026 (4.3-inch display)** is available under 设置 → 车辆与连接 → 投屏方式 → 小牛蓝牙投屏 on iOS and Android. It uses automatic protocol detection and needs no dashboard Wi-Fi setup. Its defaults match MT Sport 2026 (345×255, 50% first-frame quality, 70% subsequent quality, 300 ms minimum interval, 501-byte chunks, 9216-byte image cap and repeated frames enabled), with settings stored separately per model. Vehicle projection is unverified.

**NL Citi 2025 (4.3-inch display)** uses MT Sport 2026 defaults. JPEG quality starts at 50% and changes to 70% for later frames. Repeated frames are allowed. Vehicle projection is unverified.

**FS Citi 2026 (4.3-inch display)** uses NX Wind defaults. JPEG quality starts at 40% and changes to 30% for later frames. Duplicate frames are skipped. Vehicle projection is unverified.

Both profiles use 345×255 images, a 300 ms minimum interval and a 9216-byte cap. Each saves its settings separately. The dashboard negotiates the live protocol.

**NXT2 Citi 2026 (5-inch display)**, **NXT2 Sport 2026 (5-inch display)** and **NX Marathon 2026 (5-inch display)** are available under 设置 → 车辆与连接 → 投屏方式 → 小牛蓝牙投屏 on iOS and Android. They use automatic protocol detection and need no dashboard Wi-Fi setup. Their defaults use 345×255 images, 50% first-frame quality, 70% subsequent quality, a 300 ms minimum interval, 494-byte chunks, a 9216-byte image cap and repeated frames enabled, with settings stored separately per model. NX Marathon 2026 has been verified on Android. NXT2 Citi and NXT2 Sport still need vehicle testing.

## Download and install

[Download from GitHub Releases](https://github.com/LuoJuly/Carwithin_NIU/releases)

Choose the package for your device. The test-signed APK is ready to install. Sign unsigned APKs and IPAs yourself. Local CarPlay requires an authorized MFi identity, which is not included.

Each test APK uses a fresh temporary key. Android requires a matching signing key to update an installed app. For ongoing updates, sign each unsigned APK with the same private key.

In-app update checks and version history use this repository’s published releases for each platform. Releases without an update manifest remain available for manual download on GitHub and do not trigger automatic upgrade prompts.

New installations default to NIU Wi-Fi projection. Upgrades keep the saved output and settings.

## What changed in Android 1.1.5 niu.8

This Android release adds a local-only hotspot, optional projection after setup, adaptive Bluetooth image transfer and limited reconnection. It also updates dashboard artwork and screen sizes. The iOS source includes the shared changes. The published iOS package is unchanged.

## Quick start

On iOS, sign and install the IPA. In Settings → Vehicle & Connection → MFi Identity, select your authorized `certificate.p7b`, `leaf.cer` and `private.x963` together. The app saves the identity in the device Keychain after local checks. Stop projection to replace or remove the stored identity. Your original files stay intact. Keep the private key out of public repositories and logs.

In the Wi-Fi form, tap 读取当前 Wi-Fi 名称 to read the network name. 打开系统设置 opens the app’s iOS settings. On return the app tries to fill in the name if both fields are empty. This requires the Wi-Fi information entitlement and precise location permission. You can also enter the name manually.

For local CarPlay on a protected network, enter the password once even when already connected. Copy it from iPhone Settings after authentication and paste it into the app. The app can reuse passwords saved in its own Keychain. If your signature only supports temporary storage, enter it again on the next launch. Choose an open network only for a hotspot without a password.

1. Park the vehicle, open the dashboard's projection screen, close any app using the connection and join the dashboard Wi-Fi network.
2. On [Android](android/README.en.md), select the dashboard in Settings → Vehicle & Connection → Projection Mode, then use the current Wi-Fi hotspot (AP). Leave the dashboard IP blank for gateway selection or enter the dashboard's local IPv4 address. The receiver must support TCP port 11119.
3. With projection stopped, choose a size and adjust the options below. Start local CarPlay or CarLife. For a target of 60 FPS set the source rate to 60 as well.
4. If a status bar covers the image, increase the top margin in Display Area. On iOS the source canvas must retain at least 320 pixels on each side. A 480×192 stream uses a 960×384 CarPlay source canvas. Restart projection after changes.

On iOS, if labels overlap on an 800×336 or other small canvas, stop projection and choose **Auto**, **1.25×**, **1.5×** or **2×** in **CarPlay Source Canvas Scale** on the NIU Wi-Fi **Video** page. This enlarges only the CarPlay source, not the sent size. It is saved per model and resolution and takes effect on the next CarPlay start. Higher scales increase load.

To request a network when projection starts, select **启动时加入 Wi-Fi** in NIU output settings. iOS uses a saved Wi-Fi preset and requires Hotspot Configuration and Access Wi-Fi Information in the signing profile. Android 10 or later can request an open or WPA2 network by name. The system may ask for confirmation. The original manual flow remains the default.

On Android, the first launch asks to set the battery policy to **Unrestricted** so projection is less likely to be frozen when the screen locks or the app enters the background. The system prompt appears automatically only once; if declined, you can still open it from the orange home-screen hint or **Settings → Continue projection while locked**.

## Compatibility and hybrid projection on iOS

For supported outputs, open Settings → Display & Layout → Projection Mode. Compatibility mode shows a GPS dashboard or a test animation without starting local CarPlay. Allow location access to display your speed. Experimental hybrid mode shows a map and speed side by side and requires a working CarPlay source. Use compatibility mode on iOS 27.4 while local CarPlay is unavailable.

For browser projection, connect both devices to the same local network and open `http://c.local/`. If the head unit cannot resolve the short address, enter the full address shown on your phone.

## CarPlay mode on iOS

On iPhone, open **Settings → Display & Layout → CarPlay Mode**. Both CarPlay (default) and CarPlay Ultra use a standard connection. Ultra adds locally rendered gauges. The selection applies at the next start.

**Ultra background speed** uses iPhone location. To keep updating in Picture in Picture, while locked or after switching apps, enable Background location keep-alive in Settings → Background & PiP and grant CarWithin Always access. Continuous GPS updates can increase battery use. Turning the switch off or revoking access stops background speed updates. Ending projection releases the speed tracker. After five seconds without a valid sample, gauges show 0 km/h for display only while speed remains unavailable; valid data resumes automatically. Speed tracking does not log or upload coordinates.

Search diagnostics for “Ultra GPS speed” to check background permission, sample age and count. “Ultra 111 monitor” reports time since video input, decoding and composite output separately. The receiver spaces out keyframe requests and only schedules a cluster decoder rebuild if input continues while decoding stalls. A static map may legitimately stay unchanged.

Open **Settings → Display & Layout → Phone & Cluster Displays**. In Ultra, Phone Display and Vehicle Output independently select Main Screen, Secondary Display or Cluster. The shortcut below the preview only changes the phone. A secondary stream is requested when either screen needs it, or when the gauges use Smart Switching or the factory map.

In CarPlay Mode, choose Factory Map (default), Music Card or Automatic under Cluster Content. The local music card uses the theme’s map area, on the right for single-dial layouts. Tap previous, play/pause or next on the card in the phone preview, browser or a cluster with touch input. For display-only clusters, use the phone controls. Automatic gives active route guidance priority and shows music during playback when no route is active. The iPhone supplies metadata, artwork and progress. A missing title keeps the factory map visible and missing artwork uses a music icon. Switching is live and leaves the main screen unchanged.

In CarPlay Mode, select a single gauge, then open Scale and gauge readings. Set Single gauge reading to Speed (default) or Power. Power replaces both speed rows with live BMS battery power in kW. Discharge is positive, charging or regeneration is negative, and a dash indicates missing data. The 1.2, 2 or 3 kW scale limits only the progress indicator.

On NIU, choose **Independent Map** under **Navigation → Cluster Map Source** in Phone & Cluster Displays. Home switches to Map automatically. Select Cluster for the vehicle to keep the dials and tire pressure around the map. The map uses the actual panel dimensions at the selected quality (2× by default), without a menu crop. Choosing CarPlay again on Home restores main screen navigation.

The map uses the full display or the dial window as appropriate. The crop controls show the last frame size, edge and pixel count. Reset to Auto Crop clears both manual overrides. If a new secondary stream is needed, tap **Reconnect CarPlay** in Output Settings. During a live switch, the previous view stays visible until a secondary frame arrives.

Standard CarPlay defaults to the main screen for vehicle output and remembers manual selections. Ultra detects floating menus when auto-cropping and aligns rounded corners and touch input with the visible image.

Main screen navigation is the default. Smart switching, Factory cluster and Independent Map are also available. The phone keeps its full menu and touch area. The cluster requests a sidebar by default. Auto crop uses the inner menu edge confirmed by two consecutive samples. Until a stable edge is available at the current resolution, it uses the decoded dimensions and map aspect ratio. Choose left, right, bottom, or no crop and optionally specify 4–28% of the shorter side. Touch inside the mirrored map maps back to the full video. Factory secondary video is read-only.

Smart switching prefers the cluster map. About two seconds of black frames or missing video trigger mirroring. A previously decoded frame is considered stale after eight seconds. A healthy map for about one second restores the cluster. Music and turn-only cards are excluded.

Golden Ratio is the default. Balanced Large Text enlarges the gauges. The requested video uses the actual map window at 2× by default (also 3×, 4× or 4.5×). Only the main stream adds space for the side or bottom bar. The renderer crops source pixels and fits the result uniformly. Video size is subject to encoder limits and host support.

The first main-screen request uses the map window size and an estimated menu bar. With both crop and percentage set to Auto, three stable samples let the app save separate side and bottom bar ratios for each recognized cluster. The next connection uses the measured ratio. Reset to Auto Crop clears the current cluster’s measurements.

In **CarPlay Ultra → Cluster Map**, enable **Map Only** and choose **Cluster** for the phone or vehicle. The map uses the whole cluster without dials, a bottom strip or music cards. Turn it off to restore your layout. When mirroring the main screen, keep your navigation app open there. Independent Map uses the phone’s location. Reconnect after changing layouts to request video at the new aspect ratio.

Maps & Media uses the full display for the map. A slimmer translucent strip leaves more room for the location marker and keeps the map underneath in focus. It uses dark text on a light tint by day and white text on a dark tint at night. When speed is unavailable, the display shows 0 km/h. Speed and its unit stay vertically centered unless tire pressure is enabled and at least one tire has a reading. They then move up together without changing size. The route shows through wherever it appears in the source map. During independent navigation, up to 250 m of the planned route behind you stays faintly visible. Turn and music cards sit above the strip. Taps on the strip do not reach the map. CarPlay requests the full map height on both displays. The strip spans the full width and may cover buttons at the bottom of the navigation app. Stop and restart CarPlay after updating.

With aspect compensation enabled for NIU Wi-Fi, Ultra lays out the cluster before applying compensation. For example, an 800×260 display at 125% horizontal and 100% vertical uses a 640×260 preview layout and receives an 800×260 frame. Maps & Media fits rounding differences of up to one output pixel to the window. If CarPlay returns a larger mismatch, the full map stays visible and its edge colors extend into the gaps. These margins ignore taps.

Under CarPlay Mode → Ultra Cluster Theme → Theme Library, download Single 547 from Apple. All nine layouts work offline after verification. You can still import a previously supported original ZIP.

Reimport the original ZIP for older static themes. Built-in gauges cover missing themes, startup and rendering failures. The original Luau scene takes over when ready.

Speedometer Scale defaults to the original 300 km/h. Choose 40, 60, 80, 100 or 120 km/h for a smaller range. Both the preview and the projected dial update during the session. The indicator stops at the end of the scale while the numeric speed remains accurate. Factory layouts without numbered ticks retain their design.

Under CarPlay Mode → Ultra cluster theme, the classic dial shows charge on the thin teal ring and the magnitude of live BMS power on the white band. The band disappears when power is unavailable. The inner tick marks darken only where the white band covers them, independent of charge. Other dual dials, Modular and Maps & Media offer battery (default) or power on the right track. Choose 1.2, 2 (default) or 3 kW. Progress stops at full scale while the numeric power retains its sign.

The center of the right dial or the upper right of Modular shows battery, power or both tire pressures. If the preferred reading is unavailable, the display tries battery, power and pressure in that order, then shows a dash. Tire pressures already shown in the right dial are hidden at the bottom. Remaining range comes from the ride dashboard in km.

The temperature gauge uses rear tire temperature by default. You can select the highest battery temperature or the BMS MOSFET temperature. The −20 to 100 °C scale is for display only. Each tire uses live data first, then a valid reading from the past seven days if available. Search diagnostics for “Ultra tire temperatures” to check each wheel. The reading beside the weather symbol prioritizes front tire temperature and falls back to local weather. You can reverse that priority. Weather uses the existing Open-Meteo dashboard setting and authorized foreground location. Single dials keep the right map area free.

Preview uses sample readings and the Luau scene when available. Round dials center the weather symbol and temperature together below the battery. Front tire temperature is preferred by default. Select weather temperature for ambient readings. Silver up/down tire symbols identify front and rear pressure.

In all five packages, the fuel gauge displays battery percentage locally. Speed uses authorized location data. Show tire pressures at the bottom defaults to on in CarPlay Mode and is independent of the ride dashboard. Sign in to NIU and select your vehicle. Front and rear tire pressures are shown separately in bar. If a sensor disconnects or a reading is older than 60 seconds, the gauge can show a reading from the past seven days with only its value and unit. Each tire returns to live data independently. Search diagnostics for “Ultra tire pressure” to check availability. Local composition requests the aspect ratio of the map window. If the phone still sends a wide map-only feed, the sides are cropped while preserving full height. Missing or expired vehicle data is not zero-filled (only the gauge speed displays 0), and the fuel mapping is used only for local drawing. Historical tire pressures are only used for display.

The renderer adapts [Linux Head Unit](https://github.com/gautch29/linux-headunit/tree/4a159beb24e368040e1f3943147c48bda16967c9/src/theme) and follows the [xcertplay iAP2-rewrite scene plan](https://github.com/shilapi/xcertplay/blob/iAP2-rewrite/common/src/main/java/com/shilapi/xcertplay/CarPlayOemScenePlan.kt) for the phone map window. Local composition uses the verified theme, and layout and palette changes reload the scene. Scripts use verified resources and read-only data. Missing signals remain unavailable; only the gauge speed drawing uses 0 without changing speed validity or the vehicle data sent to the phone. Some layer effects and OEM controls have limited support. The built-in dashboard stays available during loading and on validation or rendering failure. Standard CarPlay without Ultra never starts the scene VM.

The app verifies the original ZIP against the pinned SHA-256. The IPA contains no theme ZIP. To check custom guidance, start a route on the factory secondary map and change the card corner. Diagnostics distinguish navigation state (0x5201), maneuver data (0x5202) and card composition.

## CarPlay secondary display on iOS

In standard CarPlay, choose Main Screen or Secondary Display for each device under **Phone & Cluster Displays**. Reconnect the first time you enable the secondary stream. Once connected, you can change its navigation content directly.

| Secondary display | Dashboard content |
| --- | --- |
| Map only | CarPlay navigation map |
| Turn card | Native next-turn instructions |
| Map + system card | Combined layout provided by iOS and the navigation app |

Content depends on iOS and the navigation app. The secondary display is read-only. Use the main screen for touch input.

## NIU features

### Quick Setup

Open **Quick Setup** below the user guide in Settings; the user guide also summarizes Quick Setup. The first step is **Sign in and select a vehicle**: sign in to your NIU account and confirm the vehicle, especially if you have more than one. If the vehicle has a single valid linked profile, Quick Setup selects it and finishes.

For a new vehicle, check the network name, when it appears, and which device joins the network. Two modes can use the same `NIU Link+ XXXXXX` name.

| What you see | iOS | Android |
| --- | --- | --- |
| The phone joins `DIRECT-NIU-XXXXXX`, visible as soon as the vehicle powers on | Select Wi-Fi Direct and confirm you can join manually to use Dashboard Wi-Fi | Wi-Fi Direct (P2P) |
| The phone joins `NIU Link+ XXXXXX`, which appears only when projection starts | Compatible Wi-Fi | Compatible Wi-Fi |
| The dashboard joins the phone hotspot. The NIU Android app offers Default and Phone Hotspot under Vehicle Wi-Fi | Confirm the dashboard can host a network before switching to Compatible Wi-Fi | Phone Hotspot |
| The phone can join `NIU Link+ XXXXXX` as soon as the vehicle powers on, before projection | Dashboard Wi-Fi | Dashboard Wi-Fi |
| The NIU app has no Wi-Fi projection option and the dashboard only offers Bluetooth | Bluetooth image projection | Bluetooth image projection |

Select your dashboard and follow the connection prompts. A horizontal four-segment progress bar shows Account & vehicle, Confirm method, Connect dashboard, and Save, with the current step number at the top right. Tap a completed segment to return to that existing page; the system back gesture still goes back step by step, and confirmation cannot be skipped. Each option keeps one short line, and a recommendation appears beside the matching option title without selecting it automatically. It prefers a reliable match for this vehicle; otherwise, when the selected vehicle's raw account flag `wifi_navigation=true`, Bluetooth image projection is hidden and Dashboard Wi-Fi is only suggested—if `NIU Link+ XXXXXX` appears only while projecting, choose Compatible Wi-Fi instead. Unknown or `false` keeps Bluetooth image projection available; other vehicles' configurations do not affect recommendations, and Bluetooth wake and the magic wheel are unchanged. Confirming the same vehicle again preserves the selected mode, while switching vehicles clears the old selection. On iOS, Phone Hotspot and Wi-Fi Direct are under Other Methods, expand and collapse inline on the same page, and still ask for confirmation. Android keeps the native entries in this order: Dashboard Wi-Fi, Phone Hotspot, Wi-Fi Direct, Compatible Wi-Fi. Bluetooth image projection uses the version detected on that dashboard (20 or 21) with the projection protocol set to Auto. If the version is unknown, connect to the dashboard and retry. Check the vehicle and connection mode before saving. You can select the custom profile again in Vehicle Presets.

### Auto Start & Stop

Open **Settings → Auto Start & Background**. NIU Wi-Fi and Bluetooth presets share this page, and both switches are off by default. Select the vehicle and confirm that a manual start works first.

**打开应用时自动投屏** tries the last selected source once on a cold start. iOS supports CarPlay, navigation and the ride dashboard. Android Wi-Fi and Bluetooth support CarLife, navigation, the ride dashboard and screen sharing. On Bluetooth, connect the display and tap Share phone screen on Home. Screen sharing requires fresh system approval each time. Confirm any location and network prompts. Returning to the foreground, stopping manually or failing to connect does not trigger another attempt.

**断开车辆时自动停止** is independent of launch auto-start and off by default. It arms only after projection is established on its primary link and uses the current model and selected preset to determine this vehicle's links. With both Wi-Fi and Bluetooth connected, both must disconnect; Wi-Fi-only does not wait for a never-connected auxiliary Bluetooth link, and Bluetooth-only ignores Wi-Fi. After all relevant links stay down for about 3 seconds it runs the matching full stop flow; any returning link cancels it, and other outputs are untouched.

### Compatible Wi-Fi

All NIU Wi-Fi presets on iOS and Android show this option. Selecting or reselecting the 2025 NX Pro, FX Pro, NXT Ultra or FXT Ultra defaults to compatible Wi-Fi on iOS and phone hotspot on Android. Android users can select compatible Wi-Fi manually. Support depends on the dashboard and its authorization status. Park first, select your actual model, sign in to NIU and choose your dashboard in **Settings → Bluetooth presets**. Compatibility mode uses that selection. Bind the dashboard network in **Wi-Fi presets → Compatible Wi-Fi (兼容 Wi-Fi)** then choose CarPlay on Home and tap **Start projection**. If the iPhone is already connected to the bound network, projection starts directly. Otherwise the app requests the dashboard hotspot over Bluetooth and asks iOS to join it when ready. Approve any system prompt. Map and dashboard projection use the same process when you tap Start.

If iOS requires a manual join, select the bound hotspot in Settings → Wi-Fi and return to the app. It checks the Wi-Fi address and the authorized dashboard service automatically. If iOS hides the network name and the address has stayed the same, confirm the hotspot and tap **立即检测** once.

If the preset or password is missing, tap Start to turn on the dashboard hotspot. Join it in iPhone Settings, save and bind it in **Compatible Wi-Fi → Edit network**, then tap Start again. iOS remembers the secured dashboard network. The app sends no phone hotspot credentials to the dashboard.

After connecting to TCP 11119, the sender sends one 05/09 and two 05/07 messages. It waits for a valid 06/07 and decoder startup before sending separate SPS/PPS and keyframe packets with timestamps, fragment countdowns and CRC16. Stopping projection does not request a hotspot shutdown.

These instructions describe the current source tree. Published builds may have fewer features. Park before testing and select the profile for the dashboard actually installed.

- The iPhone runs local CarPlay and Android receives local CarLife. The home screen shows the selected output and connection status. Bluetooth projection retains transfer statistics and removes the last confirmed image from the home screen. Single-image tests still include a preview. Home screen widgets show a recent picture and open the app for interaction.
- The iOS “Start Projection by Vehicle” Shortcut lists and selects saved launch profiles with the NXT Hyper template icon, while the top-level App Shortcut tile keeps the system SF Symbol “scooter” because Apple AppShortcut supports only SF Symbols.
- Sign in to select a linked vehicle and review its resolution and capabilities. Apply the recommendation or keep your manual settings, especially for a replacement dashboard. A matching non-Direct profile with vehicle network support can recommend a shared network. Applying a profile sends no passwords.
- Wi-Fi carries H.264 video. BLE can help configure the network or carry JPEG images independently. Turn prompts alone do not establish image support.

### Independent projection and navigation

**Bluetooth maps** — Save a Bluetooth preset and select your vehicle, then choose Map under independent projection. Android uses the AMap street layer. On iOS you can choose OpenFreeMap or AMap. Live and follow views align with the instrument’s white dot and hide the rider marker by default. Turn this off below Show speed. The route overview retains its marker. Bluetooth models also show **Use NIU navigation prompts** below Show speed, on by default: during navigation the instrument’s right-side NIU navigation prompt shows turn guidance, next-step distance, remaining distance and arrival time, while both the preview and Bluetooth map hide the turn and arrival cards. Turn the switch off to restore them. Wi-Fi maps are unaffected. Turn codes cover straight, left/right, front-left/front-right, rear-left/rear-right, U-turn, right-then-U-turn, roundabout entry/exit/all directions, waypoints, service areas, toll stations, tunnels, crosswalks and arrival. These switches are available only for Bluetooth models.

Select **小牛独立投屏来源** on the home screen. Open the controls to preview the map or ride dashboard locally with location permission. Start navigation to follow a route, then start projection when you want the instrument to display it. Maps and ride dashboards work independently of CarPlay and CarLife. Only Android offers whole-screen sharing. It requires system permission and can expose notifications.

- **Maps.** Use Apple Maps on iOS or AMap Web Services on either platform. Android also accepts offline GPX tracks. Enter your own AMap Web Services key and opt in to online requests. The key is saved locally in the iOS Keychain or encrypted Android storage. Clear the key to remove it. AMap routing requests are serialized on the client at least 1.15 seconds apart; a QPS/concurrency rejection is retried once after a 1.3-second backoff, while daily quota, key or permission errors are never retried automatically.
- **Navigation.** Search for a destination, compare routes when available and start guidance. Apple cycling times and missing AMap durations use 25 km/h before departure and adapt to the moving average. Valid AMap durations take priority. Voice prompts are optional. Online rerouting can be turned off or set to 15, 30, 50 or 100 metres. Location accuracy must be within 25 m (15 m for the 15 m option), with 5 seconds off route and a 30-second cooldown. Guidance does not include lane selection.
- **Ride dashboard.** Select a background, battery source and range source. Choosing a custom background shows a Full-image overlay slider below the photos to adjust the uniform day (white) or night (black) overlay from 0% to 100% in 1% steps; day and night values are saved separately, default to 20%, and update the preview and output live. Built-in backgrounds are unchanged. Selecting cloud battery requests fresh data for the signed-in vehicle and hides BMS-only fields. A stored Bluetooth credential alone cannot fetch cloud data. Choosing cloud range alone keeps the BMS controls available.
- **Tire pressure and temperature.** The pressure icons match Ultra. The up arrow marks the front tire and the down arrow marks the rear. The independent **Tire pressure** and **Tire temperature** switches in Ride dashboard settings default off and remain available when BMS or cloud battery is off. When enabled they prefer the read-only `v5/tire_gauge/realtime` endpoint for the signed-in and bound vehicle and fall back to `v5/scooter/motor_data/index_info` when the dedicated endpoint is unsupported, unavailable, or fails to parse; when the legacy response lacks wheel timestamps, `infoTimestamp` is used only to show the latest cloud reading. An offline vehicle or tire sensor does not hide the latest cloud reading. Requests are shared and refresh about every 30 seconds, cached data expires after 3 minutes, and front and rear values are shown separately. Pressure is shown in bar with one decimal, temperature in °C as an integer, and missing values use a placeholder. Readings within 60 seconds from a connected sensor are current. Disconnected sensor readings or readings older than 60 seconds are shown as last known historical values for up to 7 days, with a note showing each wheel's actual sensor update age in seconds, minutes, hours, or days. Readings older than 7 days are hidden. An NIU account, a bound vehicle, internet access, and a vehicle sensor that supplies the data in the cloud are required. Layouts cover all aspect ratios, but live tire pressure and temperature have not been verified on a vehicle.
- **Appearance and weather.** Choose automatic, day or night mode separately for the map and dashboard. The Open-Meteo switch below the map display mode controls map weather, including Apple Maps on iOS. The ride dashboard has its own switch. Both default to on and are stored independently; turning either off keeps it off. When enabled, the app sends only your current WGS84 coordinates (not routes, destinations or search terms) to Open-Meteo and refreshes after about 20 minutes or 3 km of travel.

### Wi-Fi modes

| Mode | Setup | Dashboard address |
| --- | --- | --- |
| Dashboard Wi-Fi | Join the dashboard network in system settings or select a saved Wi-Fi preset. | A manual IPv4 address takes precedence. When blank, the current Wi-Fi gateway is used first, then `192.168.1.1`. TCP port 11119. |
| Compatible Wi-Fi (iOS) | Select the dashboard in Bluetooth presets and bind its network. | Tap Start to enable the hotspot and connect. |
| External Wi-Fi (iOS) | Join a router or another phone’s hotspot and select the matching preset. | For Wi-Fi projection, the dashboard must join the same network. |
| Phone hotspot (Android) | Select the vehicle and Bluetooth preset. Android requests a local-only hotspot automatically. Tap Start to provision over the authorized BLE connection when needed. | Use the reported instrument IP or enter it manually. |
| Wi-Fi Direct (P2P) | Scan for the group owner on Android or join a compatible existing network on iOS. | Use the peer address. |
| Configured network | Connect the phone to the target Wi-Fi. With vehicle network support, scan or enter its details and confirm the BLE submission. Skip setup if both devices already share the LAN. | Use a reachable address on the same LAN. Manual entries take priority. |

Select Wi-Fi 预设 on the home screen to change networks. Configured networks are under 其他配置方式. Each mode keeps its own address.

**Test switch: Disable Network Validation**　NIU Wi-Fi output settings add a **Disable Network Validation** switch, off by default. Turn it on, then enter **Local IP Address** below **Dashboard IP Address** (empty means Auto). When validation is disabled and a valid local IPv4 is entered, startup skips automatic local-IPv4 confirmation, interface/subnet route checks and automatic Bluetooth provisioning, and connects directly using the entered local and dashboard IPs. The system Wi-Fi interface must still actually own that address, or the TCP bind will fail. Turning the switch off or clearing the local IP keeps the original validation flow.

**Wi-Fi management**　Scan a Wi-Fi QR code at the top of Wi-Fi management. Tap a saved network to select, long-press to edit, or swipe left to edit or delete. Entries created in phone hotspot mode have a concentric ring icon. Android native P2P still uses device discovery.

**Keep me signed in** defaults to on. The app protects the sign-in record with iOS Keychain or Android Keystore and never stores the plaintext password. It tracks access and refresh token expiry separately. On a cloud read, the app can use a valid refresh token to renew access within 60 seconds of expiry. If the entire access token lifetime is 60 seconds or less, the app waits for expiry or rejection to avoid renewing on every read. With no known deadline, it waits for an explicit authentication failure. The app retries the original read-only request at most once. Temporary network, rate-limit, server or parsing failures preserve the session and BLE credentials.

**Automatic sign-in** defaults to off and requires Keep me signed in. When enabled, the next explicit sign-in also stores the account and MD5 password digest in encrypted form. The app tries the digest once if the server rejects the refresh token or if access has expired and no usable refresh token remains. A rejected password such as status 20014 stops automatic attempts and requires manual sign-in. The digest can be used to sign in, so protect the device. Turning either switch off, removing credentials or switching vehicles clears the matching login records and fallback material. Opening the app, returning to the foreground or entering the ride dashboard requests a ticket refresh on demand for the bound vehicle. The dashboard shows the local weekday and time separately from trip duration.

All NIU Wi-Fi models can use phone hotspot mode. Once the dashboard IP is known, transient connection failures are retried for up to 45 seconds with gaps of 1, 2, 3 and then 5 seconds. Optional low-bitrate adaptation caps the stream at 15 FPS and 1 Mbps, reduces the rate towards 5 FPS under pressure and gradually recovers within the selected limits.

### BLE provisioning and Wi-Fi transport

1. Check the vehicle and Bluetooth preset. A reachable phone hotspot route still requires current BLE v21 authorization. In phone hotspot mode, starting projection can send the hotspot details to the authorized vehicle automatically. Shared-network setup still uses a separate confirmation.
2. Phone hotspot setup requires an authorized BLE v21 channel. A v20 account record can authorize the same vehicle over v21 without changing the saved credentials. A v20-only instrument cannot use this setup. Other connection modes keep their own protocols.
3. The app submits hotspot details once and polls every second for up to 18 seconds. After explicit acceptance, a connected instrument with a valid IPv4 address and matching local route can be probed on port 11119 if TCP status is absent. Connection and start retries share a 90-second budget. A valid 06/07 frame can omit status. Explicit refusals stop startup. FX Pro 2025 combines SPS/PPS with IDR in phone hotspot mode and retains the selected video quality.
4. Manual phone hotspot profiles use Keychain on iOS or encrypted local storage on Android. Android keeps system-generated hotspot credentials in memory. The provisioning payload has no additional application-layer encryption. Prefer a temporary password.
5. The sender prepares an IDR with SPS/PPS before starting navigation over TCP 11119. Compatibility mode tolerates silence. A verified refusal stops both modes. The app supports heartbeats, timeout checks, bounded retries and a best-effort stop frame.

For dashboard or compatible Wi-Fi, both apps prefill `NIU Link+ XXXXXX` for a new network. Replace XXXXXX with the actual suffix or enter the full network name. When connected to NIU Link+, Android can suggest the current SSID for a new dashboard preset. On iOS, tap 读取当前 Wi-Fi 名称 at the top of Wi-Fi 管理. This requires system permission. Password reuse is limited to a matching local preset. Scan a QR code or enter the password for first use.

**Using multiple dashboards with one phone.** Select the vehicle and model, then check its hotspot in Wi-Fi Management and its device in Bluetooth Management. Both networks can stay saved. The app remembers dashboard Wi-Fi choices by vehicle and model when the vehicle is known. If no network is checked after an upgrade, select the saved entry again. Manual choices take priority over automatic matching. If a Bluetooth device conflicts with the vehicle binding, check the vehicle and device before trying again.

For direct Dashboard Wi-Fi on iOS, join the matching hotspot in Settings. CarPlay uses the checked profile at startup and on reconnect. If the selection is missing or invalid, select it again. Standalone maps and instruments can use the current network.

Saved presets and network history belong to the phone. Check the vehicle status and address over an authorized connection. Disconnect the vehicle from its previous network before sending a different configuration.

After confirming a stable image, stop projection and select 保存实测参数 in the output settings. Restore or clear the local settings for that model at any time while stopped. Wi-Fi records also distinguish connection modes. The records exclude credentials.

**Starting projection.** Phone hotspot setup checks authorization, association and TCP readiness before resuming the requested source. The optional start-after-setup checkbox applies to manual provisioning flows.

**Android local-only hotspot.** Grant the requested permissions when selecting phone hotspot mode. This network is for local communication only. Retry or choose a manually configured hotspot if creation fails.

**Bluetooth projection on iOS.** For local CarPlay, connect the iPhone to an external Wi-Fi network. The iPhone’s own hotspot cannot substitute for this connection. The dashboard receives the image over Bluetooth. Maps and ride dashboards skip this Wi-Fi check.

**Vehicle testing is still needed** for BLE activation of the dashboard AP and standalone provisioning of phone and shared networks. TCP readiness and a successful write cannot confirm a visible image. A lost link can prevent the dashboard from receiving the stop request.

## NIU video settings

### Dashboard profiles and connection settings

Park first and confirm that the dashboard supports Wi-Fi projection. Choose a [dashboard profile](#supported-devices) before adjusting the settings. NXT Hyper 2024 also offers 800×336. The NX Wind Pro 2026 profile uses timestamp and countdown framing with CRC16 in legacy Wi-Fi Direct mode; its fresh/reselected iOS default is the Wi-Fi Direct (P2P) compatibility connection (standard countdown, `00 00` checksum).

On **Instrument Wi-Fi**, iOS and Android first use the vehicle’s configured transport. If TCP connection, startup confirmation or the first frame write fails, the app can reopen the same Wi-Fi route and target IP with the iOS NX Wind Pro compatibility handshake. This switch is skipped if compatibility is already active, the dashboard explicitly refuses, the user stops or the first frame has been written. The saved mode, SSID and vehicle settings stay unchanged.

All NIU Wi-Fi model presets request a **60 FPS source** by default. The 2025 NX Pro, FX Pro, NXT Ultra and FXT Ultra default to compatible Wi-Fi on iOS and phone hotspot on Android, with 60 FPS output and fixed 6 Mbps with model-specific startup and heartbeat settings. Saved custom values and unmodified legacy stock migration are handled separately; a custom 15 FPS / 1 Mbps value is not blanket-rewritten. U3 Pro 2026 uses **480×192**. You can still enter a custom size. Its fresh selection uses instrument Wi-Fi with 60 FPS, 6 Mbps, 60 FPS source and 2 s GOP.

**CarPlay Source Canvas Scale (iOS, NIU Wi-Fi only)**: Auto (default), 1.25×, 1.5× or 2×. This manually enlarges the CarPlay source canvas without changing the sent resolution, frame rate or encoder. It is saved locally per model and resolution and takes effect on the next CarPlay start. Higher scales increase load. Standalone maps, ride dashboard and Bluetooth output are unchanged.

### Standalone navigation

**Standalone maps on iOS** let you choose Apple Maps or AMap for the route service (search, directions and rerouting). The street layer is saved separately per route service: Apple Maps defaults to OpenFreeMap (upgrading switches the former Apple street layer to OpenFreeMap), and AMap defaults to the AMap basemap; either OpenFreeMap or AMap can be selected under both route services. Switching the route service loads that route service's saved basemap preference. Changing the street layer preserves your route and progress. Preview shows trip totals. Off-route warnings start when you start navigation.

Displaying Apple directions on another provider’s map is subject to [Attachment 6, section 2.4 of the Apple Developer Program License Agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/). This combination is experimental. No separate authorization has been confirmed. Pair Apple directions with an Apple map for distribution.

**Apple cycling route coordinates** — Some Apple cycling routes in mainland China may return GCJ-02 polylines. The app converts each route to WGS84 when the request fix is fresh and accurate, the route start shows a plausible mainland shift, and inverse conversion improves the start substantially. With location accuracy from 25 to 65 m, a larger improvement is required. A conflicting alternative does not block normalizing a clearly shifted primary route, and already aligned or ambiguous data keeps raw coordinates. Stale or invalid request fixes try a fresh response-time fix, and if coordinates still cannot be verified, planning is cancelled or the previous route is kept instead of navigating a possibly shifted polyline. After normalization or proven alignment, Apple search destinations and recent destinations store canonical WGS84 while keeping native coordinates for reusing the original Apple search and merging matching same-name legacy native history. AMap routing always consumes WGS84, legacy destination history stays unchanged, and unverified new Apple destinations are not used as AMap WGS84. OpenFreeMap and AMap backgrounds use the same normalized coordinates, and GPS is never shifted.

- **OpenFreeMap (default for Apple Maps route service)** requires no key. The current view loads first. With basemap caching and preloading enabled, the app also requests tiles along the next 2 km of your route during navigation. Preloading follows the new route after rerouting and stops when you end navigation or turn off the switch. Requests disclose the approximate areas you view and preload to the provider. Lock-screen refresh depends on background location, execution time and connectivity. Map credits go to [OpenFreeMap](https://openfreemap.org/), © [OpenMapTiles](https://openmaptiles.org/) and © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright).
- **AMap (default for AMap route service)** uses [AMap static maps](https://lbs.amap.com/api/webservice/guide/api/staticmaps/). Selecting AMap for the street layer or routing reveals a shared Web Service key field and consent switch. The key is stored in the local Keychain. Both a key and consent are required for online AMap requests.

Speed, turn and arrival panels follow the map theme, with dark text on white by day and white text on navy at night. Alternate routes use outlined sky-blue dashes. Compare addresses and straight-line distances before choosing a destination. The optional motorcycle plate is stored encrypted on this device and can be cleared. Sending it to AMap for motorcycle routing and rerouting requires separate consent, which resets on edits. The slider above Map weather adjusts preview and navigation panel transparency. It defaults to 34% and is saved locally.

### NIU custom projection profiles and cross-platform config files

- The 车型预设 page shows a dedicated **小牛投屏** section above **小牛 Wi-Fi 投屏**, using the NXT Hyper vehicle icon for the add row and saved custom rows. It contains **自定义**, multiple saved Wi-Fi custom rows, and Bluetooth custom rows. Each row shows its name, resolution/FPS/bitrate/connection-mode or Bluetooth-version/strategy summary, and checkmark. Swipe left or long-press a Wi-Fi custom row for **分享 / 编辑名称 / 删除**, and deletion asks for confirmation. Bluetooth custom rows are created from built-in model factory defaults and can be deleted by swiping left or long-pressing, without sharing or renaming, while their version or transport strategy is adjusted in 蓝牙预设. Deleting a Bluetooth custom row removes only that custom record and keeps Bluetooth devices, bindings, Wi-Fi, credentials, other presets, and models. If it is currently selected, the same model's built-in preset takes over without connecting automatically or switching modes. These actions are disabled while projecting, waiting for network or casting independently, matching the existing lock rules.
- Tapping **自定义** opens a cancellable picker of all built-in NIU Wi-Fi and Bluetooth models and copies only the chosen model's factory defaults (Wi-Fi includes connection mode and video parameters; Bluetooth includes the default Bluetooth generation, automatic strategy, and image size/quality/interval), never current settings, network bindings, device bindings, or credentials. Choosing a Wi-Fi model keeps the existing naming flow and immediately selects the new custom preset. Choosing a Bluetooth model confirms before creating or replacing that model's single custom record, and confirms resetting shared image/send settings to factory defaults when they were modified, without touching other models or bindings. Later parameter edits write back to the same custom profile. If a built-in vehicle profile is selected, the first real manual parameter change and save automatically creates one custom profile named “original model name 自定义” (duplicates get a numeric suffix) and moves the checkmark to it; built-in configuration and its saved advanced/margin settings are not overwritten. Later edits update only that same custom profile. Selecting the same value, cancelling, initialization, reloading, runtime status/preview updates, account recommendations and global/per-vehicle Wi-Fi auto-match do not create profiles. Each custom profile is stored locally with its own UUID; multiple profiles for the same model are supported.
- Tapping a custom row restores its complete saved effective settings, underlying model identity/protocol policy and explicit connection mode without touching independent system/network credentials, Wi-Fi preset bindings, hotspot passwords or other models' bindings, and never starts projection or initiates a network connection. Selecting a built-in row restores the built-in profile and clears the custom checkmark without changing saved custom copies. Deleting the selected custom safely falls back to its corresponding built-in profile; deleting another row keeps the current selection.
- **Share** writes a real `.cwprofile` file and presents the system share/save-to-Files sheet with an iPad popover anchor. **Import from file** at the top of the model list uses the native document picker, caps input at 64 KiB, validates strictly, then shows an editable name and model/mode/parameter preview for confirmation before adding and selecting a new local profile. Blank names are rejected; duplicate names get a numeric suffix and existing profiles are never overwritten. Corrupt data, missing/unknown fields, wrong types (booleans reject integers), unsupported format/version or out-of-range values are rejected with a reason and leave state unchanged. Import never opens a network connection and preserves local network bindings, credentials and private permission settings.
- The fixed JSON root has `format = carwithin.niu.preset`, `version = 1`, and exactly these keys/types: `format, version, name, model, mode, width, height, fps, sourceFps, quality, mbps, gop, fragmented, fragmentDelayMs, autoRefreshMs, afterMotion, sps, packet, crc16, strict, heartbeat, heartbeatInterval, heartbeatTimeout, idleHeartbeat, mergeKeyframe, compatibility, adaptive, watchdog, staticSeconds, style, glow, encoding, delayEnabled, delayTenths`. `model` is one of `nxtHyper / nxWindPro2026 / nxHyper / nxPro2025 / fxPro2025 / nxtUltra / fxtUltra / u3Pro / generic`; `mode` is `instrument / p2p / hotspot / joined`; `style` is `breathe / water / dim / black`; `quality 0...4`; `mbps 0 (auto) or 1...6`; `gop 1/2/3/5`; `sourceFps 0/30/60`; `fps 0 (auto) or the app's supported standard rates`; `packet 0 countdown / 1 timestamp-offset / 2 timestamp-countdown`; `delayTenths 1...20`. Advanced fields still carry complete valid values when disabled. The shared whitelist excludes SSID, passwords, IP, Bluetooth data, vehicle/account credentials, VIN, service keys, location, permissions and global options; local records may additionally retain safe platform-only fields such as the underlying built-in preset, aspect compensation, reply logging and NX direct startup policy. Both ends validate the same fixed fixture; `compatibility` represents the corresponding platform's compatibility switch, and unsupported cross-platform combinations keep explicit values for review rather than silently changing protocol or connection mode.

### Wi-Fi Direct (P2P) compatibility connection (NX Wind Pro 2026 / NX Hyper)

- The compatibility connection switch controls the P2P handshake and framing per model. On iOS, NX Wind Pro 2026 defaults to P2P compatibility. For NX Hyper 2024, use dashboard Wi-Fi on iOS and a phone hotspot on Android.
- Handshake reuses `05/09` → 350 ms → `05/07` without waiting for `06/07`; an explicit valid refusal/occupied status still stops writes immediately with no automatic retry. Legacy NX timestamp/CRC policies, forced BLE flows or stale presets cannot override it.
- Wire framing is standard countdown: 4096-byte fragments, `03 05` + six `00` bytes + 3-byte full-frame length + 2-byte countdown + data + `00 00 96`. Disabling compatibility restores the legacy P2P timestamp countdown/CRC16 and NX startup policy.
- All NIU Wi-Fi Direct (P2P) sessions send a heartbeat every 2 s after the first frame and disconnect after 30 s without a valid reply. Strict start still requires an acknowledgment before video. Adaptive fragment pacing (default on) maps `<8 / <16 / <24 / <32 / other KiB` to `0.5 / 1 / 2 / 4 / 6 ms`, with the user's fragment delay as the lower bound; disabling uses the saved fixed delay.
- The link watchdog (default on) arms only after the first frame is written and resets per connection: 20 s without data outside P2P, fresh source within 2 s but over 4 s without successful write, or pending TCP bytes over 96 KiB for over 3 s safely trigger reconnect. Active delay adds a timeout allowance. Explicit refusal handling and legacy policies remain intact.

### Wi-Fi output settings (iOS and Android)

- Open **Settings → Wi-Fi Video**. Adjust compression under **Quality & Encoding** and **Large Frame Protection**. Set adaptive pacing and active delay under **Packet Pacing & Delay**. Under **Display & Layout**, enable **Custom bouncing pattern** and import a PNG or a green-screen clip up to 5 seconds long. The pattern appears immediately by default or after 5–30 seconds of inactivity. It works with idle refresh off and pauses during active delay. Stall recovery and supported keepalive controls sit next to the dashboard heartbeat settings. Settings are saved per model for the next start. BMS composition stays enabled.
  - **Efficient video compression** defaults to on for every NIU Wi-Fi model, including older settings without this key. Turn it off per model to restore the original encoder behavior on the next start. H.264, resolution and startup settings stay unchanged. Sustained small changes cap output at 30 FPS and nearly static scenes at 12 FPS. Fast motion restores the existing limits. User limits, hotspot throttling, network feedback and large-frame protection remain in effect. Compatible Android 15+ encoders can prioritize high-contrast edges.
  - **Large frame protection** is on by default for all NIU Wi-Fi models. For frames over 60 KiB, the encoder can retry up to twice at a lower bitrate. The 32 KiB target is a best effort. Upgrading preserves custom settings and keeps protection off if you disabled it.
  - **Bluetooth image projection** uses a separate JPEG path. Android screen sharing, CarLife, map and ride dashboard sources now use pixel snapshots directly, as iOS already does for its sources. HD, fallback and retry encodes use the same original pixels.
  - **Static dynamic refresh**: off (default) / 5 / 8 / 10 / 15 / 20 / 25 / 30 s; breathe, water, dim or black effect; independent white glow ring default off. Breathe/water continuously refresh at a 10 Hz time phase once real stillness reaches the selected seconds (no redraw of the same phase; 10 Hz when the frame-rate cap allows): brightness follows a 5 s ±3% cycle, water follows an 8 s circular orbit, and the ring is a soft white radial glow on the opposite orbit (alpha 0.06→0, radius 0.55 of the short side, no fixed stroke), drawn only for breathe/water. Dim applies a 0.12 dark overlay; black sends a single frame then immediately restores the original image with a forced keyframe; neither draws a ring. While static effects are configured (including waiting for stillness), periodic soft refresh is suppressed so the 3 s timer cannot reset stillness detection. Motion exits immediately and requests a keyframe; active delay pauses auto-refresh and effects; disconnect/switch clears state. Real encoded output (including BMS) and original orientation/aspect are preserved; off causes no extra frames or memory.
  - Under **H.264 level**, **Follow system (default)** keeps the original SPS level. **Smart match (compatibility mode)** selects 2.2 or 3.0 based on resolution and frame rate. Manual levels remain available.
  - **Keyframe interval → Static animation optimization** reduces periodic keyframes during static effects using a 60-second GOP. Motion triggers a new keyframe. This option does not enable static refresh or change your normal keyframe interval.
  - Both options default to off. An enabled legacy 1.5.44 switch restores both. Presets with different values for these two options require an updated app to import.
  - **Active delay** (default off, 0.1–2.0 s in 0.1 steps, default 0.5 s): delays real frames and warns about navigation/input lag; bounded monotonic queue buffers compressed frames, preserves strict order, never blocks source/stop threads, clears on disconnect/switch, and pauses periodic/motion refresh and static effects while delaying. Applies to CarPlay, independent maps and ride dashboards.
  - **Background location keep-alive (legacy per-vehicle P2P)** (default off): retained for compatibility, only used in NIU P2P compatible sessions. The global switch lives in Settings > Background & PiP; the two are independent but share the location component and permissions. See the global section below.
  - **Auto use current Wi-Fi (per-vehicle P2P)** (default off): retains the legacy per-vehicle logic; only matches an already saved preset with the same current SSID that belongs to this vehicle's history and binds it to the P2P independent key; never reads system passwords or touches phone hotspot/legacy instrument Wi-Fi/joined network bindings. It is independent of the global “Auto-match current Wi-Fi” switch at the very bottom of the Wi-Fi Presets page.

### Global convenience settings

- A manually chosen Wi-Fi preset takes priority for this session, including when resuming the app or restarting projection. Turn auto-match off and back on to resume matching.
- **Global “Auto-match current Wi-Fi”**: at the very bottom of the Wi-Fi Presets page, shown with or without saved presets, persisted default off, independent of model, P2P and the legacy per-vehicle switch. When enabled, on page appearance, returning to foreground, toggling it on and before a suitable start, it exactly matches the real current SSID against existing app Wi-Fi presets and updates only the global preset selection/display for launch; passwords come only from the app Keychain. It applies to standard presets and instrument Wi-Fi, not just P2P; it never auto-connects, creates networks, changes connection modes or overwrites phone hotspot, Wi-Fi Direct (P2P) independent bindings or other per-vehicle manual bindings. Reading the real SSID requires location permission and precise location; no permission, no match, running/editing/switching states or stale async results keep the original selection. The per-vehicle P2P option remains independent.
- **Manual “Use current Wi-Fi”**: in the same bottom section. If the current SSID is already saved, it selects that preset and loads a password only from the app Keychain (if present); if not saved, it prefills only the name in the add-edit page. It never automatically saves passwords or presets, and never reads system Wi-Fi passwords; backing out without entering credentials does not save a preset.
- **Global “Background location keep-alive”**: enabled by default for every model under Settings > Background & PiP. Existing opt-outs are preserved. The first projection requests location access as needed. With Always authorization, it runs during projection and keeps low-accuracy location updates for background survival, not limited to NIU P2P; it releases immediately on stop, disable or revoked permission. The switch also enables GPS speed updates during Ultra projection. Neither service saves or uploads coordinates or tracks. Map location, background audio, PiP and the legacy per-vehicle P2P option are unchanged. Real platform limits: iOS may deny/revoke Always permission, throttle background work or suspend the app; enabling it does not guarantee the connection never drops. Denial or downgrade automatically disables the option with a notice.
- The usage guide remains available in Settings without a startup prompt.
- **Fullscreen exit button fade**: the fullscreen “Exit fullscreen” button fades to 0.3 opacity over 0.3 s after 5 s idle and remains tappable; touching the picture immediately restores opacity 1 over 0.18 s and resets the 5 s timer, and tapping the faded button still exits. Original touch forwarding, gestures, rotation, safe-area layout and accessibility labels are preserved; the timer is cleared on exit, stop or deinit.

### BMS overlay and display-area bounds

- The existing real BMS overlay switch, position and size are reused in the actual NIU CarPlay/CarLife stream and all independent map/ride-dashboard/screen-share streams, composed into the encoded frames without duplicate overlays or fabricated readings. With no valid reading the existing waiting/hidden behavior applies; turning it off removes the card. BMS readings still depend on actual BMS access; background operation keeps existing authorization, keep-alive and system-permission flows and enables no new permission-gated options by default.
- NX Wind Pro defaults to a 32 px top margin, NX Hyper to a 48 px top margin and NX Pro 2025 to a 16 px bottom margin only when the source canvas can still retain the original 320 px minimum area. U3 Pro defaults to full screen (its 480×192 source canvas upscales to 960×384 without deducting another 48 px). The global `DisplayViewArea.rect` rule stays unchanged, existing margins and legacy keys are respected, and model-scoped margins do not leak across models.
- These compatibility flows, BMS composition and new defaults still need vehicle verification. Android scope and platform differences are noted above.
- The log page offers an optional default export folder (disabled by default; manual redacted export only to the user-selected folder, falling back to the system share sheet if stale/unwritable, never auto-uploaded). The usage guide entry stays in Settings and never auto-opens. Convenience Wi-Fi actions reuse existing pages without changing phone-hotspot or P2P defaults.

| Connection setting | Behavior |
| --- | --- |
| Navigation start confirmation | Dashboard Wi-Fi starts immediately by default. Phone hotspot waits up to 5 seconds for the dashboard to confirm each start attempt. |
| Periodic heartbeat | Optional for dashboard Wi-Fi. Phone hotspot only sends an optional idle heartbeat after more than 3 seconds without writes. |
| Heartbeat interval | Dashboard Wi-Fi supports 1, 2, 3 or 5 seconds. |
| Heartbeat timeout | Dashboard Wi-Fi supports off, 10, 15 or 30 seconds. Phone hotspot monitors incoming `06/09` replies with an 8-second timeout when enabled. |
| Dashboard reply log | The four 2025 phone hotspot profiles disable reply logging and outgoing heartbeats by default. |

If the dashboard accepts navigation but stays blank, check the video dimensions first, then try another packet format. A Wi-Fi acknowledgment does not establish a Bluetooth vehicle session.

### Video and packet settings

The four standard sizes are 800×336, 800×480, 480×192 and 1024×600. Standard profiles request **H.264 at 60 FPS and 6 Mbps**. The NX Wind Pro and NX Hyper P2P compatibility defaults also use a 60 FPS source, 1 s GOP for Wind Pro or 2 s for NX Hyper, adaptive fragment floor 1 ms, 3 s auto-refresh, optional refresh after large motion and stall reconnect. Actual performance depends on source frames, hardware, Wi-Fi and dashboard firmware. Existing saved values are retained. Select the profile again to apply its defaults before customizing.

**Map cadence (2–6 FPS)** uses speed while the app is in the foreground with an existing location grant. It schedules frames every 500 ms when speed is unavailable.

Select **Dynamic (10–60 FPS)** and restart projection. The app reduces the target rate when the picture stays still and raises it during sustained changes. With the source rate set to **Auto**, the app requests 30 FPS for fixed output up to 30 FPS and 60 FPS for higher or dynamic output.

| Independent control | Options |
| --- | --- |
| Output frame rate | 10, 13, 15, 20, 30, 40, 50 or 60 FPS, Map cadence (2–6 FPS), or Dynamic (10–60 FPS) |
| Bitrate | Fixed 1–6 Mbps or automatic. Quality affects automatic mode only. |
| Restart projection | After independent projection stops, Android verifies the P2P group again. If the dashboard stays connected, start projection directly. If the link is lost, scan and select it again. Disconnect the dashboard first to change devices. |
| Display margins | Adjust independently under Display Area. Maps and ride dashboards adapt to the visible area without changing the encoded resolution. Android applies margins immediately, including screen mirroring. Phone previews of maps and dashboards show only the usable content. The inline CarPlay preview on iOS also omits app-added padding. On iOS, restart the independent map or ride dashboard to apply changes. NX Wind Pro defaults to a 32 px top margin, NX Hyper to a 48 px top margin and NX Pro 2025 to a 16 px bottom margin only when the original 320 px minimum fits; U3 Pro and other models default to full screen. Margins are saved per model without leaking to other models. |
| Keyframe interval | 1, 2, 3 or 5 seconds (default still 1 s; compatibility models stay at 2 s), wired through settings, persistence, measured snapshots, real encoding and send layers. A refresh can trigger a keyframe sooner. |
| H.264 level | Follow system (default) keeps the encoder's declaration. Smart match (compatibility mode) selects 2.2 or 3.0. Manual 2.2, 3.0, 3.1, 3.2, 4.0 or 4.2 changes only the SPS level declaration. Decoder capabilities stay the same. |
| Packet format | Countdown, timestamp with byte offset, or timestamp with countdown |
| Fragment checksum | Countdown supports CRC16 or `00 00`. Timestamp with byte offset omits the checksum. Timestamp with countdown always uses CRC16. |

Dashboard Wi-Fi uses countdown fragments and zero checksums by default. Select CRC16 in the fragment settings if required. Strict start, periodic and idle heartbeats, timeout detection, reply logging and compatibility mode are off by default. Compatibility mode temporarily restores the legacy handshake, zero checksums and disabled heartbeats. Editing a transport parameter exits compatibility mode.

The default dashboard handshake sends `05/09`, waits 350 ms and sends `05/07`. Strict start sends only `05/07` and waits for `06/07`. An explicit refusal stops startup in either mode.

**Former 2025 NX experimental profile** users can select 800×480 with timestamp and byte offset. The original trial used 15 FPS and 1 Mbps. All three formats carry up to 4096 bytes of video per fragment.

Both platforms offer per-fragment writes, an adjustable delay of 0–100 ms, scheduled refresh, refresh after large changes, manual refresh and TCP reconnection. For a stalled picture, try a manual refresh first. For stutter, try 30 FPS while keeping the other controls unchanged. If the TCP connection works but the screen stays blank, check the size and packet format.

## NIU Bluetooth

- In 蓝牙预设, NIU Link devices appear first. Verify the device identifier before saving a preset. The app can try to connect before Bluetooth projection. The preset remains accessible with Wi-Fi output selected.
- **Bluetooth management → Prefer Account Vehicle Summary When Saving from Scan** is on by default. When enabled, saving a nearby device that is exactly bound to the current vehicle uses the account vehicle summary (model, color, SN suffix) as the preset name; turning it off or saving a device not bound to the current vehicle keeps the Bluetooth advertised name. This only changes the local display name and does not alter the device digest, binding, or auto-connect.
- On iOS, when using Magic Wheel with NXT Hyper over Dashboard Wi-Fi and both the account and dashboard use Bluetooth 20, the first connection asks you to check the vehicle and Bluetooth preset if no verified pairing is available. While parked, check both and select **Try vehicle authentication**. Only successful authentication saves a pairing. Skipping keeps Wi-Fi projection running. If the diagnostic log reports a Magic Wheel pairing conflict, check the selected vehicle and device. For a replacement dashboard, connect manually and authorize the vehicle in Bluetooth management.
- In 蓝牙管理 scans, the list shows exactly bound or selected devices first, then a NIU Link section, then other devices. The section is a display-only name hint: late-arriving names update it live, and names and RSSI never identify the vehicle, bind credentials or trigger automatic connections.
- In Bluetooth Images, adjust dimensions, the image limit (1024–9216 bytes), first and subsequent JPEG quality, pacing, fragment size and acknowledgment groups. Duplicate frames can be skipped. The negotiated MTU and dashboard replies affect throughput.
- Width and height each range from 64 to 1024 pixels. Quality ranges from 1% to 100%. The default interval is 300 ms and the setting accepts 0–60000 ms. A zero interval still waits for a full acknowledgment. The maximum fragment size is 64–501 bytes and each group has 1–30 fragments. 按片数调整间隔 adds 100 ms for 7–8 fragments or 200 ms for more than 8.
- 自适应传输 is off by default. A retransmission or a confirmation taking at least 900 ms reduces the subsequent JPEG byte budget and quality and adds a delay. Three consecutive replies within 500 ms without retransmission start gradual recovery. First frames, forced refreshes and single images retain the configured starting quality. The app uses confirmed bytes and transfer time to adjust the budget within your limit.
- The Bluetooth card reports confirmed FPS, average confirmation latency, effective KiB/s, fragment retry percentage and target size. The display refresh rate can differ. After a failed speed transition the app limits the verification retry to one, continuing at the original speed only if confirmed.
- 有限自动重连 is off by default. After an unexpected disconnect during continuous transfer, the app can retry the bound dashboard up to three times and renew authorization. Stopping manually, changing profiles or denying authorization ends recovery. Android screen capture needs fresh user consent.
- The single-image test opens on the CarWithin logo. Swipe the preview or tap a selector to switch between the logo, demo route and RGB bars. Each selection is encoded locally using the current settings. Switching images never sends them or requires CarPlay or CarLife. Review the preview before sending. Actual transfer requires an authorized image channel. Continuous projection converts local frames to JPEG, checks transfer replies and retransmits missing fragments.
- Export the full log from Diagnostics & Logs for Bluetooth connection, authorization and transfer details. The app recognizes protocols 10, 20 and 21. Image transfer needs a compatible business module. Protocol 21 network setup alone does not enable image transfer. Automatic speed changes require status reads, switching and verification support.
- For stutter, reduce the byte limit or subsequent JPEG quality one at a time. If the sample fails, check authorization, image channel readiness and the first transfer acknowledgment.

## Diagnostics

Under Heartbeat and reconnection in NIU Wi-Fi settings, Frame write timeout protection and Reauthorize the same vehicle after disconnection are independent. Both default to on and take effect on the next stream. Turning off frame protection preserves the existing link checks. Reauthorization is available only for Android Phone Hotspot and iOS Compatible Wi-Fi. Each interruption allows one attempt lasting up to 15 seconds. On iOS the app must be in the foreground with the phone unlocked, the original vehicle must have an exact Bluetooth binding and video must have been sent successfully.

With frame protection on, NIU Wi-Fi video writes have a per-frame deadline of about four seconds. Intentional playback delay and configured fragment pacing are counted separately. In Compatible Wi-Fi and Android Phone Hotspot modes, adaptive control reduces the frame rate and bitrate limits under pressure and gradually restores them after stable writes. With latest-frame priority on and intentional delay off, encoder output older than 350 ms is skipped until a keyframe with parameter sets can resume the stream. A static scene alone does not trigger the write deadline.

After successful CarLife projection over an Android phone hotspot, if both Bluetooth authorization and TCP are lost, the app can reauthorize the same vehicle and verify the cluster address within the existing five-attempt budget. It requires the original setup session, Bluetooth permission and a working hotspot. The address check is read-only and never resends the hotspot password. Manual targets, changed identity, a busy vehicle, manual stop or failed verification prevent this takeover. The automatic stop preference still applies. The home widget distinguishes a local preview from an active cluster stream.

Search exported logs for `NIU video`. The startup line includes `efficientVideo` for efficient video compression and `lowBitrate` for low-bitrate adaptation. During transmission, summaries show phone-side processing and write times, queue bytes, cumulative skipped frames and reply age about every ten seconds. Negative values mean unavailable. Actual display time requires observation on the cluster.

- **Automatic credential refresh**. iOS defers automatic refresh during Bluetooth scans, connection, authorization and reconnection. It resumes when Bluetooth is idle and the account and vehicle still match. Android also defers refresh during projection or an active Magic Wheel session.
- **Bluetooth device selection**. Android checks the device address and lists same-name devices with different addresses separately. For Bluetooth 20 and 21, iOS checks manufacturer data for the full vehicle MAC and groups address matches separately from name hints. Image projection, Magic Wheel and provisioning keep the selected preset and the existing checks when the advertised address is unavailable. A name alone cannot authorize a vehicle.
- **Android Wi-Fi projection**. Automatic vehicle ticket refresh waits for setup and Magic Wheel BLE links to close, then runs once. Manual updates and vehicle changes still trigger identity checks. Diagnostics record why the BLE link closed.
- **Bluetooth authentication**. Logs check the selected credential, Bluetooth preset and local binding separately and report the credential source. D4 and F4 are reply types. Look for the authentication step and error subcode to identify the cause. Without a subcode, the cause is unknown. In dashboard Wi-Fi mode, the auxiliary wheel connection does not configure Wi-Fi.
- Open Settings → Diagnostics & Logs → Logs on either platform to enable Debug Mode or export logs. Tap 导出普通日志 to export app and Bluetooth diagnostics; tap 导出完整日志 to show a sensitive-information confirmation; after confirmation it additionally saves raw Bluetooth and network transmit/receive data (HEX, up to about 4 MB). Full logs may contain accounts, passwords, tokens or hotspot names; check and redact private information before sharing.
- **Vehicle Bluetooth not activated (D4 03)**. Park first. If the vehicle prompts you to pair, press the right READY (start) button three times in a row, then tap **Reconnect**. The app checks the selected vehicle and dashboard again. Retrying the wheel connection leaves instrument Wi-Fi projection running. The activation message remains visible if the link drops immediately. After dismissing it, start a new connection when ready.
- **Selecting a vehicle.** Both regions check My Devices first. Confirm the model and serial number suffix even if just one vehicle appears. The app skips accessories. If it finds no usable vehicles or the service is unavailable, it checks the original list in the same region. It does not switch lists on access denial or rate limiting.
- **Vehicle list unavailable after sign-in**. Check whether the failure occurred while signing in or loading vehicles. Each tap submits one sign-in request. For certain connection errors the app retries the list once after 650 ms. If the service is unavailable or rate-limited, wait and tap **Retry vehicle list** to reuse your valid session without submitting your password again. The previous vehicle stays selected until the new one is saved. A session-only sign-in expires when you restart the app.
- **Dashboard resolution**. Formats such as `480×272`, `480*272` and `480 x 272` are equivalent. Select the preset manually if the reported dimensions are unreadable, inconsistent or incompatible with the preset. When dimensions are absent, the app uses the model and its reported capabilities.
- **Compatible Wi-Fi recovery**. When enabled, recovery allows up to five checks within a shared 75-second window per outage. Check whether the video source has sent a frame, the dashboard has acknowledged startup and the first frame has been written. An explicit rejection or a manual stop ends retries.
- **Bluetooth images and navigation**. Compatibility mode sends the latest pending direction between images. Logs separate local writes, the final acknowledgement and confirmed groups. A final acknowledgement alone cannot resolve an earlier missing group. Check the dashboard for the actual picture. Prompts still use six fields while the compact field mapping awaits verification on a vehicle.
- Basic logs use up to 512 KiB. Debug mode keeps up to four daily files of 4 MiB each. Connection and key Bluetooth events remain on the device across restarts. Up to 16,384 detailed Bluetooth events stay in process memory. Clearing local history leaves previously exported files intact.
- Record the time, dashboard firmware, output size, packet format and checksum. Keep private vehicle identifiers and keys out of reports.

## Build from source

For a local build, open `TDSCarKit.xcodeproj` on macOS with Xcode or open `android/` in Android Studio with JDK 21 and Android SDK 37. See the [iOS build and signing guide in Chinese](README.md#从源码构建), [Android guide](android/README.en.md), [upstream guide](README.upstream.en.md) and [NIU changelog](CHANGELOG-NIU.md).

All three workflows run only on manual trigger: in GitHub Actions, select the workflow and branch, then click **Run workflow**. After a successful build, download the files from that run's Artifacts. Official release packages are available under [Download and install](#download-and-install).

## Credits and license

Thanks to [xmz28](https://github.com/xmz28/CarWithin) for CarWithin, [DestroyerNo18](https://github.com/DestroyerNo18/Carwithin-NX2026pro5inch) for the NX Wind Pro 5-inch implementation (commit `8a24d92` referenced for the new compatibility flow; this repository does not claim vehicle verification from it), and [SakanaToT](https://github.com/SakanaToT/Carwithin-NX2025pro5inch) for the timestamp and offset format.

We thank the following projects for their work on CarPlay Ultra and secondary displays.

- [gautch29/linux-headunit](https://github.com/gautch29/linux-headunit) documented dual-display tests that informed our theme verification and layout choices for the center and cluster displays.
- Lasse Heitgres and the [f-io/LIVI](https://github.com/f-io/LIVI) contributors shared the vehicle state and UI synchronization implementations that guided our read-only vehicle data and cluster layout support.
- [Altair571/Tarmac](https://github.com/Altair571/tarmac/blob/main/docs/CARPLAY_ULTRA.md) documented iPhone tests of the Vehicle settings screen. [mbt28/LEHU](https://github.com/mbt28/lehu) described Ultra negotiation with and without a theme.
- [rPlayAI/iCarCast](https://github.com/rPlayAI/carcast-public/blob/main/docs/icarcast-user-guide.md) illustrated dual-display sizing and interaction. [harman-f/MHI2 AltScreen](https://github.com/harman-f/mhi2_altscreen_carplay) and [DiPlay](https://github.com/shihabal3amri/DiPlay) informed our work on secondary navigation, display areas and accessory capability declarations.
- The [shilapi/xcertplay iAP2-rewrite branch](https://github.com/shilapi/xcertplay/tree/iAP2-rewrite) informed cluster layout, theme preferences and uiSync session resets and retries.

Thanks to [Wilsonpan0505](https://github.com/Wilsonpan0505) for sharing [CarWithin X NIU](https://github.com/Wilsonpan0505/carwithin-niu-wilsonpansys), including phone hotspot provisioning, dashboard startup and shutdown, and test results for the 2025 FX Pro and NXT Ultra.

Thanks to [riczs2022](https://github.com/riczs2022) for sharing the [CarWithNIU-U3Pro](https://github.com/riczs2022/CarWithNIU-U3Pro) source and test notes. They helped us compare how NIU dashboards acknowledge navigation requests, handle heartbeats and reassemble video frames.

Thanks to [BaesTheorem/niu-kqi](https://github.com/BaesTheorem/niu-kqi) (MIT) for the NIU KQi/Link BLE credential retrieval and two-step AES-128-ECB + MD5 handshake that this fork ports. Only the protocol and read-only credential retrieval are reused; no vehicle control commands are included.

Thanks to [PixelBull612](https://github.com/PixelBull612) for sharing [E-scooter](https://github.com/PixelBull612/E-scooter/): Reference for the NIU account sign-in protocol in mainland China.

Thanks to [fw867/hypercar](https://github.com/fw867/hypercar) for protocol and implementation references for the Samsung CarLife 4.1 connection page, generic system CarLife+, and multi-brand car-link entry adaptation.

Thanks to [fython/wheelplay](https://github.com/fython/wheelplay) for implementation references for CarLife brand detection and connection adaptation.

This unofficial community fork is distributed under [AGPL-3.0](LICENSE). See the [third-party notices](THIRD_PARTY_NOTICES.txt) and [disclaimer](DISCLAIMER.md). Test while parked. Incompatible settings may cause corruption, a blank screen, overheating or a dashboard restart. Use only devices and software you are authorized to use.

## Support the maintainer

### ☕ Buy me a coffee

Open **Settings → Buy Me a Coffee** to see the NIU supporter list and development and testing credits below LuoJuly’s QR codes. Tap **Support CarWithin’s original developer** for the original edition’s QR codes, supporter list and credits. To update your NIU supporter name, use **Contact LuoJuly, the NIU developer** at the bottom of the NIU page. Emails go to LuoJuly.

I’m [LuoJuly](https://github.com/LuoJuly), the maintainer of CarWithin for NIU. Your test reports help me track down connection and projection issues across dashboard models. If this fork has helped you, you can support testing and development with a coffee.

| WeChat Pay | Alipay | Douyin |
| :---: | :---: | :---: |
| [<img src="docs/support/wechat.png" alt="LuoJuly’s WeChat Pay QR code" width="200">](docs/support/wechat.png) | [<img src="docs/support/alipay.png" alt="LuoJuly’s Alipay QR code" width="200">](docs/support/alipay.png) | [<img src="docs/support/douyin.png" alt="LuoJuly’s Douyin QR code" width="200">](docs/support/douyin.png) |
| [View full-size code](docs/support/wechat.png) | [Open Alipay](https://qr.alipay.com/2m610324rhm8pk2xfrsbmee) | [Follow me on Douyin](https://v.douyin.com/4rIBSVAOK9o/) |

Donations are optional and never affect downloads, features or updates. Starring the project, sharing your experience and [reporting issues](https://github.com/LuoJuly/Carwithin_NIU/issues) also help.

## Star history

Thanks to every rider and developer who has starred this fork!

<a href="https://www.star-history.com/?repos=LuoJuly%2FCarwithin_NIU&amp;type=date&amp;legend=top-left">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=LuoJuly/Carwithin_NIU&amp;type=Date&amp;theme=dark&amp;legend=top-left">
    <img alt="LuoJuly/Carwithin_NIU Star History" src="https://api.star-history.com/svg?repos=LuoJuly/Carwithin_NIU&amp;type=Date&amp;legend=top-left" width="100%">
  </picture>
</a>
