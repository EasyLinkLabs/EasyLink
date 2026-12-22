import 'quick_actions.dart';
import 'checkpoints.dart';
import 'background.dart';
import 'diagnostics.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'language.dart';
import 'screen_awake.dart';
import 'strings.dart';
import 'device_profile.dart';
import 'device_settings.dart';
import 'getting_started.dart';
import 'history.dart';
import 'folder_package.dart';
import 'history_view.dart';
import 'inbox.dart';
import 'network_help.dart';
import 'workspace.dart';
import 'media.dart';
import 'pairing.dart';
import 'shared_files.dart';
import 'transfer.dart';
import 'updates.dart';

export 'transfer.dart' show sizeLabel;

bool openMeetingSetup(List<String> args, {required bool windows}) =>
    windows && args.length == 1 && args.single == '--meeting-setup';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLanguage.instance.initialize();
  await initDiagnostics();
  if (journal != null) {
    Transfer.resumeRoot = '${journal!.root.parent.path}/checkpoints-v1';
  }
  if (Transfer.resumeRoot != null) {
    try {
      await inspectParts(Directory(Transfer.resumeRoot!));
    } on FileSystemException {
      /* Best effort on startup. */
    }
  }
  ForegroundTasks.init();
  runApp(
    EasyLinkApp(
      initialFiles: windowsSelection(args, windows: Platform.isWindows),
      pickFiles: () => openFiles(),
      meetingSetup: openMeetingSetup(args, windows: Platform.isWindows),
    ),
  );
}

List<String> windowsSelection(List<String> args, {required bool windows}) {
  if (!windows || args.isEmpty || args.first != '--send' || args.length > 513) {
    return const [];
  }
  return args
      .skip(1)
      .where(
        (path) =>
            RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path) &&
            !path.substring(2).contains(':'),
      )
      .toList();
}

typedef FilePicker = Future<List<XFile>> Function();

class EasyLinkApp extends StatelessWidget {
  const EasyLinkApp({
    super.key,
    required this.pickFiles,
    this.meetingSetup = false,
    this.initialFiles = const [],
  });
  final bool meetingSetup;
  final List<String> initialFiles;
  final FilePicker pickFiles;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([AppLanguage.instance, appearance]),
      builder: (context, child) => MaterialApp(
        themeMode: appearance.value,
        locale: AppLanguage.instance.locale,
        title: 'EasyLink',
        debugShowCheckedModeBanner: false,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        theme: easyTheme(Brightness.light),
        darkTheme: easyTheme(Brightness.dark),
        home: FilePage(
          initialFiles: initialFiles,
          pickFiles: pickFiles,
          meetingSetup: meetingSetup,
        ),
      ),
    );
  }
}

class FilePage extends StatefulWidget {
  const FilePage({
    super.key,
    required this.pickFiles,
    this.meetingSetup = false,
    this.initialFiles = const [],
    this.sender,
    this.receiver,
    this.profile,
    this.guidePreference = const GuidePreference(),
  });
  // The page owns and disposes its controllers, including test fixtures.
  final bool meetingSetup;
  final List<String> initialFiles;
  final Transfer? sender;
  final Transfer? receiver;
  final DeviceProfile? profile;
  final GuidePreference guidePreference;
  final FilePicker pickFiles;

  @override
  State<FilePage> createState() => _FilePageState();
}

class _FilePageState extends State<FilePage> with WidgetsBindingObserver {
  final _files = <String, ({XFile file, int bytes})>{};

  final _share = SharedFiles();
  final _bookmarks = <String, Uint8List>{};
  late final _profile = widget.profile ?? DeviceProfile();
  late final _history = Platform.isLinux
      ? TransferHistory.memory()
      : TransferHistory();
  late final _transfer = widget.sender ?? Transfer(history: _history);
  late final _receiver = widget.receiver ?? Transfer(history: _history);
  Section _section = Section.files;
  bool _discovery = false;
  bool _hasScanned = false;
  bool _showHint = false;
  String? _hiddenTx;
  String? _hiddenRx;

  void _applyProfile() {
    for (final t in [_transfer, _receiver]) {
      t
        ..alias = _profile.alias
        ..icon = _profile.icon
        ..identity = _profile.identity;
    }
  }

  Future<void> _shortcut() async {
    if (!Platform.isAndroid || !mounted || !_profile.ready) return;
    try {
      final action = await ForegroundTasks.channel.invokeMethod<String>(
        'shortcut',
      );
      if (!mounted ||
          _preview ||
          _locked ||
          _receiver.offer != null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (action == 'camera' || action == 'microphone') {
        _select(Section.preview);
        if (_preview) {
          _videoPreset = action == 'camera';
        }
      }
    } on Exception {
      /* Launcher shortcuts are optional. */
    }
  }

  Future<void> _initialize() async {
    await _profile.initialize();
    if (!mounted) return;
    setState(_applyProfile);
    ForegroundTasks.shortcut = _shortcut;
    if (Platform.isAndroid) {
      await _shortcut();
      if (!mounted || _preview) return;
    }
    if (widget.initialFiles.isNotEmpty) {
      final items = <XFile>[];
      for (final path in widget.initialFiles) {
        if (await FileSystemEntity.type(path, followLinks: false) ==
            FileSystemEntityType.file) {
          items.add(XFile(path));
        }
      }
      if (!mounted) return;
      if (items.isNotEmpty) {
        await _import(items);
      }
      if (!mounted) return;
      if (items.length != widget.initialFiles.length) {
        _notify(tr('已跳过文件夹或无法读取的文件。'));
      }
    }
    if (widget.meetingSetup &&
        _section == Section.files &&
        !_preview &&
        !_locked &&
        _files.isEmpty &&
        _receiver.offer == null) {
      _select(Section.preview);
      return;
    }
    if (_transfer.available && !_transfer.sending && !_hasScanned) _search();
  }

  Future<void> _loadHint() async {
    final show = await widget.guidePreference.showHint();
    if (mounted && show) setState(() => _showHint = true);
  }

  void _dismissHint() {
    setState(() => _showHint = false);
    unawaited(widget.guidePreference.dismiss());
  }

  void _guide() {
    if (_showHint) _dismissHint();
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => GettingStarted(
          coreAvailable: _transfer.available && _receiver.available,
        ),
      ),
    );
  }

  void _search() {
    if (!_transfer.available || _transfer.sending || _transfer.scanning) return;
    _hasScanned = true;
    _discovery = _transfer.retryBatch == null;
    _hiddenTx = null;
    unawaited(_transfer.scan());
  }

  Future<void> _settings() async {
    if (!_profile.ready || _preview) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DeviceSettings(
          profile: _profile,
          editable: !_receiver.receiving && !_locked && !_accepting,
          onGettingStarted: _guide,
        ),
      ),
    );
    if (mounted) {
      setState(_applyProfile);
      if (changed == true) _notify(tr('已更新本机名称和图标。'));
    }
  }

  Future<void> _trust(String name, String icon, String pin) async {
    if (!await confirmTrust(context, name, pin) || !mounted) return;
    final ok = await _profile.trust(alias: name, icon: icon, fingerprint: pin);
    if (!mounted) return;
    setState(_applyProfile);
    _notify(ok ? tr('已添加信任，可在本机设置中移除。') : tr('未能保存，请检查设备名称和系统安全存储。'));
  }

  void _select(Section section) {
    if (section == Section.preview) {
      if (!_profile.ready ||
          _busy ||
          _confirming ||
          _accepting ||
          _receiver.offer != null) {
        _notify(tr('请先完成当前操作，再进入音视频预览。'));
        return;
      }
      setState(() {
        _section = Section.files;
        _preview = true;
      });
      return;
    }
    setState(() => _section = section);
    if (section == Section.files && _scroll.hasClients) _scroll.jumpTo(0);
  }

  bool _busy = false;
  bool _hover = false;
  bool _confirming = false;
  bool get _desktop => Platform.isWindows || Platform.isMacOS;

  final _packages = <String, File>{};
  bool _packing = false;
  bool? _videoPreset;

  Future<void> _folder() async {
    if (_locked) return;
    setState(() => _busy = true);
    try {
      final source = await getDirectoryPath(confirmButtonText: tr('打包此文件夹'));
      if (!mounted || source == null) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('打包为 ZIP 文件？')),
          content: Text(
            tr('{0}\n\n将包含子文件夹和隐藏文件。请先检查有无隐私内容，并预留足够的临时空间。打包后仍需确认发送。', [
              source,
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('开始打包')),
            ),
          ],
        ),
      );
      if (!mounted || ok != true) return;
      setState(() => _packing = true);
      final zip = await packFolder(source);
      if (!mounted) {
        await discardPackage(zip);
        return;
      }
      await _addFiles([XFile(zip.path)]);
      if (mounted && _files.containsKey(zip.path)) {
        _packages[zip.path] = zip;
      } else {
        await discardPackage(zip);
      }
    } catch (_) {
      if (mounted) _notify(tr('无法打包，请检查文件夹是否为空、是否含链接、权限和剩余空间。'));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _packing = false;
        });
      }
    }
  }

  Future<void> _pick() async {
    if (_locked) return;
    setState(() => _busy = true);
    try {
      final selected = await (Platform.isAndroid
          ? _share.pickAndroid()
          : Platform.isIOS
          ? _share.pickOnIOS(context, widget.pickFiles)
          : widget.pickFiles());
      if (mounted) await _addFiles(selected);
    } on Exception {
      if (mounted) _notify(tr('无法打开文件选择器，请重试。'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(List<XFile> items) async {
    if (!mounted || _locked || ModalRoute.of(context)?.isCurrent != true) {
      _share.release(items.map((f) => f.path));
      if (mounted) _notify(tr('请先结束当前操作，再重新添加文件。'));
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
    if (_files.isNotEmpty) {
      _section = Section.files;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    _transfer.selectionChanged();
    if (failed > 0) _notify(tr('有 {0} 项未加入。请选择可读取的普通文件，每次最多 512 个。', [failed]));
    if (start &&
        _files.isNotEmpty &&
        _transfer.available &&
        _transfer.peers.isEmpty) {
      _search();
    }
  }

  void _release(List<String> paths) {
    _share.release(paths);
    for (final path in paths) {
      final zip = _packages.remove(path);
      if (zip != null) unawaited(discardPackage(zip));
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
    WidgetsBinding.instance.addObserver(this);
    ForegroundTasks.cancelFiles = () {
      if (_transfer.sending) _transfer.cancelTransfer();
      if (_receiver.downloading) _receiver.cancelTransfer();
    };
    _transfer.addListener(_changed);
    unawaited(_initialize());
    unawaited(_loadHint());
    _receiver.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _share.start(
          onFiles: _import,
          onError: _notify,
          canImport: () =>
              mounted && !_locked && ModalRoute.of(context)?.isCurrent == true,
        );
      }
    });
  }

  bool _backgrounded = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _backgrounded = true;
      if (_transfer.scanning) _transfer.stop();
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      // Do not disturb an active transfer, a retry, or a transfer result.
      if (mounted &&
          _profile.ready &&
          _section == Section.files &&
          !_locked &&
          _transfer.retryBatch == null &&
          (_discovery || _transfer.status == null)) {
        _search();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ForegroundTasks.shortcut = null;
    ForegroundTasks.cancelFiles = null;
    ForegroundTasks.transfer(null);
    _fileScreen.set(false);
    _scroll.dispose();
    _transfer.removeListener(_changed);
    _transfer.dispose();
    _receiver.removeListener(_changed);
    _receiver.dispose();
    _profile.dispose();
    _history.dispose();
    _release(_files.keys.toList());
    _share.dispose();
    super.dispose();
  }

  final _fileScreen = ScreenAwake();
  void _changed() {
    final task = _transfer.sending
        ? _transfer
        : _receiver.downloading
        ? _receiver
        : null;
    _fileScreen.set(task != null);
    ForegroundTasks.transfer(
      task == null
          ? null
          : task.progress?.phase == 'hash'
          ? 0
          : ((task.progress?.fraction ?? 0) * 100).floor(),
    );
    final offer = _receiver.offer;
    if (offer != null && offer != _lastOffer) {
      _section = Section.files;
      _hiddenRx = null;
      // Keep the decision visible even from the bottom of a narrow screen.
      if (_scroll.hasClients) _scroll.jumpTo(0);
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
    if (!_profile.ready || _locked || _files.isEmpty) return;
    if (_transfer.scanning) _transfer.stop();
    final files = retry ?? _files.values.map((item) => item.file).toList();
    final size = files.fold<int>(0, (sum, f) => sum + _files[f.path]!.bytes);
    setState(() => _confirming = true);
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr('确认发送')),
        content: SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(peer.alias, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 10),
              if (_changedPin(peer.alias, peer.fingerprint)) _pinWarning(),
              if (expiresAt == null) ...[
                Text(tr('与对方屏幕上的收件核对码比一比。四组都相同再发送。')),
                ReceiverCheck(peer.fingerprint),
              ] else ...[
                Text(tr('已核验二维码和设备指纹。请确认下方文件和收件设备。')),
                PinText(peer.fingerprint),
              ],
              const Divider(height: 24),
              if (retry != null) Text(tr('仅重传未获确认的文件。断网时对方可能已收到，请先核对，以免生成副本。')),
              Text(tr('准备发送 {0} 个文件 · {1}', [files.length, sizeLabel(size)])),
              for (final file in files) Text(file.name),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('发送')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (approved != true || _locked) return;
    if (expiresAt != null && !DateTime.now().isBefore(expiresAt)) {
      _notify(tr('收件码已过期，请重新扫码。'));
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _hiddenTx = null;
    _discovery = false;
    await _transfer.send(peer, files, expiresAt: expiresAt);
  }

  Future<void> _scanCode() async {
    if (!_profile.ready || _locked || _files.isEmpty) return;
    if (_transfer.scanning) _transfer.stop();
    final match = await scanReceiveCode(context);
    if (mounted && match != null) {
      await _confirm(match.peer, expiresAt: match.expiresAt);
    }
  }

  Future<void> _invitePhone([SendBatch? retry]) async {
    if (!_profile.ready || _locked || _files.isEmpty) return;
    if (_transfer.scanning) _transfer.stop();
    final match = await invitePhone(context, _transfer.alias);
    if (!mounted || match == null) return;
    if (retry != null && match.peer.fingerprint != retry.peer.fingerprint) {
      _notify(tr('接收设备已改变。请重新选择文件并核对设备。'));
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
    _notify(tr('已连接 {0}。请在电脑上确认发送，随后在这里核对文件。', [name]));
  }

  bool _changedPin(String name, String? pin) =>
      !_profile.isTrusted(pin) && _profile.trusted.any((d) => d.alias == name);

  Widget _pinWarning() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      tr('发现同名设备，但指纹与信任记录不同。请重新核对，无法确认时请取消。'),
      style: TextStyle(
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.error,
      ),
    ),
  );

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
        videoPreset: _videoPreset,
        files: _fileView(context),
        hasRequest: _receiver.offer != null,
        onClose: () => setState(() {
          _preview = false;
          _videoPreset = null;
        }),
      );
    }
    return _fileView(context);
  }

  Widget _fileView(BuildContext context) {
    if (_preview) return _filesBody(context);
    final mobile =
        Platform.isAndroid && MediaQuery.sizeOf(context).width < 1080;
    final content = switch (_section) {
      Section.inbox => InboxView(
        embedded: true,
        latestPath: _receiver.downloading ? null : _receiver.lastSavedPath,
      ),
      Section.history => HistoryView(history: _history, embedded: true),
      _ => _filesBody(context),
    };
    return Workspace(
      onMedia: _openMedia,
      sections: [
        Section.files,
        if (Platform.isAndroid || Platform.isIOS) Section.inbox,
        Section.history,
        if (supportsMediaPreview) Section.preview,
      ],
      current: _section,
      onSelect: _select,
      onSettings: _profile.ready ? _settings : null,
      profile: _profile,
      hasRequest: _receiver.offer != null,
      child:
          mobile && (_section == Section.inbox || _section == Section.history)
          ? Column(
              children: [
                SegmentedButton<Section>(
                  segments: [
                    ButtonSegment(
                      value: Section.history,
                      label: Text(tr('传输记录')),
                    ),
                    ButtonSegment(value: Section.inbox, label: Text(tr('收件箱'))),
                  ],
                  selected: {_section},
                  onSelectionChanged: (v) => _select(v.first),
                ),
                Expanded(child: content),
              ],
            )
          : content,
    );
  }

  void _openMedia(bool video) {
    _select(Section.preview);
    if (_preview) {
      _videoPreset = video;
    }
  }

  Widget _filesBody(BuildContext context) {
    final offer = _receiver.offer;
    final canTransfer = _transfer.available;
    final selected = _files.isNotEmpty;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 750;
            return ListView(
              controller: _scroll,
              padding: EdgeInsets.all(wide ? 24 : 14),
              children: [
                if (wide && !_preview) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('首页'),
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                      const ThemeSwitch(),
                    ],
                  ),
                  const SizedBox(height: 18),
                ],
                if (offer != null) _incoming(offer),
                if (!_preview &&
                    offer == null &&
                    !selected &&
                    !_receiver.receiving) ...[
                  if (_showHint)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: GuideHint(onOpen: _guide, onDismiss: _dismissHint),
                    ),
                  const UpdateNotice(),
                ],
                if (_receiver.status != null &&
                    offer == null &&
                    _receiver.status != _hiddenRx &&
                    _receiver.status != tr('已停止接收。'))
                  _status(_receiver),
                if (_transfer.status != null &&
                    !_discovery &&
                    _transfer.status != _hiddenTx)
                  _status(_transfer),
                if (!_preview && !selected && offer == null) ...[
                  QuickActions(
                    files: _locked ? null : _pick,
                    media: _openMedia,
                    desktop: _desktop,
                    hover: _hover,
                    busy: _busy,
                    wrapDrop: _wrapDrop,
                    showMedia: supportsMediaPreview && !_receiver.receiving,
                  ),
                  if (_desktop)
                    TextButton.icon(
                      onPressed: _locked ? null : _folder,
                      icon: const Icon(Icons.folder_zip_outlined),
                      label: Text(_packing ? tr('正在打包文件夹…') : tr('添加文件夹（ZIP）')),
                    ),

                  const SizedBox(height: 12),
                  if (!canTransfer) ...[
                    _selection(),
                    _receive(),
                  ] else ...[
                    _devices(home: true),
                    if (_desktop) _saveLocation(),
                  ],
                  _recent(),
                ] else if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 6,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [_dropArea(), _selection()],
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [_receive(), if (canTransfer) _devices()],
                        ),
                      ),
                    ],
                  )
                else ...[
                  _dropArea(),
                  if (!selected && canTransfer) _receive(),
                  if (canTransfer) _devices(),
                  _selection(),
                  if (selected || !canTransfer) _receive(),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _status(Transfer tx) {
    final progress = tx.progress;
    final batch = tx.retryBatch;
    final peer = tx.lastSentTo;
    final sender = tx.lastReceivedFrom;
    final pin = peer?.fingerprint ?? sender?.fingerprint;
    final saved = tx.lastSavedPath;
    final success = peer != null || sender != null;
    final active = tx.downloading || tx.sending;
    return _Panel(
      tint: success ? Theme.of(context).colorScheme.primaryContainer : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (success) ...[
                Icon(
                  Icons.check_circle_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Semantics(
                  liveRegion: !active,
                  child: SelectableText(tx.status!),
                ),
              ),
              if (!active && batch == null)
                IconButton(
                  tooltip: tr('收起提示'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 19),
                  onPressed: () => setState(() {
                    if (tx == _transfer) {
                      _hiddenTx = tx.status;
                    } else {
                      _hiddenRx = tx.status;
                    }
                  }),
                ),
            ],
          ),
          if (progress != null) ...[
            const SizedBox(height: 12),
            if (progress.detail case final detail?) ...[
              Text(detail),
              const SizedBox(height: 8),
            ],
            if (progress.count > 1 &&
                progress.itemTotal != null &&
                progress.itemBytes != null)
              Text(
                tr('当前文件 {0} / {1}', [
                  sizeLabel(progress.itemBytes!),
                  sizeLabel(progress.itemTotal!),
                ]),
              ),
            if (progress.average != null && progress.phase != 'hash')
              Text(
                tr('平均 {0}/秒 · 剩余 {1} 个', [
                  sizeLabel(progress.average!.round()),
                  (progress.count - tx.completedFiles).clamp(0, progress.count),
                ]),
              ),
            LinearProgressIndicator(
              value: progress.fraction,
              semanticsLabel: progress.label,
            ),
            const SizedBox(height: 8),
            Text(
              tr('{0} / {1} · 已完成 {2}/{3} 个', [
                sizeLabel(progress.bytes),
                sizeLabel(progress.total),
                tx.completedFiles,
                progress.count,
              ]),
            ),
          ],
          Wrap(
            spacing: 8,
            children: [
              if (tx.sending && tx.reusedBytes > 0)
                Text(tr('已复用 {0}', [sizeLabel(tx.reusedBytes)])),
              if (tx.canPause)
                TextButton.icon(
                  onPressed: tx.pauseTransfer,
                  icon: const Icon(Icons.pause),
                  label: Text(tr('暂停')),
                ),
              if (active)
                TextButton.icon(
                  onPressed: tx.cancelling ? null : tx.cancelTransfer,
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(tx.sending ? tr('取消发送') : tr('取消接收')),
                ),
              if (batch != null && batch.expiresAt == null && !tx.scanning)
                TextButton.icon(
                  onPressed: _locked
                      ? null
                      : () => _confirm(
                          batch.resolve(_transfer.peers),
                          retry: batch.outstanding,
                        ),
                  icon: const Icon(Icons.refresh),
                  label: Text(
                    tx.paused
                        ? tr('继续发送')
                        : tr('重传未确认的 {0} 个文件', [batch.outstanding.length]),
                  ),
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
                  label: Text(
                    _desktop ? tr('让手机重新扫码，重传未确认文件') : tr('重新扫码并重传未确认文件'),
                  ),
                ),
              if (saved != null && !active && tx.completedFiles == 1)
                ReceivedFileActions(path: saved),
              if (saved != null &&
                  !active &&
                  tx.completedFiles > 1 &&
                  !_preview)
                TextButton.icon(
                  onPressed: () => _select(Section.history),
                  icon: const Icon(Icons.history),
                  label: Text(tr('查看已收文件')),
                ),
              if (success &&
                  pin != null &&
                  _profile.persistent &&
                  pin != _profile.fingerprint)
                _profile.isTrusted(pin)
                    ? Chip(
                        avatar: Icon(Icons.verified_user_outlined),
                        label: Text(tr('已信任的设备')),
                      )
                    : TextButton.icon(
                        onPressed: () => _trust(
                          peer?.alias ?? sender!.alias,
                          peer?.icon ?? sender!.icon,
                          pin,
                        ),
                        icon: const Icon(Icons.add_moderator_outlined),
                        label: Text(tr('信任此设备')),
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
      _notify(tr('设备指纹已改变。请重新核对设备并选择要发送的文件。'));
      return;
    }
    await _confirm(
      match.peer,
      expiresAt: match.expiresAt,
      retry: batch.outstanding,
    );
  }

  Widget _recent() => ListenableBuilder(
    listenable: _history,
    builder: (context, child) {
      void open() => _select(Section.history);
      final theme = Theme.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('最近传输'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: open,
                icon: const Icon(Icons.arrow_forward, size: 16),
                label: Text(tr('查看全部')),
              ),
            ],
          ),
          Material(
            color: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              children: [
                if (_history.entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(22),
                    child: Text(tr('暂无传输记录'), style: theme.textTheme.bodySmall),
                  ),
                for (final entry in _history.entries.take(3)) ...[
                  if (entry != _history.entries.first)
                    const Divider(indent: 16, endIndent: 16, height: 1),
                  ListTile(
                    leading: CircleAvatar(
                      child: Icon(
                        entry.incoming
                            ? Icons.folder_open_outlined
                            : Icons.upload_file_outlined,
                      ),
                    ),
                    title: Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: Text(
                      '${entry.peer} · ${TimeOfDay.fromDateTime(entry.time).format(context)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * .25,
                      ),
                      child: Text(
                        entry.resultLabel,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    onTap: open,
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    },
  );
  Widget _dropArea() => _wrapDrop(_sendSurface());
  Widget _wrapDrop(Widget surface) {
    if (!_desktop) return surface;
    return DropTarget(
      enable: !_locked && ModalRoute.of(context)?.isCurrent == true,
      onDragEntered: (_) => setState(() => _hover = true),
      onDragExited: (_) => setState(() => _hover = false),
      onDragDone: (details) => _import(details.files),
      child: surface,
    );
  }

  Widget _selection() {
    final files = _files.values.toList();
    if (files.isEmpty) {
      if (_transfer.available) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Text(tr('尚未选择文件'), textAlign: TextAlign.center),
      );
    }
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('文件清单'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton(
                onPressed: _locked ? null : () => _remove(_files.keys.toList()),
                child: Text(tr('清空列表')),
              ),
            ],
          ),
          _BoundedList(
            count: files.length,
            itemBuilder: (context, index) {
              final item = files[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.insert_drive_file_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(
                  item.file.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(sizeLabel(item.bytes)),
                trailing: IconButton(
                  tooltip: tr('移除 {0}', [item.file.name]),
                  onPressed: _locked ? null : () => _remove([item.file.path]),
                  icon: const Icon(Icons.close_rounded),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _sendSurface() => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SendSurface(
          hover: _hover,
          selected: _files.isNotEmpty,
          description: _hover
              ? tr('松开鼠标添加文件')
              : _files.isNotEmpty
              ? tr('已选 {0} 个文件 · {1}', [_files.length, sizeLabel(_total)])
              : !_transfer.available
              ? tr('当前可在本机整理照片和文档。')
              : _desktop
              ? tr('拖入文件，或点下方按钮选择。')
              : Platform.isIOS
              ? tr('从「照片」或「文件」选取，再点附近的设备。')
              : tr('先选文件，再点附近的设备。'),
          onPick: _locked ? null : _pick,
          action: _busy
              ? tr('正在读取…')
              : _files.isEmpty
              ? tr('选择文件')
              : tr('继续添加'),
        ),
        if (_desktop)
          TextButton.icon(
            onPressed: _locked ? null : _folder,
            icon: const Icon(Icons.folder_zip_outlined),
            label: Text(_packing ? tr('正在打包文件夹…') : tr('添加文件夹（ZIP）')),
          ),
      ],
    ),
  );

  Widget _saveLocation() => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(tr('本次运行的默认保存位置')),
    subtitle: Text(
      _receiver.preferredDirectory ?? tr('每次接收时选择'),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    enabled: !_accepting && !_receiver.downloading,
    onTap: () async {
      try {
        final path = await getDirectoryPath(confirmButtonText: tr('保存到这里'));
        if (mounted && path != null) {
          setState(() => _receiver.preferredDirectory = path);
        }
      } catch (_) {
        if (mounted) _notify(tr('无法选择文件夹，请检查权限。'));
      }
    },
    trailing: _receiver.preferredDirectory == null
        ? const Icon(Icons.folder_open)
        : IconButton(
            tooltip: tr('恢复每次选择'),
            onPressed: () =>
                setState(() => _receiver.preferredDirectory = null),
            icon: const Icon(Icons.clear),
          ),
  );

  Widget _receive({bool compact = false}) {
    final fingerprint = _receiver.fingerprint;

    if (!_receiver.available) {
      return _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Heading(Icons.info_outline_rounded, tr('暂时无法收发')),
            SizedBox(height: 10),
            Text(tr('未加载文件传输组件。请安装包含 EasyLink Core 的版本。')),
          ],
        ),
      );
    }
    final on = _receiver.receiving;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                tr('允许接收文件'),
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                !_profile.ready
                    ? tr('正在准备本机身份…')
                    : !on
                    ? tr('开启后，附近设备可以找到你')
                    : fingerprint == null
                    ? tr('正在开启接收…')
                    : Platform.isIOS
                    ? tr('请保持前台，收到文件时逐次确认。')
                    : tr('已开启，每次收件都需要你同意。'),
              ),
              value: on,
              onChanged: _toggle,
            ),

          if (_desktop && !compact) _saveLocation(),
          if (fingerprint != null) ...[
            if (!compact) const Divider(height: 20),
            Semantics(
              identifier: 'receiver-profile-${_profile.storageState}',
              child: Text(
                _profile.persistent
                    ? tr('收件核对码 · 让发送方核对这四组字符')
                    : tr('临时核对码 · 本机无法保存身份，重新开启接收时请再次核对。'),
              ),
            ),
            ReceiverCheck(fingerprint),
            if (!_receiver.downloading && _receiver.offer == null)
              OutlinedButton.icon(
                onPressed: () => showReceiveCode(context, _receiver),
                icon: const Icon(Icons.qr_code),
                label: Text(tr('显示收件码')),
              ),
            if (canScanReceiveCode &&
                !_preview &&
                !_receiver.downloading &&
                _receiver.offer == null)
              TextButton.icon(
                onPressed: _scanDesktop,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(tr('扫码收文件')),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _diagnose() async {
    final retry = await showDialog<bool>(
      context: context,
      builder: (_) => const NetworkHelp(),
    );
    if (retry == true && mounted && !_locked) {
      if (_transfer.scanning) _transfer.stop();
      _search();
    }
  }

  Future<void> _choosePeer(Peer peer) async {
    if (_files.isEmpty) await _pick();
    if (!mounted || _files.isEmpty || _section != Section.files) return;
    await _confirm(peer);
  }

  ValueChanged<bool>? get _toggle =>
      !_profile.ready ||
          _accepting ||
          _receiver.downloading ||
          _receiver.offer != null
      ? null
      : (enabled) {
          if (enabled) {
            _hiddenRx = null;
            _receiver.listen();
          } else {
            _receiver.stop();
          }
        };
  Widget _receiveToggle() {
    final on = _receiver.receiving;
    final hint = on ? tr('已开启，每次收件都需要你同意。') : tr('开启后，附近设备可以找到你');
    return MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            excludeFromSemantics: true,
            onTap: _toggle == null ? null : () => _toggle?.call(!on),
            child: Text(
              tr('允许接收文件'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Semantics(
            label: hint,
            child: Switch.adaptive(value: on, onChanged: _toggle),
          ),
        ],
      ),
    );
  }

  Widget _peerTile(Peer peer, bool enabled) {
    final colors = Theme.of(context).colorScheme;
    final changed = _changedPin(peer.alias, peer.fingerprint);
    final known = _profile.isTrusted(peer.fingerprint);
    final note = _profile.noteFor(peer.fingerprint);
    final laptop = peer.icon == 'laptop' || peer.icon == 'desktop';
    final tablet = peer.icon == 'tablet';
    final width = ((MediaQuery.sizeOf(context).width - 48) / 3).clamp(
      96.0,
      164.0,
    );
    return SizedBox(
      width: width,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? () => _choosePeer(peer) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 12),
            child: Column(
              children: [
                SizedBox(
                  height: 50,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: laptop
                              ? 43
                              : tablet
                              ? 32
                              : 24,
                          height: laptop ? 29 : 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(laptop ? 4 : 6),
                            border: Border.all(
                              color: const Color(0xff1e2936),
                              width: 2,
                            ),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: laptop
                                  ? const [Color(0xffa4e6ff), Color(0xff6764ca)]
                                  : tablet
                                  ? const [Color(0xffffea9f), Color(0xffef886a)]
                                  : const [
                                      Color(0xff087568),
                                      Color(0xff7ef0dc),
                                    ],
                            ),
                          ),
                        ),
                        if (laptop)
                          Container(
                            width: 50,
                            height: 3,
                            color: Colors.blueGrey,
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  note.isEmpty ? peer.alias : '$note · ${peer.alias}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  changed
                      ? tr('同名设备，指纹不同')
                      : '●  ${known ? tr("已信任") : tr("在线")}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: changed ? colors.error : colors.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _devices({bool home = false}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final peers = _transfer.peers
        .where(
          (p) =>
              p.fingerprint != _receiver.fingerprint &&
              p.fingerprint != _profile.fingerprint,
        )
        .toList();
    final priority = peers
        .where((peer) => _profile.isTrusted(peer.fingerprint))
        .toList();
    peers.removeWhere((peer) => _profile.isTrusted(peer.fingerprint));
    peers.insertAll(0, priority);
    final canSend = _profile.ready && !_locked;
    final searching = _transfer.scanning;
    final refresh = IconButton(
      tooltip: searching ? tr('停止查找') : tr('重新查找'),
      onPressed: _locked
          ? null
          : searching
          ? _transfer.stop
          : _search,
      icon: Icon(
        searching ? Icons.stop_circle_outlined : Icons.refresh_rounded,
      ),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (home)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tr('附近设备'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (peers.isNotEmpty) Text('  ${peers.length}'),
                  refresh,
                ],
              ),
              _receiveToggle(),
            ],
          )
        else
          Row(
            children: [
              Expanded(child: _Heading(Icons.devices_rounded, tr('附近设备'))),
              refresh,
            ],
          ),
        if (home && _receiver.receiving) _receive(compact: true),
        if (searching) ...[
          LinearProgressIndicator(semanticsLabel: tr('正在查找')),
          const SizedBox(height: 12),
        ],
        if (!home || peers.isEmpty)
          Text(
            peers.isEmpty
                ? searching
                      ? tr('正在查找，请在对方设备上开启接收。')
                      : _discovery && _transfer.status != null
                      ? _transfer.status!
                      : tr('在同一个 Wi-Fi 或热点下，让对方打开易连并允许接收。')
                : _files.isEmpty
                ? tr('也可以先点设备，再选择文件。')
                : tr('点设备名称，核对后发送。'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (home && peers.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final peer in peers)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: _peerTile(peer, canSend),
                  ),
              ],
            ),
          )
        else if (peers.isNotEmpty)
          _BoundedList(
            count: peers.length,
            itemBuilder: (context, index) {
              final peer = peers[index];
              final known = _profile.isTrusted(peer.fingerprint);
              final note = _profile.noteFor(peer.fingerprint);
              final changed = _changedPin(peer.alias, peer.fingerprint);
              return Card.filled(
                color: colors.surfaceContainerLow,
                margin: const EdgeInsets.only(top: 10),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: colors.primaryContainer,
                    foregroundColor: colors.primary,
                    child: Icon(deviceIcon(peer.icon)),
                  ),
                  title: Text(
                    note.isEmpty ? peer.alias : '$note · ${peer.alias}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    changed
                        ? tr('同名设备，指纹不同')
                        : '${known ? tr('已保存的指纹 · 连接时验证') : tr('收件核对码')}\n${shortCode(peer.fingerprint)}',
                    style: changed ? TextStyle(color: colors.error) : null,
                  ),
                  trailing: canSend
                      ? const Icon(Icons.chevron_right_rounded)
                      : null,
                  enabled: canSend,
                  onTap: canSend ? () => _choosePeer(peer) : null,
                ),
              );
            },
          ),
        if (!home || peers.isEmpty)
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_desktop && !_preview && _files.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: canSend ? () => _invitePhone() : null,
                  icon: const Icon(Icons.qr_code),
                  label: Text(tr('让手机扫码接收')),
                ),
              if (canScanReceiveCode && !_preview && _files.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: canSend ? _scanCode : null,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(tr('扫码发送')),
                ),
              TextButton(onPressed: _diagnose, child: Text(tr('找不到设备？'))),
            ],
          ),
      ],
    );
    return home ? body : _Panel(child: body);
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
            child: _Heading(Icons.download_rounded, tr('收到文件请求')),
          ),
          const SizedBox(height: 10),
          Text(
            tr('{0} 想发送 {1} 个文件 · {2}', [
              offer.alias,
              offer.files.length,
              sizeLabel(total),
            ]),
          ),
          const SizedBox(height: 8),
          if (_desktop) _saveLocation(),
          if (fingerprint != null) ...[
            if (_profile.isTrusted(fingerprint))
              Text(tr('指纹与已信任的设备一致，请核对文件。'))
            else if (_changedPin(offer.alias, fingerprint))
              _pinWarning()
            else
              Text(tr('请确认认识对方，再接收文件。')),
            Text(
              tr('发送方核对码  {0}', [shortCode(fingerprint)]),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              dense: true,
              title: Text(tr('查看完整指纹')),
              children: [PinText(fingerprint)],
            ),
          ] else
            Text(tr('对方未提供设备指纹，请仅接收来自可信设备的文件。')),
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
            TargetPlatform.android => tr('文件将保存在应用文档的 EasyLink 文件夹。'),
            _ => tr('接收时选择文件的保存位置。'),
          }),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _accepting ? null : _receiver.reject,
                child: Text(tr('拒绝')),
              ),
              FilledButton(
                onPressed: _accepting ? null : () => _accept(offer),
                child: Text(_accepting ? tr('正在接收…') : tr('接收')),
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
      borderRadius: BorderRadius.circular(20),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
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
  static String code(String value) => shortCode(value);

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
        title: Text(tr('查看完整指纹')),
        children: [PinText(value)],
      ),
    ],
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
