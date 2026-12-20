import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() => runApp(EasyLinkApp(pickFiles: () => openFiles()));

typedef FilePicker = Future<List<XFile>> Function();

class EasyLinkApp extends StatelessWidget {
  const EasyLinkApp({super.key, required this.pickFiles});
  final FilePicker pickFiles;

  ThemeData _theme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff086557),
      brightness: brightness,
    );
    return ThemeData(colorScheme: colors, useMaterial3: true);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EasyLink',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: FilePage(pickFiles: pickFiles),
    );
  }
}

String sizeLabel(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var unit = 0;
  double size = bytes.toDouble();
  while (size >= 1000 && unit < units.length - 1) {
    size /= 1000;
    unit++;
  }
  return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

class FilePage extends StatefulWidget {
  const FilePage({super.key, required this.pickFiles});
  final FilePicker pickFiles;

  @override
  State<FilePage> createState() => _FilePageState();
}

class _FilePageState extends State<FilePage> {
  final _files = <String, ({XFile file, int bytes})>{};
  bool _busy = false;

  Future<void> _pick() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final selected = await widget.pickFiles();
      var failed = 0;
      for (final file in selected) {
        if (!mounted) return;
        try {
          // Only read metadata. Keep the platform's file handle for later use.
          final bytes = await file.length();
          if (!mounted) return;
          _files[file.path] = (file: file, bytes: bytes);
        } on Exception {
          failed++;
        }
      }
      if (mounted && failed > 0) {
        _notify('有 $failed 个文件无法读取，请重新选择。');
      }
    } on Exception {
      if (mounted) _notify('无法打开文件选择器，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final files = _files.values.toList();
    final total = files.fold(0, (sum, item) => sum + item.bytes);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: files.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'EasyLink',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '易连 · 开发预览',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colors.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Container(
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(28),
                        ),
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.folder_copy_rounded,
                              color: colors.onPrimaryContainer,
                              size: 36,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '准备发送',
                              style: theme.textTheme.headlineMedium?.copyWith(
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '可多选照片和文档。当前仅在本机整理清单，暂不发送文件。',
                              style: TextStyle(
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              onPressed: _busy ? null : _pick,
                              icon: const Icon(Icons.add_rounded),
                              label: Text(
                                _busy
                                    ? '正在读取…'
                                    : files.isEmpty
                                    ? '选择文件'
                                    : '继续添加',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                  );
                }
                if (index == 1) {
                  if (files.isEmpty) {
                    return const Text('尚未选择文件', textAlign: TextAlign.center);
                  }
                  return Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          '已选 ${files.length} 个文件 · ${sizeLabel(total)}',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => setState(_files.clear),
                        child: const Text('清空列表'),
                      ),
                    ],
                  );
                }
                final item = files[index - 2];
                return Card.filled(
                  margin: const EdgeInsets.only(top: 8),
                  child: ListTile(
                    leading: Icon(
                      Icons.insert_drive_file_outlined,
                      color: colors.primary,
                    ),
                    title: Text(
                      item.file.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(sizeLabel(item.bytes)),
                    trailing: IconButton(
                      tooltip: '移除 ${item.file.name}',
                      onPressed: _busy
                          ? null
                          : () => setState(() => _files.remove(item.file.path)),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
