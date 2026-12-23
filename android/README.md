# Building Myntra for Android

[简体中文](README_zh_CN.md)

> [!WARNING]
> **Using AI apps such as Claude or ChatGPT on an Android phone is not recommended. It may get your account banned or
> cause other problems.**
>
> Android apps can read the phone's language, time zone, and SIM carrier and country, and can tell that a VPN is on.
> Myntra can't change or hide any of this. When it doesn't match the exit IP, your account may be restricted or banned.
> Use AI apps on a computer instead.

Myntra publishes no Android build for now, so build it yourself.

## What you need

- A computer on Windows, macOS or Linux, and a phone, tablet or TV on Android 7.0 or later.
- The Android SDK with NDK 28.2.13676358. In [Android Studio](https://developer.android.com/studio), turn on **Show
  Package Details** under **SDK Manager → SDK Tools** to pick that NDK version.
- [Flutter](https://docs.flutter.dev/get-started/install) 3.50, [Go](https://go.dev/dl/) 1.27 and
  [Rust](https://rustup.rs/) through rustup, with the Android targets:

  ```bash
  rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
  ```

## Sign it

Android accepts an update only when it is signed with the same key. Without a key of your own the build still works: it
is signed with this computer's debug key and its package name ends in `.dev`, and a build from another computer cannot
update it. For lasting use, create your own key first:

```bash
keytool -genkeypair -v -keystore android/app/keystore.jks -alias myntra -keyalg RSA -keysize 4096 -validity 10000
```

Then put its passwords in `android/local.properties`:

```
storePassword=the keystore password
keyAlias=myntra
keyPassword=the key password
```

Git ignores both files. Keep a backup of the key: without it you can only uninstall and install again, which also deletes
the settings on the phone.

## Build and install

```bash
git clone --recursive https://github.com/Link2theWorld/Myntra.git
cd Myntra
flutter pub get
dart tool/package.dart android --arch arm64     # phones of recent years are all arm64
```

The APK is in `dist/`. Open it on the phone, or install it on a connected one with `adb install`. The first time Myntra
connects, Android asks whether to let it set up a VPN.

Without `--arch arm64` it builds arm64, armv7 and x86_64. The first build compiles the Go core and the Rust code, which
takes a few minutes. To update, pull, build again and install over the old version.

## Turn on the kill switch

Android lets no app set up a firewall of its own, so the kill switch is in the system settings:

1. Connect once in Myntra and allow it to set up a VPN.
2. Open **Settings → General → Kill switch** in Myntra, which leads to Android's VPN settings.
3. Tap the gear beside Myntra and turn on **Always-on VPN** and **Block connections without VPN**.

From then on Android blocks all traffic while the tunnel is down or after Myntra crashes. That includes disconnecting in
Myntra: turn both switches off to go online directly. Printers, NAS units and other LAN devices are out of reach too. On
Android 10 and later, Myntra's home page tells you while connected if the kill switch is off. Before Android 8.0 there is
no **Block connections without VPN**.

## How Android differs

- It runs the mihomo core, not the desktop's Concord. UDP is handled as on the desktop: it goes to a Hysteria2 or similar
  node on the same server, and is rejected when there is none.
- There is no strict mode or My fingerprint page, and servers cannot be managed from the phone.
- There is no LAN allowlist: LAN devices are reached directly while the kill switch is off, and none of them while it is
  on.
- Myntra's own kill switch exists only on the desktop. Unless you turn on the two system switches above, traffic goes out
  directly after a disconnect or a failure.
- Apps you exclude under **Access control** skip the tunnel and connect directly. With **Block connections without VPN**
  on, they have no network.
- Android's own connectivity checks may go outside the tunnel, even with the kill switch on. No app can change that.
- Other apps on the phone can tell that a VPN is on, and can connect to the proxy port Myntra opens on the phone.
