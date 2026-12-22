import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'strings.dart';

// Android keeps the descriptor alive until the selection is removed.
// The numeric components are checked by Rust before opening a transfer.
class DescriptorSelection extends XFile {
  DescriptorSelection(super.path);
  @override
  Future<int> length() async =>
      int.parse(p.posix.basename(p.posix.dirname(path)));
}

/// Receives files explicitly shared into EasyLink. The caller owns selection
/// and confirmation. A share event must never start a network transfer.
class SharedFiles with WidgetsBindingObserver {
  static const _channel = MethodChannel('io.easylinklabs.easylink/share');
  final _owned = <String>{};
  bool _active = false;
  bool _draining = false;
  bool _wake = false;
  bool _paused = false;
  bool Function()? _canImport;
  List<String>? _pending;
  Timer? _retry;
  late Future<void> Function(List<XFile>) _onFiles;
  late void Function(String) _onError;

  void start({
    required Future<void> Function(List<XFile>) onFiles,
    required void Function(String) onError,
    bool Function()? canImport,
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
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _canImport = canImport;
      WidgetsBinding.instance.addObserver(this);
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'available') _schedule();
    });
    // Cold starts can precede Dart's listener registration.
    _schedule();
  }

  Future<List<XFile>> pickAndroid({bool media = false}) async {
    const files = MethodChannel('io.easylinklabs.easylink/files');
    try {
      final paths = await files.invokeListMethod<String>(
        media ? 'pickMedia' : 'pick',
      );
      if (paths == null || paths.isEmpty) return [];
      if (!_valid(paths)) throw const FormatException();
      _owned.addAll(paths);
      if (!_active) {
        release(paths);
        return [];
      }
      return paths
          .map(
            (path) => path.startsWith('/proc/self/fd/')
                ? DescriptorSelection(path)
                : XFile(path),
          )
          .toList();
    } on PlatformException catch (e) {
      if (_active) {
        _onError(switch (e.code) {
          'space' => tr('设备剩余空间不足，请清理空间后再试。'),
          'too_many' => tr('最多选择 512 个文件。'),
          'busy' => tr('请先完成当前的文件操作。'),
          _ => tr('无法打开文件选择器，请重试。'),
        });
      }
      return [];
    }
  }

  /// PHPicker grants access to just the selected items. Files uses the normal
  /// document picker, which imports a copy outside the shared cache.
  Future<List<XFile>> pickOnIOS(
    BuildContext context,
    Future<List<XFile>> Function() pickFiles, {
    bool? media,
  }) async {
    final photos =
        media ??
        await showModalBottomSheet<bool>(
          context: context,
          useSafeArea: true,
          builder: (context) => SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.photo_library_outlined),
                    title: Text(tr('照片或视频')),
                    onTap: () => Navigator.pop(context, true),
                  ),
                  ListTile(
                    leading: const Icon(Icons.folder_open_outlined),
                    title: Text(tr('文件')),
                    onTap: () => Navigator.pop(context, false),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(tr('取消')),
                  ),
                ],
              ),
            ),
          ),
        );
    if (photos == null || !_active) return [];
    if (!photos) return pickFiles();
    try {
      final paths = await _channel.invokeListMethod<String>('pickPhotos');
      if (paths == null || paths.isEmpty) return [];
      if (!_valid(paths)) {
        if (_active) _onError(tr('无法导入所选照片或视频，请重新选择。'));
        return [];
      }
      _owned.addAll(paths);
      if (!_active) {
        release(paths);
        return [];
      }
      return paths.map(XFile.new).toList();
    } on PlatformException catch (e) {
      if (_active) {
        _onError(switch (e.code) {
          'unsupported' => tr('请在「照片」里点分享，选择 EasyLink，或用「文件」选取。'),
          'space' => tr('设备剩余空间不足，请清理空间后再试。'),
          'busy' => tr('请先完成当前的文件操作。'),
          _ => tr('无法读取照片或视频，请确认已下载到本机，或改用「文件」选取。'),
        });
      }
    } on MissingPluginException {
      if (_active) _onError(tr('暂时无法打开相册，请改用「文件」选取。'));
    }
    return [];
  }

  bool _valid(List<String> paths) => paths.every(
    (path) =>
        p.posix.isAbsolute(path) &&
        !path.startsWith('//') &&
        !path.contains('\u0000') &&
        p.posix.normalize(path) == path,
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state != AppLifecycleState.resumed;
    if (!_paused) _schedule();
  }

  void _schedule() {
    _retry?.cancel();
    if (!_active || _paused) return;
    _wake = true;
    if (!_draining) unawaited(_drain());
  }

  bool get _defer {
    if (_paused) return true;
    if (_canImport?.call() != false) return false;
    _retry = Timer(const Duration(milliseconds: 500), _schedule);
    return true;
  }

  Future<void> _drain() async {
    _draining = true;
    var hadFailure = false;
    try {
      while (_active && !_defer) {
        _wake = false;
        List<String>? paths;
        try {
          paths = _pending ?? await _channel.invokeListMethod<String>('take');
          _pending = null;
        } on MissingPluginException {
          return;
        } on PlatformException catch (e) {
          if (!_active) return;
          // An inaccessible container can keep failing without consuming a
          // batch. Avoid retrying forever or flooding the page with messages.
          if (hadFailure) return;
          hadFailure = true;
          _onError(switch (e.code) {
            'too_many' => tr('最多导入 100 个分享文件，请先清理已选文件。'),
            'too_large' => tr('分享的文件太大，超过 2 GB 时请在应用内选择文件。'),
            'space' => tr('设备剩余空间不足，请清理空间后再试。'),
            'busy' => tr('有多次分享正在处理，请稍后重试。'),
            _ => tr('无法读取分享的文件，请在原应用重新分享或点「选择文件」。'),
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
        if (!_valid(paths)) {
          if (_active) _onError(tr('无法导入分享的文件，请重新选择。'));
          return;
        }
        _owned.addAll(paths);
        if (!_active) {
          release(paths);
          return;
        }
        // A dialog or transfer may have started while take was in flight.
        if (_defer) {
          _pending = paths;
          return;
        }
        try {
          await _onFiles(paths.map(XFile.new).toList());
        } on Exception {
          release(paths);
          if (_active) _onError(tr('无法加入已选文件，请重新选择。'));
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
    WidgetsBinding.instance.removeObserver(this);
    _retry?.cancel();
    _pending = null;
    _channel.setMethodCallHandler(null);
    release(_owned.toList());
  }
}
