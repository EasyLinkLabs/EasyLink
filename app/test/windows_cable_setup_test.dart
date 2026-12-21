import 'dart:io';
import 'dart:typed_data';

import 'package:easylink/windows_cable_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'cancellation before confirmation cannot fetch, verify or launch',
    () async {
      final stages = <CableStage>[];
      final setup = WindowsCableSetup()..cancel();
      expect(await setup.run(stages.add), CableResult.cancelled);
      expect(await setup.run(stages.add), CableResult.cancelled);
      expect(stages, isEmpty);
    },
  );

  test(
    'unknown, truncated, oversized and same-length substitutes rejected',
    () {
      for (final size in [0, 1324679, 1324681, 1324680]) {
        expect(isVendorCablePackage(Uint8List(size)), isFalse);
      }
    },
  );

  test('dry verification has no installer command or elevation path', () {
    final dry = cableCommand(launch: false);
    expect(dry, contains('Get-AuthenticodeSignature -LiteralPath'));
    expect(dry, contains('EASYLINK_CABLE_CERT'));
    expect(dry, contains('EASYLINK_CABLE_ZIP'));
    expect(dry, isNot(contains('Start-Process')));
    expect(dry, isNot(contains('RunAs')));
    expect(dry, isNot(contains('OPEN')));
    expect(dry, contains(r"$stream.Length -ne 1324680"));
    expect(dry, contains('ReadBytes(1324680)'));
    expect(dry, contains(r"[IO.File]::Delete($archive)"));
    expect(dry.indexOf(r'Hash $bytes'), lessThan(dry.indexOf('ZipArchive')));
    expect(dry, contains('ReadBytes(4)'));
    expect(dry, contains(r"$reply -cne 'TEST'"));
  });

  test(
    'approval is required after verification and no silent flags are passed',
    () {
      final command = cableCommand(launch: true);
      final check = command.indexOf('Get-AuthenticodeSignature');
      final verified = command.indexOf("Report 'VERIFIED'");
      final consent = command.indexOf(r"$reply -cne 'OPEN'");
      final launch = command.indexOf('Start-Process');
      expect(check, greaterThan(0));
      expect(verified, greaterThan(check));
      expect(consent, greaterThan(verified));
      expect(launch, greaterThan(consent));
      expect(command, contains('-Verb RunAs -Wait'));
      expect(command, isNot(contains('-ArgumentList')));
      expect(command, contains('-Stream Zone.Identifier'));
    },
  );

  if (!Platform.isWindows) {
    test('other platforms never start a download', () async {
      final stages = <CableStage>[];
      expect(
        await WindowsCableSetup().run(stages.add),
        CableResult.unsupported,
      );
      expect(stages, isEmpty);
    });
  }

  // Explicit, read-only vendor check on a Windows x64 runner only. The default
  // suite stays offline. The verification script omits Start-Process entirely.
  if (const bool.fromEnvironment('EASYLINK_CHECK_CABLE')) {
    test(
      'vendor host, pinned ZIP, safe extraction and Authenticode without UAC',
      () async {
        expect(Platform.isWindows, isTrue);
        expect(await verifyVendorCableDownload(), CableResult.closed);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
