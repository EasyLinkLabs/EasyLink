import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:easylink/update_service.dart';
import 'package:easylink/updates.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const bytes = [1, 2, 3];

Map<String, dynamic> release(UpdateTarget target, String version) {
  final tag = target.apple ? 'apple-v$version' : 'v$version';
  final file = target.fileName;
  return {
    'draft': false,
    'prerelease': target.apple,
    'body': '说明\n**本轮更新**　支持安装向导。\r\n下一行。',
    'tag_name': tag,
    'assets': [
      {
        'name': file,
        'state': 'uploaded',
        'size': bytes.length,
        'digest': 'sha256:${sha256.convert(bytes)}',
        'browser_download_url':
            'https://github.com/EasyLinkLabs/EasyLink/releases/download/$tag/$file',
      },
    ],
  };
}

void main() {
  test(
    'Windows permits download without granting installer execution',
    () async {
      final feed = release(UpdateTarget.windows, '1.0.0');
      final manual = AvailableUpdate.fromFeed(UpdateTarget.windows, feed);
      expect(manual.target.canSave, isTrue);
      expect(manual.canInstall, isFalse);
      expect(await manual.verifyWindowsSignature(), isFalse);
      feed['body'] = "Notes\n<!-- EasyLink-Ed25519: ${'A' * 86}== -->\n";
      final forged = AvailableUpdate.fromFeed(UpdateTarget.windows, feed);
      expect(forged.signature, isNotNull);
      expect(await forged.verifyWindowsSignature(), isFalse);
    },
  );

  test(
    'staging retains recent installers and cleans only stale update files',
    () async {
      final root = await Directory.systemTemp.createTemp();
      addTearDown(() => root.delete(recursive: true));
      final first = await stageUpdate(root);
      final apk = await File(
        '${first.path}/EasyLink-Android.apk',
      ).writeAsBytes(bytes);
      final unrelated = await File('${first.path}/notes').writeAsString('keep');
      final second = await stageUpdate(root);
      expect(await apk.exists(), isTrue);
      expect(first.path, isNot(second.path));
      await stageUpdate(root, now: DateTime.now().add(const Duration(days: 2)));
      expect(await apk.exists(), isFalse);
      expect(await unrelated.exists(), isTrue);
      expect(await second.exists(), isFalse);
    },
  );
  testWidgets(
    'Android install requires explicit intent and surfaces permission denial',
    (tester) async {
      const channel = MethodChannel('easylink/updates');
      final file = File(
        '/cache/verified-updates/el-update-abc/EasyLink-Android.apk',
      );
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        expect(call.arguments, {'path': file.path, 'version': '0.9.0'});
        return call.method == 'verifyAndSaveApk' ? 'saved' : 'denied';
      });
      expect(await handOffApk(file, '0.9.0', install: false), 'saved');
      expect(await handOffApk(file, '0.9.0', install: true), 'denied');
      expect(calls, ['verifyAndSaveApk', 'verifyAndInstallApk']);
    },
  );
  const android = UpdateTarget.android;
  const mac = UpdateTarget.mac;
  final example = AvailableUpdate.fromFeed(android, release(android, '99.0.0'));
  testWidgets('manual check goes straight to the install dialog', (
    tester,
  ) async {
    final service = UpdateController(
      android,
      directory: () async => throw Exception(),
      fetch: (_) async => example,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => checkNow(ctx, controller: service),
              child: const Text('check'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('check'));
    await tester.pumpAndSettle();
    expect(find.text('立即更新'), findsOneWidget);
    expect(find.text('跳过此版本'), findsNothing);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('client version tracks pubspec and compares numerically', () {
    expect(
      File('pubspec.yaml')
          .readAsLinesSync()
          .where((s) => s.startsWith('version: '))
          .single
          .split('+')
          .first,
      'version: $currentVersion',
    );
    expect(compareVersions('0.10.0', '0.9.99'), greaterThan(0));
    expect(compareVersions('0.8.0-dev.10', '0.8.0-dev.2'), greaterThan(0));
    expect(compareVersions('0.8.0', '0.8.0-dev.2'), greaterThan(0));
    expect(compareVersions(currentVersion, currentVersion), 0);
    expect(example.summary, '支持安装向导。');
  });

  test('Apple sorts by preview number and keeps separate release channels', () {
    final feed = [
      release(mac, '0.9.0-dev.2'),
      release(android, '1.0.0'),
      release(mac, '0.9.0-dev.11'),
      release(mac, '0.8.0-dev.1'),
    ];
    expect(AvailableUpdate.fromFeed(mac, feed).version, '0.9.0-dev.11');
    expect(
      () => AvailableUpdate.fromFeed(UpdateTarget.ios, feed),
      throwsFormatException,
    );
    expect(
      () => AvailableUpdate.fromFeed(android, feed),
      throwsFormatException,
    );
    expect(
      () => AvailableUpdate.fromFeed(android, release(android, '0.9.0-dev.1')),
      throwsFormatException,
    );
  });

  test(
    'rejects draft, wrong channel, duplicate assets, tampered URLs, malformed digest and unsafe redirects',
    () {
      final draft = release(android, '0.9.0')..['draft'] = true;
      final wrong = release(android, '0.9.0')..['prerelease'] = true;
      final duplicate = release(android, '0.9.0');
      duplicate['assets'].add(duplicate['assets'].first);
      final url = release(android, '0.9.0');
      url['assets'][0]['browser_download_url'] =
          'https://github.com/fake/download.apk';
      final bad = release(android, '0.9.0');
      bad['assets'][0]['digest'] = 'sha256:123';
      final big = release(android, '0.9.0');
      big['assets'][0]['size'] = 1024 * 1024 * 1024;
      for (final f in [
        draft,
        wrong,
        duplicate,
        url,
        bad,
        big,
        release(android, '0.9.0/../other'),
      ]) {
        expect(
          () => AvailableUpdate.fromFeed(android, f),
          throwsFormatException,
        );
      }
      expect(
        validDownloadHost(
          Uri.parse('https://release-assets.githubusercontent.com/x'),
        ),
        true,
      );
      for (final unsafe in [
        'https://github.com.example.com',
        'https://github.com:8080',
        'https://evil@github.com',
        'http://github.com',
      ]) {
        expect(validDownloadHost(Uri.parse(unsafe)), false);
      }
    },
  );

  test(
    'verifies bytes, checks truncation and bounds the download before saving',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/package');
      await writeVerifiedPackage(
        Stream.fromIterable([
          [1],
          [2, 3],
        ]),
        f,
        example,
        (_) {},
      );
      expect(await f.readAsBytes(), bytes);
      for (final wrong in [
        [1],
        [1, 2, 0],
        [1, 2, 3, 4],
      ]) {
        await expectLater(
          writeVerifiedPackage(Stream.value(wrong), f, example, (_) {}),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'offline by default, opt-in survives restart, skip affects automatic checks only',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      var calls = 0;
      UpdateController start() => UpdateController(
        android,
        directory: () async => dir,
        fetch: (t) async {
          calls++;
          return example;
        },
      );
      final first = start();
      await first.ready;
      expect(calls, 0);
      await first.configure(enable: true);
      final second = start();
      await second.ready;
      expect(second.available, example);
      await second.configure(skip: true);
      final third = start();
      await third.ready;
      expect(calls, 2);
      expect(third.available, isNull);
      await third.check();
      expect(third.available, example);
      await third.configure(enable: false);
      await start().ready;
      expect(calls, 3);
    },
  );

  test('offline or unavailable feed never implies client is current', () async {
    final service = UpdateController(
      android,
      directory: () async => throw Exception(),
      fetch: (_) async => throw Exception(),
    );
    await service.ready;
    await service.check();
    expect(service.status, contains('局域网传输不受影响'));
    expect(service.available, isNull);
    await service.configure(enable: true);
    expect(service.storageError, true);
  });

  testWidgets(
    'compact settings show notes and warn before upgrade, allow skipping',
    (tester) async {
      tester.view.physicalSize = const Size(320, 560);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = UpdateController(
        android,
        directory: () async => throw Exception(),
        fetch: (_) async => example,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                UpdateBadge(
                  controller: service,
                  child: const Icon(Icons.settings),
                ),
                UpdateSettings(controller: service),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      bool dot() => tester.widget<Badge>(find.byType(Badge)).isLabelVisible;
      expect(dot(), isFalse);
      await service.configure(enable: true);
      await tester.pumpAndSettle();
      expect(dot(), isTrue);
      await service.configure(enable: false);
      await tester.pumpAndSettle();
      expect(dot(), isFalse);
      await service.configure(enable: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看 v99.0.0'));
      await tester.pumpAndSettle();
      expect(find.text('支持安装向导。'), findsOneWidget);
      expect(find.textContaining('立即更新'), findsOneWidget);
      expect(find.text('仅保存安装包'), findsNothing);
      await tester.tap(find.byTooltip('更新选项'));
      await tester.pumpAndSettle();
      expect(find.text('仅保存安装包'), findsOneWidget);
      expect(find.textContaining('请勿直接卸载'), findsOneWidget);
      await tester.tap(find.text('跳过此版本'));
      await tester.pumpAndSettle();
      expect(dot(), isFalse);
      await service.check();
      await tester.pumpAndSettle();
      expect(service.available, isNotNull);
      expect(dot(), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
