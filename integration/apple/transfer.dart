// Alternate Flutter entry point used only in the disposable CI checkout.
// The coordinator sees public pins, ports and hashes, never file payloads.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:easylink/inbox.dart';
import 'package:easylink/native_job.dart';
import 'package:easylink/transfer.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _size = 1024 * 1024;
const _limit = Duration(seconds: 150);

void _check(bool ok, String stage) {
  if (!ok) throw StateError(stage);
}

Future<void> _until(bool Function() ready, String stage) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    _check(watch.elapsed < _limit, stage);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

// The same short-lived file identity is used in both directions. No Keychain,
// Apple account, shared app container or pre-existing trust is required.
Future<Event> _identity(NativeCore core) async {
  final job = core.start({'action': 'fileIdentity'});
  try {
    Event? event;
    await _until(() => (event = job.poll()) != null, 'file identity');
    _check(event!['type'] == 'fileIdentity', 'file identity');
    return event!;
  } finally {
    job.close();
  }
}

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).single).toString();

Future<void> exercise(
  Socket control,
  String session,
  String role,
  NativeCore core,
) async {
  final messages = StreamIterator(
    utf8.decoder.bind(control).transform(const LineSplitter()),
  );
  Future<Event> next() async {
    _check(
      await messages.moveNext().timeout(_limit),
      'coordinator disconnected',
    );
    return jsonDecode(messages.current) as Event;
  }

  final other = role == 'ios' ? 'macos' : 'ios';
  final work = await Directory.systemTemp.createTemp('easylink-duplex-');
  final inbox = Platform.isIOS
      ? await inboxFolder()
      : await Directory(p.join(work.path, 'inbox')).create();
  final identity = await _identity(core);
  final client = Transfer(
    core: core,
    deviceName: role,
    identity: identity,
    // Exercise the actual iOS Documents inbox. On macOS, supply a directory
    // inside this sandbox instead of showing the interactive folder picker.
    chooseDirectory: Platform.isIOS ? null : () async => inbox.path,
  );
  try {
    String name(String peer) => '$peer-文件-${session.substring(0, 12)}.bin';
    final source = File(p.join(work.path, name(role)));
    final target = File(p.join(inbox.path, name(other)));
    final bytes = Uint8List(_size);
    final random = Random(Random.secure().nextInt(1 << 32));
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = random.nextInt(256);
    }
    await source.writeAsBytes(bytes, flush: true);
    final digest = await _digest(source);
    control.writeln(
      jsonEncode({
        'ready': role,
        'session': session,
        'pin': identity['fingerprint'],
        'sha256': digest,
        'size': await source.length(),
      }),
    );
    final pin = (await next())['pin'] as String;
    _check(pin != identity['fingerprint'], 'distinct peers');

    Future<void> receive() async {
      debugPrint('EasyLink probe: $role starting receiver');
      await client.listen();
      await _until(
        () => client.listeningPort != null || !client.receiving,
        'listen',
      );
      _check(
        client.receiving && client.fingerprint == identity['fingerprint'],
        'receiver pin',
      );
      control.writeln(jsonEncode({'port': client.listeningPort}));
      await _until(() => client.offer != null || !client.receiving, 'offer');
      final offer = client.offer;
      _check(
        offer != null &&
            offer.alias == other &&
            offer.fingerprint == pin &&
            offer.files.length == 1 &&
            offer.files.single.name == name(other) &&
            offer.files.single.size == _size,
        'unexpected offer',
      );
      _check(!await target.exists(), 'file visible before acceptance');
      debugPrint('EasyLink probe: $role confirmed offer identity and file');
      await client.accept();
      await _until(() => !client.downloading, 'receive');
      _check(
        client.lastReceivedFrom == offer &&
            client.completedFiles == 1 &&
            await target.length() == _size &&
            await FileSystemEntity.identical(
              target.path,
              client.lastSavedPath!,
            ),
        'receive not committed',
      );
      client.stop();
      control.writeln(jsonEncode({'received': await _digest(target)}));
    }

    Future<void> send() async {
      final port = (await next())['port'] as int;
      debugPrint('EasyLink probe: $role starting sender');
      final peer = Peer.fromEvent({
        'alias': other,
        'endpoint': '127.0.0.1:$port',
        'fingerprint': pin,
        'mobile': other == 'ios',
      });
      await client.send(peer, [XFile(source.path)]);
      await _until(() => !client.sending, 'send');
      _check(
        client.lastSentTo == peer && client.retryBatch == null,
        'no sender acknowledgement',
      );
      control.writeln(jsonEncode({'sent': digest}));
    }

    if (role == 'ios') {
      await send();
      await receive();
    } else {
      await receive();
      await send();
    }
    await control.flush();
  } finally {
    client.dispose();
    await work.delete(recursive: true);
  }
}

Future<void> main() async {
  if (!kDebugMode || !const bool.fromEnvironment('EL_APPLE_PROBE')) return;
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final role = Platform.operatingSystem;
  debugPrint('EasyLink probe: $role Flutter started');
  Socket? socket;
  try {
    String session;
    int port;
    if (Platform.isIOS) {
      // simctl's child environment isn't available on every iOS runtime.
      // The CI host writes this file only into the new simulator's private
      // caches directory, never into the Files-visible inbox or an App Group.
      final cache = await getApplicationCacheDirectory();
      final file = File(p.join(cache.path, 'el-apple-probe.json'));
      final flags = jsonDecode(await file.readAsString()) as Event;
      await file.delete();
      session = flags['session'] as String;
      port = flags['port'] as int;
    } else if (Platform.isMacOS) {
      session = Platform.environment['EL_TRANSFER_SESSION']!;
      port = int.parse(Platform.environment['EL_TRANSFER_PORT']!);
    } else {
      return;
    }
    _check(
      RegExp(r'^[0-9a-f]{32}$').hasMatch(session) && port > 0 && port < 65536,
      'invalid coordinator',
    );
    debugPrint('EasyLink probe: $role connecting to local coordinator');
    socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: _limit,
    );
    final core = NativeCore.load();
    _check(core != null, 'native core unavailable');
    debugPrint('EasyLink probe: $role native core loaded');
    await exercise(socket, session, role, core!);
  } catch (error) {
    final stage = error is StateError
        ? error.message
        : error.runtimeType.toString();
    debugPrint('EasyLink probe: $role failed at $stage');
    socket?.writeln(jsonEncode({'error': stage}));
  } finally {
    await socket?.close();
  }
}
