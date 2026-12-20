import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'inbox.dart';
import 'transfer.dart';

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

  final _transfer = Transfer();
  final _scroll = ScrollController();
  Offer? _lastOffer;
  bool _accepting = false;

  @override
  void initState() {
    super.initState();
    _transfer.addListener(_changed);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _transfer.removeListener(_changed);
    _transfer.dispose();
    super.dispose();
  }

  void _changed() {
    final offer = _transfer.offer;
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

  bool get _locked => _busy || _transfer.sending;
  int get _total => _files.values.fold(0, (sum, item) => sum + item.bytes);

  Future<void> _confirm(Peer peer) async {
    if (_locked || _files.isEmpty) return;
    final files = _files.values.map((item) => item.file).toList();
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
              const Text('请与接收设备上显示的本机指纹逐字核对，确认一致后再发送。'),
              _Fingerprint(peer.fingerprint),
              const Divider(height: 24),
              Text('准备发送 ${files.length} 个文件 · ${sizeLabel(_total)}'),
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
    if (!mounted || approved != true || _locked) return;
    if (_transfer.receiving || _transfer.scanning || _transfer.offer != null) {
      _notify('请等待其他操作结束后再试。');
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await _transfer.send(peer, files);
  }

  Future<void> _accept(Offer offer) async {
    if (_accepting || offer != _transfer.offer) return;
    setState(() => _accepting = true);
    try {
      await _transfer.accept();
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final offer = _transfer.offer;
    final status = _transfer.status;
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
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(7),
                                child: Transform.rotate(
                                  angle: -.785,
                                  child: Icon(
                                    Icons.link_rounded,
                                    color: colors.onPrimary,
                                    size: 28,
                                  ),
                                ),
                              ),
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
                        Text(
                          '易连 · 文件互传',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '测试版 · 仅在可信局域网内使用',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (offer != null) _incoming(offer),
                    if (status != null)
                      _Panel(
                        tint: colors.secondaryContainer,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              liveRegion: true,
                              child: SelectableText(status),
                            ),
                            if (_transfer.sending)
                              TextButton.icon(
                                onPressed: _transfer.stop,
                                icon: const Icon(Icons.stop_circle_outlined),
                                label: const Text('取消发送'),
                              ),
                          ],
                        ),
                      ),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: _selection()),
                          const SizedBox(width: 18),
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
                        ],
                      )
                    else ...[
                      if (_transfer.available) _receive(),
                      _selection(),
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

  Widget _selection() {
    final theme = Theme.of(context);
    final files = _files.values.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Panel(
          tint: theme.colorScheme.primaryContainer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Heading(Icons.upload_file_rounded, '发送文件'),
              const SizedBox(height: 10),
              Text(
                !_transfer.available
                    ? '当前可在本机整理照片和文档。'
                    : _transfer.receiving
                    ? '先关闭接收，再查找附近的设备。'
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
                      onPressed: _locked ? null : () => setState(_files.clear),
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
                            : () =>
                                  setState(() => _files.remove(item.file.path)),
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
    final fingerprint = _transfer.fingerprint;
    if (!_transfer.available) {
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
    final on = _transfer.receiving;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              '允许接收文件',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(on ? '每次都需确认。关闭会中断接收。' : '开启后，附近设备可以找到你'),
            value: on,
            onChanged: _accepting || _transfer.sending || _transfer.scanning
                ? null
                : (enabled) {
                    if (enabled) {
                      _transfer.listen();
                    } else {
                      _transfer.stop();
                    }
                  },
          ),
          const Divider(height: 24),
          Text(
            '本机 · ${_transfer.alias}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (Platform.isAndroid) const AndroidInbox(),
          if (fingerprint != null) ...[
            const SizedBox(height: 8),
            const Text('让对方核对本机指纹'),
            _Fingerprint(fingerprint),
          ],
        ],
      ),
    );
  }

  Widget _devices() {
    final peers = _transfer.peers;
    final disabled =
        _locked ||
        _transfer.scanning ||
        _transfer.receiving ||
        _transfer.offer != null;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Heading(Icons.devices_rounded, '附近设备'),
          const SizedBox(height: 10),
          Text(
            _transfer.receiving
                ? '关闭本机接收后，即可查找设备。'
                : peers.isEmpty
                ? '请把两端连到同一局域网，在对方设备上开启接收。'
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
                  title: Text(peer.alias),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  enabled: !disabled && _files.isNotEmpty,
                  onTap: disabled || _files.isEmpty
                      ? null
                      : () => _confirm(peer),
                );
              },
            ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: disabled ? null : _transfer.scan,
            label: Text(
              _transfer.scanning
                  ? '正在查找…'
                  : peers.isEmpty
                  ? '查找设备'
                  : '重新查找',
            ),
          ),
          if (_transfer.sending || _transfer.scanning) ...[
            const SizedBox(height: 14),
            LinearProgressIndicator(
              semanticsLabel: _transfer.sending ? '正在发送' : '正在查找',
            ),
          ],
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
                onPressed: _accepting ? null : _transfer.reject,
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
