import 'dart:async';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

import 'models/device.dart';

class DiscoveryManager {
  static const String serviceType = '_wtalkie._udp';
  final _devicesController =
      StreamController<List<WalkieTalkieDevice>>.broadcast();
  final Set<WalkieTalkieDevice> _foundDevices = {};

  BonsoirDiscovery? _discovery;
  BonsoirBroadcast? _broadcast;

  Stream<List<WalkieTalkieDevice>> get devicesStream =>
      _devicesController.stream;

  Future<void> startDiscovery() async {
    await stopDiscovery();

    _discovery = BonsoirDiscovery(type: serviceType);
    await _discovery!.initialize();

    _discovery!.eventStream?.listen((event) {
      if (event is BonsoirDiscoveryServiceFoundEvent) {
        debugPrint('Service found: ${event.service.name}. Resolving...');
        event.service.resolve(_discovery!.serviceResolver);
      } else if (event is BonsoirDiscoveryServiceResolvedEvent) {
        final service = event.service;
        final attrs = Map<String, String>.from(service.attributes);

        // Prioritize IP from attributes, then fallback to host
        final ipFromAttr = attrs['ip'];
        var ipAddress = (ipFromAttr != null && ipFromAttr.isNotEmpty)
            ? ipFromAttr
            : (service.host ?? '');

        if (ipAddress.startsWith('/')) {
          ipAddress = ipAddress.substring(1);
        }

        final device = WalkieTalkieDevice(
          id: service.name,
          name: attrs['display_name'] ?? service.name,
          ip: ipAddress,
          port: service.port,
          userId: attrs['user_id'],
          attributes: attrs,
        );

        if (ipAddress.isEmpty) {
          debugPrint('Warning: Resolved service ${device.name} but IP is empty.');
        }

        // Atualiza mesmo se o device com mesmo ID já existia (ex.: troca de IP/porta).
        _foundDevices.remove(device);
        _foundDevices.add(device);
        if (!_devicesController.isClosed) {
          _devicesController.add(_foundDevices.toList());
        }
      } else if (event is BonsoirDiscoveryServiceLostEvent) {
        final serviceName = event.service.name;
        _foundDevices.removeWhere((d) => d.id == serviceName);
        if (!_devicesController.isClosed) {
          _devicesController.add(_foundDevices.toList());
        }
      }
    });

    await _discovery!.start();
  }

  Future<void> stopDiscovery() async {
    final discovery = _discovery;
    _discovery = null;
    if (discovery != null) {
      try {
        await discovery.stop();
      } catch (_) {}
    }
  }

  Future<void> registerService(
    String name,
    int port, {
    String? ip,
    String? userId,
    Map<String, String>? attributes,
  }) async {
    await unregisterService();

    final mergedAttrs = <String, String>{
      'info': 'WalkieTalkie Device',
      if (ip != null && ip.isNotEmpty) 'ip': ip,
      if (userId != null && userId.isNotEmpty) 'user_id': userId,
      ...?attributes,
    };

    final service = BonsoirService(
      name: name,
      type: serviceType,
      port: port,
      attributes: mergedAttrs,
    );
    _broadcast = BonsoirBroadcast(service: service);
    await _broadcast!.initialize();
    await _broadcast!.start();
  }

  Future<void> unregisterService() async {
    final broadcast = _broadcast;
    _broadcast = null;
    if (broadcast != null) {
      try {
        await broadcast.stop();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    await stopDiscovery();
    await unregisterService();
    if (!_devicesController.isClosed) {
      await _devicesController.close();
    }
  }
}
