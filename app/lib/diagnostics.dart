import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'inbox.dart';
import 'strings.dart';
import 'update_service.dart';

enum Signal {
  start,
  detached,
  flutterError,
  asyncError,
  androidExit,
  discovery,
  send,
  listen,
  offer,
  hashing,
  transferring,
  receiving,
  complete,
  failure,
  timeout,
  checksum,
  space,
  rtc,
  camera,
  microphone,
  audioRtp,
  audioOutput,
  mediaStopped,
  backgroundDenied,
}

// Only fixed event identifiers and numeric counters can cross the logging boundary.
class Journal {
  Journal(this.root, {this.dailyLimit = 1024 * 1024});
  final Directory root;
  final int dailyLimit;
  Future<void> _tail = Future.value();
  Future<T> serial<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<List<File>> files(DateTime now) async {
    await root.create(recursive: true);
    final first = now
        .toUtc()
        .subtract(const Duration(days: 6))
        .toIso8601String()
        .substring(0, 10);
    final result = <File>[];
    await for (final f in root.list(followLinks: false)) {
      final name = f.uri.pathSegments.last;
      if (f is! File || !RegExp(r'^\d{4}-\d\d-\d\d\.log$').hasMatch(name)) {
        continue;
      }
      if (name.compareTo(first) < 0 ||
          name.compareTo(now.toUtc().toIso8601String()) > 0 ||
          await f.length() > dailyLimit) {
        await f.delete();
      } else {
        result.add(f);
      }
    }
    return result..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<void> write(Signal event, List<int?> counters, {DateTime? at}) =>
      serial(() async {
        final now = (at ?? DateTime.now()).toUtc();
        final stamp = now.toIso8601String();
        final file = File('${root.path}/${stamp.substring(0, 10)}.log');
        final line = '${jsonEncode([stamp, event.name, ...counters])}\n';
        if (!await file.exists() ||
            await file.length() + line.length > dailyLimit) {
          await files(now);
          if (await file.exists()) await file.delete();
        }
        if (line.length <= dailyLimit) {
          await file.writeAsString(line, mode: FileMode.append, flush: true);
        }
      });
  Future<String> report() => serial(() async {
    final buffer = StringBuffer(
      'EasyLink $currentVersion · ${Platform.operatingSystem}\nUTC / event / counters\n',
    );
    for (final f in await files(DateTime.now())) {
      buffer.write(await f.readAsString());
    }
    return buffer.toString();
  });
  Future<void> clear() => serial(() async {
    for (final f in await files(DateTime.now())) {
      await f.delete();
    }
  });
}

Journal? journal;
int? exitReason;
final _last = <Signal, DateTime>{};
void record(Signal event, [List<int?> counters = const [], int seconds = 0]) {
  if (journal == null) return;
  final now = DateTime.now();
  if (seconds > 0 &&
      now.difference(_last[event] ?? DateTime(2000)).inSeconds < seconds) {
    return;
  }
  _last[event] = now;
  unawaited(journal!.write(event, counters).catchError((Object _) {}));
}

Future<void> initDiagnostics() async {
  try {
    final dir = await getApplicationSupportDirectory();
    journal = Journal(Directory('${dir.path}/diagnostics'));
    record(Signal.start, [
      ...currentVersion.split('.').map(int.parse),
      ...RegExp(r'\d+')
          .allMatches(Platform.operatingSystemVersion)
          .take(3)
          .map((m) => int.tryParse(m[0]!)),
    ]);
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      record(Signal.flutterError, [], 1);
      previous?.call(details);
    };
    final dispatcher = PlatformDispatcher.instance;
    final old = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      record(Signal.asyncError, [], 1);
      return old?.call(error, stack) ?? false;
    };
    AppLifecycleListener(onDetach: () => record(Signal.detached));
    if (Platform.isAndroid) {
      exitReason = await const MethodChannel(
        'io.easylinklabs.easylink/settings',
      ).invokeMethod<int>('lastExit');
      if (exitReason != null) record(Signal.androidExit, [exitReason]);
    }
  } on Exception {
    /* Diagnostics must not block launch. */
  }
}

Future<void> exportReport(String report) async {
  final name =
      'EasyLink-diagnostics-${DateTime.now().millisecondsSinceEpoch}.txt';
  if (Platform.isAndroid || Platform.isIOS) {
    final f = File('${(await inboxFolder()).path}/$name');
    await f.create(exclusive: true);
    try {
      await f.writeAsString(report, flush: true);
      await const MethodChannel(
        'io.easylinklabs.easylink/files',
      ).invokeMethod<bool>('export', name);
    } finally {
      await f.delete();
    }
  } else {
    final target = await getSaveLocation(suggestedName: name);
    if (target != null) await File(target.path).writeAsString(report);
  }
}

class DiagnosticsTile extends StatelessWidget {
  const DiagnosticsTile({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.health_and_safety_outlined),
    title: Text(tr('诊断与反馈')),
    onTap: () async {
      final log = journal;
      if (log == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('诊断日志不可用'))));
        return;
      }
      try {
        final report = await log.report();
        if (!context.mounted) return;
        final action = await showDialog<int>(
          context: context,
          builder: (c) => AlertDialog(
            scrollable: true,
            title: Text(tr('诊断与反馈')),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('仅保存在本机，最多 7 天。导出包含版本、时间、错误类别和性能数据，不含文件名、设备名和地址。')),
                Text(
                  tr('上次进程退出 · {0}', [
                    switch (exitReason) {
                      3 => tr('系统内存不足'),
                      4 || 5 => tr('应用崩溃'),
                      6 => tr('应用无响应'),
                      10 => tr('用户请求停止'),
                      _ => tr('原因未知'),
                    },
                  ]),
                ),
                SelectableText(report.split('\n').reversed.take(7).join('\n')),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, 0),
                child: Text(tr('关闭')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(c, 1),
                child: Text(tr('清空日志')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, 2),
                child: Text(tr('导出诊断日志')),
              ),
            ],
          ),
        );
        if (action == 1) await log.clear();
        if (action == 2) await exportReport(report);
      } on Exception {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tr('诊断日志不可用'))));
        }
      }
    },
  );
}
