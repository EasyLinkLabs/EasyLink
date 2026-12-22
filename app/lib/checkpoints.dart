import 'dart:io';
import 'package:flutter/material.dart';
import 'strings.dart';
import 'transfer.dart';

Future<(int, int)> inspectParts(
  Directory root, {
  bool clear = false,
  String? only,
  Map<String, FileStat>? entries,
}) async {
  var count = 0, bytes = 0;
  final pattern = RegExp(r'^[a-f0-9]{64}\.(part|map)$');
  if (!await root.exists()) return (0, 0);
  final cutoff = DateTime.now().subtract(const Duration(hours: 24));
  await for (final entry in root.list(followLinks: false)) {
    if (entry is! File || !pattern.hasMatch(entry.uri.pathSegments.last)) {
      continue;
    }
    final info = await entry.stat();
    if (info.type != FileSystemEntityType.file) continue;
    if (!Transfer.receivingParts &&
        ((clear &&
                (only == null ||
                    entry.uri.pathSegments.last.split('.').first == only)) ||
            info.modified.isBefore(cutoff))) {
      await entry.delete();
    } else if (entry.path.endsWith('.part')) {
      entries?[entry.uri.pathSegments.last.split('.').first] = info;
      count++;
      bytes += info.size;
    }
  }
  return (count, bytes);
}

class CheckpointsTile extends StatefulWidget {
  const CheckpointsTile({super.key});
  @override
  State<CheckpointsTile> createState() => _CheckpointsTileState();
}

class _CheckpointsTileState extends State<CheckpointsTile> {
  int count = 0, bytes = 0;
  Map<String, FileStat> parts = {};
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh({bool clear = false, String? only}) async {
    final root = Transfer.resumeRoot;
    if (root == null) return;
    try {
      final entries = <String, FileStat>{};
      final result = await inspectParts(
        Directory(root),
        clear: clear,
        only: only,
        entries: entries,
      );
      if (mounted) {
        setState(() {
          parts = entries;
          count = result.$1;
          bytes = result.$2;
        });
      }
    } on FileSystemException {
      if (mounted && clear) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('清理失败，请稍后重试'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    return ExpansionTile(
      children: [
        for (final part in parts.entries)
          ListTile(
            title: Text(sizeLabel(part.value.size)),
            subtitle: Text(
              part.value.modified.toLocal().toString().split('.').first,
            ),
            trailing: IconButton(
              tooltip: tr('删除续传缓存'),
              icon: const Icon(Icons.delete_outline),
              onPressed: Transfer.receivingParts
                  ? null
                  : () => remove(part.key),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: Transfer.receivingParts ? null : () => remove(null),
            child: Text(tr('清空续传缓存')),
          ),
        ),
      ],
      leading: const Icon(Icons.pause_circle_outline),
      title: Text(tr('未完成接收 · {0} 个文件 · {1}', [count, sizeLabel(bytes)])),
      subtitle: Text(tr('等待重连。请用原设备重新选择原文件发送，再确认接收。缓存 24 小时后过期。')),
    );
  }

  Future<void> remove(String? key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('删除续传缓存？')),
        content: Text(tr('未完成的文件将需要重新传输。已保存的文件不受影响。')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('取消'))),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('删除续传缓存')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await refresh(clear: true, only: key);
  }
}
