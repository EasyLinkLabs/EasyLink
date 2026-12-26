import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'diagnostics.dart';
import 'strings.dart';

class ForegroundTasks {
  static const channel = MethodChannel('easylink/tasks');
  static void Function()? cancelFiles, shortcut;
  static void Function(String)? mediaAction;
  static bool mediaReady = false;
  static int _media = 0;
  static bool _muted = false;
  static int? _files;
  static bool _checking = false;
  static int _epoch = 0;
  static int _last = -1;
  static Future<bool> permission() async {
    try {
      return await channel.invokeMethod<bool>('permission') ?? false;
    } on Exception {
      return false;
    }
  }

  static void init() {
    if (!Platform.isAndroid) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'shortcutAvailable') {
        shortcut?.call();
        return;
      }
      if (call.method == 'cancelFiles' || call.method == 'stopAll') {
        cancelFiles?.call();
      }
      if (call.method == 'unavailable' || call.method == 'stopAll') {
        mediaReady = false;
      }
      mediaAction?.call(call.method);
    });
  }

  static void transfer(int? percent, {bool checking = false}) {
    if (!Platform.isAndroid) return;
    final phaseChanged = checking != _checking;
    if (!phaseChanged && percent == _files) return;
    _checking = checking;
    _files = percent;
    unawaited(_sync(filePhaseChanged: phaseChanged));
  }

  static void media(int mask, bool muted) {
    if (!Platform.isAndroid || (_media == mask && _muted == muted)) return;
    _media = mask;
    _muted = muted;
    mediaReady = false;
    unawaited(_sync());
  }

  static Future<void> _sync({bool filePhaseChanged = false}) async {
    final mask = _media | (_files == null ? 0 : 1);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!filePhaseChanged &&
        mask == _last &&
        _media == 0 &&
        mask != 0 &&
        now - _updated < 1000) {
      return;
    }
    final epoch = ++_epoch;
    _updated = now;
    _last = mask;
    final labels = [
      if (_files != null)
        _checking ? '${tr('正在检查文件')} $_files%' : tr('文件传输 {0}% ', [_files]),
      if (mask & 2 != 0) tr('摄像头'),
      if (mask & 4 != 0) _muted ? tr('已静音') : tr('麦克风'),
    ];
    var ok = false;
    try {
      ok =
          await channel.invokeMethod<bool>('update', {
            'mask': mask,
            'text': labels.join(' · '),
            if (_files != null) 'cancelFiles': tr('取消传输'),
            if (_media != 0) 'stopMedia': tr('停止共享'),
            if (mask & 4 != 0 && !_muted) 'mute': tr('静音'),
            if (mask & 2 != 0 && _files == null) 'cameraOff': tr('关闭摄像头'),
          }) ??
          false;
    } on Exception {
      ok = false;
    }
    if (epoch != _epoch) return;
    mediaReady = ok && _media != 0;
    if (!ok && mask != 0) {
      record(Signal.backgroundDenied, [mask], 30);
      mediaAction?.call('unavailable');
    }
    if (mediaReady) mediaAction?.call('ready');
  }

  static int _updated = 0;
}
