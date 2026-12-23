import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'native_job.dart';

// Independent of file identities. Never include a phone secret in discovery,
// QR codes, diagnostics, or a connection to another TLS certificate.
class MediaAccess {
  static const _vault = FlutterSecureStorage(
    mOptions: MacOsOptions(
      accountName: 'io.easylinklabs.media',
      usesDataProtectionKeychain: true,
    ),
    wOptions: WindowsOptions(useBackwardCompatibility: false),
  );
  static const _prefix = 'io.easylinklabs.media.v1.';
  static Future<String?> _read(String key) async =>
      _vault.read(key: _prefix + key).timeout(const Duration(seconds: 4));
  static Future<void> _write(String key, String value) async => _vault
      .write(key: _prefix + key, value: value)
      .timeout(const Duration(seconds: 4));

  static Future<Event>? _identity;
  static Future<Event> identity(NativeCore core) async {
    try {
      return await (_identity ??= _load(core));
    } catch (_) {
      _identity = null;
      rethrow;
    }
  }

  static Future<Event> _load(NativeCore core) async {
    try {
      final raw = await _read('host');
      if (raw != null) return jsonDecode(raw) as Event;
      final value = await temporaryIdentity(core);
      await _write('host', jsonEncode(value));
      return value;
    } catch (_) {
      return temporaryIdentity(core);
    }
  }

  static String digest(String secret) =>
      sha256.convert(utf8.encode(secret)).toString();
  static String generate() {
    final rng = Random.secure();
    return base64UrlEncode(List.generate(32, (_) => rng.nextInt(256)));
  }

  static Future<({String secret, bool direct})> phoneKey(
    String pin,
    String scope,
  ) async {
    try {
      final saved = await _read('phone.$pin');
      if (saved != null && RegExp(r'^[A-Za-z0-9_-]{43}=$').hasMatch(saved)) {
        return (
          secret: saved,
          direct: await _read('direct.$scope.$pin') == digest(saved),
        );
      }
    } catch (_) {
      /* No saved preference. */
    }
    return (secret: generate(), direct: false);
  }

  static Future<void> remember(
    String pin,
    String scope,
    String secret,
    bool direct,
  ) async {
    try {
      await _write('phone.$pin', secret);
      await _write('direct.$scope.$pin', direct ? digest(secret) : '');
    } catch (_) {
      /* Confirm again next time. */
    }
  }

  final grants = <String, String>{};
  static String scope(String digest, bool video) =>
      '${video ? "video" : "audio"}.$digest';
  bool allows(String? id, bool video) =>
      id != null && grants.containsKey(scope(id, video));
  Future<void> load() async {
    try {
      final data = await _read('grants');
      if (data != null) {
        grants.addAll(Map<String, String>.from(jsonDecode(data)));
      }
    } catch (_) {
      grants.clear();
    }
  }

  Future<bool> _queue = Future.value(true);
  Future<bool> set(String key, String? alias) =>
      _queue = _queue.then((_) => _save(key, alias));
  Future<bool> _save(String key, String? alias) async {
    final next = {...grants};
    if (alias == null) {
      next.remove(key);
    } else {
      next[key] = alias;
    }
    try {
      await _write('grants', jsonEncode(next));
      grants
        ..clear()
        ..addAll(next);
      return true;
    } catch (_) {
      return false;
    }
  }
}
