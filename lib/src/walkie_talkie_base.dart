import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:record/record.dart' hide IosAudioCategory;

import 'discovery_manager.dart';
import 'models/audio_packet.dart';
import 'models/device.dart';
import 'pcm_tone_generator.dart';
import 'socket_manager.dart';
import 'windows_pcm_player.dart';

/// Estado operacional do rádio half-duplex.
enum WalkieTalkieState {
  uninitialized,
  idle,
  transmitting,
  receiving,
  muted,
}

/// Classe principal para comunicação de voz local (P2P UDP / mDNS)
/// com suporte a half-duplex real em Android, iOS e Windows.
class WalkieTalkie {
  final DiscoveryManager _discovery = DiscoveryManager();
  final SocketManager _socket = SocketManager();
  final AudioRecorder _recorder = AudioRecorder();
  final WindowsPcmPlayer _windowsPlayer = WindowsPcmPlayer();
  bool _mobilePlayerReady = false;

  final _stateController = StreamController<WalkieTalkieState>.broadcast();

  WalkieTalkieState _state = WalkieTalkieState.uninitialized;
  List<WalkieTalkieDevice> _targets = const [];
  bool _isInitialized = false;
  bool _isRecording = false;
  bool _isMuted = false;
  bool _enableRogerBeep = true;
  bool _enableBackgroundAudio = true;
  Duration _maxTransmissionDuration = const Duration(seconds: 30);
  int _localPort = 4545;
  String? _localIp;

  StreamSubscription<Uint8List>? _recorderSubscription;
  StreamSubscription<WalkieTalkieAudioPacket>? _packetSubscription;
  Timer? _receivingIdleTimer;
  Timer? _maxTxTimer;
  Timer? _iosBgKeepAliveTimer;

  WalkieTalkieState get state => _state;
  Stream<WalkieTalkieState> get stateStream => _stateController.stream;
  bool get isInitialized => _isInitialized;
  bool get isRecording => _isRecording;
  bool get isMuted => _isMuted;
  int get localPort => _localPort;
  String? get localIp => _localIp;
  WalkieTalkieDevice? get connectedDevice =>
      _targets.isNotEmpty ? _targets.first : null;
  List<WalkieTalkieDevice> get connectedTargets => List.unmodifiable(_targets);

  /// Stream de dispositivos descobertos via mDNS na rede local.
  Stream<List<WalkieTalkieDevice>> get discoveredDevices =>
      _discovery.devicesStream;

  /// Stream de pacotes de áudio recebidos com IP e porta de origem.
  Stream<WalkieTalkieAudioPacket> get packetStream => _socket.packetStream;

  /// Stream de áudio bruto recebido (compatibilidade retroativa).
  Stream<Uint8List> get receivedAudioStream => _socket.audioStream;

  void _setState(WalkieTalkieState next) {
    if (_state == next) return;
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  /// Resolve o IP local IPv4 priorizando interfaces privadas de LAN/Wi-Fi.
  Future<String?> resolveLocalIp() async {
    try {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        final wifiIp = await NetworkInfo().getWifiIP();
        if (wifiIp != null && wifiIp.isNotEmpty && wifiIp != '0.0.0.0') {
          return wifiIp;
        }
      }
    } catch (_) {}

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') ||
              ip.startsWith('10.') ||
              _is172Private(ip)) {
            return ip;
          }
          fallback ??= ip;
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  static bool _is172Private(String ip) {
    if (!ip.startsWith('172.')) return false;
    final parts = ip.split('.');
    if (parts.length < 2) return false;
    final second = int.tryParse(parts[1]) ?? -1;
    return second >= 16 && second <= 31;
  }

  /// Inicializa socket UDP, player de áudio (Android/iOS/Windows) e mDNS opcional.
  Future<void> init({
    String? deviceName,
    String? userId,
    Map<String, String>? metadata,
    int port = 4545,
    bool enableMdns = true,
    bool enableRogerBeep = true,
    bool enableBackgroundAudio = true,
    Duration maxTransmissionDuration = const Duration(seconds: 30),
  }) async {
    if (_isInitialized) return;

    _enableRogerBeep = enableRogerBeep;
    _enableBackgroundAudio = enableBackgroundAudio;
    _maxTransmissionDuration = maxTransmissionDuration;
    _localIp = await resolveLocalIp();
    _localPort = await _socket.init(port, localIp: _localIp);

    await _initAudioPlayback();

    _packetSubscription = _socket.packetStream.listen(_handleIncomingPacket);

    if (enableMdns && deviceName != null && deviceName.isNotEmpty) {
      try {
        await _discovery.registerService(
          deviceName,
          _localPort,
          ip: _localIp,
          userId: userId,
          attributes: metadata,
        );
      } catch (e) {
        debugPrint('[WalkieTalkie] Falha ao registrar mDNS: $e');
      }
    }

    _isInitialized = true;
    _setState(_isMuted ? WalkieTalkieState.muted : WalkieTalkieState.idle);
  }

  Future<void> _initAudioPlayback() async {
    if (!kIsWeb && Platform.isWindows) {
      await _windowsPlayer.open(sampleRate: 16000, channels: 1);
      return;
    }

    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }

    try {
      final session = await AudioSession.instance;
      final iosOptions = AVAudioSessionCategoryOptions.defaultToSpeaker |
          AVAudioSessionCategoryOptions.allowBluetooth |
          (_enableBackgroundAudio
              ? AVAudioSessionCategoryOptions.mixWithOthers
              : AVAudioSessionCategoryOptions.none);
      await session.configure(
        AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
          avAudioSessionCategoryOptions: iosOptions,
          avAudioSessionMode: AVAudioSessionMode.voiceChat,
          avAudioSessionRouteSharingPolicy:
              AVAudioSessionRouteSharingPolicy.defaultPolicy,
          avAudioSessionSetActiveOptions: AVAudioSessionSetActiveOptions.none,
          androidAudioAttributes: const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.speech,
            usage: AndroidAudioUsage.voiceCommunication,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
          androidWillPauseWhenDucked: false,
        ),
      );
      await session.setActive(true);
    } catch (e) {
      debugPrint('[WalkieTalkie] Falha ao configurar AudioSession: $e');
    }

    try {
      await FlutterPcmSound.setLogLevel(LogLevel.error);
      await FlutterPcmSound.setup(
        sampleRate: 16000,
        channelCount: 1,
        iosAudioCategory: IosAudioCategory.playAndRecord,
        iosAllowBackgroundAudio: _enableBackgroundAudio,
      );
      await FlutterPcmSound.setFeedThreshold(0);
      _mobilePlayerReady = true;

      if (!kIsWeb && Platform.isIOS && _enableBackgroundAudio) {
        _iosBgKeepAliveTimer?.cancel();
        final silentFrame = Uint8List(320); // 10ms de silêncio em PCM 16kHz mono
        _iosBgKeepAliveTimer = Timer.periodic(
          const Duration(seconds: 2),
          (_) {
            if (_isInitialized &&
                _mobilePlayerReady &&
                !_isRecording &&
                !_isMuted &&
                _state == WalkieTalkieState.idle) {
              _feedPlayer(silentFrame);
            }
          },
        );
      }
    } catch (e) {
      debugPrint('[WalkieTalkie] Erro iniciando player mobile: $e');
    }
  }

  /// Garante que a sessão de áudio móvel esteja ativa antes de reproduzir
  /// áudio entrante vindo de segundo plano.
  Future<void> ensureAudioSessionActive() async {
    if (kIsWeb ||
        Platform.environment.containsKey('FLUTTER_TEST') ||
        (!Platform.isAndroid && !Platform.isIOS)) {
      return;
    }
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (e) {
      debugPrint('[WalkieTalkie.ensureAudioSessionActive] $e');
    }
  }

  void _handleIncomingPacket(WalkieTalkieAudioPacket packet) {
    if (!_isInitialized || _isRecording || _isMuted) return;

    _setState(WalkieTalkieState.receiving);
    _receivingIdleTimer?.cancel();
    _receivingIdleTimer = Timer(const Duration(milliseconds: 650), () {
      if (!_isRecording && _state == WalkieTalkieState.receiving) {
        _setState(_isMuted ? WalkieTalkieState.muted : WalkieTalkieState.idle);
      }
    });

    _feedPlayer(packet.data);
  }

  void _feedPlayer(Uint8List pcmBytes) {
    if (pcmBytes.isEmpty) return;
    if (!kIsWeb && Platform.isWindows) {
      _windowsPlayer.feed(pcmBytes);
      return;
    }
    if (!_mobilePlayerReady) return;
    final evenLength = pcmBytes.length & ~1;
    if (evenLength == 0) return;
    // Garante offset 0 e comprimento par porque FlutterPcmSound lê bytes.buffer inteiro.
    final aligned =
        pcmBytes.length == evenLength && pcmBytes.offsetInBytes == 0
            ? pcmBytes
            : Uint8List.fromList(pcmBytes.sublist(0, evenLength));
    try {
      unawaited(
        FlutterPcmSound.feed(
          PcmArrayInt16(bytes: ByteData.view(aligned.buffer)),
        ),
      );
    } catch (e) {
      debugPrint('[WalkieTalkie] Erro ao reproduzir áudio: $e');
    }
  }

  /// Inicia busca de dispositivos via mDNS na rede local.
  Future<void> startSearching() async {
    try {
      await _discovery.startDiscovery();
    } catch (e) {
      debugPrint('[WalkieTalkie] Falha ao iniciar discovery mDNS: $e');
    }
  }

  /// Define um único dispositivo alvo para transmissão.
  void connectToDevice(WalkieTalkieDevice device) {
    _targets = [device];
  }

  /// Conecta diretamente por IP/porta sem depender de descoberta mDNS.
  void connectToAddress({
    required String ip,
    required int port,
    String? id,
    String? name,
    String? userId,
  }) {
    _targets = [
      WalkieTalkieDevice(
        id: id ?? '$ip:$port',
        name: name ?? '$ip:$port',
        ip: ip,
        port: port,
        userId: userId,
      ),
    ];
  }

  /// Define múltiplos destinatários simultâneos (ex.: canal "Todos / Equipe").
  void connectToTargets(List<WalkieTalkieDevice> devices) {
    _targets = devices
        .where((d) => d.ip.isNotEmpty && d.port > 0)
        .toList(growable: false);
  }

  /// Silencia ou reativa a reprodução de áudio entrante.
  Future<void> setMuted(bool muted) async {
    _isMuted = muted;
    if (muted && _isRecording) {
      await stopTalking();
    }
    if (!_isInitialized) return;
    _receivingIdleTimer?.cancel();
    _setState(muted ? WalkieTalkieState.muted : WalkieTalkieState.idle);
  }

  /// Envia bytes PCM crus para todos os alvos conectados.
  void sendAudio(Uint8List data) {
    if (_targets.isEmpty) return;
    _socket.sendAudioToMany(data, _targets);
  }

  /// Inicia transmissão Push-to-Talk (PTT) respeitando half-duplex.
  Future<bool> startTalking() async {
    if (!_isInitialized ||
        _targets.isEmpty ||
        _isRecording ||
        _isMuted ||
        _state == WalkieTalkieState.receiving) {
      return false;
    }

    try {
      final hasPermission = await _recorder.hasPermission();
      if (!hasPermission) return false;

      _isRecording = true;
      _setState(WalkieTalkieState.transmitting);

      if (_enableRogerBeep) {
        final startBeep = PcmToneGenerator.generatePttStartBeep();
        _feedPlayer(startBeep);
        _socket.sendAudioToMany(startBeep, _targets);
      }

      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );

      _recorderSubscription = stream.listen((data) {
        if (!_isRecording) return;
        _socket.sendAudioToMany(Uint8List.fromList(data), _targets);
      });

      _maxTxTimer?.cancel();
      _maxTxTimer = Timer(_maxTransmissionDuration, () {
        if (_isRecording) {
          stopTalking();
        }
      });

      return true;
    } catch (e) {
      _isRecording = false;
      _setState(_isMuted ? WalkieTalkieState.muted : WalkieTalkieState.idle);
      debugPrint('[WalkieTalkie] Erro ao iniciar gravação: $e');
      return false;
    }
  }

  /// Encerra transmissão PTT e envia o Roger Beep suave de fim de fala.
  Future<void> stopTalking() async {
    if (!_isRecording) return;

    _maxTxTimer?.cancel();
    _maxTxTimer = null;

    try {
      await _recorderSubscription?.cancel();
      _recorderSubscription = null;
      await _recorder.stop();

      if (_enableRogerBeep && _targets.isNotEmpty) {
        final rogerBeep = PcmToneGenerator.generateRogerBeep();
        _socket.sendAudioToMany(rogerBeep, _targets);
        _feedPlayer(rogerBeep);
      }
    } catch (e) {
      debugPrint('[WalkieTalkie] Erro ao parar gravação: $e');
    } finally {
      _isRecording = false;
      if (_isInitialized) {
        _setState(_isMuted ? WalkieTalkieState.muted : WalkieTalkieState.idle);
      }
    }
  }

  /// Libera todos os recursos de áudio e rede.
  Future<void> dispose() async {
    _receivingIdleTimer?.cancel();
    _receivingIdleTimer = null;
    _maxTxTimer?.cancel();
    _maxTxTimer = null;
    _iosBgKeepAliveTimer?.cancel();
    _iosBgKeepAliveTimer = null;

    if (!_isInitialized) {
      if (!_stateController.isClosed) {
        await _stateController.close();
      }
      return;
    }

    _isInitialized = false;
    await _packetSubscription?.cancel();
    _packetSubscription = null;
    await stopTalking();
    await _discovery.dispose();
    _socket.dispose();
    await _recorder.dispose();

    if (!kIsWeb && Platform.isWindows) {
      _windowsPlayer.close();
    } else if (_mobilePlayerReady) {
      _mobilePlayerReady = false;
      try {
        await FlutterPcmSound.release();
      } catch (_) {}
    }

    if (!_stateController.isClosed) {
      await _stateController.close();
    }
  }
}
