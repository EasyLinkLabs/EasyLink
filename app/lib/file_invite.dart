import 'strings.dart';
// A desktop sender may display an invitation for a phone that cannot announce
// over multicast. The phone returns *only* the receiving endpoint. There is
// no file access or media authorization on this short-lived control channel.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'native_job.dart';
import 'pairing_code.dart';

const _prefix = 'easylink:sender:1:';
const _timeout = Duration(seconds: 6);
FormatException get _invalid => FormatException(tr('请扫描电脑「让手机扫码接收」显示的二维码。'));

Future<String> _readLine(SecureSocket tls) async {
  final data = <int>[];
  await for (final chunk in tls) {
    final end = chunk.indexOf(10);
    if (chunk.length + data.length > 512) throw _invalid;
    data.addAll(end < 0 ? chunk : chunk.take(end));
    if (end >= 0) return ascii.decode(data);
  }
  throw SocketException(tr('对方已断开'));
}

class FileInvite {
  FileInvite._(this.secret, this.targets);
  final String secret;
  final List<ReceiveCode> targets;

  factory FileInvite.parse(String text, DateTime now) {
    if (!text.startsWith(_prefix) || text.length > 768) throw _invalid;
    final fields = text.substring(_prefix.length).split(':');
    if (fields.length != 6) throw _invalid;
    final [secret, networks, port, pin, end, name] = fields;
    final hosts = networks.split(',');
    if (hosts.length > 6 || !RegExp(r'^[0-9a-f]{48}$').hasMatch(secret)) {
      throw _invalid;
    }
    final targets = [
      for (final ip in hosts)
        ReceiveCode.parse('easylink:files:1:$ip:$port:$pin:$end:$name', now),
    ];
    return FileInvite._(secret, targets);
  }

  Future<String?> reply({
    required String fingerprint,
    required int port,
    required String alias,
    required bool Function() cancelled,
  }) async {
    for (final target in targets) {
      if (cancelled()) return null;
      if (!DateTime.now().isBefore(target.expiresAt)) throw _invalid;
      final addr = target.endpoint.split(':');
      bool valid(X509Certificate cert) =>
          sha256.convert(cert.der).toString().toUpperCase() ==
          target.fingerprint;
      SecureSocket? tls;
      try {
        tls = await SecureSocket.connect(
          InternetAddress(addr.first),
          int.parse(addr.last),
          context: SecurityContext(withTrustedRoots: false),
          onBadCertificate: valid,
          timeout: const Duration(seconds: 2),
        );
        if (cancelled()) return null;
        if (tls.peerCertificate == null ||
            !valid(tls.peerCertificate!) ||
            !DateTime.now().isBefore(target.expiresAt)) {
          continue;
        }
        final name = base64Url.encode(utf8.encode(alias));
        tls.add(ascii.encode('$secret:$port:$fingerprint:$name\n'));
        await tls.flush().timeout(_timeout);
        final response = await _readLine(
          tls,
        ).timeout(const Duration(seconds: 20));
        if (cancelled()) return null;
        if (response == 'ok') return target.alias;
      } on Exception {
        // Try another private interface from this same pinned invitation.
      } finally {
        tls?.destroy();
      }
    }
    throw FormatException(tr('连接失败。请检查两端在同一网络，在电脑上重新生成二维码。'));
  }
}

class FileInviteHost {
  FileInviteHost._(
    this.qrText,
    this._invite,
    this._core,
    this._listener,
    this._tls,
  );
  final String qrText;
  final FileInvite _invite;
  final NativeCore _core;
  final ServerSocket _listener;
  final SecurityContext _tls;
  final _result = Completer<VerifiedReceiver?>();
  final _pending = <Socket>{};
  bool _closed = false;
  bool _verifying = false;
  late final Timer _expiry;
  Future<VerifiedReceiver?> get match => _result.future;

  static Future<FileInviteHost> create(String alias, {NativeCore? core}) async {
    final lib = core ?? NativeCore.load()!;
    final addresses =
        (await NetworkInterface.list(type: InternetAddressType.IPv4))
            .expand((n) => n.addresses)
            .map((a) => a.address)
            .where(isLanAddress)
            .toSet()
            .take(6)
            .join(',');
    if (addresses.isEmpty) throw SocketException(tr('请连接局域网'));
    final identity = await temporaryIdentity(lib);
    final tls = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(identity['certificate'] as String))
      ..usePrivateKeyBytes(utf8.encode(identity['key'] as String));
    final random = Random.secure();
    final secret = List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final listener = await ServerSocket.bind(
      InternetAddress.anyIPv4,
      0,
      backlog: 4,
    );
    try {
      final now = DateTime.now();
      final end = now.add(receiveCodeLifetime).millisecondsSinceEpoch;
      final text =
          '$_prefix$secret:$addresses:${listener.port}:${identity["fingerprint"]}:$end:${base64Url.encode(utf8.encode(alias))}';
      final host = FileInviteHost._(
        text,
        FileInvite.parse(text, now),
        lib,
        listener,
        tls,
      );
      host._expiry = Timer(receiveCodeLifetime, host.close);
      listener.listen(host._connect, onError: (_) => host.close());
      return host;
    } catch (_) {
      await listener.close();
      rethrow;
    }
  }

  Future<void> _connect(Socket socket) async {
    final ip = socket.remoteAddress.address;
    if (_closed || _pending.length >= 4 || !isLanAddress(ip)) {
      socket.destroy();
      return;
    }
    _pending.add(socket);
    SecureSocket? secure;
    bool claimed = false;
    try {
      secure = await SecureSocket.secureServer(socket, _tls).timeout(_timeout);
      final fields = (await _readLine(secure).timeout(_timeout)).split(':');
      if (_closed ||
          _verifying ||
          fields.length != 4 ||
          fields.first != _invite.secret) {
        return;
      }
      // The phone cannot nominate a third party's address for the HTTPS probe.
      final [_, port, pin, name] = fields;
      final expires = _invite.targets.first.expiresAt.millisecondsSinceEpoch;
      final code = ReceiveCode.parse(
        'easylink:files:1:$ip:$port:$pin:$expires:$name',
        DateTime.now(),
      );
      claimed = _verifying = true;
      final match = await code.verify(core: _core, cancelled: () => _closed);
      if (_closed ||
          match == null ||
          !DateTime.now().isBefore(match.expiresAt)) {
        return;
      }
      secure.add(ascii.encode('ok\n'));
      await secure.flush().timeout(_timeout);
      if (_closed) return;
      _result.complete(match);
      await close();
    } on Exception {
      // Invalid handshakes and stale receiver sessions do not select a peer.
    } finally {
      if (claimed) _verifying = false;
      _pending.remove(socket);
      (secure ?? socket).destroy();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _expiry.cancel();
    for (final socket in _pending) {
      socket.destroy();
    }
    if (!_result.isCompleted) _result.complete(null);
    await _listener.close();
  }
}
