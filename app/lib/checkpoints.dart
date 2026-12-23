import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'diagnostics.dart';
import 'update_service.dart' show UpdateTarget;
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
  final cutoff = DateTime.now().subtract(
    Duration(hours: Transfer.retentionHours),
  );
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
    if (count == 0) {
      return ListTile(
        leading: const Icon(Icons.pause_circle_outline),
        title: Text(tr('未完成接收')),
        trailing: Text(sizeLabel(0)),
      );
    }
    return ExpansionTile(
      leading: const Icon(Icons.pause_circle_outline),
      title: Text(tr('未完成接收 · {0} 个文件 · {1}', [count, sizeLabel(bytes)])),
      subtitle: Text(tr('请用原设备重新发送同一文件。')),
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

const _hours = [1, 6, 24, 72, 168];
File get _preference =>
    File('${Directory(Transfer.resumeRoot!).parent.path}/resume-hours');
Future<void> loadRetention() async {
  if (Transfer.resumeRoot == null || !await _preference.exists()) return;
  final n = int.tryParse(await _preference.readAsString());
  if (n != null && _hours.contains(n)) Transfer.retentionHours = n;
}

Future<int> cleanStaleUpdates({bool clear = true}) async {
  if (!Platform.isWindows && !Platform.isAndroid) return 0;
  var size = 0;
  try {
    final root = Platform.isWindows
        ? await getApplicationSupportDirectory()
        : await getTemporaryDirectory();
    final staged = Directory('${root.path}/verified-updates');
    if (!await staged.exists()) return 0;
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    await for (final dir in staged.list(followLinks: false)) {
      if (dir is! Directory ||
          !dir.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('el-update-') ||
          !(await dir.stat()).modified.isBefore(cutoff)) {
        continue;
      }
      final f = File('${dir.path}/${UpdateTarget.local!.fileName}');
      if (await FileSystemEntity.type(f.path, followLinks: false) !=
          FileSystemEntityType.file) {
        continue;
      }
      if (clear) {
        await f.delete();
      } else {
        size += await f.length();
      }
    }
  } on FileSystemException {
    if (!clear) rethrow;
  }
  return size;
}

class StorageTools extends StatefulWidget {
  const StorageTools({super.key});
  @override
  State<StorageTools> createState() => _StorageState();
}

class _StorageState extends State<StorageTools> {
  int logs = 0, updates = 0, shares = 0;
  bool busy = false;
  static const channel = MethodChannel('io.easylinklabs.easylink/share');
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh([String? action, int? hours]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (hours != null) {
        await _preference.writeAsString('$hours', flush: true);
        Transfer.retentionHours = hours;
      }
      final log = journal;
      if (action == 'logs') await log?.clear();
      var bytes = 0;
      if (log != null) {
        for (final file in await log.files(DateTime.now())) {
          if (await file.exists()) bytes += await file.length();
        }
      }
      logs = bytes;
      if (action == 'updates') await cleanStaleUpdates();
      updates = await cleanStaleUpdates(clear: false);
      if (Platform.isAndroid) {
        shares =
            await channel.invokeMethod<int>('staleBytes', action == 'shares') ??
            0;
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('清理失败，请稍后重试'))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget item(String label, IconData icon, int bytes, String action) =>
      ListTile(
        leading: Icon(icon),
        title: Text(label),
        subtitle: Text(sizeLabel(bytes)),
        trailing: IconButton(
          tooltip: tr('清理'),
          icon: const Icon(Icons.delete_outline),
          onPressed: busy || bytes == 0 ? null : () => refresh(action),
        ),
      );
  @override
  Widget build(BuildContext context) => Column(
    children: [
      ListTile(
        leading: const Icon(Icons.schedule),
        title: Text(tr('续传缓存保留时间')),
        trailing: DropdownButton<int>(
          value: Transfer.retentionHours,
          items: [
            for (final n in _hours)
              DropdownMenuItem(value: n, child: Text(tr('{0} 小时', [n]))),
          ],
          onChanged:
              busy || Transfer.resumeRoot == null || Transfer.receivingParts
              ? null
              : (n) => refresh(null, n),
        ),
      ),
      CheckpointsTile(key: ValueKey(Transfer.retentionHours)),
      if (Platform.isAndroid)
        item(tr('发送临时文件'), Icons.outbox_outlined, shares, 'shares'),
      if (Platform.isAndroid || Platform.isWindows)
        item(tr('过期安装包'), Icons.system_update, updates, 'updates'),
      item(tr('诊断日志'), Icons.description_outlined, logs, 'logs'),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          tr('仅清理闲置缓存和日志，保留原文件及已接收文件。'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  );
}
