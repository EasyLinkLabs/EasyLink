import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show OptionalMethodChannel;
import 'package:path_provider/path_provider.dart';

import 'strings.dart';

class AppLanguage extends ValueNotifier<String> with WidgetsBindingObserver {
  AppLanguage() : super('system');
  static final instance = AppLanguage();
  static const choices = ['system', 'zh', 'en'];
  static const _tray = OptionalMethodChannel('io.easylinklabs.easylink/tray');
  Locale get locale =>
      useEnglish ? const Locale('en') : const Locale('zh', 'CN');

  Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/language.txt');

  Future<void> initialize() async {
    WidgetsBinding.instance.addObserver(this);
    try {
      final preference = await (await _file()).readAsString();
      if (choices.contains(preference)) value = preference;
    } catch (_) {
      // First launch or unavailable storage.
    }
    _resolve(value);
  }

  void _resolve(String choice) {
    final system =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    useEnglish = (choice == 'system' ? system : choice) != 'zh';
    if (Platform.isWindows) {
      unawaited(_tray.invokeMethod<void>('setEnglish', useEnglish));
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (value == 'system') {
      _resolve(value);
      notifyListeners();
    }
  }

  void apply(String choice) {
    _resolve(choice);
    value = choice;
  }

  Future<bool> select(String choice) async {
    if (!choices.contains(choice)) return false;
    apply(choice);
    try {
      await (await _file()).writeAsString(choice, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }
}

class LanguagePicker extends StatelessWidget {
  const LanguagePicker({super.key});
  @override
  Widget build(BuildContext context) {
    final language = AppLanguage.instance;
    return ValueListenableBuilder<String>(
      valueListenable: language,
      builder: (context, choice, _) => DropdownButtonFormField<String>(
        key: ValueKey(choice),
        isExpanded: true,
        initialValue: choice,
        decoration: InputDecoration(
          labelText: '${tr("语言")} / ${useEnglish ? "语言" : "Language"}',
          prefixIcon: const Icon(Icons.language),
        ),
        items: [
          DropdownMenuItem(value: 'system', child: Text(tr('跟随系统'))),
          const DropdownMenuItem(value: 'zh', child: Text('简体中文')),
          const DropdownMenuItem(value: 'en', child: Text('English')),
        ],
        onChanged: (next) async {
          if (next == null) return;
          if (!await language.select(next) && context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(tr('无法保存语言设置'))));
          }
        },
      ),
    );
  }
}
