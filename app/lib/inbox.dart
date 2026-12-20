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

  Future<void> _showInbox() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final files = await savedFiles(await inboxFolder());
      if (!mounted) return;
      if (files.isEmpty) {
        _notify('还没有收到文件。');
        return;
      }
      final choice = await showModalBottomSheet<({String name, String action})>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (context) => SafeArea(
          child: Column(
            children: [
              Text('已收文件', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  itemCount: files.length,
                  itemBuilder: (context, index) {
                    final path = files[index].path;
                    void choose(String action) => Navigator.pop(context, (
                      name: p.basename(path),
                      action: action,
                    ));
                    return ListTile(
                      title: Text(
                        p.basename(path),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Wrap(
                        children: [
                          TextButton.icon(
                            icon: const Icon(Icons.open_in_new),
                            label: const Text('打开'),
                            onPressed: () => choose('open'),
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.save_alt),
                            label: const Text('另存为'),
                            onPressed: () => choose('export'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
      if (choice == null || !mounted) return;
      final saved = await const MethodChannel(
        'io.easylinklabs.easylink/files',
      ).invokeMethod<bool>(choice.action, choice.name);
      if (mounted && choice.action == 'export' && saved == true) {
        _notify('文件已另存到所选位置。');
      }
    } on PlatformException catch (error) {
      if (mounted) {
        _notify(switch (error.code) {
          'open' => '没有可打开此文件的应用，请试试另存为。',
          'source_invalid' => '找不到已收文件，请重新打开收件箱或让对方重发。',
          'picker_unavailable' => '无法打开系统保存窗口，请检查系统「文件」应用是否已启用。',
          'busy' => '请先完成正在进行的另存操作。',
          'destination' => '这个位置无法保存，请选择其他文件夹。',
          'copy_failed' => '保存失败，请检查目标文件夹权限和剩余空间。',
          _ => '暂时无法另存，请检查存储空间和文件权限。',
        });
      }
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
    onPressed: _busy ? null : _showInbox,
    icon: const Icon(Icons.inbox_outlined),
    label: Text(_busy ? '正在处理…' : '收件箱'),
  );
}
