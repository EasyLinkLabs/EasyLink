import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<Directory> inboxFolder() async {
  final parent = await getApplicationDocumentsDirectory();
  return Directory(p.join(parent.path, 'EasyLink')).create(recursive: true);
}

// Ignore unfinished Rust transfers. Follow neither links nor subdirectories.
Future<List<File>> savedFiles(Directory folder) async {
  final files = <File>[];
  await for (final item in folder.list(followLinks: false)) {
    if (item is File && !p.basename(item.path).startsWith('.easylink-part-')) {
      files.add(item);
    }
  }
  return files..sort((a, b) => a.path.compareTo(b.path));
}

class AndroidInbox extends StatefulWidget {
  const AndroidInbox({super.key});

  @override
  State<AndroidInbox> createState() => _AndroidInboxState();
}

class _AndroidInboxState extends State<AndroidInbox> {
  bool _busy = false;

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final files = await savedFiles(await inboxFolder());
      if (!mounted) return;
      if (files.isEmpty) {
        _notify('还没有收到文件。');
        return;
      }
      final path = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (context) => SafeArea(
          child: Column(
            children: [
              Text('选择要另存的文件', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  itemCount: files.length,
                  itemBuilder: (context, index) => ListTile(
                    title: Text(p.basename(files[index].path)),
                    trailing: const Icon(Icons.save_alt),
                    onTap: () => Navigator.pop(context, files[index].path),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (path == null || !mounted) return;
      final saved = await const MethodChannel(
        'io.easylinklabs.easylink/files',
      ).invokeMethod<bool>('export', path);
      if (mounted && saved == true) _notify('文件已另存到所选位置。');
    } on Exception {
      if (mounted) _notify('暂时无法另存，请检查存储空间和文件权限。');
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
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: _busy ? null : _save,
    icon: const Icon(Icons.save_alt_rounded),
    label: Text(_busy ? '正在处理…' : '另存已收文件'),
  );
}
