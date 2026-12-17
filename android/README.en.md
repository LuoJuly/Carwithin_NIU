# CarWithin for Android

**English** · [简体中文](README.md) · [CarWithin project home](../README.en.md)

CarWithin receives the system CarLife interface on the same Android phone and provides local preview, touch input, and Wi-Fi Direct projection to compatible dashboards.

## Download and install

[Download Android builds](https://github.com/LuoJuly/Carwithin_NIU/releases) for Android 8.0 or newer. The current source may include features missing from older builds.

- Choose Wi-Fi 投屏 or 蓝牙投屏（实验） under 当前输出 → 小牛, then open 设置 → 车型预设 to select a [NIU profile](../README.en.md#supported-devices). Selecting a model switches to its output mode. Review the recommendation after sign-in or choose manually.
- Wi-Fi uses H.264 over TCP 11119. Choose the dashboard AP, phone hotspot, configured network or Wi-Fi Direct. Authorized protocols 20 and 21 offer experimental AP activation and network provisioning. See [setup and verification limits](../README.en.md#ble-provisioning-and-wi-fi-transport).
- Save a device under 蓝牙预设 and test a single JPEG under 蓝牙输出设置 before starting continuous CarLife projection. Adjust the byte limit, quality and pacing. NX Wind has a reported vehicle result. NXT Play still needs testing.
- The widget opens the app and shows a recent frame. Open 诊断与实验 to inspect Bluetooth and export combined logs.

The test APK uses a fresh signing key for each build. For upgrades, sign the unsigned APK with your own consistent key.

Update checks and release history use this fork’s Android releases. Versions without update metadata link to GitHub for manual download. The main branch incorporates [CarWithin Android 1.1.5 (build 11)](https://github.com/xmz28/CarWithin/commit/ece8497), including the Voge SR250GT Gen 2 Pro 7-inch and ZXMOTO 500RR 2025/2026 experimental profiles and connection recovery changes. The experimental Cyclone RT250 profile supports the dashboard hotspot or Wi-Fi Direct. For the RC401, join the dashboard to the phone hotspot and enter the dashboard IPv4 address.

The 5-inch NX Wind Pro 2026 preset defaults to Wi-Fi Direct. Select the dashboard to use its group owner address. The app uses timestamp and countdown framing with CRC16. The default compatible mode sends a heartbeat before startup and allows the first frame without waiting for confirmation. Choose strict confirmation in Wi-Fi output settings to wait for the dashboard. Earlier Android builds were tested on a vehicle. The new policy still needs vehicle testing.

The app defaults to NIU Wi-Fi on a fresh install. NXT Hyper 2024 and NX Wind Pro 2026 request 60 FPS and 6 Mbps. NX Pro 2025 and FX Pro 2025 use phone hotspot mode at 800×336, 15 FPS, 1 Mbps with a 30 FPS source. Selecting phone hotspot requests a local-only hotspot. Starting projection can provision the selected vehicle over authorized Bluetooth automatically. NXT Ultra 2025 and U3 Pro 2026 use trial profiles with 15 FPS, 1 Mbps, timestamp and countdown packets, navigation confirmation and periodic heartbeats. See [video and connection settings](../README.en.md) for frame pacing, packet formats and diagnostics.

Use the home screen to preview a map or ride dashboard before connecting to the instrument. Android supports AMap routes with a locally encrypted Web Services key and offline GPX tracks. See [independent projection and navigation](../README.en.md#independent-projection-and-navigation) for guidance, weather and battery options.

## Quick start

1. Enable Wi-Fi on the phone and put the dashboard into its projection or connected navigation mode.
2. From CarWithin's home screen, open Current output, select the dashboard profile, scan, and connect to your dashboard. Grant Android's nearby-device or location permission when prompted.
3. Return home and tap Start local CarLife. Under Settings → CarLife, keep automatic host selection or select an installed host. Follow its connection prompts, then return to CarWithin to view the interface or enter full screen. The app sends video to the connected dashboard and tries to reconnect to the last verified dashboard on a later launch.
4. If the dashboard stays blank, try the moving test pattern in Current output. Stop CarLife from the home screen when finished.

After opening the app once, you can long-press the CarWithin launcher icon and select Start CarLife or Stop CarLife.

Settings offers 20, 30, and 60 FPS for local CarLife. Actual rates depend on the phone and dashboard. Other profiles use their own presets.

Under Output settings → Display area, adjust and preview the margins for each dashboard model or restore the defaults.

### New experimental profiles in Android 1.0.11

- Honda NWG150 7-inch, Zeeho AE3/AE3i 5-inch (1600×770), and CFMOTO 800MT-X portrait.
- Kove 450RR Man Island first generation (EasyConn BLE) and Kove 450R Man Island first generation (ThinkerRide). Select the profile for your exact model and dashboard protocol.

Full-map mode for Amap is optional under Settings → CarLife. Projection and touch controls depend on the phone host and dashboard firmware.

### New experimental profiles in Android 1.0.10

- Honda NS150LA, NS150GX (2025), NS125LA 5-inch TFT, and Zongshen RT150E.
- Kaiyue 800X Hard and 450RR High Performance, and Shouqu 5-inch JPEG. The Shouqu 5-inch H.264 profile remains available separately.
- CFMOTO 5-inch, 6.2-inch, 700MT-ADV, 800MT, 675SRR, and 500SR, plus Benelli TRK 502/702/702X.
- Voge DS800X and SR150C, Zontes 368E, 368G, and 703RR, and QJMotor SRT550.

Select the matching dashboard profile first. For dashboard hotspots, join your dashboard in Android Wi-Fi settings, then use the current Wi-Fi hotspot option in CarWithin when available. For Wi-Fi Direct, open the dashboard's projection mode, scan, and verify its name and MAC address before connecting. Compatibility depends on the dashboard firmware and connection mode.

BMS access remains read-only. Version 1.0.10 adds protection, alarm, and MOS information on supported hardware, improves older JBD device support, and adds voltage CSV export from ride history.

### Pair a Ninebot 4.3-inch dashboard

1. In Connection settings, select Ninebot 4.3-inch, then scan under Ninebot vehicle pairing and choose your vehicle.
2. Wait for the app to say the vehicle is ready, then briefly press the P button once.
3. Start local CarLife. After navigation opens, scan for and select the vehicle’s Wi-Fi dashboard the first time. Later sessions try to wake the dashboard and use the saved association. If the dashboard is already connected, stop CarLife to associate it manually.
4. If returning to the official Ninebot app invalidates the saved key, use Re-pair (P button).

The 4.3-inch profile starts sending video after a valid heartbeat reply for the current session. Projection ends if an established session receives no valid reply for four seconds.

## LAN browser and BMS

Choose LAN browser output and start CarLife. Open the address shown on the home screen from a receiver on the same network. Select Wi-Fi audio in Sound settings to play sound on the receiver.

In Settings → Battery & BMS, scan for a device, configure the battery card, or start recording ride voltage. The new ZEEHO, Shouqu, Kove, and Moto Morini profiles are experimental. New BMS devices still need hardware verification.

## Compatibility

| Device or feature | Verification |
|---|---|
| OPPO PHB110, Android 16 | Local CarLife display and touch input verified |
| Ninebot KZ110 5-inch | CarLife display verified through the OPPO phone |
| Ninebot 4.3-inch | Pairing, automatic navigation startup, and projection verified on a Redmi K30 5G (Android 13) and one dashboard |
| Ninebot 7-inch | Experimental profile, hardware verification pending |
| Tailing 4.3-inch and ZEEHO 6.2-inch | Protocol presets included, CarWithin hardware verification pending |

## Build from source

Open `android/` from `android-v1.1.5-niu.5` in Android Studio with JDK 21 and Android SDK 37.

```sh
./gradlew testDebugUnitTest lintDebug assembleDebug
```

Use gradlew.bat on Windows. The Debug APK is under app/build/outputs/apk/debug/. Sign distributable builds with your own release key. Version name and build number are defined in app/build.gradle.kts.

The project is distributed under [AGPL-3.0](../LICENSE). See the [Android third-party notices](THIRD_PARTY_NOTICES.md).
