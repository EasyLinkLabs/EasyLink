import 'dart:async';
import 'dart:convert';
import 'package:easylink/media_session.dart';
import 'dart:ffi';
import 'package:easylink/media_access.dart';
import 'package:easylink/media_signal.dart';
import 'package:easylink/native_job.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('Phone shortcuts follow the pinned host and selected source', () async {
    final first = await MediaAccess.phoneKey('pc', 'video');
    expect(first.direct, isFalse);
    await MediaAccess.remember('pc', 'video', first.secret, true);
    expect((await MediaAccess.phoneKey('pc', 'video')).direct, isTrue);
    final mic = await MediaAccess.phoneKey('pc', 'audio');
    expect(mic.secret, first.secret);
    expect(mic.direct, isFalse);
    expect((await MediaAccess.phoneKey('different', 'video')).direct, isFalse);
    await MediaAccess.remember('pc', 'video', first.secret, false);
    expect((await MediaAccess.phoneKey('pc', 'video')).direct, isFalse);
  });
  test(
    'Desktop grants are independent, revocable and never keyed by name',
    () async {
      final id = MediaAccess.digest(MediaAccess.generate());
      final access = MediaAccess();
      expect(await access.set(MediaAccess.scope(id, true), 'Mars'), isTrue);
      final reload = MediaAccess();
      await reload.load();
      expect(reload.allows(id, true), isTrue);
      expect(reload.allows(id, false), isFalse);
      expect(reload.allows('Mars', true), isFalse);
      expect(reload.allows(null, true), isFalse);
      await Future.wait([
        reload.set(MediaAccess.scope(id, true), null),
        reload.set(MediaAccess.scope(id, false), 'Mars'),
      ]);
      final check = MediaAccess();
      await check.load();
      expect(check.allows(id, true), isFalse);
      expect(check.allows(id, false), isTrue);
    },
  );
  const path = String.fromEnvironment('EASYLINK_TEST_CORE');
  test(
    'Cancel while awaiting review and rejoin the same PC with a fresh invitation',
    () async {
      final core = NativeCore.forTesting(DynamicLibrary.open(path));
      final nearby = <String, String>{};
      for (final video in [true, true, false, false]) {
        final host = await MediaHost.create(
          alias: 'PC',
          core: core,
          persistent: true,
        );
        addTearDown(host.close);
        final code = host.qrText;
        final pin = jsonDecode(code)['pin'] as String;
        nearby[pin] = code;
        expect(MediaSignal.takeInvitation(nearby[pin]!, nearby), 'PC');
        expect(nearby, isEmpty);
        final accepting = host.accept();
        final phone = await MediaSignal.connect(
          code,
          alias: 'Mars',
          scope: video ? 'video' : 'audio',
        );
        final pc = await accepting;
        final desktop = PreviewSession(
          phone: false,
          remoteAlias: pc.remoteAlias,
          checkCode: pc.checkCode,
          messages: pc.messages,
          send: pc.send,
          disconnect: pc.close,
        );
        final reviewing = Completer<void>(), ended = Completer<void>();
        desktop.addListener(() {
          if (desktop.phase == PreviewPhase.review && !reviewing.isCompleted) {
            reviewing.complete();
          }
          if (desktop.ended && !ended.isCompleted) ended.complete();
        });
        try {
          await phone.send({
            'type': 'request',
            'camera': video,
            'microphone': !video,
          });
          await reviewing.future.timeout(const Duration(seconds: 3));
          await phone.close();
          await ended.future.timeout(const Duration(seconds: 3));
        } finally {
          desktop.dispose();
          await phone.close();
          await pc.close();
        }
      }
    },
    skip: path.isEmpty,
  );
  test(
    'Two independent TLS sessions authenticate the same opted-in phone',
    () async {
      final core = NativeCore.forTesting(DynamicLibrary.open(path));
      String? previous;
      for (final first in [true, false]) {
        final host = await MediaHost.create(
          alias: 'PC',
          core: core,
          persistent: true,
        );
        addTearDown(host.close);
        final pending = host.accept();
        final phone = await MediaSignal.connect(
          host.qrText,
          alias: 'Mars',
          scope: 'audio',
        );
        final pc = await pending;
        expect(pc.checkCode, phone.checkCode);
        expect(pc.supportsExtra && phone.supportsExtra, isTrue);
        expect(phone.knownHost, !first);
        expect(pc.peerId, isNotNull);
        expect(jsonDecode(host.qrText), isNot(contains('mediaKey')));
        if (first) {
          previous = pc.peerId;
        } else {
          expect(pc.peerId, previous);
        }
        await phone.remember(true);
        await phone.close();
        await pc.close();
      }
    },
    skip: path.isEmpty,
  );
}
