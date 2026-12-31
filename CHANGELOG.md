## 1.2.0
- Added `enableBackgroundAudio` parameter (defaults to `true`) to `WalkieTalkie.init(...)` to keep mobile audio listening active with the screen off:
  - On iOS, enables `iosAllowBackgroundAudio` in `FlutterPcmSound`, adds `AVAudioSessionCategoryOptions.mixWithOthers`, and sends periodic silent PCM keep-alive frames (10ms every 2s while idle) to preserve the active `AVAudioSession`.
- Added `ensureAudioSessionActive()` helper to reactivate the mobile `AudioSession` before playing incoming audio received in the background.
- Updated `README.md` with iOS `UIBackgroundModes: audio` setup and Android background listening guidelines (Foreground Service, `WAKE_LOCK`, `WifiLock`, and battery optimization exemption).

## 1.1.0
- Added half-duplex state machine (`WalkieTalkieState`: `uninitialized`, `idle`, `transmitting`, `receiving`, `muted`) with `stateStream`, echo/feedback prevention, and 30s safety transmission timeout.
- Added native Windows PCM streaming playback via `winmm.dll` (`WindowsPcmPlayer`) and migrated mobile playback from `flutter_sound` to `flutter_pcm_sound` (fixing Windows CMake build incompatibility).
- Added direct addressing (`connectToAddress`) and multi-target broadcast (`connectToTargets`) for group channels alongside mDNS discovery.
- Added safe UDP datagram chunking (`maxChunkBytes = 1024`), sender metadata (`WalkieTalkieAudioPacket`), and loopback filtering in `SocketManager`.
- Added synthetic in-memory PTT start beep and double Roger Beep (`PcmToneGenerator`), mute control (`setMuted`), and speakerphone `AudioSession` setup on mobile.
- Added `userId` and `attributes` fields to `WalkieTalkieDevice` and peer refresh on IP/port changes in `DiscoveryManager`.
- Added unit tests covering `WalkieTalkieDevice`, UDP chunking, local loopback, and tone generation.
- Widened Dart SDK constraint to `>=3.10.0 <4.0.0`.

## 1.0.0
- Initial stable release.
- Support for P2P voice communication over local Wi-Fi.
- Automatic device discovery using mDNS (Bonsoir).
- Low-latency audio streaming via UDP (PCM 16-bit).
- Support for Android 13+ permissions.
