import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// File transfers and a phone media session may overlap. Only the last
/// owner to finish should restore the system idle timer.
class ScreenAwake {
  static final _owners = <ScreenAwake>{};

  void set(bool enabled) {
    final channel = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'files',
      TargetPlatform.iOS => 'settings',
      _ => null,
    };
    if (channel == null) return;
    final wasOn = _owners.isNotEmpty;
    if (enabled) {
      _owners.add(this);
    } else {
      _owners.remove(this);
    }
    if (wasOn != _owners.isNotEmpty) {
      unawaited(_apply(channel, enabled));
    }
  }

  Future<void> _apply(String channel, bool enabled) async {
    try {
      await MethodChannel(
        'io.easylinklabs.easylink/$channel',
      ).invokeMethod<void>('keepScreenOn', enabled);
    } on Exception {
      // Screen policy must never abort an active transfer.
      debugPrint('Unable to update the screen idle policy');
    }
  }
}
