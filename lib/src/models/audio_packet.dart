import 'dart:typed_data';

/// Pacote de áudio PCM recebido via UDP com identificação do remetente.
class WalkieTalkieAudioPacket {
  /// Bytes PCM 16-bit mono 16kHz.
  final Uint8List data;

  /// Endereço IP de origem do pacote.
  final String senderIp;

  /// Porta UDP de origem do pacote.
  final int senderPort;

  const WalkieTalkieAudioPacket({
    required this.data,
    required this.senderIp,
    required this.senderPort,
  });
}
