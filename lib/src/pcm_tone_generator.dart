import 'dart:math' as math;
import 'dart:typed_data';

/// Gera tons curtos de rádio (PCM 16-bit signed LE, mono, 16kHz) em memória,
/// evitando dependência de arquivos de áudio externos.
abstract class PcmToneGenerator {
  static const int defaultSampleRate = 16000;

  /// Bipe curto de abertura de transmissão PTT (~70ms, 880 Hz).
  static Uint8List generatePttStartBeep({
    int sampleRate = defaultSampleRate,
    double amplitude = 0.22,
  }) {
    return _synthesizeTone(
      frequencyHz: 880.0,
      durationMs: 70,
      sampleRate: sampleRate,
      amplitude: amplitude,
    );
  }

  /// Roger Beep duplo suave ao encerrar a transmissão (~140ms).
  static Uint8List generateRogerBeep({
    int sampleRate = defaultSampleRate,
    double amplitude = 0.20,
  }) {
    final first = _synthesizeTone(
      frequencyHz: 1046.5,
      durationMs: 55,
      sampleRate: sampleRate,
      amplitude: amplitude,
    );
    final gap = Uint8List((sampleRate * 0.025).round() * 2);
    final second = _synthesizeTone(
      frequencyHz: 1318.5,
      durationMs: 60,
      sampleRate: sampleRate,
      amplitude: amplitude,
    );
    final builder = BytesBuilder(copy: false)
      ..add(first)
      ..add(gap)
      ..add(second);
    return builder.toBytes();
  }

  static Uint8List _synthesizeTone({
    required double frequencyHz,
    required int durationMs,
    required int sampleRate,
    required double amplitude,
  }) {
    final sampleCount = (sampleRate * durationMs / 1000).round();
    final bytes = ByteData(sampleCount * 2);
    final fadeSamples = math.max(1, (sampleRate * 0.008).round());

    for (var i = 0; i < sampleCount; i++) {
      var envelope = 1.0;
      if (i < fadeSamples) {
        envelope = i / fadeSamples;
      } else if (i > sampleCount - fadeSamples) {
        envelope = (sampleCount - i) / fadeSamples;
      }
      final t = i / sampleRate;
      final sample = math.sin(2 * math.pi * frequencyHz * t) * amplitude * envelope;
      final pcm16 = (sample * 32767).round().clamp(-32768, 32767);
      bytes.setInt16(i * 2, pcm16, Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}
