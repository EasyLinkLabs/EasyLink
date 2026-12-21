// CI only. A temporary copy of the installed Windows runner loads this AOT
// snapshot in place of the product UI. Nothing here is shipped to users.
import 'dart:io';

import 'package:easylink/windows_camera.dart';
import 'package:easylink/windows_microphone.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isWindows ||
      Platform.environment['RUNNER_ENVIRONMENT'] != 'github-hosted') {
    exit(2);
  }
  final result = File('bridge-result.txt');
  void check(bool ok, String stage) {
    result.writeAsStringSync(
      '$stage ${ok ? "ok" : "failed"}\n',
      mode: FileMode.append,
      flush: true,
    );
    if (!ok) exit(1);
  }

  const channel = MethodChannel('FlutterWebRTC.Method');
  const microphone = MicrophonePlatform();
  const camera = CameraPlatform();
  const source = (connection: 'no-peer', track: 'no-track', identity: 1);

  try {
    check(
      await channel.invokeMethod<bool>('easylinkIsolatedAudio') == true,
      'isolated audio',
    );
    // The CI image is Windows Server, never a Windows 11 workstation.
    check(
      await microphone.status() == MicrophoneDevice.unsupported,
      'read-only server probe',
    );
    check(
      await channel.invokeMethod<bool>('easylinkMonitorAudio', {
            'connection': source.connection,
            'track': source.track,
            'enabled': true,
          }) ==
          false,
      'deny monitoring without a receiver',
    );
    check(
      !await microphone.command('start', (
        source: source,
        muted: false,
        muteEpoch: 0,
      )),
      'deny microphone without a receiver',
    );
    check(
      !await camera.bridge('start', (source: source, mirror: false)),
      'deny camera without a receiver',
    );
    check(true, 'PASS');
  } catch (error) {
    result.writeAsStringSync(
      'Bridge error: $error\n',
      mode: FileMode.append,
      flush: true,
    );
    exit(1);
  }
  exit(0);
}
