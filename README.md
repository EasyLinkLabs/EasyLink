# EasyLink

English · [简体中文](README.zh-CN.md)

[Development plan](https://github.com/EasyLinkLabs/EasyLink-Docs/blob/main/roadmap-v1.md) · [v0.9.2 test notes](https://github.com/EasyLinkLabs/EasyLink-Docs/blob/main/development-092.md)

Share files between phones and computers on the same Wi-Fi network or hotspot. You can also use an Android phone as a webcam or microphone for a Windows meeting. No account is required.

**[Download EasyLink](https://easylinklabs.github.io/EasyLink-Web/en.html)** · [Release history](https://github.com/EasyLinkLabs/EasyLink/releases) · [Privacy](https://easylinklabs.github.io/EasyLink-Web/privacy.html#english) · [Code signing](https://easylinklabs.github.io/EasyLink-Web/code-signing.html#english)

## Quick actions in v0.9.7

- Choose **Send files**, **Phone camera** or **Phone microphone**. On Android, long-press the app icon for camera and microphone shortcuts. Opening a shortcut does not start capture.
- On Windows, use **Send to → EasyLink** on local files, then select a device and confirm. Click the tray icon to restore the window. Starting at login is optional in the installer.
- In a meeting, choose **EasyLink Camera** and **CABLE Output**. Use headphones for playback. The incoming phone meter cannot verify which device a meeting app selected.
- Device nicknames are local labels. Check the device fingerprint before sharing.

## Choose your device

Install EasyLink on both devices. The Android and Windows downloads below are test builds.

| Platform | Download | Before you install |
| --- | --- | --- |
| Android 7+ | [APK](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Android.apk) | ARM64 or x86_64. A stable signing key is used from v0.8.1 onward. Back up received files before uninstalling an older build. |
| Windows x64 | [Installer](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Setup-x64.exe) | The installer is unsigned. Check the [SHA-256 sums](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/SHA256SUMS.txt) before running it. |
| macOS | [Developer preview](https://easylinklabs.github.io/EasyLink-Web/en.html#apple) | Ad hoc signed and not notarized. |
| iPhone | [Developer preview](https://easylinklabs.github.io/EasyLink-Web/en.html#apple) | The unsigned IPA requires developer signing before installation. |

Starting with v0.8.3, the app follows your system language. Chinese locales use Simplified Chinese. Other locales use English. Open **Device settings → Language** (本机设置 → 语言) to switch at any time.

On Android v0.8.5 or later, choose **Update now** in Device settings. Allow EasyLink to install apps if prompted, then confirm installation in Android. You can also save the installer for later. When upgrading from an earlier version, open the downloaded APK manually this time.

## Send your first file

Android can stream seekable local files directly. Some sources require a temporary copy. Leave enough space for these files. The mobile app keeps the screen awake during foreground transfers and Android camera or microphone sharing. Background sharing requires explicit consent. Locking the phone can still interrupt transfers or capture on some devices.

1. Connect both devices to the same trusted network. Keep EasyLink open on both.
2. On the receiving device, turn on **Allow incoming files**.
3. On the sender, choose **Select files**, pick a photo and tap the receiving device.
4. Check the sender and file details on the receiving device before accepting. Open the inbox to find the saved copy.

If a device is missing, allow local network access and check the firewall on your private network. Try the QR code option if discovery fails. Guest Wi-Fi can block direct connections even when both devices show the same network name.

## Use your Android phone in a meeting

Open **Preview** on the computer, allow pairing and select the computer on the phone. Compare the pairing codes before accepting. Choose what to share and keep the phone in the foreground. Previewing the picture or listening in EasyLink requires no virtual devices.

For meeting apps on **Windows 11 x64**, open **Preview → Meeting devices** before pairing and install only the components you need.

- **Camera** — Install the camera component, authorize camera use on the phone, enable the virtual camera on the computer and select **EasyLink Camera** in the meeting app. Other apps with camera permission can access the feed while it is active.
- **Microphone** — Install the standard [VB-CABLE](https://vb-audio.com/Cable/) from VB-Audio and restart Windows. Keep your headphones or speakers as both the default and communications playback device. Authorize microphone use on the phone, turn off local monitoring and enable the virtual microphone. EasyLink sends audio to **CABLE Input**. Select **CABLE Output** as the meeting microphone. VB-CABLE is proprietary third-party software distributed separately.

Stop sharing on the phone when done. To remove the camera component, close meeting apps and use the uninstall option in Meeting devices before removing EasyLink.

## Development

The [Flutter client](app/README.md) uses [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) for discovery and HTTPS file transfer. The Rust core reuses components from [LocalSend](https://github.com/localsend/localsend). The Flutter interface was developed independently.

- [Native builds](NATIVE.md) · [Packaging and upgrades](BUILDS.md) · [Signing](SIGNING.md)
- [Media components](https://github.com/EasyLinkLabs/EasyLink-Drivers) · [Website](https://github.com/EasyLinkLabs/EasyLink-Web) · [Roadmap and test reports](https://github.com/EasyLinkLabs/EasyLink-Docs)
- Run `flutter pub get`, `flutter analyze` and `flutter test` from `app/`. See [language tests](app/test/language_test.dart) for translation coverage and placeholder checks.

Original code in this repository is licensed under [Apache 2.0](LICENSE). Third-party components retain their respective licenses.
