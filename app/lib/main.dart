import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'inbox.dart';
import 'media.dart';
import 'pairing.dart';
import 'shared_files.dart';
import 'transfer.dart';

export 'transfer.dart' show sizeLabel;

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

class FilePage extends StatefulWidget {
  const FilePage({super.key, required this.pickFiles});
  final FilePicker pickFiles;

  @override
  State<FilePage> createState() => _FilePageState();
}

class _FilePageState extends State<FilePage> {
  final _files = <String, ({XFile file, int bytes})>{};

  final _share = SharedFiles();
  final _bookmarks = <String, Uint8List>{};
  final _transfer = Transfer();
  late final _receiver = Transfer(deviceName: _transfer.alias);
  bool _busy = false;
  bool _hover = false;
  bool _confirming = false;
  bool get _desktop => Platform.isWindows || Platform.isMacOS;

  Future<void> _pick() async {
    if (_locked) return;
    setState(() => _busy = true);
    try {
      final selected = await widget.pickFiles();
      if (mounted) await _addFiles(selected);
    } on Exception {
      if (mounted) _notify('无法打开文件选择器，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(List<XFile> items) async {
    if (!mounted || _locked || ModalRoute.of(context)?.isCurrent != true) {
      _share.release(items.map((f) => f.path));
      if (mounted) _notify('请先结束当前操作，再重新添加文件。');
      return;
    }
    setState(() {
      _busy = true;
      _hover = false;
    });
    try {
      await _addFiles(items);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addFiles(List<XFile> selected) async {
    if (selected.isEmpty) return;
    final start = _files.isEmpty;
    var failed = 0;
    for (final file in selected) {
      if (!mounted) return;
      if (_files.containsKey(file.path)) continue;
      if (file is DropItemDirectory ||
          file.path.isEmpty ||
          _files.length >= 512) {
        _share.release([file.path]);
        failed++;
        continue;
      }
      final bookmark = Platform.isMacOS && file is DropItem
          ? file.extraAppleBookmark
          : null;
      try {
        if (bookmark != null &&
            await DesktopDrop.instance.startAccessingSecurityScopedResource(
              bookmark: bookmark,
            )) {
          _bookmarks[file.path] = bookmark;
        }
        final bytes = await file.length();
        if (!mounted) {
          _release([file.path]);
          return;
        }
        _files[file.path] = (file: file, bytes: bytes);
      } on Exception {
        _release([file.path]);
        failed++;
      }
    }
    if (!mounted) return;
    _transfer.selectionChanged();
    if (failed > 0) _notify('有 $failed 项未加入。请选择可读取的普通文件，每次最多 512 个。');
    if (start &&
        _files.isNotEmpty &&
        _transfer.available &&
        _transfer.peers.isEmpty) {
      unawaited(_transfer.scan());
    }
  }

  void _release(List<String> paths) {
    _share.release(paths);
    for (final path in paths) {
      final bookmark = _bookmarks.remove(path);
      if (bookmark != null) {
        unawaited(
          DesktopDrop.instance
              .stopAccessingSecurityScopedResource(bookmark: bookmark)
              .catchError((Object _) => false),
        );
      }
    }
  }

  void _remove(List<String> paths) {
    _release(paths);
    setState(() {
      for (final path in paths) {
        _files.remove(path);
      }
      _transfer.selectionChanged();
    });
  }

  final _scroll = ScrollController();
  Offer? _lastOffer;
  bool _accepting = false;
  bool _preview = false;

  @override
  void initState() {
    super.initState();
    _transfer.addListener(_changed);
    _receiver.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _share.start(onFiles: _import, onError: _notify);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _transfer.removeListener(_changed);
    _transfer.dispose();
    _receiver.removeListener(_changed);
    _receiver.dispose();
    _release(_files.keys.toList());
    _share.dispose();
    super.dispose();
  }

  void _changed() {
    final offer = _receiver.offer;
    if (offer != null && offer != _lastOffer && _scroll.hasClients) {
      // Keep the decision visible even from the bottom of a narrow screen.
      _scroll.jumpTo(0);
    }
    _lastOffer = offer;
    setState(() {});
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  bool get _locked => _busy || _confirming || _transfer.sending;
  int get _total => _files.values.fold(0, (sum, item) => sum + item.bytes);

  Future<void> _confirm(
    Peer peer, {
    DateTime? expiresAt,
    List<XFile>? retry,
  }) async {
    if (_locked || _files.isEmpty) return;
    if (_transfer.scanning) _transfer.stop();
    final files = retry ?? _files.values.map((item) => item.file).toList();
    final size = files.fold<int>(0, (sum, f) => sum + _files[f.path]!.bytes);
    setState(() => _confirming = true);
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('确认发送'),
        content: SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(peer.alias, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 10),
              if (expiresAt == null) ...[
                const Text('与对方屏幕上的收件核对码比一比。四组都相同再发送。'),
                ReceiverCheck(peer.fingerprint),
              ] else ...[
                const Text('已核验二维码和设备指纹。请确认下方文件和收件设备。'),
                _Fingerprint(peer.fingerprint),
              ],
              const Divider(height: 24),
              if (retry != null)
                const Text('仅重传未获确认的文件。断网时对方可能已收到，请先核对，以免生成副本。'),
              Text('准备发送 ${files.length} 个文件 · ${sizeLabel(size)}'),
              for (final file in files) Text(file.name),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('发送'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (approved != true || _locked) return;
    if (expiresAt != null && !DateTime.now().isBefore(expiresAt)) {
      _notify('收件码已过期，请重新扫码。');
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await _transfer.send(peer, files, expiresAt: expiresAt);
  }

  Future<void> _scanCode() async {
    if (_locked || _files.isEmpty) return;
    if (_transfer.scanning) _transfer.stop();
    final match = await scanReceiveCode(context);
    if (mounted && match != null) {
      await _confirm(match.peer, expiresAt: match.expiresAt);
    }
  }

  Future<void> _invitePhone([SendBatch? retry]) async {
    if (_locked || _files.isEmpty) return;
    if (_transfer.scanning) _transfer.stop();
    final match = await invitePhone(context, _transfer.alias);
    if (!mounted || match == null) return;
    if (retry != null && match.peer.fingerprint != retry.peer.fingerprint) {
      _notify('接收设备已改变。请重新选择文件并核对设备。');
      return;
    }
    await _confirm(
      match.peer,
      expiresAt: match.expiresAt,
      retry: retry?.outstanding,
    );
  }

  Future<void> _scanDesktop() async {
    final name = await scanDesktopInvite(context, _receiver);
    if (!mounted || name == null || _receiver.offer != null) return;
    _notify('已连接 $name。请在电脑上确认发送，随后在这里核对文件。');
  }

  Future<void> _openFolder(String directory) async {
    try {
      if (await launchUrl(
        Uri.directory(directory),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } on Exception {
      // The selectable path remains available on systems without a handler.
    }
    if (mounted) _notify('无法打开文件夹，请复制保存位置后在文件管理器中打开。');
  }

  Future<void> _accept(Offer offer) async {
    if (_accepting || offer != _receiver.offer) return;
    setState(() => _accepting = true);
    try {
      await _receiver.accept();
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_preview) {
      return MediaPreviewPage(
        alias: _transfer.alias,
        phone: Platform.isAndroid,
        files: _fileView(context),
        hasRequest: _receiver.offer != null,
        onClose: () => setState(() => _preview = false),
      );
    }
    return _fileView(context);
  }

  Widget _fileView(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final offer = _receiver.offer;

    return Scaffold(
      backgroundColor: colors.surfaceContainerLow,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1032),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 760;
                return ListView(
                  controller: _scroll,
                  padding: EdgeInsets.all(wide ? 28 : 16),
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Image.asset(
                              'assets/brand/easylink.png',
                              width: 42,
                              height: 42,
                              excludeFromSemantics: true,
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'EasyLink',
                                  style: theme.textTheme.headlineSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: -1,
                                      ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (supportsMediaPreview && !_preview)
                          OutlinedButton.icon(
                            onPressed:
                                _busy ||
                                    _confirming ||
                                    _accepting ||
                                    offer != null
                                ? null
                                : () => setState(() => _preview = true),
                            icon: const Icon(Icons.videocam_outlined),
                            label: const Text('音视频预览'),
                          )
                        else
                          Text(
                            '易连 · 文件互传',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colors.primary,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '本机 · ${_transfer.alias}　仅在可信局域网内使用',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (offer != null) _incoming(offer),
                    if (_receiver.status != null && offer == null)
                      _status(_receiver),
                    if (_transfer.status != null) _status(_transfer),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _receive(),
                                if (_transfer.available) _devices(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 18),
                          Expanded(flex: 6, child: _dropArea()),
                        ],
                      )
                    else ...[
                      if (_transfer.available) _receive(),
                      _dropArea(),
                      if (_transfer.available) _devices() else _receive(),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _status(Transfer tx) {
    final progress = tx.progress;
    final batch = tx.retryBatch;
    final dir = tx.savedDirectory;
    final active = tx.downloading || tx.sending;
    return _Panel(
      tint: Theme.of(context).colorScheme.secondaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(liveRegion: true, child: SelectableText(tx.status!)),
          if (progress != null) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: progress.fraction,
              semanticsLabel: progress.label,
            ),
            const SizedBox(height: 8),
            Text(
              '${sizeLabel(progress.bytes)} / ${sizeLabel(progress.total)} · 已完成 ${tx.completedFiles}/${progress.count} 个',
            ),
          ],
          Wrap(
            spacing: 8,
            children: [
              if (active)
                TextButton.icon(
                  onPressed: tx.cancelling ? null : tx.cancelTransfer,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(tx.sending ? '取消发送' : '取消接收'),
                ),
              if (batch != null && batch.expiresAt == null && !tx.scanning)
                TextButton.icon(
                  onPressed: _locked
                      ? null
                      : () => _confirm(batch.peer, retry: batch.outstanding),
                  icon: const Icon(Icons.refresh),
                  label: Text('重传未确认的 ${batch.outstanding.length} 个文件'),
                ),
              if (!_preview &&
                  batch != null &&
                  batch.expiresAt != null &&
                  !tx.scanning)
                TextButton.icon(
                  onPressed: _locked
                      ? null
                      : () => _desktop
                            ? _invitePhone(batch)
                            : _retryWithCode(batch),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(_desktop ? '让手机重新扫码，重传未确认文件' : '重新扫码并重传未确认文件'),
                ),
              if (_desktop && dir != null && !active)
                TextButton.icon(
                  onPressed: () => _openFolder(dir),
                  icon: const Icon(Icons.folder_open_outlined),
                  label: const Text('打开所在文件夹'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _retryWithCode(SendBatch batch) async {
    final match = await scanReceiveCode(context);
    if (!mounted || match == null) return;
    if (match.peer.fingerprint != batch.peer.fingerprint) {
      _notify('设备指纹已改变。请重新核对设备并选择要发送的文件。');
      return;
    }
    await _confirm(
      match.peer,
      expiresAt: match.expiresAt,
      retry: batch.outstanding,
    );
  }

  Widget _dropArea() {
    if (!_desktop) return _selection();
    return DropTarget(
      enable: !_locked && ModalRoute.of(context)?.isCurrent == true,
      onDragEntered: (_) => setState(() => _hover = true),
      onDragExited: (_) => setState(() => _hover = false),
      onDragDone: (details) => _import(details.files),
      child: _selection(),
    );
  }

  Widget _selection() {
    final theme = Theme.of(context);
    final files = _files.values.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Panel(
          tint: _hover
              ? theme.colorScheme.tertiaryContainer
              : theme.colorScheme.primaryContainer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Heading(Icons.upload_file_rounded, '发送文件'),
              const SizedBox(height: 10),
              Text(
                !_transfer.available
                    ? '当前可在本机整理照片和文档。'
                    : _hover
                    ? '松开鼠标添加文件'
                    : _desktop
                    ? '把文件拖到这里，或点下方按钮选择。'
                    : '先选文件，再从附近设备中选择接收方。',
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _locked ? null : _pick,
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
        if (files.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '尚未选择文件',
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          )
        else
          _Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        '已选 ${files.length} 个文件 · ${sizeLabel(_total)}',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: _locked
                          ? null
                          : () => _remove(_files.keys.toList()),
                      child: const Text('清空列表'),
                    ),
                  ],
                ),
                _BoundedList(
                  count: files.length,
                  itemBuilder: (context, index) {
                    final item = files[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.insert_drive_file_outlined),
                      title: Text(
                        item.file.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(sizeLabel(item.bytes)),
                      trailing: IconButton(
                        tooltip: '移除 ${item.file.name}',
                        onPressed: _locked
                            ? null
                            : () => _remove([item.file.path]),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _receive() {
    final fingerprint = _receiver.fingerprint;
    if (!_receiver.available) {
      return const _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Heading(Icons.info_outline_rounded, '暂时无法收发'),
            SizedBox(height: 10),
            Text('未加载文件传输组件。请安装包含 EasyLink Core 的版本。'),
          ],
        ),
      );
    }
    final on = _receiver.receiving;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              '允许接收文件',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              !on
                  ? '开启后，附近设备可以找到你'
                  : fingerprint == null
                  ? '正在开启接收…'
                  : Platform.isIOS
                  ? '请保持前台，收到文件时逐次确认。'
                  : '已开启，每次收件都需要你同意。',
            ),
            value: on,
            onChanged: _accepting || _receiver.downloading
                ? null
                : (enabled) {
                    if (enabled) {
                      _receiver.listen();
                    } else {
                      _receiver.stop();
                    }
                  },
          ),
          if (Platform.isAndroid) const AndroidInbox(),
          if (fingerprint != null) ...[
            const Divider(height: 20),
            const Text('收件核对码 · 让发送方核对这四组字符'),
            ReceiverCheck(fingerprint),
            if (!_receiver.downloading && _receiver.offer == null)
              OutlinedButton.icon(
                onPressed: () => showReceiveCode(context, _receiver),
                icon: const Icon(Icons.qr_code),
                label: const Text('显示收件码'),
              ),
            if (canScanReceiveCode &&
                !_preview &&
                !_receiver.downloading &&
                _receiver.offer == null)
              TextButton.icon(
                onPressed: _scanDesktop,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('扫码收文件'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _devices() {
    final peers = _transfer.peers
        .where((p) => p.fingerprint != _receiver.fingerprint)
        .toList();
    final canSend = !_locked && _files.isNotEmpty;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Heading(Icons.devices_rounded, '附近设备'),
          const SizedBox(height: 10),
          Text(
            peers.isEmpty
                ? '请连接同一局域网，在对方设备上开启接收。'
                : _files.isEmpty
                ? '选好文件后再点设备名称。'
                : '点设备名称，核对指纹后发送。',
          ),
          if (peers.isNotEmpty)
            _BoundedList(
              count: peers.length,
              itemBuilder: (context, index) {
                final peer = peers[index];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    peer.mobile
                        ? Icons.phone_android_rounded
                        : Icons.computer_rounded,
                  ),
                  title: Text(
                    peer.alias,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '收件核对码 ${ReceiverCheck.code(peer.fingerprint)}',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  enabled: canSend,
                  onTap: canSend ? () => _confirm(peer) : null,
                );
              },
            ),
          const SizedBox(height: 12),
          if (_transfer.scanning) ...[
            const LinearProgressIndicator(semanticsLabel: '正在查找'),
            TextButton(onPressed: _transfer.stop, child: const Text('停止查找')),
          ] else
            OutlinedButton.icon(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _locked ? null : _transfer.scan,
              label: Text(peers.isEmpty ? '查找设备' : '重新查找'),
            ),
          if (_desktop && !_preview && _files.isNotEmpty)
            TextButton.icon(
              onPressed: canSend ? () => _invitePhone() : null,
              icon: const Icon(Icons.qr_code),
              label: const Text('让手机扫码接收'),
            ),
          if (canScanReceiveCode && !_preview)
            TextButton.icon(
              onPressed: canSend ? _scanCode : null,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('扫码发送'),
            ),
          if (!_transfer.scanning && peers.isEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('找不到设备？'),
              children: [
                Text(
                  '检查局域网访问权限，并确认对方开启了接收。访客网络可能禁止互访，请换用普通 Wi-Fi 或热点。'
                  '${canScanReceiveCode && !_preview ? "选好文件后，也可以扫描对方的收件码。" : ""}',
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _incoming(Offer offer) {
    final fingerprint = offer.fingerprint;
    final total = offer.files.fold(0, (sum, item) => sum + item.size);
    return _Panel(
      tint: Theme.of(context).colorScheme.tertiaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: const _Heading(Icons.download_rounded, '收到文件请求'),
          ),
          const SizedBox(height: 10),
          Text(
            '${offer.alias} 想发送 ${offer.files.length} 个文件 · ${sizeLabel(total)}',
          ),
          const SizedBox(height: 8),
          if (fingerprint != null) ...[
            const Text('发送方提供的指纹，仅接收来自可信设备的文件。'),
            _Fingerprint(fingerprint),
          ] else
            const Text('对方未提供设备指纹，请仅接收来自可信设备的文件。'),
          _BoundedList(
            count: offer.files.length,
            itemBuilder: (context, index) {
              final file = offer.files[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(file.name),
                subtitle: Text(sizeLabel(file.size)),
              );
            },
          ),
          const SizedBox(height: 12),
          Text(switch (Theme.of(context).platform) {
            TargetPlatform.iOS ||
            TargetPlatform.android => '文件将保存在应用文档的 EasyLink 文件夹。',
            _ => '接收时选择文件的保存位置。',
          }),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _accepting ? null : _receiver.reject,
                child: const Text('拒绝'),
              ),
              FilledButton(
                onPressed: _accepting ? null : () => _accept(offer),
                child: Text(_accepting ? '正在接收…' : '接收'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.tint});
  final Widget child;
  final Color? tint;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Material(
      color: tint ?? Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(24),
      child: Padding(padding: const EdgeInsets.all(18), child: child),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.icon, this.title);
  final IconData icon;
  final String title;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
      ),
    ],
  );
}

/// Only the human-readable comparison is shortened. Connection and retry
/// checks always use the complete pinned SHA-256 fingerprint.
class ReceiverCheck extends StatelessWidget {
  const ReceiverCheck(this.value, {super.key});
  final String value;
  static String code(String value) => [
    for (int i = 0; i < 16; i += 4) value.substring(i, i + 4),
  ].join(' ').toUpperCase();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 6),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          code(value),
          textDirection: TextDirection.ltr,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontFamily: 'monospace',
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
      ExpansionTile(
        key: ValueKey(value),
        dense: true,
        tilePadding: EdgeInsets.zero,
        title: const Text('查看完整指纹'),
        children: [_Fingerprint(value)],
      ),
    ],
  );
}

class _Fingerprint extends StatelessWidget {
  const _Fingerprint(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: SelectableText(
      value.replaceAllMapped(RegExp(r'.{8}'), (chunk) => '${chunk[0]} ').trim(),
      style: const TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        height: 1.5,
      ),
    ),
  );
}

class _BoundedList extends StatelessWidget {
  const _BoundedList({required this.count, required this.itemBuilder});
  final int count;
  final IndexedWidgetBuilder itemBuilder;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 240),
    child: ListView.builder(
      primary: false,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: count,
      itemBuilder: itemBuilder,
    ),
  );
}
