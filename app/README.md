# EasyLink client

English · [简体中文](README.zh-CN.md)

The Flutter app shares a Rust transfer library across desktop and mobile. For installation and meeting setup, see the [user guide](../README.md).

## Development

Use the Flutter SDK and Rust toolchain pinned in the [build workflow](../.github/workflows/build.yml). Flutter includes the matching Dart SDK. Follow the [native build instructions](../NATIVE.md) to prepare platform libraries, then run these commands from this directory.

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter run --debug --no-pub
```

## Localization

[AppLanguage](lib/language.dart) reads the saved language preference on startup and otherwise follows the system. Wrap interface messages with `tr()` and add matching translations to [english.dart](lib/english.dart). Use numbered placeholders for dynamic values. Keep filenames, user input and protocol values outside translated templates. Run `flutter test test/language_test.dart` to check placeholders and the language selector on a narrow phone.

## Linux integration tests

Clone [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) alongside this repository and check out the commit in `CORE_REV`. The first build needs network access.

```sh
(cd ../../EasyLink-Core && sh prepare.sh && cargo build --locked)
flutter pub get --enforce-lockfile
flutter test --no-pub --dart-define=EASYLINK_TEST_CORE="$(realpath ../../EasyLink-Core/target/debug/libeasylink_core.so)" --dart-define=EASYLINK_TEST_MULTICAST=true
```

Omit the multicast flag if your environment only supports loopback. Without a native library path, the cross-language transfer tests are skipped. Windows device integration, mobile permissions and live media still need platform testing.
