/// Represents a discovered Walkie Talkie device on the local network.
class WalkieTalkieDevice {
  /// The unique identifier of the device (usually the service name).
  final String id;

  /// The human-readable name of the device.
  final String name;

  /// The IP address of the device.
  final String ip;

  /// The port on which the device is listening for audio data.
  final int port;

  /// Optional application user identifier linked to this device.
  final String? userId;

  /// Optional metadata attributes announced via mDNS or signaling.
  final Map<String, String> attributes;

  const WalkieTalkieDevice({
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
    this.userId,
    this.attributes = const {},
  });

  WalkieTalkieDevice copyWith({
    String? id,
    String? name,
    String? ip,
    int? port,
    String? userId,
    Map<String, String>? attributes,
  }) {
    return WalkieTalkieDevice(
      id: id ?? this.id,
      name: name ?? this.name,
      ip: ip ?? this.ip,
      port: port ?? this.port,
      userId: userId ?? this.userId,
      attributes: attributes ?? this.attributes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WalkieTalkieDevice &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'Device(id: $id, name: $name, userId: $userId, ip: $ip, port: $port)';
}
