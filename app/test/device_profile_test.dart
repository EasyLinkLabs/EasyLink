import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:easylink/device_profile.dart';
import 'package:easylink/native_job.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _library = String.fromEnvironment('EASYLINK_TEST_CORE');
final _own = 'AB' * 32;
final _peer = 'CD' * 32;
final _different = '${'CD' * 31}CC';

class _DroppedWrites extends MapView<String, String> {
  _DroppedWrites() : super({});

  @override
  void operator []=(String key, String value) {}
}

Future<Event> _resolve(Event? stored) async => stored == null
    ? {
        'type': 'fileIdentity',
        'fingerprint': _own,
        'certificate': 'test-cert',
        'key': 'test-key',
      }
    : {'type': 'fileIdentityChecked', 'fingerprint': _own};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;
  late Map<String, String> vault;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('profile-test-');
    vault = {};
    FlutterSecureStorage.setMockInitialValues(vault);
  });
  tearDown(() => support.delete(recursive: true));

  DeviceProfile profile({
    NativeCore? core,
    Future<Event> Function(Event?)? resolve,
  }) {
    final result = DeviceProfile.forTesting(
      directory: () async => support,
      storage: const FlutterSecureStorage(),
      resolve: core == null ? (resolve ?? _resolve) : null,
      core: core,
    );
    addTearDown(result.dispose);
    return result;
  }

  Future<bool> trust(DeviceProfile profile, String fingerprint) =>
      profile.trust(fingerprint: fingerprint, alias: '同名电脑', icon: 'laptop');

  test('Android vault read-back, identity restore and failed unlock', () async {
    const channel = MethodChannel('io.easylinklabs.easylink/deviceVault');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    bool locked = false;
    int identityWrites = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (locked) throw PlatformException(code: 'unavailable');
      final key = call.arguments['key'] as String;
      if (call.method == 'read') return vault[key];
      expect(call.method, 'write');
      if (key.endsWith('.identity.v1')) identityWrites++;
      vault[key] = call.arguments['value'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<DeviceProfile> start() async {
      final result = DeviceProfile.forTesting(
        directory: () async => support,
        android: channel,
        storage: const FlutterSecureStorage(),
        resolve: _resolve,
      );
      await result.initialize();
      addTearDown(result.dispose);
      return result;
    }

    final first = await start();
    expect(first.persistent, isTrue);
    expect(await trust(first, _peer), isTrue);
    final next = await start();
    expect(next.fingerprint, first.fingerprint);
    expect(next.isTrusted(_peer), isTrue);
    locked = true;
    final fallback = await start();
    expect(fallback.persistent, isFalse);
    expect(fallback.isTrusted(_peer), isFalse);
    expect(identityWrites, 1);
  });

  test(
    'a vault reporting success without persisting cannot enable trust',
    () async {
      FlutterSecureStorage.setMockInitialValues(_DroppedWrites());
      final current = profile();
      await current.initialize();
      expect(current.persistent, isFalse);
      expect(await trust(current, _peer), isFalse);
    },
  );

  test(
    'losing the local identity also disables further trust writes',
    () async {
      final current = profile();
      await current.initialize();
      expect(current.persistent, isTrue);
      vault.clear();
      expect(await trust(current, _peer), isFalse);
      expect(current.persistent, isFalse);
      expect(vault.isEmpty, isTrue);
    },
  );

  test(
    'initialization is single-flight and display is stored independently',
    () async {
      var generated = 0;
      final first = profile(
        resolve: (stored) {
          generated++;
          return _resolve(stored);
        },
      );
      await Future.wait([first.initialize(), first.initialize()]);
      expect(generated, 1);
      expect(first.ready, isTrue);
      expect(first.persistent, isTrue);
      expect(first.fingerprint, _own);
      expect(
        first.identity!.keys,
        unorderedEquals(['fingerprint', 'certificate', 'key']),
      );
      expect(
        () => first.identity!['key'] = 'replacement',
        throwsUnsupportedError,
      );
      expect(await first.update(alias: '  书房 🖥  ', icon: 'tablet'), isTrue);
      expect(await trust(first, _peer), isTrue);
      expect(await first.annotate(first.trusted.single, '书房'), isTrue);
      final file = (await support.list().toList()).single as File;
      expect(jsonDecode(await file.readAsString()), {
        'alias': '书房 🖥',
        'icon': 'tablet',
      });

      final second = profile();
      await second.initialize();
      expect(second.alias, '书房 🖥');
      expect(second.icon, 'tablet');
      expect(second.fingerprint, first.fingerprint);
      expect(second.isTrusted(_peer.toLowerCase()), isTrue);
      expect(second.trusted.single.alias, '同名电脑');
      expect(second.noteFor(_peer), '书房');
      expect(second.trusted.single.icon, 'laptop');
    },
  );

  test(
    'only explicit pins are recognized and revocation survives a restart',
    () async {
      final current = profile();
      expect(await trust(current, _peer), isFalse);
      await current.initialize();
      expect(current.isTrusted(_peer), isFalse);
      expect(current.isTrusted(null), isFalse);
      for (final pin in [_own, '', '0' * 63, 'g' * 64, ' $_peer', '$_peer\n']) {
        expect(await trust(current, pin), isFalse);
      }
      expect(await trust(current, _peer.toLowerCase()), isTrue);
      expect(await trust(current, _peer), isTrue);
      expect(current.trusted.length, 1);
      expect(current.isTrusted(_different), isFalse);
      expect(await trust(current, _different), isTrue);
      expect(await current.revoke(_peer.toLowerCase()), isTrue);
      final next = profile();
      await next.initialize();
      expect(next.isTrusted(_peer), isFalse);
      expect(next.trusted.single.fingerprint, _different);
    },
  );

  test(
    'names, icon values and control characters are checked before writing',
    () async {
      final current = profile();
      await current.initialize();
      for (final name in [
        '',
        '   ',
        '\u200b',
        '\u200d\ufe0f',
        'a\nb',
        'a\u202eb',
        'a\u0000b',
        'a\ud800b',
        '📷' * 33,
      ]) {
        expect(await current.update(alias: name, icon: 'phone'), isFalse);
      }
      expect(await current.update(alias: '设备', icon: 'unknown'), isFalse);
      expect(DeviceProfile.validAlias('👩‍💻'), isTrue);
      expect(await current.update(alias: '📷' * 32, icon: 'phone'), isTrue);
      expect(current.alias, '📷' * 32);
    },
  );

  test(
    'unavailable vault disables trust but preserves ordinary settings',
    () async {
      FlutterSecureStorage.setMockInitialValues(const {});
      final current = profile();
      await current.initialize();
      expect(current.ready, isTrue);
      expect(current.persistent, isFalse);
      expect(current.identity, isNull);
      expect(await trust(current, _peer), isFalse);
      expect(await current.update(alias: '桌面', icon: 'desktop'), isTrue);
      final next = profile();
      await next.initialize();
      expect(next.alias, '桌面');
      expect(next.trusted, isEmpty);
    },
  );

  test('failed revocation is reported and invalidates cached badges', () async {
    final current = profile();
    await current.initialize();
    expect(await trust(current, _peer), isTrue);
    FlutterSecureStorage.setMockInitialValues(Map.unmodifiable(vault));
    expect(await current.revoke(_peer), isFalse);
    expect(current.isTrusted(_peer), isFalse);
    expect(current.persistent, isFalse);
    expect(current.trusted, isEmpty);
  });

  test(
    'invalid or mismatched saved identities never trigger silent replacement',
    () async {
      final current = profile();
      await current.initialize();
      final identityKey = vault.keys.single;
      expect(await trust(current, _peer), isTrue);
      final bad = profile(
        resolve: (_) async => {
          'type': 'fileIdentityChecked',
          'fingerprint': _peer,
        },
      );
      await bad.initialize();
      expect(bad.persistent, isFalse);
      expect(bad.isTrusted(_peer), isFalse);
      vault[identityKey] = 'broken';
      final next = profile();
      await next.initialize();
      expect(next.persistent, isFalse);
      expect(vault[identityKey], 'broken');
    },
  );

  test('old pins cannot follow a replacement local identity', () async {
    final first = profile();
    await first.initialize();
    final key = vault.keys.single;
    await trust(first, _peer);
    vault.remove(key);
    final next = profile(
      resolve: (_) async => {
        ...await _resolve(null),
        'fingerprint': _different,
      },
    );
    await next.initialize();
    expect(next.fingerprint, _different);
    expect(next.isTrusted(_peer), isFalse);
  });

  test(
    'native core generates, revalidates and rejects a damaged saved key',
    () async {
      final core = NativeCore.forTesting(DynamicLibrary.open(_library));
      final first = profile(core: core);
      await first.initialize();
      expect(first.persistent, isTrue);
      final second = profile(core: core);
      await second.initialize();
      expect(second.fingerprint, first.fingerprint);
      final key = vault.keys.single;
      vault[key] = jsonEncode({...second.identity!, 'key': 'invalid'});
      final damaged = profile(core: core);
      await damaged.initialize();
      expect(damaged.persistent, isFalse);
    },
    skip: _library.isEmpty
        ? 'Requires --dart-define=EASYLINK_TEST_CORE=<path>'
        : false,
  );
}
