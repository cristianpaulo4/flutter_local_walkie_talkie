import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_local_walkie_talkie/flutter_local_walkie_talkie.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WalkieTalkieDevice', () {
    test('mantém igualdade por id e suporta userId e attributes', () {
      const a = WalkieTalkieDevice(
        id: 'dev_1',
        name: 'Paulo',
        ip: '192.168.0.10',
        port: 4545,
        userId: 'u1',
        attributes: {'role': 'admin'},
      );
      const b = WalkieTalkieDevice(
        id: 'dev_1',
        name: 'Paulo (Novo)',
        ip: '192.168.0.22',
        port: 4546,
        userId: 'u1',
      );
      expect(a, equals(b));
      expect(a.copyWith(ip: '10.0.0.5').ip, '10.0.0.5');
      expect(a.userId, 'u1');
    });
  });

  group('SocketManager.chunkPcm', () {
    test('fatia buffers maiores que maxChunkBytes sem perder bytes', () {
      final input = Uint8List.fromList(List.generate(3000, (i) => i % 256));
      final chunks = SocketManager.chunkPcm(input);

      expect(chunks.length, 3);
      expect(chunks[0].length, SocketManager.maxChunkBytes);
      expect(chunks[1].length, SocketManager.maxChunkBytes);
      expect(chunks[2].length, 3000 - (SocketManager.maxChunkBytes * 2));

      final merged = chunks.expand((c) => c).toList();
      expect(merged, equals(input));
    });

    test('envia e recebe áudio UDP entre dois sockets locais', () async {
      final sender = SocketManager();
      final receiver = SocketManager();
      try {
        await sender.init(0, localIp: '127.0.0.1');
        final rxPort = await receiver.init(0, localIp: '127.0.0.1');

        final completer = Completer<WalkieTalkieAudioPacket>();
        final sub = receiver.packetStream.listen((packet) {
          if (!completer.isCompleted) completer.complete(packet);
        });

        final payload = Uint8List.fromList([10, 20, 30, 40, 50]);
        sender.sendAudio(payload, '127.0.0.1', rxPort);

        final received = await completer.future.timeout(
          const Duration(seconds: 3),
        );
        expect(received.data, equals(payload));
        expect(received.senderIp, '127.0.0.1');
        await sub.cancel();
      } finally {
        sender.dispose();
        receiver.dispose();
      }
    });
  });

  group('PcmToneGenerator', () {
    test('gera buffers PCM 16-bit não vazios e alinhados em 2 bytes', () {
      final startBeep = PcmToneGenerator.generatePttStartBeep();
      final rogerBeep = PcmToneGenerator.generateRogerBeep();

      expect(startBeep.isNotEmpty, isTrue);
      expect(startBeep.length.isEven, isTrue);
      expect(rogerBeep.length, greaterThan(startBeep.length));
      expect(rogerBeep.length.isEven, isTrue);
    });
  });
}
