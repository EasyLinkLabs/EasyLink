import 'dart:io';
import 'dart:math';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'strings.dart';

const _files = MethodChannel('io.easylinklabs.easylink/files');
const _finder = MethodChannel('io.easylinklabs.easylink/finder');
const _temporary = '.easylink-part-';
String get _iosLocation => tr('文件 → 浏览 → 我的 iPhone → EasyLink → EasyLink');

Future<Directory> inboxFolder() async {
  final parent = await getApplicationDocumentsDirectory();
  final folder = Directory(p.join(parent.path, 'EasyLink'));
  await folder.create(recursive: true);
  await _requireDirectory(folder);
  return folder;
}

Future<void> _requireDirectory(Directory folder) async {
  if (await FileSystemEntity.type(folder.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FileSystemException('Invalid inbox');
  }
}

// Ignore unfinished transfers, links (including the inbox itself) and subfolders.
Future<List<File>> savedFiles(Directory folder) async {
  await _requireDirectory(folder);
  final files = <File>[];
  await for (final item in folder.list(followLinks: false)) {
    if (item is File && !p.basename(item.path).startsWith(_temporary)) {
      files.add(item);
    }
  }
  return files..sort((a, b) => a.path.compareTo(b.path));
}

// The persisted journal is not a trusted source of paths. Check before touching
// the filesystem, especially before Windows can resolve a remote UNC share.
@visibleForTesting
bool localFilePath(String path, {required bool windows}) {
  final paths = windows ? p.windows : p.posix;
  if (!paths.isAbsolute(path) ||
      paths.normalize(path) != path ||
      path == paths.rootPrefix(path) ||
      RegExp(
        r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
      ).hasMatch(path) ||
      paths.basename(path).startsWith(_temporary)) {
    return false;
  }
  if (!windows) return !path.startsWith('//');
  return RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path) &&
      !path.substring(2).contains(':') &&
      !RegExp(r'[ .](?:[\\/]|$)').hasMatch(path);
}

/// Never fall back to the original name or search by basename. A duplicate may
/// have been saved under a different name, or a later file may now match it.
Future<bool> matchesReceivedFile(
  String path, {
  String? expectedName,
  int? expectedSize,
  Directory? inbox,
}) async {
  if (!localFilePath(path, windows: Platform.isWindows) ||
      (expectedName != null && p.basename(path) != expectedName)) {
    return false;
  }
  final parent = p.dirname(path);
  if (inbox != null && !p.equals(parent, inbox.path)) return false;
  if (await FileSystemEntity.type(parent, followLinks: false) !=
          FileSystemEntityType.directory ||
      await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
    return false;
  }
  return expectedSize == null || await File(path).length() == expectedSize;
}

/// Safe to use in a newly received file notice and in the saved journal.
/// [path] is the final path reported by the receiver, never the offered name.
class ReceivedFileActions extends StatefulWidget {
  const ReceivedFileActions({
    super.key,
    required this.path,
    this.expectedName,
    this.compactSubtitle,
    this.centered = false,
    this.identifier,
    this.expectedSize,
  });

  final String path;
  final bool centered;
  final String? expectedName, compactSubtitle, identifier;
  final int? expectedSize;

  @override
  State<ReceivedFileActions> createState() => _ReceivedFileActionsState();
}

enum _Action { open, preview, share, export, locate, copy, details, remove }

class _ReceivedFileActionsState extends State<ReceivedFileActions> {
  _Action? _pending;

  void _notify(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  bool get _openable =>
      widget.centered &&
      defaultTargetPlatform == TargetPlatform.windows &&
      const {
        '.png',
        '.jpg',
        '.jpeg',
        '.webp',
        '.gif',
        '.mp4',
        '.mp3',
        '.wav',
        '.txt',
        '.pdf',
      }.contains(p.extension(widget.path).toLowerCase());

  Future<void> _perform(_Action action) async {
    if (_pending != null) return;
    final path = widget.path;
    final platform = defaultTargetPlatform;
    final mobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    if (action == _Action.details) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(tr('文件详情')),
          content: SelectableText(
            [
              widget.expectedName!,
              widget.compactSubtitle!,
              if (widget.expectedSize != null) sizeLabel(widget.expectedSize!),
              if (!mobile) p.dirname(path),
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('关闭')),
            ),
          ],
        ),
      );
      return;
    }
    if (action == _Action.remove) {
      if (!mobile) return;
      if (await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(tr('删除应用内文件？')),
                  content: Text(widget.expectedName!),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(tr('取消')),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(tr('删除')),
                    ),
                  ],
                ),
              ) !=
              true ||
          !mounted ||
          path != widget.path) {
        return;
      }
    }
    setState(() => _pending = action);
    try {
      final handle = receivedHandle(path);
      if (mobile && handle != null) {
        await _pendingSaves[handle];
        if (!mounted || path != widget.path) return;
        final ok = await _files.invokeMethod<bool>('receivedAction', {
          'name': p.basename(path),
          'id': handle,
          'action': action.name,
        });
        if (action == _Action.export && ok == true) _notify(tr('文件已另存到所选位置。'));
        return;
      }
      final valid = await matchesReceivedFile(
        path,
        expectedName: widget.expectedName,
        expectedSize: widget.expectedSize,
        inbox: mobile ? await inboxFolder() : null,
      );
      if (!mounted || path != widget.path) return;
      if (!valid) {
        _notify(tr('找不到已收文件，文件可能已移动、更名或被替换。'));
        return;
      }
      final name = p.basename(path);
      if (action == _Action.remove) {
        await File(path).delete();
        _notify(tr('已删除应用内文件，传输记录仍保留。'));
      } else if (action == _Action.copy) {
        await Clipboard.setData(
          ClipboardData(text: mobile ? name : p.dirname(path)),
        );
        _notify(mobile ? tr('已复制文件名。') : tr('已复制文件夹路径。'));
      } else if (mobile && action != _Action.locate) {
        // Both native bridges re-check the basename in the app's inbox.
        // Never forward a path from the journal to an external provider.
        final ok = await _files.invokeMethod<bool>(action.name, name);
        if (action == _Action.export && ok == true) {
          _notify(tr('文件已另存到所选位置。'));
        }
      } else if (action == _Action.open && _openable) {
        if (!await launchUrl(
          Uri.file(path),
          mode: LaunchMode.externalApplication,
        )) {
          _notify(tr('无法打开文件，请在文件夹中查看。'));
        }
      } else if (platform == TargetPlatform.iOS) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(tr('在「文件」中查找')),
            content: SelectableText('$_iosLocation\n\n$name'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('知道了')),
              ),
            ],
          ),
        );
      } else {
        // The sandboxed Mac app can reveal a file in Finder via NSWorkspace.
        // Other desktops only see a directory URI.
        final opened = platform == TargetPlatform.macOS
            ? await _finder.invokeMethod<bool>('reveal', path) == true
            : await launchUrl(
                Uri.directory(p.dirname(path)),
                mode: LaunchMode.externalApplication,
              );
        if (!opened) _notify(tr('无法打开文件夹，请复制路径后在文件管理器中查看。'));
      }
    } on PlatformException catch (error) {
      _notify(switch (error.code) {
        'open' => tr('没有可打开此文件的应用，请试试另存为。'),
        'preview' => tr('系统暂不支持预览这个文件，请另存或分享给其他应用。'),
        'space' => tr('设备剩余空间不足，请清理空间后再试。'),
        'source_invalid' => tr('找不到已收文件，请刷新收件箱或让对方重发。'),
        'picker_unavailable' => tr('无法打开系统保存窗口，请检查系统「文件」应用是否已启用。'),
        'busy' =>
          platform == TargetPlatform.iOS
              ? tr('请先完成当前的文件操作。')
              : tr('请先完成正在进行的另存操作。'),
        'destination' => tr('这个位置无法保存，请选择其他文件夹。'),
        'copy_failed' => tr('保存失败，请检查目标文件夹权限和剩余空间。'),
        _ => _issue(action),
      });
    } on Exception {
      _notify(_issue(action));
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  String _issue(_Action action) => switch (action) {
    _Action.copy => tr('复制失败，请稍后重试。'),
    _Action.details || _Action.remove => tr('操作失败，请重试。'),
    _Action.export => tr('暂时无法另存，请检查存储空间和文件权限。'),
    _Action.open => _openable ? tr('无法打开文件，请在文件夹中查看。') : tr('无法打开文件，请试试另存为。'),
    _Action.preview => tr('暂时无法预览，请试试另存为。'),
    _Action.share => tr('暂时无法分享，请试试另存为。'),
    _Action.locate => tr('无法定位文件，请检查保存位置和访问权限。'),
  };

  Widget _button(_Action action, IconData icon, String text) {
    return TextButton.icon(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: Icon(icon, size: 19),
      label: Text(_pending == action ? tr('正在处理…') : text),
      onPressed: _pending != null ? null : () => _perform(action),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = defaultTargetPlatform;
    if (widget.compactSubtitle != null) {
      final android = platform == TargetPlatform.android,
          ios = platform == TargetPlatform.iOS;
      final mobile = android || ios;
      final actions = <_Action, String>{
        if (mobile) _Action.share: tr('分享'),
        if (mobile) _Action.export: tr('另存为'),
        if (!mobile) _Action.locate: tr('打开所在文件夹'),
        if (!mobile) _Action.copy: tr('复制路径'),
        _Action.details: tr('文件详情'),
        if (mobile && receivedHandle(widget.path) == null)
          _Action.remove: tr('删除'),
      };
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          Icons.south_west,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Semantics(
          container: true,
          child: Text(
            widget.expectedName!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        subtitle: Semantics(
          container: true,
          identifier: widget.identifier,
          child: Text(widget.compactSubtitle!),
        ),
        onTap: _pending != null
            ? null
            : () => _perform(
                android
                    ? _Action.open
                    : ios
                    ? _Action.preview
                    : _Action.locate,
              ),
        trailing: PopupMenuButton<_Action>(
          enabled: _pending == null,
          tooltip: tr('文件操作'),
          icon: Icon(Icons.more_vert, semanticLabel: tr('文件操作')),
          onSelected: _perform,
          itemBuilder: (_) => [
            for (final e in actions.entries)
              PopupMenuItem(value: e.key, child: Text(e.value)),
          ],
        ),
      );
    }
    final actions = Wrap(
      alignment: widget.centered ? WrapAlignment.center : WrapAlignment.start,
      spacing: 4,
      children: [
        if (platform == TargetPlatform.android) ...[
          _button(_Action.open, Icons.open_in_new_rounded, tr('打开')),
          _button(_Action.share, Icons.share_outlined, tr('分享')),
          _button(_Action.export, Icons.save_alt_rounded, tr('另存为')),
        ] else if (platform == TargetPlatform.iOS) ...[
          _button(_Action.preview, Icons.visibility_outlined, tr('预览')),
          _button(_Action.export, Icons.save_alt_rounded, tr('另存为')),
          _button(_Action.share, Icons.ios_share_rounded, tr('分享')),
          _button(_Action.locate, Icons.folder_open_outlined, tr('查看位置')),
          _button(_Action.copy, Icons.copy_outlined, tr('复制文件名')),
        ] else ...[
          if (_openable)
            _button(_Action.open, Icons.open_in_new_rounded, tr('打开')),
          _button(_Action.locate, Icons.folder_open_outlined, tr('打开所在文件夹')),
          _button(_Action.copy, Icons.copy_outlined, tr('复制路径')),
        ],
      ],
    );
    // A batch notice must say which of several files a quick action targets.
    // In history, the title is already visible. Show the folder separately
    // on desktops so users can distinguish identical names in different folders.
    final desktop =
        platform != TargetPlatform.android && platform != TargetPlatform.iOS;
    if (widget.centered || !desktop && widget.expectedName != null) {
      return actions;
    }
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.expectedName == null)
          Text(p.basename(widget.path), style: theme.textTheme.titleSmall)
        else
          SelectableText(
            p.dirname(widget.path),
            textDirection: TextDirection.ltr,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        actions,
      ],
    );
  }
}

Future<void> showInbox(BuildContext context) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => const InboxView()));

class AndroidInbox extends StatelessWidget {
  const AndroidInbox({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => showInbox(context),
    icon: const Icon(Icons.inbox_outlined),
    label: Text(tr('收件箱')),
  );
}

typedef _Saved = ({String name, String path, int size, DateTime modified});

Future<List<_Saved>> _readInbox(String? latestPath) async {
  final folder = await inboxFolder();
  final files = await savedFiles(folder);
  final items = <_Saved>[];
  for (final file in files) {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) continue;
    items.add((
      name: p.basename(file.path),
      path: file.path,
      size: stat.size,
      modified: stat.modified,
    ));
  }
  items.sort((a, b) {
    final byTime = b.modified.compareTo(a.modified);
    if (byTime != 0) return byTime;
    if (a.path != b.path && latestPath != null) {
      if (a.path == latestPath) return -1;
      if (b.path == latestPath) return 1;
    }
    return a.name.compareTo(b.name);
  });
  return items;
}

class InboxView extends StatefulWidget {
  const InboxView({super.key, this.embedded = false, this.latestPath});
  final bool embedded;

  // A completed receive may arrive while the user is already on this tab.
  // This is only a refresh signal and tie-breaker, never an extra file to open.
  final String? latestPath;

  @override
  State<InboxView> createState() => _InboxViewState();
}

class _InboxViewState extends State<InboxView> with WidgetsBindingObserver {
  late Future<List<_Saved>> _files = _readInbox(widget.latestPath);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(InboxView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.latestPath != null &&
        widget.latestPath != oldWidget.latestPath) {
      _files = _readInbox(widget.latestPath);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _files = _readInbox(widget.latestPath);
    });
    try {
      await _files;
    } on Exception {
      // FutureBuilder supplies the retry action.
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: FutureBuilder<List<_Saved>>(
          future: _files,
          builder: (context, snapshot) {
            final items = snapshot.data ?? const <_Saved>[];
            final waiting = snapshot.connectionState == ConnectionState.waiting;
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView.builder(
                primary: false,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                itemCount: items.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return _header(items.length, waiting, snapshot.hasError);
                  }
                  final item = items[index - 1];
                  return ReceivedFileTile(
                    key: ValueKey(item.path),
                    name: item.name,
                    path: item.path,
                    size: item.size,
                    modified: item.modified,
                  );
                },
              ),
            );
          },
        ),
      ),
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: Text(tr('收件箱'))),
      body: SafeArea(child: body),
    );
  }

  Widget _header(int count, bool waiting, bool failed) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(tr('已收文件'), style: theme.textTheme.titleLarge),
                ),
              ),
              IconButton(
                tooltip: tr('刷新收件箱'),
                onPressed: waiting ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          Text(
            defaultTargetPlatform == TargetPlatform.iOS
                ? tr('{0}\n卸载前，请先将重要文件另存到其他位置。', [_iosLocation])
                : tr('文件保存在易连内。卸载前，请先另存重要文件。'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (waiting && count == 0) ...[
            const SizedBox(height: 20),
            LinearProgressIndicator(semanticsLabel: tr('正在读取收件箱')),
          ] else if (count == 0)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 48),
                child: Column(
                  children: [
                    Icon(
                      failed ? Icons.folder_off_outlined : Icons.inbox_outlined,
                      color: theme.colorScheme.primary,
                      size: 42,
                    ),
                    const SizedBox(height: 12),
                    Text(failed ? tr('暂时无法读取收件箱。') : tr('还没有收到文件。')),
                    if (failed)
                      TextButton(onPressed: _refresh, child: Text(tr('重试'))),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shared with the multi-file history detail view.
class ReceivedFileTile extends StatelessWidget {
  const ReceivedFileTile({
    super.key,
    required this.name,
    required this.path,
    this.size,
    this.modified,
    this.incoming = true,
  });

  final String name;
  final String? path;
  final int? size;
  final DateTime? modified;
  final bool incoming;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final details = [
      if (size != null) sizeLabel(size!),
      if (modified != null) _fileTime(modified!),
      if (incoming && path == null) tr('保存位置不可用'),
    ];
    final icon = switch (p.extension(name).toLowerCase()) {
      '.jpg' ||
      '.jpeg' ||
      '.heic' ||
      '.png' ||
      '.gif' ||
      '.webp' => Icons.image_outlined,
      '.mp3' || '.m4a' || '.wav' => Icons.audiotrack_outlined,
      '.mp4' || '.mov' || '.mkv' => Icons.movie_outlined,
      '.pdf' || '.doc' || '.docx' || '.txt' => Icons.article_outlined,
      '.zip' || '.rar' || '.7z' => Icons.folder_zip_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Icon(icon, color: colors.onPrimaryContainer),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(name, style: theme.textTheme.titleMedium),
                      if (details.isNotEmpty)
                        Text(
                          details.join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (incoming && path != null)
              ReceivedFileActions(
                path: path!,
                expectedName: name,
                expectedSize: size,
              )
            else
              const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

String sizeLabel(int bytes) {
  var size = bytes.toDouble();
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var unit = 0;
  while (size >= 1000 && unit < units.length - 1) {
    size /= 1000;
    unit++;
  }
  return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

String _fileTime(DateTime time) {
  String pad(int number) => number.toString().padLeft(2, '0');
  return tr('{0}年{1}月{2}日 {3}:{4}', [
    time.year,
    time.month,
    time.day,
    pad(time.hour),
    pad(time.minute),
  ]);
}

Future<String?> mobileFolder(String method) =>
    _files.invokeMethod<String>(method);

// The path-shaped journal key preserves the basename without trusting arbitrary
// provider URIs or conflating successive transfers of identically named files.
final _pendingSaves = <String, Future<void>>{};
String? receivedHandle(String path) {
  final parts = p.split(path);
  if (parts.length != 4 ||
      parts[0] != '/' ||
      parts[1] != '.easylink-received' ||
      !RegExp(r'^[a-f0-9]{32}$').hasMatch(parts[2])) {
    return null;
  }
  return parts[2];
}

String _newHandle() {
  final random = Random.secure();
  final id = List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return id;
}

class PendingDownload {
  PendingDownload(this.name);
  final String name;
  final String id = _newHandle();
  String get location => '/.easylink-received/$id/$name';
  Future<bool> finish(bool publish) async {
    try {
      return await _files.invokeMethod<bool>('finishDownload', {
            'id': id,
            'publish': publish,
          }) ==
          true;
    } on Exception {
      return false;
    }
  }
}

Future<Map<int, PendingDownload>> prepareDownloads(
  List<({String name, int size})> files,
  List<Map<String, int>?> handles,
) async {
  if (files.length > 8) return {};
  final entries = files.map((f) => PendingDownload(f.name)).toList();
  try {
    final data = await _files.invokeListMethod<dynamic>('prepareDownloads', [
      for (final (i, f) in files.indexed)
        {'name': f.name, 'size': f.size, 'id': entries[i].id},
    ]);
    if (data == null) return {};
    for (final row in data) {
      handles.add(row == null ? null : Map<String, int>.from(row as Map));
    }
    return {
      for (final (i, h) in handles.indexed)
        if (h != null) i: entries[i],
    };
  } catch (_) {
    handles.clear();
    for (final entry in entries) {
      unawaited(entry.finish(false));
    }
    return {};
  }
}

Future<void> waitForSave(String path) async {
  await _pendingSaves[receivedHandle(path)];
}

String stageReceived(String path, {required VoidCallback onFailure}) {
  final id = _newHandle();
  final name = p.basename(path);
  _pendingSaves[id] = () async {
    try {
      if (await _files.invokeMethod<bool>('copyToFolder', {
            'name': name,
            'id': id,
          }) !=
          true) {
        onFailure();
      }
    } catch (_) {
      onFailure();
    } finally {
      _pendingSaves.remove(id);
    }
  }();
  return '/.easylink-received/$id/$name';
}
