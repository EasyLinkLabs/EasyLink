// Alternate CI-only entry point. Never activate a device, publish a service,
// open a stream or touch the user's settings.
import 'dart:io';

import 'package:easylink/mac_output.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isMacOS || Platform.environment['EASYLINK_MAC_PROBE'] != '1') {
    exit(2);
  }
  final devices = MacDevices();
  const source = (connection: 'no-peer', track: 'no-track', identity: 1);
  const discovery = MethodChannel('io.easylinklabs.easylink/bonjour');
  void check(bool condition, String context) {
    if (!condition) throw StateError(context);
    stdout.writeln('PASS $context');
  }

  try {
    await discovery.invokeMethod<void>('stopBrowse', {'id': -1});
    check(
      await MacDevices.audio.invokeMethod<bool>('easylinkIsolatedAudio') ==
          true,
      'Apple discovery and isolated audio registered',
    );
    for (final kind in MacKind.values) {
      check(
        await devices.installation(kind) == MacDevice.unsigned,
        'ad hoc host denies ${kind.name} activation',
      );
      check(
        !await devices.command(kind, 'start', const MacFeed(source)),
        'no ${kind.name} without the authorized remote receiver',
      );
    }
    check(
      await MacDevices.audio.invokeMethod<bool>('easylinkMonitorAudio', {
            'connection': source.connection,
            'track': source.track,
            'enabled': true,
          }) ==
          false,
      'no monitor without audio',
    );
    await stdout.flush();
    // A distinctive result prevents a stale, ordinary app exit from passing.
    exit(86);
  } catch (error) {
    stderr.writeln('Mac plugin probe failed: $error');
    exit(1);
  }
}
