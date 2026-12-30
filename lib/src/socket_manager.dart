import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models/audio_packet.dart';
import 'models/device.dart';

class SocketManager {
  /// Tamanho máximo por datagrama UDP para evitar fragmentação no Wi-Fi.
  static const int maxChunkBytes = 1024;

  RawDatagramSocket? _socket;
  String? _localIp;
  final _packetStreamController =
      StreamController<WalkieTalkieAudioPacket>.broadcast();
  final _audioStreamController = StreamController<Uint8List>.broadcast();
  final _statusController = StreamController<String>.broadcast();

  Stream<WalkieTalkieAudioPacket> get packetStream =>
      _packetStreamController.stream;
  Stream<Uint8List> get audioStream => _audioStreamController.stream;
  Stream<String> get statusStream => _statusController.stream;
  int? get boundPort => _socket?.port;

  /// Divide um buffer PCM em fatias de tamanho seguro para envio UDP.
  static List<Uint8List> chunkPcm(
    Uint8List data, {
    int chunkSize = maxChunkBytes,
  }) {
    if (data.isEmpty) return const [];
    if (data.length <= chunkSize) return [data];

    final chunks = <Uint8List>[];
    for (var offset = 0; offset < data.length; offset += chunkSize) {
      final end = (offset + chunkSize < data.length)
          ? offset + chunkSize
          : data.length;
      chunks.add(Uint8List.sublistView(data, offset, end));
    }
    return chunks;
  }

  void setLocalIp(String? ip) {
    _localIp = ip;
  }

  Future<int> init(int port, {String? localIp}) async {
    _localIp = localIp;
    _socket?.close();

    try {
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
    } on SocketException {
      // Se a porta padrão estiver ocupada, faz fallback para porta efêmera.
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
      );
    }

    _socket!.listen((RawSocketEvent event) {
      if (event != RawSocketEvent.read) return;
      Datagram? dg = _socket?.receive();
      while (dg != null) {
        final senderIp = dg.address.address;
        final isLoopback = _localIp != null &&
            _localIp!.isNotEmpty &&
            senderIp == _localIp &&
            dg.port == _socket!.port;
        if (!isLoopback) {
          final bytes = Uint8List.fromList(dg.data);
          if (!_packetStreamController.isClosed) {
            _packetStreamController.add(
              WalkieTalkieAudioPacket(
                data: bytes,
                senderIp: senderIp,
                senderPort: dg.port,
              ),
            );
          }
          if (!_audioStreamController.isClosed) {
            _audioStreamController.add(bytes);
          }
        }
        dg = _socket?.receive();
      }
    });

    return _socket!.port;
  }

  void sendAudio(Uint8List data, String targetIp, int targetPort) {
    final socket = _socket;
    if (socket == null || targetIp.isEmpty || targetPort <= 0 || data.isEmpty) {
      return;
    }

    try {
      final address = InternetAddress(targetIp);
      final chunks = chunkPcm(data);
      for (final chunk in chunks) {
        socket.send(chunk, address, targetPort);
      }
    } catch (e) {
      debugPrint('Error sending audio to $targetIp:$targetPort: $e');
      if (!_statusController.isClosed) {
        _statusController.add('Error sending audio: $e');
      }
    }
  }

  void sendAudioToMany(Uint8List data, Iterable<WalkieTalkieDevice> targets) {
    final socket = _socket;
    if (socket == null || data.isEmpty) return;

    final chunks = chunkPcm(data);
    for (final target in targets) {
      if (target.ip.isEmpty || target.port <= 0) continue;
      try {
        final address = InternetAddress(target.ip);
        for (final chunk in chunks) {
          socket.send(chunk, address, target.port);
        }
      } catch (e) {
        debugPrint(
          'Error sending audio to ${target.ip}:${target.port}: $e',
        );
      }
    }
  }

  void dispose() {
    _socket?.close();
    _socket = null;
    if (!_packetStreamController.isClosed) {
      _packetStreamController.close();
    }
    if (!_audioStreamController.isClosed) {
      _audioStreamController.close();
    }
    if (!_statusController.isClosed) {
      _statusController.close();
    }
  }
}
