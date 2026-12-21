# EasyLink client

English · [简体中文](README.zh-CN.md)

The Flutter app shares a Rust transfer library across desktop and mobile. For installation and meeting setup, see the [user guide](../README.md).

## Development

Use Flutter 3.41.9 with Dart 3.11.5. Follow the [native build instructions](../NATIVE.md) to prepare platform libraries. Run the following from this directory.

```sh
flutter pub get
flutter analyze
flutter test
flutter run --debug
```

## Localization

[AppLanguage](lib/language.dart) reads the saved language preference on startup and otherwise follows the system. Wrap interface messages with `tr()` and add matching translations to [english.dart](lib/english.dart). Use numbered placeholders for dynamic values. Keep filenames, user input and protocol values outside translated templates. Run `flutter test test/language_test.dart` to check placeholders and the language selector on a narrow phone.

## Linux integration tests

Clone [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) alongside this repository. The first build needs network access.

```sh
(cd ../../EasyLink-Core && sh prepare.sh && cargo build --locked)
flutter pub get
flutter test --dart-define=EASYLINK_TEST_CORE="$(realpath ../../EasyLink-Core/target/debug/libeasylink_core.so)" --dart-define=EASYLINK_TEST_MULTICAST=true
```

Omit the multicast flag if your environment only supports loopback. Without a native library path, the cross-language transfer tests are skipped. Windows device integration, mobile permissions and live media still need platform testing.
