import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

const int _waveMapper = 0xFFFFFFFF;
const int _waveFormatPcm = 1;
const int _callbackNull = 0;
const int _whdrDone = 0x00000001;
const int _maxInFlightBuffers = 64;

@Packed(1)
final class _WaveFormatEx extends Struct {
  @Uint16()
  external int wFormatTag;

  @Uint16()
  external int nChannels;

  @Uint32()
  external int nSamplesPerSec;

  @Uint32()
  external int nAvgBytesPerSec;

  @Uint16()
  external int nBlockAlign;

  @Uint16()
  external int wBitsPerSample;

  @Uint16()
  external int cbSize;
}

final class _WaveHdr extends Struct {
  external Pointer<Uint8> lpData;

  @Uint32()
  external int dwBufferLength;

  @Uint32()
  external int dwBytesRecorded;

  @IntPtr()
  external int dwUser;

  @Uint32()
  external int dwFlags;

  @Uint32()
  external int dwLoops;

  external Pointer<_WaveHdr> lpNext;

  @IntPtr()
  external int reserved;
}

typedef _WaveOutOpenNative = Uint32 Function(
  Pointer<IntPtr> phwo,
  Uint32 uDeviceID,
  Pointer<_WaveFormatEx> pwfx,
  IntPtr dwCallback,
  IntPtr dwInstance,
  Uint32 fdwOpen,
);
typedef _WaveOutOpenDart = int Function(
  Pointer<IntPtr> phwo,
  int uDeviceID,
  Pointer<_WaveFormatEx> pwfx,
  int dwCallback,
  int dwInstance,
  int fdwOpen,
);

typedef _WaveOutHdrNative = Uint32 Function(
  IntPtr hwo,
  Pointer<_WaveHdr> pwh,
  Uint32 cbwh,
);
typedef _WaveOutHdrDart = int Function(
  int hwo,
  Pointer<_WaveHdr> pwh,
  int cbwh,
);

typedef _WaveOutHandleNative = Uint32 Function(IntPtr hwo);
typedef _WaveOutHandleDart = int Function(int hwo);

final class _InFlightBuffer {
  final Pointer<_WaveHdr> header;
  final Pointer<Uint8> data;

  const _InFlightBuffer(this.header, this.data);
}

/// Player de streaming PCM 16-bit nativo para Windows usando `winmm.dll`
/// (`waveOut*`), já que `flutter_sound` não implementa streaming PCM no Windows.
class WindowsPcmPlayer {
  _WaveOutOpenDart? _waveOutOpen;
  _WaveOutHdrDart? _waveOutPrepareHeader;
  _WaveOutHdrDart? _waveOutWrite;
  _WaveOutHdrDart? _waveOutUnprepareHeader;
  _WaveOutHandleDart? _waveOutReset;
  _WaveOutHandleDart? _waveOutClose;

  int _hWaveOut = 0;
  bool _isOpen = false;
  Timer? _reclaimTimer;
  final List<_InFlightBuffer> _inFlight = [];

  bool get isOpen => _isOpen;

  Future<bool> open({int sampleRate = 16000, int channels = 1}) async {
    if (!Platform.isWindows ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return false;
    }
    if (_isOpen) return true;

    try {
      final lib = DynamicLibrary.open('winmm.dll');
      _waveOutOpen = lib
          .lookupFunction<_WaveOutOpenNative, _WaveOutOpenDart>('waveOutOpen');
      _waveOutPrepareHeader =
          lib.lookupFunction<_WaveOutHdrNative, _WaveOutHdrDart>(
        'waveOutPrepareHeader',
      );
      _waveOutWrite =
          lib.lookupFunction<_WaveOutHdrNative, _WaveOutHdrDart>('waveOutWrite');
      _waveOutUnprepareHeader =
          lib.lookupFunction<_WaveOutHdrNative, _WaveOutHdrDart>(
        'waveOutUnprepareHeader',
      );
      _waveOutReset = lib.lookupFunction<_WaveOutHandleNative, _WaveOutHandleDart>(
        'waveOutReset',
      );
      _waveOutClose = lib.lookupFunction<_WaveOutHandleNative, _WaveOutHandleDart>(
        'waveOutClose',
      );

      final fmt = calloc<_WaveFormatEx>();
      final handlePtr = calloc<IntPtr>();
      try {
        final blockAlign = channels * 2;
        fmt.ref.wFormatTag = _waveFormatPcm;
        fmt.ref.nChannels = channels;
        fmt.ref.nSamplesPerSec = sampleRate;
        fmt.ref.wBitsPerSample = 16;
        fmt.ref.nBlockAlign = blockAlign;
        fmt.ref.nAvgBytesPerSec = sampleRate * blockAlign;
        fmt.ref.cbSize = 0;

        final rc = _waveOutOpen!(
          handlePtr,
          _waveMapper,
          fmt,
          0,
          0,
          _callbackNull,
        );
        if (rc != 0) {
          debugPrint('[WindowsPcmPlayer] waveOutOpen falhou: $rc');
          return false;
        }
        _hWaveOut = handlePtr.value;
        _isOpen = true;
        _reclaimTimer = Timer.periodic(
          const Duration(milliseconds: 120),
          (_) => _reclaimDoneBuffers(),
        );
        return true;
      } finally {
        calloc.free(fmt);
        calloc.free(handlePtr);
      }
    } catch (e) {
      debugPrint('[WindowsPcmPlayer.open] $e');
      return false;
    }
  }

  void feed(Uint8List pcmBytes) {
    if (!_isOpen || _hWaveOut == 0 || pcmBytes.isEmpty) return;
    _reclaimDoneBuffers();

    // Evita crescimento descontrolado se o dispositivo de saída atrasar.
    if (_inFlight.length >= _maxInFlightBuffers) {
      return;
    }

    final dataPtr = calloc<Uint8>(pcmBytes.length);
    dataPtr.asTypedList(pcmBytes.length).setAll(0, pcmBytes);

    final hdrPtr = calloc<_WaveHdr>();
    hdrPtr.ref.lpData = dataPtr;
    hdrPtr.ref.dwBufferLength = pcmBytes.length;
    hdrPtr.ref.dwBytesRecorded = 0;
    hdrPtr.ref.dwUser = 0;
    hdrPtr.ref.dwFlags = 0;
    hdrPtr.ref.dwLoops = 0;
    hdrPtr.ref.lpNext = nullptr;
    hdrPtr.ref.reserved = 0;

    final hdrSize = sizeOf<_WaveHdr>();
    final prepRc = _waveOutPrepareHeader!(_hWaveOut, hdrPtr, hdrSize);
    if (prepRc != 0) {
      calloc.free(hdrPtr);
      calloc.free(dataPtr);
      return;
    }

    final writeRc = _waveOutWrite!(_hWaveOut, hdrPtr, hdrSize);
    if (writeRc != 0) {
      _waveOutUnprepareHeader!(_hWaveOut, hdrPtr, hdrSize);
      calloc.free(hdrPtr);
      calloc.free(dataPtr);
      return;
    }

    _inFlight.add(_InFlightBuffer(hdrPtr, dataPtr));
  }

  void _reclaimDoneBuffers() {
    if (_hWaveOut == 0 || _inFlight.isEmpty) return;
    final hdrSize = sizeOf<_WaveHdr>();
    _inFlight.removeWhere((buf) {
      if ((buf.header.ref.dwFlags & _whdrDone) == 0) return false;
      _waveOutUnprepareHeader?.call(_hWaveOut, buf.header, hdrSize);
      calloc.free(buf.header);
      calloc.free(buf.data);
      return true;
    });
  }

  void close() {
    _reclaimTimer?.cancel();
    _reclaimTimer = null;

    if (_isOpen && _hWaveOut != 0) {
      _waveOutReset?.call(_hWaveOut);
      final hdrSize = sizeOf<_WaveHdr>();
      for (final buf in _inFlight) {
        _waveOutUnprepareHeader?.call(_hWaveOut, buf.header, hdrSize);
        calloc.free(buf.header);
        calloc.free(buf.data);
      }
      _inFlight.clear();
      _waveOutClose?.call(_hWaveOut);
    }

    _hWaveOut = 0;
    _isOpen = false;
  }
}
