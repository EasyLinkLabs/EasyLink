import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'strings.dart';
import 'native_job.dart';

/// Only the fingerprint identifies a pinned peer. The user-facing details are
/// a snapshot from confirmation time, never permission to transfer files.
@immutable
class TrustedDevice {
  const TrustedDevice._(
    this.fingerprint,
    this.alias,
    this.icon, [
    this.note = '',
  ]);
  final String note;

  final String fingerprint;
  final String alias;
  final String icon;
}

const _service = 'io.easylinklabs.easylink.files';
const _identityKey = '$_service.identity.v1';
const _vault = FlutterSecureStorage(
  iOptions: IOSOptions(
    accountName: _service,
    accessibility: KeychainAccessibility.unlocked_this_device,
  ),
  // Ad-hoc Mac builds can lack a usable Keychain entitlement. Keep the
  // protected keychain requirement and use temporary identities in that case.
  mOptions: MacOsOptions(
    accountName: _service,
    accessibility: KeychainAccessibility.unlocked_this_device,
    usesDataProtectionKeychain: true,
  ),
  wOptions: WindowsOptions(useBackwardCompatibility: false),
);

/// One instance is shared by file send and receive. Never use it for media,
/// discovery metadata, QR payloads or logs.
class DeviceProfile extends ChangeNotifier {
  DeviceProfile()
    : _storage = _vault,
      _android = Platform.isAndroid
          ? const MethodChannel('io.easylinklabs.easylink/deviceVault')
          : null,
      _directory = getApplicationSupportDirectory,
      _resolve = _resolveNative,
      _supported =
          Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isWindows;

  @visibleForTesting
  DeviceProfile.forTesting({
    required FlutterSecureStorage storage,
    required Future<Directory> Function() directory,
    Future<Event> Function(Event?)? resolve,
    NativeCore? core,
    MethodChannel? android,
  }) : _storage = storage,
       _android = android,
       _directory = directory,
       _resolve = resolve ?? ((stored) => _resolveNative(stored, core)),
       _supported = true;

  final FlutterSecureStorage _storage;
  final MethodChannel? _android;
  final Future<Directory> Function() _directory;
  final Future<Event> Function(Event?) _resolve;
  final bool _supported;
  static const icons = ['phone', 'desktop', 'tablet', 'laptop'];
  static final _unsafe = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u00ad\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u206f\ufeff\ud800-\udfff]',
    unicode: true,
  );
  static final _visible = RegExp(r'[\p{L}\p{N}\p{P}\p{S}]', unicode: true);

  static bool validAlias(String alias) =>
      _visible.hasMatch(alias) &&
      alias.trim().runes.length <= 32 &&
      !_unsafe.hasMatch(alias);

  static String? _pin(String? input) =>
      input != null && RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(input)
      ? input.toUpperCase()
      : null;

  String _alias = tr('易连 {0}', [1000 + Random.secure().nextInt(9000)]);
  String _icon = Platform.isAndroid || Platform.isIOS ? 'phone' : 'desktop';
  Event? _identity;
  Map<String, TrustedDevice> _devices = {};
  Future<void>? _starting;
  bool _ready = false;
  bool _saving = false;
  bool _disposed = false;

  String get alias => _alias;
  String get icon => _icon;
  bool get ready => _ready;
  bool get persistent => _identity != null;

  // Local, non-sensitive UI diagnostics only. Never log storage values or
  // platform exceptions, which could include credentials or filesystem paths.
  String _stage = 'unavailable';
  String get storageState => persistent ? 'ready' : _stage;
  String? get fingerprint => _identity?['fingerprint'] as String?;

  /// Contains a private key. Only attach to local native listen/send requests.
  /// Null delegates ephemeral per-job identity generation to the native core.
  Event? get identity => _identity;
  List<TrustedDevice> get trusted => List.unmodifiable(_devices.values);
  bool isTrusted(String? fingerprint) =>
      persistent && _devices.containsKey(_pin(fingerprint));

  Future<void> initialize() => _starting ??= Future.microtask(_start);

  Future<void> _start() async {
    if (_supported && !_disposed) {
      await Future.wait([_loadDisplay(), _loadSecure()]);
    }
    _ready = true;
    if (!_disposed) notifyListeners();
  }

  Future<File> _displayFile() async =>
      File(p.join((await _directory()).path, 'device-display-v1.json'));

  // Explicit allow-list: only these non-secret values ever go to a plain file.
  Future<void> _writeDisplay(File file, String name, String icon) async {
    final tmp = File('${file.path}.${Random.secure().nextInt(1 << 32)}.tmp');
    try {
      await tmp.writeAsString(
        jsonEncode({'alias': name, 'icon': icon}),
        flush: true,
      );
      await tmp.rename(file.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  Future<void> _loadDisplay() async {
    try {
      final file = await _displayFile();
      if (!await file.exists()) {
        await _writeDisplay(file, alias, icon);
      } else if (await file.length() <= 4096) {
        final data = jsonDecode(await file.readAsString());
        if (data case {'alias': String name, 'icon': String symbol}) {
          if (validAlias(name)) _alias = name.trim();
          if (icons.contains(symbol)) _icon = symbol;
        }
      }
    } catch (_) {
      // Display settings are independent of credential storage.
    }
  }

  Future<bool> update({required String alias, required String icon}) async {
    if (!validAlias(alias) || !icons.contains(icon)) return false;
    await initialize();
    if (_disposed || !_supported || _saving) return false;
    _saving = true;
    try {
      await _writeDisplay(await _displayFile(), alias.trim(), icon);
      if (_disposed) return false;
      _alias = alias.trim();
      _icon = icon;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    } finally {
      _saving = false;
    }
  }

  // Keystore initialization can be slow on first boot or under load.
  static const _limit = Duration(seconds: 20);
  Future<String?> _read(String key) =>
      (_android?.invokeMethod<String>('read', {'key': key}) ??
              _storage.read(key: key))
          .timeout(_limit);

  Future<void> _save(String key, String value) async {
    await (_android?.invokeMethod<void>('write', {
              'key': key,
              'value': value,
            }) ??
            _storage.write(key: key, value: value))
        .timeout(_limit);
    // Some unsigned builds accept writes but silently lose them.
    if (await _read(key) != value) throw StateError(tr('无法确认安全存储写入'));
  }

  Future<void> _loadSecure() async {
    try {
      _stage = 'read';
      final raw = await _read(_identityKey);
      if (_disposed) return;
      final stored = raw == null ? null : jsonDecode(raw) as Event;
      _stage = stored == null ? 'generate' : 'validate';
      final result = await _resolve(stored);
      // The native core checks the stored certificate, its fingerprint and
      // private-key match. The validation response contains only the pin.
      final pin = _pin(result['fingerprint'] as String?);
      final data = stored ?? result;
      final expected = stored == null ? 'fileIdentity' : 'fileIdentityChecked';
      if (result['type'] != expected ||
          pin == null ||
          pin != _pin(data['fingerprint']) ||
          data['certificate'] is! String ||
          data['key'] is! String) {
        return;
      }
      final identity = Event.unmodifiable({
        'fingerprint': pin,
        'certificate': data['certificate'],
        'key': data['key'],
      });
      if (_disposed) return;
      if (stored == null) {
        // A missing read need not mean an absent item. Recheck after key
        // generation in case the vault was locked or another instance wrote.
        _stage = 'check';
        final exists = _android != null
            ? await _read(_identityKey) != null
            : await _storage.containsKey(key: _identityKey).timeout(_limit);
        if (exists) {
          return;
        }
        _stage = 'commit';
        await _save(_identityKey, jsonEncode(identity));
      }
      _stage = 'devices';
      final devices = await _loadDevices(pin);
      if (_disposed) return;
      _identity = identity;
      _devices = devices;
    } catch (_) {
      // Do not replace an unreadable identity, log secrets, or trust any peer.
    }
  }

  String _deviceKey(String local) => '$_service.pins.v1.$local';

  Future<Map<String, TrustedDevice>> _loadDevices(String local) async {
    final raw = await _read(_deviceKey(local));
    final devices = <String, TrustedDevice>{};
    if (raw == null) return devices;
    for (final record in jsonDecode(raw) as List) {
      if (record case {
        'fingerprint': String fingerprint,
        'alias': String name,
        'icon': String symbol,
      }) {
        final pin = _pin(fingerprint);
        if (pin != null &&
            pin != local &&
            validAlias(name) &&
            icons.contains(symbol)) {
          final note = record['note'];
          devices[pin] = TrustedDevice._(
            pin,
            name.trim(),
            symbol,
            note is String && validAlias(note) ? note.trim() : '',
          );
        }
      }
    }
    return devices;
  }

  /// Call only after explicit user confirmation of this full fingerprint.
  Future<bool> trust({
    required String fingerprint,
    required String alias,
    required String icon,
  }) async {
    final pin = _pin(fingerprint);
    if (pin == null || !validAlias(alias) || !icons.contains(icon)) {
      return false;
    }
    return _change(pin, TrustedDevice._(pin, alias.trim(), icon));
  }

  String noteFor(String fingerprint) => _devices[_pin(fingerprint)]?.note ?? '';
  Future<bool> annotate(TrustedDevice device, String value) async {
    final note = value.trim();
    if (_devices[device.fingerprint] != device ||
        note.isNotEmpty && !validAlias(note)) {
      return false;
    }
    return _change(
      device.fingerprint,
      TrustedDevice._(device.fingerprint, device.alias, device.icon, note),
    );
  }

  Future<bool> revoke(String fingerprint) async {
    final pin = _pin(fingerprint);
    return pin != null && await _change(pin, null);
  }

  Future<bool> _change(String pin, TrustedDevice? device) async {
    final local = fingerprint;
    if (_disposed || _saving || local == null || local == pin) return false;
    _saving = true;
    try {
      if (await _read(_identityKey) != jsonEncode(_identity)) {
        throw StateError(tr('安全存储中的本机身份已变更'));
      }
      final devices = await _loadDevices(local);
      if (device == null) {
        devices.remove(pin);
      } else {
        devices[pin] = device;
      }
      await _save(
        _deviceKey(local),
        jsonEncode([
          for (final d in devices.values)
            {
              'fingerprint': d.fingerprint,
              'alias': d.alias,
              'icon': d.icon,
              if (d.note.isNotEmpty) 'note': d.note,
            },
        ]),
      );
      if (_disposed) return false;
      _devices = devices;
      notifyListeners();
      return true;
    } catch (_) {
      // A failed revocation must not leave a stale trusted badge on screen.
      _devices.clear();
      _identity = null;
      if (!_disposed) notifyListeners();
      return false;
    } finally {
      _saving = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _identity = null;
    _devices.clear();
    super.dispose();
  }
}

Future<Event> _resolveNative(Event? stored, [NativeCore? testCore]) async {
  final core = testCore ?? NativeCore.load();
  if (core == null) throw StateError(tr('文件服务不可用'));
  final job = core.start({
    'action': stored == null ? 'fileIdentity' : 'checkFileIdentity',
    'identity': ?stored,
  });
  try {
    final watch = Stopwatch()..start();
    while (watch.elapsed.inSeconds < 20) {
      final event = job.poll();
      if (event != null) return event;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    throw StateError(tr('文件身份不可用'));
  } finally {
    job.close();
  }
}
