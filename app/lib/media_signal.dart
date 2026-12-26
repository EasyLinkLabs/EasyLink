import 'strings.dart';
// One short-lived desktop invitation per session. TLS runs on a dedicated
// socket and never uses the file receiver, its approval, or its credentials.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;

import 'native_job.dart';
import 'media_access.dart';

const _protocol = 'EasyLink/media/1';
const _discoveryPort = 53491;
const _timeout = Duration(seconds: 6);
const _maxFrame = 128 * 1024;

bool _local(InternetAddress address) {
  final b = address.rawAddress;
  return b.length == 4 &&
      (b[0] == 10 ||
          b[0] == 172 && b[1] >= 16 && b[1] < 32 ||
          b[0] == 192 && b[1] == 168);
}

String _name(dynamic value) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > 48 ||
      RegExp(
        r'[\x00-\x1F\x7F-\x9F\u202A-\u202E\u2066-\u2069]',
      ).hasMatch(value)) {
    throw FormatException(tr('设备名称无效'));
  }
  return value;
}

typedef _Invite = ({
  String name,
  String pin,
  List<String> hosts,
  int port,
  int expiry,
});

_Invite _parse(String text) {
  if (text.length > 1024) throw const FormatException();
  final data = jsonDecode(text);
  if (data is! Map || data['protocol'] != _protocol) {
    throw const FormatException();
  }
  final pin = data['pin'],
      hosts = data['hosts'],
      port = data['port'],
      expiry = data['expiry'];
  final now = DateTime.now().millisecondsSinceEpoch;
  if (pin is! String ||
      !RegExp(r'^[A-F0-9]{64}$').hasMatch(pin) ||
      port is! int ||
      port < 1024 ||
      port > 65535 ||
      expiry is! int ||
      expiry <= now ||
      expiry > now + 150000 ||
      hosts is! List ||
      hosts.isEmpty ||
      hosts.length > 6) {
    throw FormatException(tr('请重新配对'));
  }
  for (final host in hosts) {
    final addr = host is String ? InternetAddress.tryParse(host) : null;
    if (addr == null || addr.address != host || !_local(addr)) {
      throw const FormatException();
    }
  }
  return (
    name: _name(data['alias']),
    pin: pin,
    hosts: hosts.cast<String>(),
    port: port,
    expiry: expiry,
  );
}

class MediaHost {
  MediaHost._(
    this._server,
    this._alias,
    this._pin,
    this._context,
    this.qrText,
    this.expiresAt,
  );
  final ServerSocket _server;
  final String _alias;
  final String _pin;
  bool persistentMedia = false;
  final SecurityContext _context;
  final String qrText;
  final DateTime expiresAt;
  final _result = Completer<MediaSignal?>();
  final _pending = <Socket>{};
  RawDatagramSocket? _discovery;
  Timer? _timer;
  bool _closed = false;

  static Future<MediaHost> create({
    required String alias,
    NativeCore? core,
    bool persistent = false,
  }) async {
    _name(alias);
    final hosts = (await NetworkInterface.list(type: InternetAddressType.IPv4))
        .expand((n) => n.addresses)
        .where(_local)
        .map((a) => a.address)
        .toSet()
        .take(6)
        .toList();
    if (hosts.isEmpty) throw SocketException(tr('请连接局域网'));
    final native = core ?? NativeCore.load()!;
    final identity = persistent
        ? await MediaAccess.identity(native)
        : await temporaryIdentity(native);
    final tls = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(identity['certificate'] as String))
      ..usePrivateKeyBytes(utf8.encode(identity['key'] as String));
    final server = await ServerSocket.bind(
      InternetAddress.anyIPv4,
      0,
      backlog: 4,
    );
    final expiry = DateTime.now().add(const Duration(minutes: 2));
    final pin = identity['fingerprint'] as String;
    final qrText = jsonEncode({
      'protocol': _protocol,
      'hosts': hosts,
      'port': server.port,
      'alias': alias,
      'pin': pin,
      'expiry': expiry.millisecondsSinceEpoch,
    });
    final host = MediaHost._(server, alias, pin, tls, qrText, expiry);
    host.persistentMedia = persistent;
    host._timer = Timer(const Duration(minutes: 2), host.close);
    server.listen(host._incoming, onError: (_) => host.close());
    try {
      final udp = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        _discoveryPort,
      );
      if (host._closed) {
        udp.close();
        return host;
      }
      host._discovery = udp;
      final request = utf8.encode(_protocol);
      final reply = utf8.encode(qrText);
      DateTime? last;
      udp.listen((event) {
        if (event != RawSocketEvent.read || host._closed) return;
        final d = udp.receive();
        if (d == null ||
            !_local(d.address) ||
            d.port < 1024 ||
            d.data.length != request.length ||
            !listEquals(d.data, request)) {
          return;
        }
        final now = DateTime.now();
        if (last != null && now.difference(last!).inMilliseconds < 250) return;
        last = now;
        try {
          udp.send(reply, d.address, d.port);
        } on SocketException {
          /* QR still works. */
        }
      }, onError: (_) => udp.close());
    } on SocketException {
      /* The QR path does not depend on UDP. */
    }
    return host;
  }

  Future<void> _incoming(Socket socket) async {
    if (_closed || _pending.length >= 4 || !_local(socket.remoteAddress)) {
      socket.destroy();
      return;
    }
    _pending.add(socket);
    SecureSocket? tls;
    bool handedOff = false;
    try {
      tls = await SecureSocket.secureServer(socket, _context).timeout(_timeout);
      final iter = StreamIterator(_readFrames(tls));
      final hello = await _next(iter);
      final name = _name(hello['alias']);
      final code = hello['confirm'];
      if (hello['protocol'] != _protocol ||
          code is! String ||
          !RegExp(r'^\d{4}$').hasMatch(code)) {
        return;
      }
      await _write(tls, {
        'protocol': _protocol,
        'alias': _alias,
        'extra': persistentMedia,
      });
      if (_closed || !DateTime.now().isBefore(expiresAt)) return;
      _pending.remove(socket);
      final token = hello['mediaKey'];
      final signal = MediaSignal._(tls, iter, name, _code(_pin, code));
      if (token is String && RegExp(r'^[A-Za-z0-9_-]{43}=$').hasMatch(token)) {
        signal.peerId = MediaAccess.digest(token);
        signal.supportsExtra = persistentMedia && hello["extra"] == true;
      }
      _result.complete(signal);
      handedOff = true;
      await close();
    } catch (_) {
      // A bad handshake must not end the invitation.
    } finally {
      _pending.remove(socket);
      if (!handedOff) (tls ?? socket).destroy();
    }
  }

  Future<MediaSignal> accept() async {
    final session = await _result.future;
    if (session == null) throw SocketException(tr('配对已结束'));
    return session;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _discovery?.close();
    if (!_result.isCompleted) _result.complete(null);
    for (final socket in _pending) {
      socket.destroy();
    }
    await _server.close();
  }

  // Discovery is just a hint. Both people must compare the TLS identity and
  // phone code before the Android client will ever request capture permissions.
  static Future<Map<String, String>> discoverComputers(
    BuildContext context, {
    bool Function()? active,
    void Function(String, String)? onFound,
  }) async {
    final results = <String, String>{};
    RawDatagramSocket? udp;
    try {
      final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      udp = s;
      s.broadcastEnabled = true;
      s.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = s.receive();
        if (d == null ||
            d.port != _discoveryPort ||
            d.data.length > 1024 ||
            !_local(d.address) ||
            results.length >= 32) {
          return;
        }
        try {
          final text = utf8.decode(d.data);
          final offer = _parse(text);
          if (offer.hosts.contains(d.address.address)) {
            final local = jsonDecode(text) as Map;
            local['hosts'] = [d.address.address];
            results[offer.pin] = jsonEncode(local);
            onFound?.call(offer.pin, results[offer.pin]!);
          }
        } on FormatException {
          /* Ignore unrelated packets. */
        }
      }, onError: (_) {});
      for (
        int i = 0;
        i < 6 && context.mounted && (active?.call() ?? true);
        i++
      ) {
        s.send(
          utf8.encode(_protocol),
          InternetAddress('255.255.255.255'),
          _discoveryPort,
        );
        await Future<void>.delayed(const Duration(milliseconds: 650));
      }
    } on SocketException {
      /* Offer the QR path below. */
    } finally {
      udp?.close();
    }
    return results;
  }

  static Future<String?> pickComputer(BuildContext context) async {
    final results = await discoverComputers(context);
    if (!context.mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(results.isEmpty ? tr('没找到电脑') : tr('选择电脑')),
        children: [
          if (results.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 24),
              child: Text(tr('请连接同一网络，并在电脑上打开音视频配对页。也可以扫码连接。')),
            ),
          for (final entry in results.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.value),
              child: Text(
                '${jsonDecode(entry.value)['alias']} · ${entry.key.substring(0, 8)}',
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
        ],
      ),
    );
  }
}

String _code(String pin, String phone) =>
    '${pin.substring(0, 4)} ${pin.substring(4, 8)} ${pin.substring(8, 12)} · $phone';

Stream<Event> _readFrames(SecureSocket socket) async* {
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in socket) {
    var offset = 0;
    while (offset < chunk.length) {
      final lf = chunk.indexOf(10, offset);
      final end = lf < 0 ? chunk.length : lf;
      if (buffer.length + end - offset > _maxFrame) {
        throw const FormatException();
      }
      buffer.add(Uint8List.sublistView(chunk, offset, end));
      if (lf < 0) break;
      final map = jsonDecode(utf8.decode(buffer.takeBytes()));
      if (map is! Event) throw const FormatException();
      yield map;
      offset = lf + 1;
    }
  }
}

Future<Event> _next(StreamIterator<Event> it) async {
  if (!await it.moveNext().timeout(_timeout)) {
    throw SocketException(tr('配对已断开'));
  }
  return it.current;
}

Future<void> _write(SecureSocket socket, Event message) async {
  final data = utf8.encode(jsonEncode(message));
  if (data.length > _maxFrame) throw const FormatException();
  socket.add(data);
  socket.add(const [10]);
  await socket.flush().timeout(_timeout);
}

class MediaSignal {
  // A host closes its ephemeral listener after the first handshake. The QR
  // and broadcast may list different addresses for that same listener.
  static String takeInvitation(String code, Map<String, String> nearby) {
    final target = _parse(code);
    nearby.remove(target.pin);
    return target.name;
  }

  MediaSignal._(this._socket, this._iterator, this.remoteAlias, this.checkCode);
  final SecureSocket _socket;
  final StreamIterator<Event> _iterator;
  final String remoteAlias;
  final String checkCode;
  String? peerId;
  bool knownHost = false;
  bool supportsExtra = false;
  String? _secret, _scope;
  Future<void> remember(bool direct) async {
    if (_secret != null && peerId != null && _scope != null) {
      await MediaAccess.remember(peerId!, _scope!, _secret!, direct);
    }
  }

  bool _closed = false;
  late final Stream<Event> messages = _read();

  Stream<Event> _read() async* {
    try {
      while (!_closed && await _iterator.moveNext()) {
        yield _iterator.current;
      }
    } finally {
      await close();
    }
  }

  static Future<MediaSignal> connect(
    String qrText, {
    required String alias,
    String? scope,
  }) async {
    final target = _parse(qrText);
    final saved = scope == null
        ? null
        : await MediaAccess.phoneKey(target.pin, scope);
    final secret = saved?.secret;
    final phone = Random.secure().nextInt(10000).toString().padLeft(4, '0');
    bool pinned(X509Certificate cert) =>
        sha256.convert(cert.der).toString().toUpperCase() == target.pin;
    for (final addr in target.hosts) {
      SecureSocket? tls;
      try {
        tls = await SecureSocket.connect(
          InternetAddress(addr),
          target.port,
          context: SecurityContext(withTrustedRoots: false),
          onBadCertificate: pinned,
          timeout: const Duration(seconds: 2),
        );
        if (tls.peerCertificate == null || !pinned(tls.peerCertificate!)) {
          throw const FormatException();
        }
        await _write(tls, {
          'protocol': _protocol,
          'alias': _name(alias),
          'confirm': phone,
          'mediaKey': ?secret,
          'extra': scope != null,
        });
        final it = StreamIterator(_readFrames(tls));
        final reply = await _next(it);
        if (reply['protocol'] != _protocol ||
            _name(reply['alias']) != target.name ||
            target.expiry <= DateTime.now().millisecondsSinceEpoch) {
          throw const FormatException();
        }
        return MediaSignal._(tls, it, target.name, _code(target.pin, phone))
          ..peerId = target.pin
          .._scope = scope
          ..supportsExtra = reply["extra"] == true
          ..knownHost = saved?.direct == true
          .._secret = secret;
      } catch (_) {
        tls?.destroy();
      }
    }
    throw SocketException(tr('配对失败，请重新连接'));
  }

  // IOSink cannot accept another add() while its flush() is in progress.
  // Preserve wire order even for a revoke during a heartbeat or SDP write.
  Future<void> _writing = Future.value();

  Future<void> send(Event message) {
    return _writing = _writing.then((_) {
      if (_closed) throw SocketException(tr('配对已断开'));
      return _write(_socket, message);
    });
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _socket.destroy();
    await _iterator.cancel();
  }
}
