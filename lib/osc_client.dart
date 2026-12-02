import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class DiscoveredConsole {
  final String ip;
  final String name;
  final String model;
  final String firmware;

  DiscoveredConsole({
    required this.ip,
    required this.name,
    required this.model,
    required this.firmware,
  });
}

class X32OscClient {
  RawDatagramSocket? _socket;
  Timer? _keepAliveTimer;
  InternetAddress? _targetAddress;
  int _targetPort = 10023;

  bool get isConnected => _socket != null && _targetAddress != null;

  static Future<List<DiscoveredConsole>> discoverConsoles({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final found = <String, DiscoveredConsole>{};
    RawDatagramSocket? scanSocket;

    try {
      scanSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      scanSocket.broadcastEnabled = true;

      scanSocket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = scanSocket?.receive();
          if (dg != null) {
            final parsed = parsePacket(dg.data);
            if (parsed != null && parsed.$1 == '/xinfo' && parsed.$2.length >= 4) {
              final args = parsed.$2;
              final ip = args[0].toString();
              found[ip] = DiscoveredConsole(
                ip: ip,
                name: args[1].toString(),
                model: args[2].toString(),
                firmware: args[3].toString(),
              );
            }
          }
        }
      });

      final packet = buildOscPacket('/xinfo');
      scanSocket.send(packet, InternetAddress('255.255.255.255'), 10023);

      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4) {
            final bcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
            scanSocket.send(packet, InternetAddress(bcast), 10023);
          }
        }
      }

      await Future.delayed(timeout);
    } catch (_) {
    } finally {
      scanSocket?.close();
    }

    return found.values.toList();
  }

  Future<void> connect({
    required String ipAddress,
    int port = 10023,
    required void Function(String address, List<dynamic> args) onMessage,
    void Function(String error)? onError,
  }) async {
    disconnect();
    try {
      _targetAddress = InternetAddress(ipAddress.trim());
      _targetPort = port;
      _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);

      _socket!.listen(
        (RawSocketEvent event) {
          if (event == RawSocketEvent.read) {
            final datagram = _socket?.receive();
            if (datagram != null) {
              final parsed = parsePacket(datagram.data);
              if (parsed != null) {
                onMessage(parsed.$1, parsed.$2);
              }
            }
          }
        },
        onError: (e) => onError?.call(e.toString()),
      );

      sendCommand('/xinfo');
      sendCommand('/xremote');

      _keepAliveTimer = Timer.periodic(const Duration(seconds: 8), (_) {
        sendCommand('/xremote');
      });
    } catch (e) {
      disconnect();
      onError?.call(e.toString());
    }
  }

  Future<void> syncAddresses(List<String> addresses) async {
    for (final addr in addresses) {
      if (!isConnected) break;
      sendCommand(addr);
      await Future.delayed(const Duration(milliseconds: 2));
    }
  }

  void sendCommand(String address, {double? floatVal, int? intVal, String? strVal}) {
    if (_socket == null || _targetAddress == null) return;
    final bytes = buildOscPacket(address, floatVal: floatVal, intVal: intVal, strVal: strVal);
    _socket!.send(bytes, _targetAddress!, _targetPort);
  }

  static Uint8List buildOscPacket(
    String address, {
    double? floatVal,
    int? intVal,
    String? strVal,
  }) {
    final builder = BytesBuilder();
    builder.add(_padTo4Bytes(utf8.encode(address)));

    if (floatVal != null) {
      builder.add(_padTo4Bytes(utf8.encode(',f')));
      final bd = ByteData(4)..setFloat32(0, floatVal, Endian.big);
      builder.add(bd.buffer.asUint8List());
    } else if (intVal != null) {
      builder.add(_padTo4Bytes(utf8.encode(',i')));
      final bd = ByteData(4)..setInt32(0, intVal, Endian.big);
      builder.add(bd.buffer.asUint8List());
    } else if (strVal != null) {
      builder.add(_padTo4Bytes(utf8.encode(',s')));
      builder.add(_padTo4Bytes(utf8.encode(strVal)));
    } else {
      builder.add(_padTo4Bytes(utf8.encode(',')));
    }
    return builder.toBytes();
  }

  static Uint8List _padTo4Bytes(List<int> data) {
    final withNull = [...data, 0];
    final padLen = (4 - (withNull.length % 4)) % 4;
    return Uint8List.fromList([...withNull, ...List.filled(padLen, 0)]);
  }

  static (String, List<dynamic>)? parsePacket(Uint8List data) {
    int idx = data.indexOf(0);
    if (idx == -1) return null;
    final address = utf8.decode(data.sublist(0, idx), allowMalformed: true);
    int next = (idx + 4) & ~3;
    if (next >= data.length) {
      return (address, []);
    }

    int tagEnd = data.indexOf(0, next);
    if (tagEnd == -1) return null;
    final typeTag = utf8.decode(data.sublist(next, tagEnd), allowMalformed: true);
    int argOffset = (tagEnd + 4) & ~3;

    final args = <dynamic>[];
    final bd = ByteData.sublistView(data);
    for (int i = 1; i < typeTag.length; i++) {
      final tag = typeTag[i];
      if (tag == 'f' && argOffset + 4 <= data.length) {
        args.add(bd.getFloat32(argOffset, Endian.big));
        argOffset += 4;
      } else if (tag == 'i' && argOffset + 4 <= data.length) {
        args.add(bd.getInt32(argOffset, Endian.big));
        argOffset += 4;
      } else if (tag == 's') {
        int strEnd = data.indexOf(0, argOffset);
        if (strEnd != -1) {
          args.add(utf8.decode(data.sublist(argOffset, strEnd), allowMalformed: true));
          argOffset = (strEnd + 4) & ~3;
        }
      }
    }
    return (address, args);
  }

  void disconnect() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    _socket?.close();
    _socket = null;
  }
}