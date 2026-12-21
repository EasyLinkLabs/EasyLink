import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'device_profile.dart';
import 'lan.dart';
import 'native_job.dart';

/// Bonjour is a second source of discovery hints for Apple devices. It is
/// independent of the Rust listener. Never send file names, secrets or grants.
class AppleDiscovery {
  static AppleDiscovery? get current =>
      Platform.isIOS || Platform.isMacOS ? AppleDiscovery() : null;
  static const _channel = MethodChannel('io.easylinklabs.easylink/bonjour');
  static int _next = 0;
  static int? _activeScan;
  int? _advertisement;
  int? _scan;

  static Event? parse(Object? record) {
    if (record case {
      'address': String host,
      'port': int port,
      'fingerprint': String pin,
      'alias': String alias,
      'icon': String icon,
    }) {
      if (!isLanAddress(host) ||
          port < 1024 ||
          port > 65535 ||
          !RegExp(r'^[A-F0-9]{64}$').hasMatch(pin) ||
          pin.length != 64 ||
          alias != alias.trim() ||
          !DeviceProfile.validAlias(alias) ||
          !DeviceProfile.icons.contains(icon)) {
        return null;
      }
      return {
        'type': 'peer',
        'endpoint': '$host:$port',
        'alias': alias,
        'icon': icon,
        'fingerprint': pin,
        'mobile': icon == 'phone' || icon == 'tablet',
      };
    }
    return null;
  }

  Future<void> _call(String method, Event data) async {
    try {
      await _channel.invokeMethod<void>(method, data);
    } on Exception {
      // A denied or unavailable browser must not disable HTTPS or QR transfer.
    }
  }

  void publish(String alias, String icon, String fingerprint, int port) {
    final id = _advertisement = ++_next;
    unawaited(
      _call('publish', {
        'id': id,
        'alias': alias,
        'icon': icon,
        'fingerprint': fingerprint,
        'port': port,
      }),
    );
  }

  void unpublish() {
    final id = _advertisement;
    _advertisement = null;
    if (id != null) unawaited(_call('unpublish', {'id': id}));
  }

  void browse(void Function(Event) onPeer) {
    final id = _activeScan = _scan = ++_next;
    _channel.setMethodCallHandler((call) async {
      if (_activeScan != id || _scan != id || call.method != 'peer') return;
      final data = call.arguments;
      if (data is! Map || data['id'] != id) return;
      final event = parse(data);
      if (event != null) onPeer(event);
    });
    unawaited(_call('browse', {'id': id}));
  }

  void stopBrowsing() {
    final id = _scan;
    _scan = null;
    if (id == null || id != _activeScan) return;
    _activeScan = null;
    _channel.setMethodCallHandler(null);
    unawaited(_call('stopBrowse', {'id': id}));
  }
}
