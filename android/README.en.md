# CarWithin for Android

**English** · [简体中文](README.md) · [CarWithin project home](../README.en.md) · [Android screenshots](../README.en.md#android-screenshots)

CarWithin receives the system CarLife interface on the same Android phone and provides local preview, touch input, and Wi-Fi Direct projection to compatible dashboards.

## Home and settings

The Android tabs are Home, Map, Dash, Cast and Settings. On Home, tap the vehicle card to select a NIU dashboard. Its profile determines whether projection uses Wi-Fi or Bluetooth. You can also choose a model in Settings → Vehicle & Connection → Projection Mode. Tap a map or dashboard preview on Home, or open its settings from the menu or search, to switch directly to that tab. On Android, screen mirroring settings open the Cast tab. Switching tabs leaves an active projection unchanged.

Open **Settings → Vehicle & Connection → Projection Mode → General Projection**. Android offers LAN Browser and uses CarLife as the video source. Connect the receiver to the same network, then open the address shown on Home in its browser. For browser audio, choose **Audio & Controls → Audio Output**, enable Wi-Fi audio, then turn on sound in the browser.

The vehicle card shows your dashboard preset and connection type. Home caches one angled photo of the selected scooter for both light and dark mode. If the new scooter has no available angled photo, Home uses the built-in mountain road cover. When signed out, Home reuses the last cached photo if available. The artwork never changes the preset. Home shows local map and dashboard previews without sample images. Choose a source, then open **Settings → Display & Layout** to adjust its options. CarLife shows video only after connection. Choose a source and tap **Start projection** below it. Use the same button to cancel the connection or stop projection. The preview appears below the button, and the selected source stays visible. Stop projection before changing sources.

On Android, open **Cast** for the phone screen preview, start and stop button, and output settings. Opening the tab leaves the current source unchanged. Wi-Fi and Bluetooth share the same full-screen, automatic detection and manual crop settings. Cropping applies to portrait screens. Landscape or unsuccessful detection shows the full screen, which can include notifications. For Bluetooth, connect on Home and confirm screen sharing there. Each new screen sharing session requires system consent. Tap the image during sharing to refresh a single frame without requesting permission again.

The floating tabs use [Kyant0’s AndroidLiquidGlass](https://github.com/Kyant0/AndroidLiquidGlass) (Apache 2.0) with refraction on Android 13+ and blur on Android 12 when hardware acceleration is available. Other devices use a solid floating bar.

For Bluetooth projection, choose a preset under **Settings → Vehicle & Connection** and adjust the image in **Settings → Display & Layout** or **Bluetooth Images**. Home shows connection controls and transfer details only during a session.

| Task | Where to go in Settings |
| --- | --- |
| Choose a vehicle, network or cluster | Vehicle & Connection → Projection Mode, Wi-Fi Presets or Bluetooth Presets |
| Refresh or reconnect during Wi-Fi projection | Vehicle & Connection → Connection & Tests → NIU Projection |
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
- Save or discard Wi-Fi changes when leaving. Bluetooth Images keeps separate drafts for protocols 20 and 21 while editing and saves only the selected protocol. Resetting image settings preserves aspect compensation and reconnection options.
- If a BMS advertises the shared JBD and Tianpower service, select the board type and verify live readings before saving.

## CarLife Ultra (experimental)

During Ultra projection, you can change the theme, dial, colors and scale. The current dial stays visible until the first new frame is ready, including if loading fails. The map keeps its aspect ratio at the current video resolution. The next connection requests a size for the new layout. Tire pressure may show a previous reading without a tilde.

For NIU Wi-Fi projection, Bluetooth Assist shows the current Wi-Fi model, selected dashboard and Bluetooth protocol. Bluetooth 21 provides three independent switches for image navigation entry (12), regular navigation end (13) and image navigation exit (14). All three start enabled and are saved separately for each Wi-Fi model and custom preset. Bluetooth 20 hides these switches. Image encoding, chunking, test images and transfer strategies remain available in Bluetooth image projection, with existing settings preserved.

Wi-Fi projection reuses an authorized Bluetooth 21 connection matching the selected preset and a known bus. It skips these commands on Bluetooth 20 or without a matching link. Entry is attempted once per session. Manual stop requires a written first frame and, if enabled, confirmed entry. With both exit options enabled, 14 follows only a successful reply to 13. Disconnection does not trigger extra writes. Vehicle support still needs verification on some models.

1. Choose a NIU Wi-Fi or Bluetooth display and stop CarLife. Open Settings → Display & Layout → CarLife Settings → CarLife mode → CarLife Ultra (experimental). Standard CarLife remains the default.
2. Open Ultra Cluster Theme → Theme Library and download Single 547. It contains nine layouts. A verified original ZIP works offline. Compatible older ZIP files can still be imported.
3. Select Golden Ratio (default) or Balanced Large Text. Phone Display and Vehicle Output work independently. The preview shortcut switches only the phone. The cluster can show the main navigation video or music controls. Touch the map to interact with the cropped video. Music buttons control the active Android player. In CarLife Ultra, select a single gauge and set Single gauge reading to Speed (default) or Power. Power replaces both speed rows with live BMS battery power in kW. Discharge is positive, charging or regeneration is negative, and a dash indicates missing data. The 1.2, 2 or 3 kW scale limits only the progress indicator.
4. The default request prefers a sidebar. Auto crop uses the inner menu edge confirmed by two consecutive samples. Until a stable edge is available at the current resolution, it uses the decoded dimensions and map aspect ratio. Manual controls select left, right, bottom or no crop, plus 4–28% of the shorter side. The main phone view keeps the complete menu and touch area.
5. Native rendering crops and scales uniformly. Requests use the actual map window at 2× (default), 3×, 4× or 4.5× plus the dock. The 800×336 classic layout at Golden Ratio without tire pressure has a 306×322 window and requests 704×648 with a sidebar. CarLife may return a different size.

The first request uses the map window size and an estimated menu bar. With both crop and percentage set to Auto, three stable samples let the app save separate side and bottom bar ratios for each recognized cluster. The next connection to the same CarLife host uses the measured ratio. Reset to Auto Crop clears the current cluster’s measurements for this host.

In **CarLife Ultra → Cluster Map**, enable **Map Only** and choose **Cluster** for the phone or vehicle. The map uses the whole cluster without dials, a bottom strip or music cards. Turn it off to restore your layout. When mirroring the main screen, keep your navigation app open there. Independent Map uses the phone’s location. Reconnect after changing layouts to request video at the new aspect ratio.

Maps & Media uses the full display for the map. A slimmer translucent strip leaves more room for the location marker and keeps the map underneath in focus. It uses dark text on a light tint by day and white text on a dark tint at night. When speed is unavailable, the display shows 0 km/h. Speed and its unit stay vertically centered unless tire pressure is enabled and at least one tire has a reading. They then move up together without changing size. The route shows through wherever it appears in the source map. During independent navigation, up to 250 m of the planned route behind you stays faintly visible. Independent navigation prompts and music cards sit above the strip. Taps on the strip do not reach the map. If the strip covers a CarLife control, use the phone’s main screen.

Maps & Media fits rounding differences of up to one output pixel to the window. If CarLife returns a larger mismatch, the full map is preserved and its edge colors extend into the gaps. These margins ignore taps.

On NIU, choose **Independent Map** under **Navigation → Cluster Map Source** in CarLife Ultra. Home switches to Map automatically. Select Cluster for the vehicle to keep the dials and tire pressure around the map. The map uses the actual panel dimensions at the selected quality (2× by default), without a menu crop. Choosing CarLife again on Home restores main screen navigation.

The map uses the full display or the dial window as appropriate. The crop controls show the last frame size, edge and pixel count. Reset to Auto Crop clears both manual overrides.

Luau runs the factory scripts locally and Android Canvas draws the scene. In dual-dial layouts, the right dial shows battery charge. Speed requires location access. Charge shares the ride dashboard source. Tire pressure is optional. Ultra and the ride dashboard use the same pressure icons. The up arrow marks the front tire and the down arrow marks the rear. A dash means unavailable. Preview labels distinguish built-in fallback gauges during loading, missing themes or render failures. Sample data stays in preview. Full-screen maps launched separately from Home and screen mirroring do not use the Ultra layout.

The map overview shows travel times, the first route as suggested, and the fastest and shortest options when distinct. The chosen route is green with a blue outline and white arrows. Alternatives are light blue with a blue outline. Navigation hides the traveled section while on route. Speed is visible by default. Turn off “Show speed” to move the turn card to the speed badge’s position. Use − and + below the preview to zoom and tap the middle button to reset. Weather offsets are saved per model. The NX Wind Pro 2026 weather badge starts 96 px lower to clear the gear indicator.

Bluetooth output automatically corrects the aspect ratio for all Bluetooth models. The full frame remains visible, with blurred padding when needed. Horizontal and vertical trim each default to 100% and range from 50% to 150%. Turn correction off to access Stretch to fill. These settings are saved per model and included in parameter snapshots.

## Android 1.5.1 (build 18)

- For LAN browser projection, choose Match browser, 480p, 720p, 1080p or experimental 2K on Home or under Settings → Display and layout. Automatic mode starts at 720p. The CarLife host determines the actual size. When supported, reconnect immediately or save for next time. This setting does not change NIU dashboard output.
- While CarLife is running, tap the status at the top right of Home to see connection details. Phone preview, dashboard submission or browser transmission, and audio are reported separately. Check the receiving screen to confirm playback.
- OPPO Car+ uses adaptive local media buffering to reduce stutter on ColorOS. HONOR Connect (experimental) guides first-time users through CarLife+ Enhanced setup. If the HONOR splash persists on a connected NIU Wi-Fi dashboard, the app retries once while keeping the dashboard link.
- Bluetooth image projection now supports the same phone screen options as Wi-Fi. Choose the original screen, automatic detection or a manual selection in the Projection tab. Landscape mode and failed detection show the entire screen.
- Wi-Fi video settings now offer Smart match (compatibility mode) alongside Follow system (default) for the H.264 level. Static animation optimization has a separate switch. Presets using the 1.5.44 strategy keep both features enabled.

## Android 1.4.2 (build 17)

- Added experimental presets for the 2025 Wuyang Honda NWT150 Pro (compatibility mode), the 5-inch CFMOTO 800NK Standard and the 2026 Zontes 175V.
- Added experimental profiles for the Kove 650 (ITY H.264), 450RR Man Island II (Erya JPEG) and 2024 800X Touring.
- The Zontes 703RR has an experimental active heartbeat preset. If the original profile stays on the QR screen or disconnects, try the new preset and copy the diagnostics.
- If no compatible CarLife host is installed, the app offers to open the app store for Baidu CarLife+.
- Reduced projection delay after the screen turns off on affected phones. Huawei and HONOR users can open instructions for allowing background activity.
- Fixed some short navigation prompts failing to play on Android 8–11.

On Huawei or HONOR phones, if the dashboard stops refreshing with the app in the background or the screen off, open the instructions on the home screen. In App launch settings, allow background activity for CarWithin and the CarLife host.

- **Wuyang Honda NWT150 Pro (2025)** — Try the original preset first. If it fails, stop casting and select the compatibility preset. Verify your own `NWT150-xxxxxx` or `DIRECT-go-NWT150-xxxxxx` device. The preset uses the NWG150 handshake, starts at 1024×600 and stores its own connection.
- **CFMOTO 800NK Standard, 5-inch** — Open phone connectivity on the non-touch dashboard and join its CFMOTO network. Negotiation starts at 800×480. Use the phone for input. The Advanced model has a separate preset.
- **Zontes 175V (2026)** — Open the dashboard connectivity page, stop the factory casting session and join the dashboard hotspot. Negotiation starts at 800×368. The default 32-pixel bottom margin keeps content above the tachometer. Adjust it in the display area settings. If casting stops, record the time since the first frame and whether it resumes.
- **Kove 650 and 450RR Man Island II** — Choose ITY H.264 for the 650. On the 450RR, select Erya JPEG or the original H.264 preset according to the dashboard firmware. The 650 and JPEG presets each store their own video and control ports, defaulting to 11111 and 11113 respectively. Check the preset if the dashboard reports a different codec.
- **Kove 800X Touring (2024)** — Open dashboard connectivity and complete any required factory activation. Scan for your own dashboard, select its Bluetooth device and join its Wi-Fi. The preset stores the Bluetooth address separately. The 600×1024 stream reserves 112 pixels at the top and 128 at the bottom for a 600×784 content area. The 2023 Touring, Hard and generic 800X presets remain separate.
- **Zontes 703RR** — If the QR page stays visible or the connection drops after a few seconds, copy the diagnostic summary, stop casting and try the active heartbeat preset with the same network and canvas settings. Record display behavior, duration and the summary for each trial. Sent frames alone cannot confirm decoding on the display.

## Android 1.4.1 (build 16)

- Connection diagnostics show the projection stage and audio route. For a blank screen, check the connection, handshake, first frame and frame submission in order. Verify the actual display while parked.
- The CFMOTO 800MT-X saves its portrait settings separately. Adjust the left and bottom insets on the VOGE SR250GT Gen 2 Pro to leave the indicator lights clear.
- AMap display discovery and Baidu display detection have been improved. Failed manual update checks can be retried. Updates still come from this fork’s GitHub Releases.

## Android 1.3.1

- Swipe left from the middle of the right edge in full screen to exit, enter picture-in-picture or stop CarLife. Thanks to [colyandtomy](https://github.com/xmz28/CarWithin/pull/371) for the menu and [KYMCO H150 support](https://github.com/xmz28/CarWithin/pull/373).
- For [SYM Cruisym 250](https://github.com/xmz28/CarWithin/pull/378) and [Husky 150](https://github.com/xmz28/CarWithin/pull/401), join your SmartWF- hotspot in system Wi-Fi settings and confirm it in the app. The Husky dashboard QR code supplies the password.
- For [Likemoto Gobi 250](https://github.com/xmz28/CarWithin/pull/405), exit MotoFUN and open phone connectivity on the dashboard. Scan for P2P devices, select your EASYCONN_5G- dashboard and wait for it to connect before starting CarLife.
- OPPO Car+ preserves non-16:9 video. A brief decoder timeout triggers recovery while keeping the connection. Repeated timeouts can still stop projection.

## Saving and sharing NIU profiles

Under Vehicle presets → NIU projection, choose Custom to name a copy of the current settings. Editing a built-in profile also creates a copy on the first change. Subsequent edits update that copy. Select the built-in model to return to its original settings.

Swipe left or long-press a custom profile to share a .cwprofile file, rename it or delete it. Use Import from file at the top of the model list to review the model and settings before adding a copy. Duplicate names receive a numeric suffix. Files omit network addresses, passwords, Bluetooth bindings, accounts and location. Use local network settings on the receiving phone. Platform-specific features still depend on the receiving device.

Speed, turn and arrival panels follow the map theme, with dark text on white by day and white text on navy at night. Alternate routes use outlined sky-blue dashes. Compare addresses and straight-line distances before choosing a destination. The optional motorcycle plate is stored encrypted on this device and can be cleared. Sending it to AMap for motorcycle routing and rerouting requires separate consent, which resets on edits. The information panel transparency slider above Map weather adjusts the panel background opacity in the preview and projected map. The default is 34% transparent. Text and route colors stay unchanged.



## Logs

Open Settings → Diagnostics & Logs → Logs to enable Debug Mode, copy recent messages or export retained logs. Review device details before sharing.

## Download and install

[Download Android builds](https://github.com/LuoJuly/Carwithin_NIU/releases) for Android 8.0 or newer. The current NIU source version is **1.5.1 (build 18)**. Published builds may be older.

- Open Settings → Vehicle & Connection → Projection Mode to select a [NIU profile](../README.en.md#supported-devices). Selecting a model switches to its output mode. Review the recommendation after sign-in or choose manually.
- Wi-Fi uses H.264 over TCP 11119. Choose the dashboard AP, phone hotspot, configured network or Wi-Fi Direct. Authorized protocols 20 and 21 offer experimental AP activation and network provisioning. See [setup and verification limits](../README.en.md#ble-provisioning-and-wi-fi-transport).
- The single-image test opens on the CarWithin logo. Swipe the preview or tap a selector to switch between the logo, demo route and RGB bars. Switching only prepares the JPEG. Confirm while parked to send the displayed image.
- Bluetooth projection works without joining Wi-Fi or starting a hotspot. Save a device under 蓝牙预设 and test a single JPEG under Bluetooth Images before starting continuous CarLife projection. NX Wind has a reported vehicle result. MT Sport 2026 (4.3-inch display) is verified on Android. NLT Citi 2025 (4.3-inch display) uses the same Bluetooth image parameters as MT Sport 2026 (345×255, 50% first-frame quality, 70% subsequent quality, 300 ms minimum interval, 9216-byte cap) with repeated frames enabled and separate settings; it is verified on Android. NST Sport 2025 uses these defaults and is also verified on Android. NST Citi 2026 (4.3-inch display) uses the same Bluetooth image parameters as NLT Citi 2025 with separate settings. Android requests a 512-byte ATT MTU for v21. NST Citi, NL Citi and FS Citi are unverified. NL Citi 2025 starts with MT Sport settings. FS Citi 2026 starts with NX Wind settings. Both have a 4.3-inch display and save their own settings. NXT2 Citi 2026, NXT2 Sport 2026 and NX Marathon 2026 (5-inch displays) use 345×255 images, 50% first-frame quality, 70% subsequent quality, a 300 ms minimum interval, 494-byte chunks and a 9216-byte cap with repeated frames enabled and separate settings. NX Marathon 2026 has been verified on Android. NXT2 Citi and NXT2 Sport still need vehicle testing. FXT Sport 2025 and NXT Sport 2025 (5-inch displays) use 345×255 images, 50% first-frame quality, 30% subsequent quality and a 9216-byte cap. Both default to a 300 ms minimum interval. The built-in NXT Sport preset uses Bluetooth 20 only. NXT Sport has been verified on Android. On BLE 20, NXT Play 2024 and both Wind Plus models default to Compatibility. MT Sport defaults to 345×255, 50% first-frame quality, 70% subsequent quality and a 300 ms minimum interval with repeated frames enabled. Model defaults under Bluetooth Images stores the projection strategy, automatic same-version fallback on failure, static frame keepalive, 21 automatic image-navigation entry, 21 automatic ordinary-navigation end, 21 automatic image-navigation exit, overlay cleanup, compatible JPEG limit and timing, and business receipt timeout per model and Bluetooth version; device-level advanced settings can override them separately and be cleared. All Bluetooth 21 models default all three navigation flags on (12/13/14), Bluetooth 20 ignores all three; on a normal manual stop, enabled actions run (entry enabled requires confirmed entry, otherwise at least one fully confirmed photo in this session and a known bus; end-only sends 13, exit-only sends 14, both send 14 serially only after a successful reply to 13; rejection, timeout, cancellation or invalidation suppresses later fields, and disconnect, failure or cancellation never writes).
- The widget opens the app and shows a recent frame. Open Diagnostics & Logs to export the full log including Bluetooth connection events.

The test APK uses a fresh signing key for each build. For upgrades, sign the unsigned APK with your own consistent key.

Update checks and release history use this fork’s Android releases. Versions without update metadata link to GitHub for manual download. The main branch incorporates [CarWithin Android 1.1.5 (build 11)](https://github.com/xmz28/CarWithin/commit/ece8497), including the Voge SR250GT Gen 2 Pro 7-inch and ZXMOTO 500RR 2025/2026 experimental profiles and connection recovery changes. The experimental Cyclone RT250 profile supports the dashboard hotspot or Wi-Fi Direct. For the RC401, join the dashboard to the phone hotspot and enter the dashboard IPv4 address.

The 5-inch NX Wind Pro 2026 defaults to 800×480 with a 32 px top margin. After the first frame, every NIU Wi-Fi Direct (P2P) session sends heartbeats every 2 seconds during streaming and disconnects after 30 seconds without a valid reply. It retains Wi-Fi Direct by default, timestamp and countdown framing with CRC16, and the existing compatible/strict startup strategies are not replaced by the new dashboard-hotspot compatibility chain. That chain applies only to NX Hyper 2024 5-inch and U3 Pro 2026. Use a phone hotspot for NXT Hyper and NX Hyper on Android. Dashboard Wi-Fi is also available for NX Hyper and is the default for U3 Pro. To use it, join the NIU Link+ dashboard hotspot first, reuse an existing preset when available, manual IPv4 wins, a blank value uses the gateway, TCP 11119, with no forced Bluetooth, P2P or phone hotspot. The model order is NXT Hyper / NX Wind Pro / NX Hyper / NX Pro 2025 / FX Pro 2025 / NXT Ultra / FXT Ultra / U3 Pro.

NX Hyper 2024 5-inch is a separate Wi-Fi model that recognizes NX Hyper without matching NXT Hyper or NX Pro 2025. Use a phone hotspot on Android. The default video settings are 800×480, Extreme quality, 60 FPS send rate, fixed 6 Mbps, 60 FPS source, 2 s GOP, fragmented adaptive pacing with a 1 ms lower bound, 3 s automatic refresh. Refresh after motion defaults to off for all models. Its default top margin is 48 px only when the 320 px minimum side still fits; saved margins win and are scoped per model/size.

U3 Pro 2026 defaults to dashboard Wi-Fi and 480×192; all non-resolution defaults match NX Hyper: Extreme, 60 FPS, 6 Mbps, 60 FPS source, 2 s GOP, adaptive pacing with 1 ms lower bound, 3 s automatic refresh with motion refresh off by default. The default keeps the full frame without the 48 px top inset so scaling the small source canvas does not crop content. Saved old settings remain; reset/reselect restores the new preset; the generic custom size editor remains available. NX / FX and other model defaults are unchanged.

All NIU models on dashboard Wi-Fi start with their configured transport. On a TCP failure, startup timeout or first-frame write failure, the app can retry on the same network and IP using the iOS NX Wind Pro compatibility handshake. It skips this switch on explicit refusal, cancellation, successful first-frame delivery to the socket or when already using that profile. It does not invoke Android Wi-Fi Direct discovery or group creation.

The NX Hyper / U3 Pro dashboard-hotspot switch selects compatibility for the initial attempt. It defaults to on and is persisted. Effective parameters: reused 05/09 handshake, 350 ms later 05/07 without waiting for 06/07; explicit refusal/occupancy stops immediately without automatic retry; standard countdown 4096-byte fragments (`03 05` + six zero bytes + 3-byte full frame size + 2-byte countdown + data + `00 00` + `96`), zero checksum forced and never overridden by timestamp/CRC choices; active heartbeat and old timeout detection off. Optional adaptive fragment pacing uses whole-frame tiers `<8/<16/<24/<32/other KiB` at `0.5/1/2/4/6 ms`, with the user fragment delay (default 1 ms) as the lower bound. Optional stall reconnect safely triggers on 20 s with no reply data, a fresh source within 2 s but >4 s without a successful write, or a TCP send queue >96 KiB continuously for >3 s, using the existing bounded recovery. Android reads the send queue through `Os.ioctlInt`/`TIOCOUTQ` or equivalent and skips backlog detection when unsupported without fabricating values. Turning compatibility off keeps the saved handshake, heartbeat, framing and checksum choices for the first attempt. The compatibility settings page shows only a short readable explanation and current effective status; protocol details live here.

#### Wi-Fi output settings and optional features (Android)

Phone hotspot diagnostics distinguish the requested temporary hotspot settings, fallback and the configuration reported by Android. On Android 16 or later, the app first requests 2.4 GHz, channel 6 and WPA2-PSK. “Auto” means the operating channel is unconfirmed. Check manual hotspots and missing values in the phone’s hotspot settings. These entries omit the hotspot name and password.

New dashboard and compatible Wi-Fi entries start with `NIU Link+ XXXXXX`. Replace the suffix, enter the full name or scan a Wi-Fi QR code at the top of Wi-Fi management. Tap a saved network to select, long-press to edit, or swipe left to edit or delete. Entries created in phone hotspot mode have a concentric ring icon. Android native P2P still uses device discovery. Temporary system hotspots remain in memory. Phone hotspot mode supports all NIU Wi-Fi models and retries transient TCP startup errors for up to 45 seconds. Optional adaptation caps video at 15 FPS and 1 Mbps and reduces frame rate under pressure.

The dashboard displays local weekday and time. Opening the app or the ride dashboard refreshes the bound vehicle ticket when signed in. Encrypted token persistence defaults to on and can be disabled on the sign-in page. The app never saves the plaintext password.

The app tracks access and refresh token expiry separately. On a cloud read, it can use a valid refresh token within 60 seconds of access expiry. Tokens issued for 60 seconds or less are used until expiry or rejection. With no known deadline, the app waits for an explicit authentication failure. Temporary failures preserve the session and BLE credentials. Optional automatic sign-in is off by default. When enabled, the app can try the saved password digest once after a refresh token is explicitly rejected or access expires without a usable refresh token.

Wi-Fi output settings work with all four NIU Wi-Fi modes and are saved per model. Changes apply on the next start. Static refresh, smart matching, static animation optimization and active delay default to off. Adaptive pacing and stall recovery are separate switches. The selected transport protocol is preserved.

- **Static refresh**: interval Off (default) / 5 / 8 / 10 / 15 / 20 / 25 / 30 seconds; style Breathe (default), Water, Dim or Black; a separate **Show breathing glow ring** switch defaults off and only draws the moving white ring for Breathe/Water. It triggers only after the real encoded picture has been static for the chosen interval and exits immediately on real motion or manual refresh with a restore keyframe request. Breathe/Water refresh continuously on 10 Hz time phases without redrawing a phase twice (following a lower output frame cap), with a 5 s ±3% brightness cycle, an 8 s circular water-wave path and an opposite-phase soft white radial glow for the ring (about 0.06 center alpha to transparent, radius 0.55 of the short side, no fixed stroke, only for Breathe/Water). Dim uses a 0.12 mask and Black a single full-black frame, immediately restored on the next frame with a forced keyframe and no glow. Effects are drawn on the already-composited encoded frame, keeping the real encoded output, BMS overlay and source orientation/aspect. When off, no per-frame redraw, extra frames or queues are created. Enabling Breathe/Water suppresses the 3 s periodic soft refresh including the wait for the configured interval, while Dim/Black still trigger at their threshold; a manual refresh or a change above 18% resets the timer and ends the effect; active delay, disconnect or switching pauses/cleans automatic refresh and static effects.
- **Keyframe interval**: selectable 1 / 2 / 3 / 5 seconds through settings, storage, measured profile snapshots, encoder GOP and the sending layer keepalive; existing model defaults are unchanged (NX Hyper / U3 Pro remain 2 s, other legacy models remain 1 s).
- Under **H.264 level**, **Follow system (default)** keeps the original SPS level. **Smart match (compatibility mode)** selects 2.2 or 3.0 based on resolution and frame rate. Manual levels remain available.
- **Static animation optimization**, below the keyframe interval, reduces periodic keyframes during static effects using a 60-second GOP. Motion triggers a new keyframe. This option does not enable static refresh or change your normal keyframe interval.
- Both options default to off. An enabled legacy 1.5.44 switch restores both. Presets with different values for these two options require an updated app to import.
- **Active delay**: off by default; 0.1–2.0 s in 0.1 s steps, initial value 0.5 s. Real encoded frames are delayed by N seconds, so navigation prompts are delayed by the same amount. A bounded monotonic-clock queue keeps strict order and frame dependencies without blocking source or stop threads; overflow drops old GOPs and requests a new keyframe; disconnect, switching or manual refresh clears it. While enabled, automatic refresh, refresh-after-motion and static animation are paused; use manual refresh. The stall watchdog adds the delay as margin to its write-stall threshold. Independent projection sources share this send queue, but actual dashboard output and delay stability still need hardware verification.
- **Background location keepalive**: global Settings → Background & keepalive option, on by default with existing opt-outs preserved, not limited by model, NIU P2P or link mode. When permission is missing during projection, the app explains the feature before requesting access (exact or approximate is accepted; no new manifest permission, no background-location permission, no implicit grant or startup prompt). During an active projection session it uses the existing `ProjectionService` foreground service and visible notification plus a low-power location listener when authorized. It never stores, persists or uploads coordinates, remains compatible with existing independent map/ride-dashboard location subscriptions and background audio, and releases immediately on stop, switch-off or permission loss. Actual behavior under real Android vendor background limits needs hardware verification.
- **Use current Wi-Fi / auto-match current Wi-Fi**: the bottom of the Wi-Fi preset page always offers the manual **Use current Wi-Fi** action and the new single global boolean **Auto-match current Wi-Fi** (default off, persisted, independent of model, P2P and the legacy per-model switch; legacy per-model matching is preserved and labeled separately). When on, on page appearance, foreground resume, switch-on and appropriate pre-start it exact-matches the current real SSID against existing app Wi-Fi presets (normal presets/dashboard Wi-Fi/configured network, not limited to NIU P2P), updates the current selection/display for launch, and takes any password only from existing app secure storage. It never requests permission, reads system Wi-Fi passwords, auto-connects, creates a network, changes connection mode or overrides phone hotspot, P2P independent bindings or other models' manual bindings; no match, no permission, running/editing/switching keep the existing selection, and stale async results are discarded. The manual action reads the SSID only after an explicit tap/permission: an existing preset is selected, while an unsaved SSID only prefills the edit form for manual confirmation and never auto-saves a password or reads the system password.
- Open the guide manually in Settings. Adjust quality, encoding, large frame protection, packet pacing, delay, screen refresh and dashboard communication directly in Wi-Fi output settings. Turn on idle refresh to choose effects or a bouncing image. In fullscreen the Exit fullscreen button idles 5 s, fades over 0.3 s to alpha 0.3 while remaining clickable, and any touch on the picture restores alpha 1 over 0.18 s and resets the 5 s timer; tapping it while faded still exits. Safe areas, original touch forwarding, exit, rotation and gestures are preserved, with timers/callbacks cleaned on leave/destroy.
- **Large frame protection** is on by default for all NIU Wi-Fi models. For frames over 60 KiB, the encoder can retry up to twice at a lower bitrate. The 32 KiB target is a best effort. Upgrading preserves custom settings and keeps protection off if you disabled it.
- **Vehicle Bluetooth not activated (D4 03)**. Park first. If the vehicle prompts you to pair, press the right READY (start) button three times in a row, then tap **Reconnect**. The app checks the selected vehicle and dashboard again. Retrying the wheel connection leaves instrument Wi-Fi projection running. The activation message remains visible if the link drops immediately. After dismissing it, start a new connection when ready.
- **Selecting a vehicle.** Both regions check My Devices first. Confirm the model and serial number suffix even if just one vehicle appears. The app skips accessories. If it finds no usable vehicles or the service is unavailable, it checks the original list in the same region. It does not switch lists on access denial or rate limiting.
- **Vehicle list unavailable after sign-in**. Check whether the failure occurred while signing in or loading vehicles. Each tap submits one sign-in request. For certain connection errors the app retries the list once after 650 ms. If the service is unavailable or rate-limited, wait and tap **Retry vehicle list** to reuse your valid session without submitting your password again. The previous vehicle stays selected until the new one is saved. A session-only sign-in expires when you restart the app.
- **Dashboard resolution**. Formats such as `480×272`, `480*272` and `480 x 272` are equivalent. Select the preset manually if the reported dimensions are unreadable, inconsistent or incompatible with the preset. When dimensions are absent, the app uses the model and its reported capabilities.
- **Compatible Wi-Fi recovery**. When enabled, recovery allows up to five checks within a shared 75-second window per outage. Check whether the video source has sent a frame, the dashboard has acknowledged startup and the first frame has been written. An explicit rejection or a manual stop ends retries.
- **Bluetooth images and navigation**. Compatibility mode sends the latest pending direction between images. Logs separate local writes, the final acknowledgement and confirmed groups. A final acknowledgement alone cannot resolve an earlier missing group. Check the dashboard for the actual picture. Prompts still use six fields while the compact field mapping awaits verification on a vehicle.
- Basic logs use up to 512 KiB. Debug mode keeps up to four daily files of 4 MiB each. Connection and key Bluetooth events remain on the device across restarts. Up to 16,384 detailed Bluetooth events stay in process memory. Clearing local history leaves previously exported files intact.
- **Bluetooth device selection**. Android checks the device address and lists same-name devices with different addresses separately. A name alone cannot authorize a vehicle.
- **Bluetooth authentication**. Logs check the selected credential, Bluetooth preset and local binding separately and report the credential source. D4 and F4 are reply types. Look for the authentication step and error subcode to identify the cause. Without a subcode, the cause is unknown.
- **Default log export folder**: Diagnostics & Logs → Logs lets you pick an optional default folder through the system SAF tree picker (unset by default). Only a manual export writes the redacted full log; a stale or revoked folder is cleared and falls back to the system file picker. Nothing is exported or uploaded automatically.
- **Instructions entry**: the existing Settings → Instructions entry stays on demand and is never shown automatically.

These features are verified only by JVM unit tests and a Debug build, not on Android hardware or a real dashboard; no real-device test pass is claimed. Verify connection, display and authorization behavior while parked first. Sending/connection behavior follows this repository's iOS 1.5.44 reference sources; compatibility pacing, watchdog and BMS composition reference open-source `DestroyerNo18/Carwithin-NX2026pro5inch` commit `8a24d92` as an implementation reference only.

The app defaults to NIU Wi-Fi on a fresh install. NXT Hyper 2024 stays at 800×260 / 60 FPS / 6 Mbps. The 2025 NX Pro, FX Pro, NXT Ultra and FXT Ultra default to phone hotspot (compatible Wi-Fi is optional), 800×336, 60 FPS output, fixed 6 Mbps and a 60 FPS source. Saved old 15 FPS / 1 Mbps or custom settings and snapshots remain until reset/reselect. NX Wind Pro 2026 is unchanged at 800×480 / 60 FPS / 6 Mbps. See [video and connection settings](../README.en.md) for frame pacing, packet formats and diagnostics.

Bluetooth models offer CarLife, Map, the ride dashboard and screen sharing. The ride dashboard uses location and ride data without CarLife. Save a Bluetooth preset, select Map, open settings and start projection. The app sends JPEG frames after authorization. Live maps and navigation use the instrument’s white dot by default. For instruments without a dot, turn off alignment below Show speed to restore the rider marker. Use NIU navigation prompts is on by default. During navigation it hides turn and arrival cards on both the Bluetooth map and the phone preview. Turn it off to restore them. Wi-Fi maps are unaffected.

Open Map or Dash from the tab bar or tap the corresponding preview on Home before connecting to the instrument. Android supports AMap routes with a locally encrypted Web Services key and offline GPX tracks. See [independent projection and navigation](../README.en.md#independent-projection-and-navigation) for guidance, weather and battery options.

## Quick start

1. Enable Wi-Fi or Bluetooth to match your NIU dashboard.
2. Tap the vehicle card on Home, choose your NIU model and follow the connection instructions.
3. Return home and choose CarLife and tap **Start projection**. Under Settings → CarLife, keep automatic host selection or select an installed host. Follow its connection prompts, then return to CarWithin to view the interface or enter full screen. The app sends video to the connected dashboard and tries to reconnect to the last verified dashboard on a later launch.
4. If no image appears, check the vehicle profile and network or Bluetooth connection. Stop projection on Home before changing models.

After opening the app once, you can long-press the CarWithin launcher icon and select Start CarLife or Stop CarLife.

Settings offers 20, 30, and 60 FPS for local CarLife. Actual rates depend on the phone and dashboard. Other profiles use their own presets.

In development builds, under Settings → Picture and sound → Display area, adjust and preview the margins for each dashboard model or restore the defaults.

## NIU Wi-Fi latency and recovery

Under Heartbeat and reconnection in NIU Wi-Fi settings, Frame write timeout protection and Reauthorize the same vehicle after disconnection are independent. Both default to on and take effect on the next stream. Turning off frame protection preserves the existing link checks. Reauthorization is available only for Android Phone Hotspot and iOS Compatible Wi-Fi. Each interruption allows one attempt lasting up to 15 seconds. On iOS the app must be in the foreground with the phone unlocked, the original vehicle must have an exact Bluetooth binding and video must have been sent successfully.

With frame protection on, NIU Wi-Fi video writes have a per-frame deadline of about four seconds. Intentional playback delay and configured fragment pacing are counted separately. In Compatible Wi-Fi and Android Phone Hotspot modes, adaptive control reduces the frame rate and bitrate limits under pressure and gradually restores them after stable writes. With latest-frame priority on and intentional delay off, encoder output older than 350 ms is skipped until a keyframe with parameter sets can resume the stream. A static scene alone does not trigger the write deadline.

After successful CarLife projection over an Android phone hotspot, if both Bluetooth authorization and TCP are lost, the app can reauthorize the same vehicle and verify the cluster address within the existing five-attempt budget. It requires the original setup session, Bluetooth permission and a working hotspot. The address check is read-only and never resends the hotspot password. Manual targets, changed identity, a busy vehicle, manual stop or failed verification prevent this takeover. The automatic stop preference still applies. The home widget distinguishes a local preview from an active cluster stream.

Search exported logs for `NIU video`. The startup line includes `efficientVideo` for efficient video compression and `lowBitrate` for low-bitrate adaptation. During transmission, summaries show phone-side processing and write times, queue bytes, cumulative skipped frames and reply age about every ten seconds. Negative values mean unavailable. Actual display time requires observation on the cluster.

## Battery and BMS

In Settings → Battery & BMS, scan for a device, configure the battery card, or start recording ride voltage.

## Compatibility

| Device or feature | Verification |
|---|---|
| OPPO PHB110, Android 16 | Local CarLife display and touch input verified |
| NIU NX Wind Pro 2026 5-inch | Earlier Android Wi-Fi projection verified. The new heartbeat and 32 px inset await vehicle testing. |
| NIU U3 Pro 2026 | Dashboard-hotspot compatibility defaults/settings, keyframe 1/2/3/5 s, global Wi-Fi match/keepalive, fullscreen exit fade and additional projection settings provided; Android hardware verification pending |
| NIU NX Pro 2025 5-inch | Verified on iOS and on Android with both phone hotspot and compatible Wi-Fi. Defaults to phone hotspot, 800×336 at 60 FPS and 6 Mbps. |
| NIU FX Pro 2025 5-inch | Verified on iOS and Android. Defaults to phone hotspot, 800×336 at 60 FPS and 6 Mbps. |
| NIU NXT Ultra 2025 5-inch | Android phone hotspot verified, compatible Wi-Fi pending. |
| NIU FXT Ultra 2025 | 800×336 / 60 FPS / 6 Mbps defaults provided; Android hardware verification pending |
| NIU NXT Hyper 2024, NX Hyper 2024 | iOS dashboard Wi-Fi / Android phone hotspot. iOS verified / Android verified. |
| NIU NX Wind Plus 2026 | Auto (Bluetooth 21) reference: Standard first at 21 (300 ms base); measured 20 uses Compatibility (450–650 ms); 345×255, 3500 bytes, 50% / 30% JPEG quality, unverified |
| NIU FX Wind Plus 2026 | Auto (Bluetooth 21) reference: Standard first at 21 (300 ms base); measured 20 uses Compatibility (450–650 ms); 345×255, 3500 bytes, 50% / 30% JPEG quality, unverified |
| NIU NST Citi 2026 4.3-inch | Bluetooth images at 345×255, 50% / 70% JPEG quality, 300 ms minimum interval, repeated frames enabled. Unverified. |
| NIU U3 Citi 2026 4.3-inch | Bluetooth images at 345×255, 50% / 70% JPEG quality, 300 ms minimum interval, repeated frames enabled. Unverified. |
| NIU FS Citi 2026 4.3-inch | Auto (Bluetooth 21), NX Wind defaults, 345×255, 40% / 30% JPEG quality, 300 ms minimum interval, duplicate frames skipped. Unverified. |
| NIU NXT2 Citi 2026 5-inch | Bluetooth images at 345×255, 50% / 70% JPEG quality, 300 ms minimum interval, 494-byte chunks, repeated frames enabled; pending vehicle verification. |
| NIU NXT2 Sport 2026 5-inch | Bluetooth images at 345×255, 50% / 70% JPEG quality, 300 ms minimum interval, 494-byte chunks, repeated frames enabled; pending vehicle verification. |
| NIU NX Marathon 2026 5-inch | Bluetooth 21 Auto (Standard first), images at 345×255, 50% / 70% JPEG quality, 300 ms minimum interval, 494-byte chunks, repeated frames enabled. Verified on Android. |
| NIU NX Wind 2025 4.3-inch | Auto (Bluetooth 20), standard image transfer, 345×255, 40% / 30% JPEG quality, 300 ms minimum interval. Verified on Android. |
| NIU FX Wind 2025 4.3-inch | Defaults to Bluetooth 20 and follows the detected GATT version (20 or 21). Bluetooth images at 345×255, 40% / 30% JPEG quality, 300 ms minimum interval. Unverified. |
| NIU FXT Sport 2025 5-inch | Auto (Bluetooth 20) reference, detects measured 20 or 21; Bluetooth images at 345×255, 50% / 30% JPEG quality, 300 ms minimum interval, 9216-byte cap, repeated frames enabled. iOS verified (maps and ride dashboard), Android unverified. |
| NIU NXT Sport 2025 5-inch | Bluetooth images at 345×255, Bluetooth 20 Standard with a 300 ms minimum interval. Verified on Android. |
| NIU NLT Citi 2025 4.3-inch | BLE 20 Standard, 345×255, 50% / 70% JPEG quality, 300 ms minimum interval. Verified on Android. |
| NIU NST Sport 2025 4.3-inch | NLT Citi defaults with separate settings. Verified on Android. |
| NIU NL Citi 2025 4.3-inch | MT Sport defaults, 345×255, 50% / 70% JPEG quality, 300 ms minimum interval, repeated frames enabled. Unverified. |
| NIU NXT Play 2024 5-inch | BLE 20 Compatibility by default. Verified on Android. |

**U3 Citi 2026 (4.3-inch display)** uses Bluetooth without Wi-Fi setup. All Bluetooth 21 models now send turn, distance, progress, remaining distance, ETA and road name in one 66-byte write, as observed in two U3 Citi captures. An MTU below 69 skips the prompt. Bluetooth 20 retains the four-write format captured on MT Sport. The U3 Citi preset enables entry (12), end (13) and exit (14) by default. The captures do not establish image transfer. The 345×255 JPEG settings are provisional.

**Output settings** · Open Bluetooth → Image settings to adjust the per-image limit (1024–9216 bytes). Timing, keepalive and receipt timeouts are under Connection and keepalive. In Wi-Fi output settings, open Video transmission for large-frame protection and fragment delay.

With NIU Magic Wheel enabled, Bluetooth 20 and 21 automatically recognize standard notifications (ordinary or CAN) and two known 20-byte formats on any model. The first valid rotation after authorization selects the format for that connection. Reconnecting resets detection. Unknown or mismatched notifications do not trigger rotation actions.

In Bluetooth Presets, NXT Hyper 2024 defaults to Bluetooth 20. The other seven NIU Wi-Fi models default to Bluetooth 21. Selecting 21 in Bluetooth Presets shows the three navigation switches in Bluetooth Assist. Selecting 20 hides them and retains their values. Without a manual choice, the menu uses the detected version or the model reference. Connections still detect the protocol automatically. Connections use the Bluetooth services detected on the dashboard.

In BLE 20 Compatibility, NXT Play and both Wind Plus presets use a minimum of 450 ms for up to 6 chunks, 550 ms for 7–8 chunks and 650 ms for 9 or more. Longer user intervals and queue delays still apply.

The built-in NXT Sport 2025 preset supports Bluetooth 20 only. Standard sends data chunks at least 22 ms apart. Consecutive images start at least 300 ms apart during continuous projection. Longer user intervals still apply. HD images default to on and retain your saved choice.

During continuous projection, if a system write succeeds but the dashboard times out on the start, image metadata or regular final chunk receipt, the app waits at least 500 ms and sends the latest complete image from the start. It keeps the frame interval and checks that the same authorized connection is still active. It retries once per failure streak and at most twice per projection. Stopping, disconnecting or a write failure cancels the retry. Custom presets and Compatibility keep their existing behavior.

**HD images** is on by default for all Bluetooth projection models. Under **Bluetooth Images**, turn it on to select an **Image encoder**. Each model remembers its own settings.

- **sjpeg** is the default for HD images. Saved choices are preserved. You can also select **System JPEG**, **libjpeg-turbo** or **MozJPEG**. If the selected encoder cannot produce a compatible frame within the size limit, the app falls back to system JPEG.
- HD can raise the first or subsequent frame quality by up to 20 percentage points. Adaptive transfer takes priority when active. With HD off, the app uses ordinary system JPEG at the configured quality or lower. Resolution, image size limits and Wi-Fi video settings stay unchanged.
- For a useful comparison, keep the model, image source and size limit unchanged. Compare text, route edges, color blocks and update delays. Equal quality numbers across encoders do not guarantee equal file sizes or detail.

Choose Auto, Standard or Compatibility under Bluetooth Presets → Projection Protocol. On BLE 20, Auto tries Compatibility first for NXT Play 2024 and both Wind Plus models. Both Wind Plus profiles reference Bluetooth 21 and try Standard first (300 ms base interval) when measured 21. NX Marathon 2026 defaults to Bluetooth 21 Auto and tries Standard first. Standard waits for receipts. Compatibility writes alone do not confirm display.

If the dashboard is already connected when you select a profile, the app prompts you when the detected and selected Bluetooth versions differ. Confirm to use the detected version with Auto in a custom profile, or keep your selection. The app checks again before sending images. Declining at that point stops the current attempt.

## Support

Open **Settings → Buy Me a Coffee** to see the NIU supporter list and development and testing credits below LuoJuly’s QR codes. Tap **Support CarWithin’s original developer** for the original edition’s QR codes, supporter list and credits. To update your NIU supporter name, use **Contact LuoJuly, the NIU developer** at the bottom of the NIU page. Emails go to LuoJuly.

## Build from source

Open `android/` from this checkout in Android Studio with JDK 21, Android SDK 37, NDK 28.2.13676358 and CMake 3.22.1.

```sh
./gradlew testDebugUnitTest lintDebug assembleDebug
```

Use gradlew.bat on Windows. The Debug APK is under app/build/outputs/apk/debug/. Sign distributable builds with your own release key. Version name and build number are defined in app/build.gradle.kts.

The project is distributed under [AGPL-3.0](../LICENSE). See the [Android third-party notices](THIRD_PARTY_NOTICES.md).
