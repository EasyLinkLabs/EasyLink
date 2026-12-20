// This is a discovery hint only. No file names, credentials, permanent device
// records or transfer approvals travel through this code.
import 'dart:convert';
import 'dart:io';

import 'native_job.dart';
import 'transfer.dart';

const receiveCodeLifetime = Duration(minutes: 2);
const _prefix = 'easylink:files:1';
const _invalid = FormatException('这不是有效的易连收件码，请扫描接收设备上显示的二维码。');
const _expired = FormatException('收件码已过期或两端时间不一致。请校准时间并刷新收件码。');
const _mismatch = FormatException('接收设备信息不一致，请在对方设备上重新生成收件码。');

/// Direct IPv4 connections only. Reject ambiguous textual forms, possible
/// broadcast/network addresses and non-LAN ranges before starting a native job.
bool isLanAddress(String host) {
  final ip = InternetAddress.tryParse(host);
  if (ip == null ||
      ip.type != InternetAddressType.IPv4 ||
      ip.rawAddress.join('.') != host) {
    return false;
  }
  final b = ip.rawAddress;
  if (b[3] == 0 || b[3] == 255) return false;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168);
}

typedef VerifiedReceiver = ({Peer peer, DateTime expiresAt});

class ReceiveCode {
  ReceiveCode._(this.endpoint, this.fingerprint, this.alias, this.expiresAt);
  final String endpoint;
  final String fingerprint;
  final String alias;
  final DateTime expiresAt;

  static String encode({
    required String address,
    required int port,
    required String fingerprint,
    required String alias,
    required DateTime now,
  }) {
    final end = now.add(receiveCodeLifetime).millisecondsSinceEpoch;
    final name = base64Url.encode(utf8.encode(alias));
    final code = '$_prefix:$address:$port:$fingerprint:$end:$name';
    // Keep the writer and reader restrictions identical.
    parse(code, now);
    return code;
  }

  static ReceiveCode parse(String input, DateTime now) {
    if (input.length > 512 || !input.startsWith('$_prefix:')) throw _invalid;
    final fields = input.substring(_prefix.length + 1).split(':');
    if (fields.length != 5) throw _invalid;
    final [host, portText, pin, end, name] = fields;
    final port = int.tryParse(portText);
    if (!isLanAddress(host) ||
        port == null ||
        port.toString() != portText ||
        port < 1024 ||
        port > 65535 ||
        !RegExp(r'^[A-F0-9]{64}$').hasMatch(pin) ||
        !RegExp(r'^[0-9]{13}$').hasMatch(end)) {
      throw _invalid;
    }
    final expiry = DateTime.fromMillisecondsSinceEpoch(
      int.parse(end),
      isUtc: true,
    );
    if (!now.isBefore(expiry) || expiry.difference(now) > receiveCodeLifetime) {
      throw _expired;
    }
    final String alias;
    try {
      alias = utf8.decode(base64Url.decode(name));
    } on FormatException {
      throw _invalid;
    }
    if (base64Url.encode(utf8.encode(alias)) != name ||
        alias.trim() != alias ||
        alias.isEmpty ||
        utf8.encode(alias).length > 256 ||
        RegExp(
          r'[\x00-\x1f\x7f-\x9f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff]',
        ).hasMatch(alias)) {
      throw _invalid;
    }
    return ReceiveCode._('$host:$port', pin, alias, expiry);
  }

  /// Probe only /info via the native pinned mTLS transport. Never send files
  /// here. Recheck the expiration again in the caller after user confirmation.
  Future<VerifiedReceiver?> verify({
    required NativeCore core,
    required bool Function() cancelled,
  }) async {
    if (cancelled()) return null;
    if (!DateTime.now().isBefore(expiresAt)) throw _expired;
    final job = core.start({
      'action': 'verify',
      'endpoint': endpoint,
      'fingerprint': fingerprint,
    });
    final watch = Stopwatch()..start();
    try {
      while (!cancelled() && watch.elapsed < const Duration(seconds: 16)) {
        if (!DateTime.now().isBefore(expiresAt)) throw _expired;
        final event = job.poll();
        if (event == null) {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          continue;
        }
        if (event['type'] != 'peer') break;
        final peer = Peer.fromEvent(event);
        if (peer.endpoint != endpoint ||
            peer.alias != alias ||
            peer.fingerprint != fingerprint) {
          throw _mismatch;
        }
        return (peer: peer, expiresAt: expiresAt);
      }
      if (cancelled()) return null;
      throw const FormatException('无法验证对方设备。请确认两端在同一局域网，对方已开启接收，并尝试切换收件码中的网络。');
    } finally {
      job.close();
    }
  }
}
