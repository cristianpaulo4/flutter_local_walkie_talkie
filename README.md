# Flutter Local Walkie Talkie 🎙️

A robust Flutter package for peer-to-peer (P2P) voice communication over local Wi-Fi networks. Ideal for situations without internet access, events, or indoor communication.

## ✨ Features

- **Zero-Configuration**: Automatic device discovery using mDNS (Bonsoir).
- **Direct & Group Channels**: Connect directly via IP/port (`connectToAddress`) or broadcast to multiple peers simultaneously (`connectToTargets`) without relying solely on mDNS.
- **Real Half-Duplex Radio**: Built-in `WalkieTalkieState` (`uninitialized`, `idle`, `transmitting`, `receiving`, `muted`) with `stateStream`, echo prevention, mute toggle (`setMuted`), and 30s safety timeout.
- **Roger Beep**: Synthetic in-memory PCM PTT start beep and double Roger Beep (`PcmToneGenerator`), configurable via `enableRogerBeep`.
- **Background Listening (Screen Off)**: `enableBackgroundAudio` option and `ensureAudioSessionActive()` helper to keep audio ready in the background on Android and iOS.
- **Stable UDP Streaming**: Automatic PCM chunking (`maxChunkBytes = 1024`), sender metadata (`WalkieTalkieAudioPacket`), loopback filtering, and ephemeral port fallback.
- **Cross-Platform Audio**: Native Windows PCM streaming via Win32 `waveOut` (`WindowsPcmPlayer`) plus Android/iOS playback via `flutter_pcm_sound` and `AudioSession` speakerphone routing.
- **Modern Support**: Compatible with Android 13+ and 14 permissions.

## 🛠 Technical Details

- **Network Protocol**: UDP (User Datagram Protocol) on port 4545 (configurable, with ephemeral fallback).
- **Discovery**: `_wtalkie._udp` protocol via mDNS (with `ip`, `user_id`, and custom attributes).
- **Audio Pipeline (PCM 16-bit, 16kHz, mono)**:
  - Recording: `record`.
  - Playback (Android/iOS): `flutter_pcm_sound` with `audio_session`.
  - Playback (Windows): native `winmm.dll` `waveOut*` (`WindowsPcmPlayer`).

## 🚀 Getting Started

### 1. Permissions Setup

#### Android (`AndroidManifest.xml`)
Add the necessary permissions for audio and network discovery:

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE" />
<uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />
<!-- Required for discovery on recent Android versions -->
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
<uses-permission android:name="android.permission.NEARBY_WIFI_DEVICES" />
```

#### iOS (`Info.plist`)
Add keys for microphone and local network usage:

```xml
<key>NSMicrophoneUsageDescription</key>
<string>We need microphone access for radio communication.</string>
<key>NSLocalNetworkUsageDescription</key>
<string>We use the local network to find other nearby radios.</string>
<key>NSBonjourServices</key>
<array>
    <string>_wtalkie._udp</string>
</array>
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
</array>
```

### 2. Basic Usage

```dart
import 'package:flutter_local_walkie_talkie/flutter_local_walkie_talkie.dart';

// 1. Initialize WalkieTalkie
final walkieTalkie = WalkieTalkie();

void setup() async {
  // Request permissions before starting (use permission_handler)
  await walkieTalkie.init(
    deviceName: "Radio-Alpha",
    userId: "user_1",
    enableRogerBeep: true,
    enableBackgroundAudio: true,
  );

  // Listen to half-duplex state changes
  walkieTalkie.stateStream.listen((state) {
    print("Radio state: $state");
  });

  // 2. Start searching for other devices
  walkieTalkie.startSearching();

  // 3. Listen to the list of discovered devices
  walkieTalkie.discoveredDevices.listen((devices) {
    print("Found ${devices.length} active radios");
  });
}

// 4. Connect to a peer (via discovery or directly by IP/port) and talk!
void onTalkPressed(WalkieTalkieDevice peer) async {
  walkieTalkie.connectToDevice(peer);
  // Or direct connection:
  // walkieTalkie.connectToAddress(ip: '192.168.0.20', port: 4545);
  // Or group broadcast:
  // walkieTalkie.connectToTargets(peers);
  await walkieTalkie.startTalking();
}

void onTalkReleased() async {
  await walkieTalkie.stopTalking();
}

// Optional mute control
void onToggleMute(bool muted) async {
  await walkieTalkie.setMuted(muted);
}
```

## 🌙 Background Listening (Screen Off)

Use `enableBackgroundAudio: true` (enabled by default) in `init(...)` and call `ensureAudioSessionActive()` when an incoming transmission signal arrives while the app is backgrounded:

```dart
await walkieTalkie.init(
  deviceName: "Radio-Alpha",
  enableBackgroundAudio: true,
);

// Before playing incoming audio received in the background:
await walkieTalkie.ensureAudioSessionActive();
```

### Android Recommendations
To keep UDP sockets alive when the screen turns off on Android (Doze mode / battery saving), wrap your app with a native **Foreground Service** (`foregroundServiceType="mediaPlayback"`):
- Permissions in `AndroidManifest.xml`: `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, and `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`.
- Hold a `PowerManager.PARTIAL_WAKE_LOCK` and a `WifiManager.WifiLock` (`WIFI_MODE_FULL_LOW_LATENCY` on API 29+) while the service is running.
- Display a quiet ongoing notification (`IMPORTANCE_LOW`) and prompt users to exempt the app from battery optimization.

### iOS Setup
- Declare `UIBackgroundModes` with `audio` in `ios/Runner/Info.plist`.
- When `enableBackgroundAudio` is `true`, the package sets `iosAllowBackgroundAudio: true` on `FlutterPcmSound`, enables `AVAudioSessionCategoryOptions.mixWithOthers`, and feeds periodic silent PCM keep-alive frames (10ms every 2s while idle) so iOS keeps the `AVAudioSession` active while locked.

## 🔍 Troubleshooting

- **Cannot find other devices?**
  - Check if both are on the **same Wi-Fi**.
  - Some routers have "AP Isolation" enabled, which prevents communication between devices.
  - Ensure "Nearby Devices" permission (Android 13+) has been granted.
  - If multicast/mDNS is restricted, use `connectToAddress(ip, port)` directly.
- **Audio is silent?**
  - Use **Loopback** mode (connecting to IP `127.0.0.1`) to test your own audio hardware.
  - Check if the device's media volume is turned up and `isMuted` is `false`.

## 📄 License

This project is licensed under the MIT License - see the LICENSE file for details.
