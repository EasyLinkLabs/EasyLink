import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks, defaultTargetPlatform;
import 'package:flutter/services.dart' show rootBundle;
import 'sky.dart';
import 'v2.dart';
import 'update_service.dart' show currentVersion;

import 'temporary_files.dart';
import 'background.dart';
import 'diagnostics.dart';
import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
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
import 'motion_bridge.dart';
import 'motion_photos.dart';
import 'motion_send.dart';
import 'motion_send_view.dart';
import 'motion_view.dart';
import 'network_help.dart';
import 'workspace.dart';
import 'media.dart';
import 'pairing.dart';
import 'shared_files.dart';
import 'transfer.dart';
import 'transfer_views.dart';
import 'updates.dart';

export 'transfer.dart' show sizeLabel;

bool openMeetingSetup(List<String> args, {required bool windows}) =>
    windows && args.length == 1 && args.single == '--meeting-setup';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final item in {'lucide': 'Lucide', 'sky': 'd3-celestial'}.entries) {
      yield LicenseEntryWithLineBreaks([
        item.value,
      ], await rootBundle.loadString('assets/v2/${item.key}-license.txt'));
    }
  });
  await AppLanguage.instance.initialize();
  await v2Prefs.load();
  await initDiagnostics();
  if (journal != null) {
    try {
      final root = journal!.root.parent;
      if (Platform.isWindows) {
        Transfer.stagingRoot = Directory('${root.path}/active-writes');
        await StagingTicket.recover(Transfer.stagingRoot!);
      }
      await cleanParts(Directory('${root.path}/checkpoints-v1'), legacy: true);
      final pref = File('${root.path}/resume-hours');
      if (await pref.exists()) await pref.delete();
    } on FileSystemException {
      /* Retry on next launch. */
    }
  }
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      await cleanParts(await inboxFolder());
    } on Exception {
      /* Storage unavailable. */
    }
  }
  unawaited(cleanStaleUpdates());
  unawaited(MotionBridge.cleanup());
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
    this.stageMotion = MotionBridge.stage,
    this.releaseMotion = MotionBridge.releaseStaged,
    this.guidePreference = const GuidePreference(),
  });
  // The page owns and disposes its controllers, including test fixtures.
  final bool meetingSetup;
  final List<String> initialFiles;
  final Transfer? sender;
  final Transfer? receiver;
  final DeviceProfile? profile;
  final MotionStage stageMotion;
  final MotionRelease releaseMotion;
  final GuidePreference guidePreference;
  final FilePicker pickFiles;

  @override
  State<FilePage> createState() => _FilePageState();
}

class _FilePageState extends State<FilePage> with WidgetsBindingObserver {
  final _files = <String, ({XFile file, int bytes})>{};

  final _share = SharedFiles();
  late final _motion = MotionPhotos(check: _selectedSource);
  int _motionRevision = 0;
  Future<void> _inspection = Future.value();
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
  int _page = 1;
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
        _go(2, videoPreset: action == 'camera');
      }
    } on Exception {
      /* Launcher shortcuts are optional. */
    }
  }

  Future<void> _initialize() async {
    await Future.wait([_profile.initialize(), _loadDestination()]);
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
      setState(() {
        _page = 4;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _mediaKey.currentState?.openDevices();
      });
      return;
    }
    if (_page == 1 && _receiver.available && !_receiver.receiving) {
      _toggle?.call(true);
    }
    if (_transfer.available && !_transfer.sending && !_hasScanned) _search();
  }

  void _guide() {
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
    if (_page != 0 ||
        !_transfer.available ||
        _transfer.sending ||
        _transfer.scanning) {
      return;
    }
    _hasScanned = true;
    _discovery = _transfer.retryBatch == null;
    _hiddenTx = null;
    unawaited(_transfer.scan());
  }

  Future<void> _settings() async {
    if (!_profile.ready) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DeviceSettings(
          profile: _profile,
          editable: !_receiver.receiving && !_locked && !_accepting,
          onGettingStarted: _guide,
          trustFirst: true,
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
        _page = 2;
      });
      return;
    }
    if (section == Section.history) {
      _historyPage();
      return;
    }
    setState(() {
      _page = 0;
      _section = section;
    });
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

  Future<void> _pickLivePhotos() async {
    if (_locked) return;
    setState(() => _busy = true);
    try {
      final paths = await MotionBridge.pickPhotos();
      if (paths.isEmpty) return;
      if (!mounted ||
          paths.length.isOdd ||
          paths.length + _files.length > 512) {
        unawaited(MotionBridge.releasePicked(paths));
        if (!mounted) return;
        _notify(tr('每张实况照片包含两个文件。请分批选择，每次最多 512 个文件。'));
        return;
      }
      _motion.fromPhotoKit(paths);
      await _addFiles(paths.map(XFile.new).toList());
    } catch (error) {
      if (mounted) _notify(motionError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick({bool media = false}) async {
    if (_locked) return;
    setState(() => _busy = true);
    try {
      final selected = await (Platform.isAndroid
          ? _share.pickAndroid(media: media)
          : Platform.isIOS
          ? _share.pickOnIOS(context, widget.pickFiles, media: media)
          : widget.pickFiles());
      if (mounted) await _addFiles(selected);
    } on Exception {
      if (mounted) _notify(tr('无法打开文件选择器，请重试。'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(List<XFile> items) async {
    if (!mounted ||
        _locked ||
        _receiver.offer != null ||
        ModalRoute.of(context)?.isCurrent != true) {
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
    final added = <String>[];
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
        if (motionCandidate(file.path)) added.add(file.path);
      } on Exception {
        _release([file.path]);
        failed++;
      }
    }
    if (!mounted) return;
    if (_files.isNotEmpty) {
      if (_receiver.receiving && !_receiver.downloading) _toggle?.call(false);
      _page = 0;
      _section = Section.files;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    _transfer.selectionChanged();
    if (added.isNotEmpty) _inspection = _identifyMotion(added);
    if (failed > 0) _notify(tr('有 {0} 项未加入。请选择可读取的普通文件，每次最多 512 个。', [failed]));
    if (start &&
        _files.isNotEmpty &&
        _transfer.available &&
        _transfer.peers.isEmpty) {
      _search();
    }
  }

  Future<bool> _selectedSource(String path) async {
    final item = _files[path];
    if (item == null) return false;
    // Native code validates and owns the Android content descriptor.
    if (item.file is DescriptorSelection) return true;
    return matchesReceivedFile(
      path,
      expectedName: item.file.name,
      expectedSize: item.bytes,
    );
  }

  // Original transfers never wait on discovery. Format changes wait for the
  // current inspection, while the selection is locked against new additions.
  Future<void> _identifyMotion(List<String> added) async {
    final revision = ++_motionRevision;
    bool cancelled() => !mounted || _motionRevision != revision;
    await _motion.add(_files.keys.toList(), cancelled: cancelled);
    if (cancelled()) return;
    setState(() {});
    if (!Platform.isWindows || added.isEmpty || _locked) return;
    final companions = await _motion.companions(
      added,
      _files.keys,
      capacity: 512 - _files.length,
      cancelled: () => cancelled() || _locked,
    );
    if (companions.isEmpty || cancelled() || _locked) return;
    setState(() {
      for (final file in companions.entries) {
        _files[file.key] = (file: XFile(file.key), bytes: file.value);
      }
      _transfer.selectionChanged();
    });
    _notify(tr('已加入 {0} 个实况配对文件，请在发送前核对。', [companions.length]));
  }

  void _release(List<String> paths) {
    _motionRevision++;
    _motion.remove(paths);
    unawaited(MotionBridge.releasePicked(paths));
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
    if (_files.isNotEmpty) _inspection = _identifyMotion(const []);
  }

  final _scroll = ScrollController();
  Offer? _lastOffer;
  String? _destination;
  Future<void> _loadDestination() async {
    if (_desktop) {
      try {
        final folder = await getDownloadsDirectory();
        if (folder != null &&
            await folder.exists() &&
            mounted &&
            _receiver.preferredDirectory == null) {
          setState(() => _receiver.preferredDirectory = folder.path);
        }
      } catch (_) {}
      return;
    }
    if (!Platform.isIOS && !Platform.isAndroid) return;
    try {
      final value = await mobileFolder('folder');
      if (mounted) {
        setState(() {
          _destination = value;
          _receiver.externalFolder = value != null;
        });
      }
    } catch (_) {
      if (mounted) _notify(tr('无法选择文件夹，请检查权限。'));
    }
  }

  Future<void> _pickDestination() async {
    if (_accepting || _receiver.downloading) {
      _notify(tr('请等待接收完成'));
      return;
    }
    try {
      if (_desktop) {
        final value = await getDirectoryPath(confirmButtonText: tr('保存到这里'));
        if (mounted && value != null) {
          setState(() => _receiver.preferredDirectory = value);
        }
        return;
      }
      final value = await mobileFolder('chooseFolder');
      if (value != null && mounted) {
        setState(() {
          _destination = value;
          _receiver.externalFolder = true;
        });
      }
    } catch (_) {
      if (mounted) _notify(tr('无法选择文件夹，请检查权限。'));
    }
  }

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

    _receiver.addListener(_changed);
    _receiver.copyFailed = () {
      if (mounted) _notify(tr('自动另存失败，文件已保留在应用内。请检查目录授权和剩余空间。'));
    };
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
    _receiver.copyFailed = null;
    _receiver.removeListener(_changed);
    _receiver.dispose();
    _profile.dispose();
    _history.dispose();
    _release(_files.keys.toList());
    _share.dispose();
    super.dispose();
  }

  final _fileScreen = ScreenAwake();
  Transfer? _focused;
  bool _wasSending = false, _wasReceiving = false;
  void _collapse() => setState(() => _focused = null);

  HistoryEntry? _seenSend, _seenReceive, _result;
  void _finishResult() {
    if (mounted) setState(() => _result = null);
  }

  void _showOutcome(Transfer task, HistoryEntry entry) {
    final sent = !entry.incoming;
    final ok = entry.result == HistoryResult.completed;
    if (sent && ok) {
      _release(_files.keys.toList());
      _files.clear();
    }
    if (sent &&
        entry.result == HistoryResult.partial &&
        task.retryBatch != null) {
      final keep = StagedMotionFile.sources(task.retryBatch!.outstanding);
      final done = _files.keys.where((k) => !keep.contains(k)).toList();
      _release(done);
      _files.removeWhere((k, v) => !keep.contains(k));
    }
    if (entry.result == HistoryResult.cancelled ||
        entry.result == HistoryResult.rejected ||
        _focused != task) {
      final msg = task.status;
      if (msg != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(behavior: SnackBarBehavior.floating, content: Text(msg)),
            );
          }
        });
      }
      return;
    }
    _result = entry;
  }

  void _changed() {
    if (_seenSend != _transfer.latestResult) {
      _seenSend = _transfer.latestResult;
      if (_seenSend != null) _showOutcome(_transfer, _seenSend!);
    }
    if (_seenReceive != _receiver.latestResult) {
      _seenReceive = _receiver.latestResult;
      if (_seenReceive != null) _showOutcome(_receiver, _seenReceive!);
    }

    if ((_transfer.sending && !_wasSending) ||
        (_receiver.downloading && !_wasReceiving)) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
    }
    if ((_transfer.sending && !_wasSending) ||
        (_receiver.downloading && !_wasReceiving) ||
        _receiver.offer != null) {
      _result = null;
    }
    if (_transfer.sending && !_wasSending) _focused = _transfer;
    if (_receiver.downloading && !_wasReceiving) _focused = _receiver;
    _wasSending = _transfer.sending;
    if (_wasReceiving && !_receiver.downloading && _page != 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _page != 1 &&
            _receiver.receiving &&
            !_receiver.downloading) {
          _toggle?.call(false);
        }
      });
    }
    _wasReceiving = _receiver.downloading;
    if (_focused != null && !_focused!.sending && !_focused!.downloading) {
      _focused = null;
    }

    final task = _transfer.sending
        ? _transfer
        : _receiver.downloading
        ? _receiver
        : null;
    _fileScreen.set(task != null);
    ForegroundTasks.transfer(
      task == null ? null : ((task.progress?.fraction ?? 0) * 100).floor(),
      checking: task?.progress?.phase == 'hash',
    );
    final offer = _receiver.offer;
    if (offer != null && offer != _lastOffer) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      _page = 1;
      _section = Section.files;
      _hiddenRx = null;
      // Keep the decision visible even from the bottom of a narrow screen.
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    if (offer != null) _focused = null;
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
    final originals = retry ?? _files.values.map((item) => item.file).toList();
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    setState(() => _confirming = true);
    var files = originals;
    var submitted = false;
    try {
      String? message;
      final pref = v2Prefs.motion;
      if (retry == null &&
          pref.mode != MotionSendMode.original &&
          originals.any((file) => motionCandidate(file.path))) {
        final plan = await showDialog<MotionSendPlan>(
          context: context,
          barrierDismissible: false,
          builder: (_) => PrepareMotionSend(
            preference: pref,
            files: originals,
            photos: _motion,
            inspection: _inspection,
            stage: widget.stageMotion,
            release: widget.releaseMotion,
            // QR verification already queried this peer's pinned /info.
            peerTarget: () async =>
                peer.motionTarget ??
                (expiresAt != null || peer.fingerprint.isEmpty
                    ? null
                    : await MotionBridge.peerTarget(
                        peer.endpoint,
                        peer.fingerprint,
                      )),
          ),
        );
        if (plan == null) return;
        files = plan.files;
        if (!mounted) return;
        message = motionReviewMessage(plan);
        if (pref.mode == MotionSendMode.smart &&
            plan.target == null &&
            _motion.photos.isNotEmpty) {
          message = tr('未获知接收设备支持的格式，将发送原件。');
        }
      }
      final entries = [
        for (final file in files)
          (
            name: file.name,
            size: file is StagedMotionFile
                ? file.bytes
                : _files[file.path]!.bytes,
          ),
      ];
      final approved = await Navigator.of(context).push<SendBatch>(
        MaterialPageRoute<SendBatch>(
          fullscreenDialog: true,
          builder: (ctx) => FutureBuilder<void>(
            future: _inspection,
            builder: (_, _) {
              final batch = SendBatch(
                peer,
                files,
                expiresAt,
                selection: _motion,
              );
              return TransferReview(
                name: _peerLabel(peer),
                kind: peer.icon,
                files: entries,
                selections: batch.files,
                motion: batch.photos,
                motionMessage: message,
                pin: peer.fingerprint,
                trusted: _profile.isTrusted(peer.fingerprint),
                retry: retry != null,
                warning: _changedPin(peer.alias, peer.fingerprint)
                    ? _pinWarning()
                    : null,
                approve: () => Navigator.pop(ctx, batch),
                decline: () => Navigator.pop(ctx),
              );
            },
          ),
        ),
      );
      if (!mounted || approved == null || _busy || _transfer.sending) return;
      if (expiresAt != null && !DateTime.now().isBefore(expiresAt)) {
        _notify(tr('收件码已过期，请重新扫码。'));
        return;
      }
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _hiddenTx = null;
      _discovery = false;
      submitted = true;
      await _transfer.sendBatch(approved);
    } finally {
      // A cancelled retry still belongs to Transfer until the selection changes.
      if (!submitted && retry == null) {
        unawaited(StagedMotionFile.release(files));
      }
      if (mounted) setState(() => _confirming = false);
    }
  }

  Future<void> _scanCode() async {
    if (!_profile.ready || _locked) return;
    if (_transfer.scanning) _transfer.stop();
    final match = await scanReceiveCode(context);
    if (mounted && match != null) {
      if (_files.isEmpty) await _chooseSource();
      if (!mounted || _files.isEmpty) return;
      await _confirm(match.peer, expiresAt: match.expiresAt);
    }
  }

  Future<void> _invitePhone([SendBatch? retry]) async {
    if (!_profile.ready || _locked) return;
    if (_transfer.scanning) _transfer.stop();
    final match = await invitePhone(context, _transfer.alias);
    if (!mounted || match == null) return;
    if (_files.isEmpty) await _chooseSource();
    if (!mounted || _files.isEmpty) return;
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

  final _mediaKey = GlobalKey<MediaPreviewPageState>();
  int _liveMask = 0;
  bool _phoneCall = false;
  void _go(int i, {bool? videoPreset}) {
    if (_page == i) return;
    if (_receiver.offer != null && i != 1) {
      _notify(tr('请先处理收件请求'));
      return;
    }
    if (i == 2) {
      if (!supportsMediaPreview) {
        _notify(tr('此平台暂不支持音视频共享'));
        return;
      }
      if (_transfer.scanning) _transfer.stop();
      if (!_preview) _select(Section.preview);
      if (_preview && _receiver.receiving && !_receiver.downloading) {
        _toggle?.call(false);
      }
      if (_preview) {
        setState(() {
          _page = i;
          if (videoPreset != null) _videoPreset = videoPreset;
        });
      }
      return;
    }
    if (!_desktop) _mediaKey.currentState?.leaveTab();
    if (i != 1 && _receiver.receiving && !_receiver.downloading) {
      _toggle?.call(false);
    }
    if (i != 0 && _transfer.scanning) _transfer.stop();
    setState(() {
      _page = i;
      _section = Section.files;
      if (_mediaKey.currentState?.engaged != true) {
        _preview = false;
        _phoneCall = false;
        _videoPreset = null;
      }
    });
    if (i == 1 &&
        _receiver.available &&
        !_receiver.receiving &&
        _profile.ready) {
      _toggle?.call(true);
    }
    if (i == 0 && !_locked) _search();
  }

  Future<void> _historyPage() async {
    var directory = _receiver.preferredDirectory;
    if (Platform.isIOS || Platform.isAndroid) {
      try {
        directory = (await inboxFolder()).path;
      } on Exception {
        // Opaque provider receipts can still resolve independently.
      }
      if (!mounted) return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => HistoryView(
          history: _history,
          resend: (path) {
            Navigator.pop(ctx);
            _import([XFile(path)]);
          },
          trustAction: (entry) {
            final identity = HistoryEntry.sessionIdentity[entry];
            if (identity == null ||
                !_profile.persistent ||
                identity.pin == _profile.fingerprint ||
                _profile.isTrusted(identity.pin)) {
              return null;
            }
            return () => _trust(entry.peer, identity.icon, identity.pin);
          },
          unified: true,
          directory: directory,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = _page == 2;
    final focus = _focused;
    final request = _receiver.offer;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: focus != null || request != null || _result != null,
          child: V2Frame(
            collapseProgress: focus == null ? null : _collapse,
            page: _page,
            select: _go,
            liveMask: _liveMask,
            immersive: media && _phoneCall,
            onHistory: _desktop ? _historyPage : null,
            receiving: _receiver.receiving,
            request: _receiver.offer != null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_preview ||
                    ((_desktop || widget.meetingSetup) && _profile.ready))
                  Offstage(
                    offstage: !media,
                    child: TickerMode(
                      enabled: media,
                      child: MediaPreviewPage(
                        key: _mediaKey,
                        onLiveMask: (mask) {
                          if (mounted && mask != _liveMask) {
                            setState(() => _liveMask = mask);
                          }
                        },
                        onEnded: () {
                          if (mounted) {
                            setState(() {
                              _preview = _page == 2;
                            });
                          }
                        },
                        onAccepted: () {
                          if (mounted && !_preview) {
                            setState(() => _preview = true);
                          }
                        },
                        visible:
                            media &&
                            focus == null &&
                            request == null &&
                            _result == null,
                        onPhoneCall: (showing) {
                          if (mounted && showing != _phoneCall) {
                            setState(() => _phoneCall = showing);
                          }
                        },
                        onMinimize: () => _go(1),
                        embedded: true,
                        alias: _transfer.alias,
                        phone: Platform.isAndroid,
                        videoPreset: _videoPreset,
                        hasRequest: _receiver.offer != null,
                        onClose: () => setState(() {
                          _preview = false;
                          _page = 0;
                          _phoneCall = false;
                          _videoPreset = null;
                        }),
                      ),
                    ),
                  ),
                if (!media)
                  _page == 4
                      ? ScrollConfiguration(
                          behavior: ScrollConfiguration.of(
                            context,
                          ).copyWith(scrollbars: false),
                          child: _preferences(),
                        )
                      : _filesBody(context),
              ],
            ),
          ),
        ),
        if (request != null)
          _incoming(request)
        else if (focus != null)
          TransferActivity(
            task: focus,
            send: focus == _transfer,
            collapse: _collapse,
          )
        else if (_result case final entry?)
          _resultPage(entry),
      ],
    );
  }

  Widget _resultPage(HistoryEntry entry) {
    final tx = entry.incoming ? _receiver : _transfer;
    final ok = entry.result == HistoryResult.completed;
    final bytes = entry.files.fold<int>(0, (n, f) => n + (f.size ?? 0));
    final ms = entry.elapsedMs;
    final title = ok
        ? (entry.incoming ? tr('接收完成') : tr('发送完成'))
        : entry.completed > 0
        ? tr('部分完成')
        : tr('传输中断');
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finishResult();
      },
      child: Material(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      ok
                          ? Icons.check_circle_rounded
                          : Icons.error_outline_rounded,
                      size: 80,
                      color: ok
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(height: 18),
                    Text(
                      title,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr(entry.incoming ? '来自 {0}' : '发往 {0}', [entry.peer]),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 28),
                    if (entry.completed > 0) ...[
                      entryThumbnail(entry, explicit: true, dimension: 56),
                      const SizedBox(height: 8),
                      Text(
                        entry.completed == 1
                            ? entry.files.single.name
                            : tr('{0} 个文件', [entry.completed]),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                    if (entry.files.isNotEmpty &&
                        entry.files.every((f) => f.size != null))
                      Text(
                        sizeLabel(bytes),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (entry.hasSentMotion)
                      entry.completed == 1
                          ? SentMotionBadge(entry.files.single)
                          : MotionLabel(entry: entry),
                    if (entry.incoming)
                      ReceivedMotion(
                        entry,
                        explicit: true,
                        builder: (album) {
                          final photos =
                              album?.photos.toList() ?? const <MotionPhoto>[];
                          if (photos.length == 1) {
                            return MotionBadge(photos.single);
                          }
                          return MotionBatchButton(photos: photos);
                        },
                      ),
                    if (entry.completed == 1 &&
                        entry.incoming &&
                        entry.files.single.path != null)
                      ReceivedFileActions(
                        path: entry.files.single.path!,
                        expectedName: entry.files.single.name,
                        expectedSize: entry.files.single.size,
                        centered: true,
                      ),
                    if (entry.completed > 1)
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(builder: (_) => BatchView(entry)),
                        ),
                        icon: const Icon(Icons.format_list_bulleted),
                        label: Text(tr('查看 {0} 个文件', [entry.completed])),
                      ),
                    if (!ok && tx.status != null) _status(tx),
                    if (ms > 0 && ok) ...[
                      const SizedBox(height: 20),
                      Text(
                        [
                          tr('{0} 秒', [(ms / 1000).toStringAsFixed(1)]),
                          if (bytes > 0)
                            '${sizeLabel((bytes * 1000 / ms).round())}/s',
                        ].join(' · '),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: 224,
                      child: FilledButton(
                        onPressed: _finishResult,
                        child: Text(tr('完成')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _filesBody(BuildContext context) {
    final offer = _receiver.offer;
    final receiving = _page == 1;
    final rx = _receiver;
    final tx = _transfer;
    final selected = _files.isNotEmpty;
    final content = <Widget>[
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (receiving && rx.available)
            Semantics(
              identifier: 'receiver-profile-${_profile.storageState}',
              child: IconButton(
                icon: Icon(Icons.qr_code_rounded, semanticLabel: tr('二维码')),
                onPressed:
                    rx.receiving && rx.fingerprint != null && !rx.downloading
                    ? () => showReceiveCode(
                        context,
                        rx,
                        reverse: canScanReceiveCode ? _scanDesktop : null,
                      )
                    : null,
              ),
            ),
          if (!_desktop || MediaQuery.sizeOf(context).width <= 760)
            cornerAction(
              Icon(Icons.history, semanticLabel: tr('传输历史')),
              _historyPage,
            ),
        ],
      ),
      if (offer == null && (receiving ? rx.downloading : tx.sending))
        FilledButton.tonalIcon(
          onPressed: () => setState(() => _focused = receiving ? rx : tx),
          icon: const Icon(Icons.open_in_full),
          label: Text(tr('查看传输进度')),
        ),

      if (rx.latestResult == null &&
          receiving &&
          !rx.downloading &&
          rx.status != null &&
          offer == null &&
          rx.status != _hiddenRx &&
          rx.status != tr('已停止接收。') &&
          (!rx.receiving || rx.downloading || rx.completedFiles > 0))
        _status(rx),
      if (tx.latestResult == null &&
          !receiving &&
          !tx.sending &&
          tx.status != null &&
          !_discovery &&
          tx.status != _hiddenTx)
        _status(tx),
      if (offer == null && !receiving) ...[
        if (_packing) Text(tr("正在打包文件夹…")),
        const SizedBox(height: 14),
        _wrapDrop(_sources()),
        if (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS)
          Align(
            child: TextButton.icon(
              onPressed: _locked ? null : _pickLivePhotos,
              icon: const Icon(Icons.motion_photos_on_rounded, size: 19),
              label: Text(tr('从「照片」选择实况照片')),
            ),
          ),
        if (selected || !tx.available) _selection(),
        if (tx.available) _devices(),
        if (!tx.available) Text(tr('未加载文件传输组件。请安装包含 EasyLink Core 的版本。')),
      ],
    ];
    final insets = pageInsets(context);
    if (receiving && offer == null) {
      return CustomScrollView(
        key: ValueKey(_page),
        controller: _scroll,
        slivers: [
          SliverPadding(
            padding: insets.copyWith(bottom: 0),
            sliver: SliverList.list(children: content),
          ),
          SliverPadding(
            padding: insets.copyWith(top: 0, bottom: 0),
            sliver: SliverFillRemaining(
              hasScrollBody: false,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: _receiveBody(),
              ),
            ),
          ),
        ],
      );
    }
    return ListView(
      key: ValueKey(_page),
      controller: _scroll,
      padding: insets,
      children: content,
    );
  }

  bool get _desktopPicker =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS;

  Widget _sources({bool choosing = false}) {
    final c = Theme.of(context).colorScheme;
    final mobile = MediaQuery.sizeOf(context).width <= 760;
    if (_desktopPicker) {
      return FilledButton(
        onPressed: _locked ? null : () => _pick(),
        onLongPress: _locked ? null : _folder,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(156),
          padding: const EdgeInsets.all(24),
          foregroundColor: c.primary,
          backgroundColor: _hover ? c.primaryContainer : c.surfaceContainerLow,
          side: BorderSide(
            color: _hover ? c.primary : c.outlineVariant,
            width: _hover ? 2 : 1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _hover ? Icons.file_download_outlined : Icons.upload_file_rounded,
              size: 36,
            ),
            const SizedBox(height: 12),
            Text(
              _hover ? tr('松开鼠标添加文件') : tr('将文件拖到这里，或点击选择文件'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }
    Widget tile(bool photos) {
      final color = photos
          ? (c.brightness == Brightness.light
                ? const Color(0xff325ba2)
                : const Color(0xffb0c9ff))
          : c.primary;
      return Expanded(
        child: FilledButton(
          onPressed: _locked
              ? null
              : () {
                  if (choosing) {
                    Navigator.pop(context, photos);
                  } else {
                    _pick(media: photos);
                  }
                },
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.all(8),
            minimumSize: Size(0, mobile || choosing ? 112 : 142),
            foregroundColor: color,
            backgroundColor: photos
                ? Color.alphaBlend(const Color(0x267297ef), c.surface)
                : c.primaryContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Glyph(photos ? 'image' : 'file-text', size: 32, color: color),
              const SizedBox(height: 10),
              Text(
                photos ? tr('媒体') : tr('文件'),
                style: TextStyle(
                  fontSize: mobile ? 16 : 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(children: [tile(false), const SizedBox(width: 14), tile(true)]);
  }

  Future<void> _chooseSource() async {
    if (_desktopPicker) return _pick();
    final media = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('选择文件')),
        content: SizedBox(width: 380, child: _sources(choosing: true)),
      ),
    );
    if (mounted && media != null) await _pick(media: media);
  }

  List<Peer> get _visiblePeers {
    final list = _transfer.peers
        .where(
          (p) =>
              p.fingerprint != _receiver.fingerprint &&
              p.fingerprint != _profile.fingerprint,
        )
        .toList();
    return [
      ...list.where((p) => _profile.isTrusted(p.fingerprint)),
      ...list.where((p) => !_profile.isTrusted(p.fingerprint)),
    ];
  }

  String _peerLabel(Peer peer) {
    final list = _visiblePeers;
    final idx = list.indexWhere((e) => e.fingerprint == peer.fingerprint);
    return idx < 0
        ? peer.alias
        : displayNames([_profile.alias, ...list.map((e) => e.alias)])[idx + 1];
  }

  String get _localLabel => displayNames([
    _profile.alias,
    ..._visiblePeers.map((e) => e.alias),
  ]).first;
  Widget _devices() {
    final peers = _visiblePeers;
    final searching = _transfer.scanning;
    final labels = displayNames([_profile.alias, ...peers.map((e) => e.alias)]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 20),
        NearbyHeader(
          title: tr('附近设备'),
          searching: searching,
          refresh: _locked ? null : _search,
          scanLabel: _desktop ? tr('让手机扫码接收') : tr('扫码发送'),
          scan: _locked || (!canScanReceiveCode && !_desktop)
              ? null
              : () async {
                  if (_desktop) {
                    await _invitePhone();
                  } else {
                    await _scanCode();
                  }
                },
        ),
        const SizedBox(height: 8),
        if (peers.isEmpty && !searching)
          EmptyNearby(_diagnose)
        else
          NearbyGrid([
            for (final (i, p) in peers.indexed)
              NearbyCard(
                name: p.alias,
                label: _profile.noteFor(p.fingerprint).isEmpty
                    ? labels[i + 1]
                    : '${_profile.noteFor(p.fingerprint)} · ${labels[i + 1]}',
                kind: p.icon,
                trusted: _profile.isTrusted(p.fingerprint),
                changed: _changedPin(p.alias, p.fingerprint),
                onTap: _locked || !_profile.ready ? null : () => _choosePeer(p),
              ),
          ]),
      ],
    );
  }

  List<Widget> _receiveBody() {
    final rx = _receiver;
    final on = rx.receiving;

    return [
      const SizedBox(height: 24),
      Beacon(on),
      Center(
        child: TextButton(
          onPressed: _profile.ready ? _rename : null,
          child: Text(
            _localLabel,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: _desktop ? 46 : 40,
              height: 1.2,
            ),
          ),
        ),
      ),
      const SizedBox(height: 24),
      if (!rx.available) Text(tr('未加载文件传输组件。请安装包含 EasyLink Core 的版本。')),
      if (rx.available && !on && _profile.ready && rx.status != null)
        Center(
          child: FilledButton.tonal(
            onPressed: () => _toggle?.call(true),
            child: Text(tr('开启接收')),
          ),
        ),
    ];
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
      tint: success ? Colors.transparent : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_result == null || !success)
            Text(tx.status!, textAlign: TextAlign.center),
          if (progress != null && _result == null) ...[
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
            if (!active)
              LinearProgressIndicator(
                value: progress.fraction,
                semanticsLabel: progress.label,
              ),
            const SizedBox(height: 8),
            if (progress.phase == 'hash')
              Text(
                '${sizeLabel(progress.bytes)} / ${sizeLabel(progress.total)}',
              )
            else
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
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              if (batch != null && batch.expiresAt == null && !tx.scanning)
                TextButton.icon(
                  onPressed: _locked
                      ? null
                      : () => _confirm(
                          batch.resolve(_transfer.peers),
                          retry: batch.outstanding,
                        ),
                  icon: const Icon(Icons.refresh),
                  label: Text(tr('重传未确认的 {0} 个文件', [batch.outstanding.length])),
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
              if (_result == null &&
                  saved != null &&
                  !active &&
                  tx.completedFiles == 1)
                ReceivedFileActions(path: saved),
              if (_result == null &&
                  saved != null &&
                  !active &&
                  tx.completedFiles > 1 &&
                  !_preview)
                TextButton.icon(
                  onPressed: _historyPage,
                  icon: const Icon(Icons.history),
                  label: Text(tr('查看已收文件')),
                ),
              if (_result == null &&
                  success &&
                  pin != null &&
                  _profile.persistent &&
                  pin != _profile.fingerprint)
                _profile.isTrusted(pin)
                    ? Chip(
                        avatar: Icon(Icons.verified_user_outlined),
                        label: Text(tr('已信任的设备')),
                      )
                    : TextButton.icon(
                        onPressed: () {
                          _trust(
                            peer?.alias ?? sender!.alias,
                            peer?.icon ?? sender!.icon,
                            pin,
                          );
                        },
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
    final pair = _motion.manualPair(_files.keys);
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('已选 {0} 个文件 · {1}', [_files.length, sizeLabel(_total)]),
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
              final photo = _motion[item.file.path];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: FileThumbnail(
                  name: item.file.name,
                  selection: item.file,
                  size: item.bytes,
                ),
                title: Text(
                  item.file.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: photo == null
                    ? Text(sizeLabel(item.bytes))
                    : Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(sizeLabel(item.bytes)),
                          MotionBadge(
                            photo,
                            enabled: !_locked,
                            removePair: photo.video == null
                                ? null
                                : () {
                                    if (!_locked) {
                                      _remove([photo.path, photo.video!]);
                                    }
                                  },
                          ),
                        ],
                      ),
                trailing: IconButton(
                  tooltip: tr('移除 {0}', [item.file.name]),
                  onPressed: _locked ? null : () => _remove([item.file.path]),
                  icon: const Icon(Icons.close_rounded),
                ),
              );
            },
          ),
          MotionBatchButton(photos: _motion.photos.toList(), enabled: !_locked),
          if (pair != null) PairMotionButton(pair, enabled: !_locked),
        ],
      ),
    );
  }

  String get _destinationLabel => _desktop
      ? (_receiver.preferredDirectory ?? tr('每次接收时选择'))
      : (_destination ??
            (Platform.isAndroid ? tr('下载') : tr('应用内 / EasyLink')));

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
    if (_files.isEmpty) await _chooseSource();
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
  Future<void> _rename() async {
    if (!_profile.ready ||
        _locked ||
        _accepting ||
        _receiver.downloading ||
        _receiver.offer != null ||
        _mediaKey.currentState?.engaged == true) {
      _notify(tr('请先完成当前操作'));
      return;
    }
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AliasDialog(_profile.alias),
    );
    if (!mounted || name == null || name == _profile.alias) return;
    if (_receiver.offer != null ||
        _receiver.downloading ||
        _locked ||
        _accepting) {
      _notify(tr('请先完成当前操作'));
      return;
    }
    final restart = _receiver.receiving;
    if (restart) _receiver.stop();
    final ok = await _profile.update(alias: name, icon: _profile.icon);
    if (!mounted) return;
    setState(_applyProfile);
    if (!ok) _notify(tr('无法保存设备名称'));
    if (restart && mounted && !_receiver.receiving) _toggle?.call(true);
  }

  void _detail(String title, Widget content) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            child: ListView(padding: pageInsets(ctx), children: [content]),
          ),
        ),
      ),
    );
  }

  Widget _preferences() {
    final c = Theme.of(context).colorScheme;
    Widget group(String title) => Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: c.onSurfaceVariant,
        ),
      ),
    );
    Widget row(
      String label,
      VoidCallback tap, {
      String? value,
      Widget? leading,
      VoidCallback? reset,
      Widget? trailing,
    }) => Material(
      color: c.surface,
      child: InkWell(
        onTap: tap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.outlineVariant)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 0),
          child: Row(
            children: [
              if (leading != null) ...[leading, const SizedBox(width: 10)],
              Expanded(
                child: Semantics(
                  container: leading != null,
                  identifier: leading == null ? null : "local-device-alias",
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              if (reset != null)
                IconButton(
                  onPressed: reset,
                  tooltip: tr('恢复默认位置'),
                  icon: const Icon(Icons.restore, size: 18),
                ),
              if (value != null)
                Expanded(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    style: TextStyle(color: c.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              const SizedBox(width: 8),
              trailing ??
                  Glyph('chevron-right', size: 17, color: c.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
    final lang = AppLanguage.instance.value;
    final host = Platform.isWindows
        ? 'Windows'
        : Platform.isIOS
        ? 'iOS'
        : Platform.isMacOS
        ? 'macOS'
        : Platform.isAndroid
        ? 'Android'
        : 'Linux';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: pageInsets(context).copyWith(top: 32, left: 20, right: 20),
          children: [
            row(
              _localLabel,
              _rename,
              leading: Portrait(_profile.alias),
              value: host,
            ),
            group(tr('通用')),
            row(
              tr('语言'),
              () async {
                final choice = await showDialog<String>(
                  context: context,
                  builder: (ctx) => SimpleDialog(
                    title: Text(tr('语言')),
                    children: [
                      for (final entry in {
                        'system': tr('跟随系统'),
                        'zh': '简体中文',
                        'en': 'English',
                      }.entries)
                        ListTile(
                          title: Text(entry.value),
                          trailing: entry.key == lang
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => Navigator.pop(ctx, entry.key),
                        ),
                    ],
                  ),
                );
                if (choice != null &&
                    !await AppLanguage.instance.select(choice) &&
                    mounted) {
                  _notify(tr('无法保存语言设置'));
                }
              },
              value: lang == 'system'
                  ? tr('跟随系统')
                  : lang == 'en'
                  ? 'English'
                  : '简体中文',
            ),
            row(tr('外观'), () async {
              final next = await showDialog<ThemeMode>(
                context: context,
                builder: (ctx) => SimpleDialog(
                  title: Text(tr('外观')),
                  children: [
                    for (final mode in ThemeMode.values)
                      ListTile(
                        title: Text(modeLabel(mode)),
                        trailing: mode == appearance.value
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () => Navigator.pop(ctx, mode),
                      ),
                  ],
                ),
              );
              if (next != null && mounted) {
                appearance.value = next;
                if (!await v2Prefs.save() && mounted) {
                  _notify(tr('无法保存偏好，本次修改仅在当前运行时生效。'));
                }
              }
            }, value: modeLabel(appearance.value)),
            row(
              tr('文件保存位置'),
              _pickDestination,
              value: _destinationLabel,
              reset:
                  (_desktop ? _receiver.preferredDirectory : _destination) ==
                      null
                  ? null
                  : () async {
                      if (_receiver.downloading || _accepting) return;
                      try {
                        if (!_desktop) await mobileFolder('resetFolder');
                        if (mounted) {
                          setState(() {
                            _receiver.preferredDirectory = null;
                            _destination = null;
                            _receiver.externalFolder = false;
                          });
                          if (_desktop) unawaited(_loadDestination());
                        }
                      } catch (_) {
                        if (mounted) _notify(tr('无法选择文件夹，请检查权限。'));
                      }
                    },
            ),
            row(tr('实况照片设置'), () async {
              final choice = await motionSettings(context, v2Prefs.motion);
              if (choice == null || !mounted) return;
              setState(() => v2Prefs.motion = choice);
              if (!await v2Prefs.save() && mounted) {
                _notify(tr('无法保存偏好，本次修改仅在当前运行时生效。'));
              }
            }, value: motionSendLabel(v2Prefs.motion)),
            group(tr('设备')),
            if (_desktop)
              row(tr('会议设备'), () => _mediaKey.currentState?.openDevices()),
            row(tr('可信设备'), _settings, value: '${_profile.trusted.length}'),
            row(
              tr('音视频设置'),
              () async {
                await mediaOptions(context, active: _liveMask != 0);
                if (mounted) {
                  setState(() {});
                  _mediaKey.currentState?.applyOptions();
                }
              },
              value: [
                qualityLabel(v2Prefs.height),
                v2Prefs.noise ? tr('降噪开启') : tr('降噪关闭'),
              ].join(' · '),
            ),
            group(tr('其他')),
            row(
              tr('高级选项'),
              () =>
                  _detail(tr('高级选项'), AdvancedTools(pin: _profile.fingerprint)),
            ),
            row(tr('使用帮助'), _guide),
            row(
              tr('检查更新'),
              () => checkNow(context),
              trailing: UpdateBadge(
                child: Glyph(
                  'chevron-right',
                  size: 17,
                  color: c.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 36),
            Center(
              child: Column(
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        'assets/brand/easylink.png',
                        width: 36,
                        height: 36,
                        excludeFromSemantics: true,
                      ),
                      const SizedBox(width: 10),
                      const Flexible(
                        child: Text(
                          'EasyLink',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'v$currentVersion',
                    style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _incoming(Offer offer) {
    final pin = offer.fingerprint;
    return TransferReview(
      key: ValueKey(offer.id),
      name: offer.alias,
      kind: offer.icon,
      files: offer.files,
      pin: pin,
      trusted: pin != null && _profile.isTrusted(pin),
      warning: pin != null && _changedPin(offer.alias, pin)
          ? _pinWarning()
          : null,
      destination: _destinationLabel,
      changeFolder: _desktop && !_accepting ? _pickDestination : null,
      approve: _accepting ? null : () => _accept(offer),
      decline: _accepting
          ? null
          : () {
              if (_receiver.offer == offer) _receiver.reject();
            },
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
