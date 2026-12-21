import 'strings.dart';
// Small, versioned C ABI. Only JSON metadata crosses FFI, never file contents.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

typedef Event = Map<String, dynamic>;

class NativeCore {
  NativeCore._(DynamicLibrary library)
    : _start = library
          .lookupFunction<
            Pointer<Void> Function(Pointer<Utf8>),
            Pointer<Void> Function(Pointer<Utf8>)
          >('el_start_v1'),
      _command = library
          .lookupFunction<
            Bool Function(Pointer<Void>, Pointer<Utf8>),
            bool Function(Pointer<Void>, Pointer<Utf8>)
          >('el_command'),
      _poll = library
          .lookupFunction<
            Pointer<Utf8> Function(Pointer<Void>),
            Pointer<Utf8> Function(Pointer<Void>)
          >('el_poll'),
      _free = library
          .lookupFunction<
            Void Function(Pointer<Utf8>),
            void Function(Pointer<Utf8>)
          >('el_free'),
      _close = library
          .lookupFunction<
            Void Function(Pointer<Void>),
            void Function(Pointer<Void>)
          >('el_close');

  final Pointer<Void> Function(Pointer<Utf8>) _start;
  final bool Function(Pointer<Void>, Pointer<Utf8>) _command;
  final Pointer<Utf8> Function(Pointer<Void>) _poll;
  final void Function(Pointer<Utf8>) _free;
  final void Function(Pointer<Void>) _close;

  static NativeCore? load() {
    // iOS links EasyLink-Core into the signed executable, never a loose dylib.
    if (Platform.isIOS) {
      return _tryLoad(DynamicLibrary.process);
    }
    final dir = p.dirname(Platform.resolvedExecutable);
    String library;
    if (Platform.isWindows) {
      library = p.join(dir, 'easylink_core.dll');
    } else if (Platform.isMacOS) {
      library = p.join(p.dirname(dir), 'Frameworks', 'libeasylink_core.dylib');
    } else if (Platform.isAndroid) {
      library = 'libeasylink_core.so';
    } else {
      return null;
    }
    return _tryLoad(() => DynamicLibrary.open(library));
  }

  static NativeCore? _tryLoad(DynamicLibrary Function() open) {
    try {
      return NativeCore._(open());
    } on ArgumentError {
      return null;
    }
  }

  // Used by the desktop integration test with an explicit local test build.
  factory NativeCore.forTesting(DynamicLibrary library) = NativeCore._;

  NativeJob start(Event request) {
    final input = jsonEncode(request).toNativeUtf8();
    try {
      final handle = _start(input);
      if (handle == nullptr) throw StateError(tr('无法启动传输服务'));
      return NativeJob._(this, handle);
    } finally {
      if (request['identity'] != null) {
        final bytes = input.cast<Uint8>().asTypedList(input.length);
        bytes.fillRange(0, bytes.length, 0);
      }
      malloc.free(input);
    }
  }
}

class NativeJob {
  NativeJob._(this._core, this._handle);
  final NativeCore _core;
  Pointer<Void> _handle;

  bool command(Event decision) {
    if (_handle == nullptr) return false;
    final input = jsonEncode(decision).toNativeUtf8();
    try {
      return _core._command(_handle, input);
    } finally {
      malloc.free(input);
    }
  }

  Event? poll() {
    if (_handle == nullptr) return null;
    final data = _core._poll(_handle);
    if (data == nullptr) return null;
    try {
      return jsonDecode(data.toDartString()) as Event;
    } finally {
      _core._free(data);
    }
  }

  void close() {
    if (_handle == nullptr) return;
    _core._close(_handle);
    _handle = nullptr;
  }
}

/// Generate a fresh short-lived identity for one isolated TLS listener.
Future<Event> temporaryIdentity(NativeCore core) async {
  final job = core.start({'action': 'identity'});
  try {
    final watch = Stopwatch()..start();
    while (watch.elapsed.inSeconds < 20) {
      final value = job.poll();
      if (value != null) {
        if (value['type'] != 'identity') break;
        return value;
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    throw SocketException(tr('无法建立安全连接'));
  } finally {
    job.close();
  }
}
