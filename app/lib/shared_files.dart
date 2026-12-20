import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Receives files explicitly shared into EasyLink. The caller owns selection
/// and confirmation. A share event must never start a network transfer.
class SharedFiles {
  static const _channel = MethodChannel('io.easylinklabs.easylink/share');
  final _owned = <String>{};
  bool _active = false;
  bool _draining = false;
  bool _wake = false;
  late Future<void> Function(List<XFile>) _onFiles;
  late void Function(String) _onError;

  void start({
    required Future<void> Function(List<XFile>) onFiles,
    required void Function(String) onError,
  }) {
    if (_active ||
        kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    _active = true;
    _onFiles = onFiles;
    _onError = onError;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'available') _schedule();
    });
    // Cold starts can precede Dart's listener registration.
    _schedule();
  }

  void _schedule() {
    _wake = true;
    if (!_draining) unawaited(_drain());
  }

  Future<void> _drain() async {
    _draining = true;
    var hadFailure = false;
    try {
      while (_active) {
        _wake = false;
        List<String>? paths;
        try {
          paths = await _channel.invokeListMethod<String>('take');
        } on MissingPluginException {
          return;
        } on PlatformException catch (e) {
          if (!_active) return;
          // An inaccessible container can keep failing without consuming a
          // batch. Avoid retrying forever or flooding the page with messages.
          if (hadFailure) return;
          hadFailure = true;
          _onError(switch (e.code) {
            'too_many' => '最多导入 100 个分享文件，请先清理已选文件。',
            'too_large' => '分享的文件太大，超过 2 GB 时请在应用内选择文件。',
            'space' => '设备剩余空间不足，请清理空间后再试。',
            'busy' => '有多次分享正在处理，请稍后重试。',
            _ => '无法读取分享的文件，请在原应用重新分享或点「选择文件」。',
          });
          // A rejected batch has been removed. Drain later successful shares.
          if (!const {
            'too_many',
            'too_large',
            'space',
            'busy',
            'unreadable',
          }.contains(e.code)) {
            return;
          }
          continue;
        }
        if (paths == null || paths.isEmpty) {
          // An intent may arrive while an empty reply is already in flight.
          if (_wake) continue;
          return;
        }
        hadFailure = false;
        if (paths.any(
          (path) =>
              !p.posix.isAbsolute(path) ||
              path.contains('\u0000') ||
              p.posix.normalize(path) != path,
        )) {
          if (_active) _onError('无法导入分享的文件，请重新选择。');
          return;
        }
        _owned.addAll(paths);
        if (!_active) {
          release(paths);
          return;
        }
        try {
          await _onFiles(paths.map(XFile.new).toList());
        } on Exception {
          if (_active) _onError('无法加入已选文件，请重新选择。');
        }
      }
    } finally {
      _draining = false;
    }
  }

  /// Only paths received from the platform bridge are passed back for removal.
  /// A regular document picker selection must never be deleted here.
  void release(Iterable<String> paths) {
    final owned = paths.where(_owned.remove).toList();
    if (owned.isNotEmpty) unawaited(_cleanup(owned));
  }

  Future<void> _cleanup(List<String> paths) async {
    try {
      await _channel.invokeMethod<void>('release', paths);
    } on PlatformException {
      // Session cleanup on the next native launch handles interrupted releases.
    } on MissingPluginException {
      // The native activity may already have been destroyed.
    }
  }

  void dispose() {
    if (!_active) return;
    _active = false;
    _channel.setMethodCallHandler(null);
    release(_owned.toList());
  }
}
