import 'v2.dart';
import 'sky.dart';
import 'dart:convert';
import 'background.dart';
import 'screen_awake.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCVideoView;
import 'package:qr_flutter/qr_flutter.dart';

import 'strings.dart';
import 'camera_card.dart';
import 'mac_output.dart';
import 'mac_output_card.dart';
import 'media_session.dart';
import 'media_signal.dart';
import 'microphone_card.dart';
import 'pairing.dart' show scanQrText;
import 'windows_camera.dart';
import 'windows_microphone.dart';

bool get supportsMediaPreview =>
    Platform.isAndroid || Platform.isWindows || Platform.isMacOS;

class MediaPreviewPage extends StatefulWidget {
  const MediaPreviewPage({
    super.key,
    required this.alias,
    required this.phone,
    this.files,
    this.embedded = false,
    this.videoPreset,
    this.hasRequest = false,
    this.onClose,
  });
  final bool? videoPreset;
  final Widget? files;
  final bool embedded;
  final bool hasRequest;
  final VoidCallback? onClose;
  final String alias;
  final bool phone;

  @override
  State<MediaPreviewPage> createState() => MediaPreviewPageState();
}

class MediaPreviewPageState extends State<MediaPreviewPage>
    with WidgetsBindingObserver {
  int _attempt = 0;
  bool get engaged =>
      _busy || _settingUp || (_session != null && !_session!.ended);
  bool _finding = false;
  int _generation = 0;
  void _stopSearch() {
    _generation++;
    _finding = false;
  }

  Map<String, String> _computers = {};
  Future<void> _discover() async {
    if (_finding || !widget.phone || !widget.embedded) return;
    final generation = ++_generation;
    setState(() => _finding = true);
    try {
      final found = await MediaHost.discoverComputers(
        context,
        active: () => mounted && generation == _generation,
        onFound: (id, offer) {
          if (mounted && generation == _generation) {
            setState(() => _computers[id] = offer);
          }
        },
      );
      if (mounted && generation == _generation) {
        setState(() => _computers = found);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _finding = false);
      }
    }
  }

  void applyOptions() {
    if (!mounted || engaged) return;
    setState(() {
      _height = v2Prefs.height;
      _noise = v2Prefs.noise;
    });
  }

  @override
  void didUpdateWidget(covariant MediaPreviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoPreset != widget.videoPreset && !engaged) {
      _stopSearch();
      _reset();
      unawaited(_discover());
    }
  }

  bool _busy = false;
  bool _camera = false;
  bool _outputCamera = false;
  int _height = 720;
  WindowsCamera? _windows;
  WindowsMicrophone? _audio;
  MacDevices? _mac;
  MacOutput? _macCamera;
  MacOutput? _macAudio;
  bool _microphone = false;
  bool _outputMicrophone = false;
  bool _noise = true;
  bool _echo = true;
  bool _gain = true;
  String? _error;
  MediaHost? _host;
  PreviewSession? _session;

  bool get _hasOutput =>
      _windows?.active == true ||
      _audio?.active == true ||
      _macCamera?.active == true ||
      _macAudio?.active == true;
  bool get _listeningBlocked =>
      _audio?.reserved == true || _macAudio?.reserved == true;
  bool get _settingUp =>
      _windows?.phase == CameraPhase.setup ||
      _macCamera?.phase == MacPhase.setup ||
      _macAudio?.phase == MacPhase.setup;

  @override
  void initState() {
    super.initState();
    _height = v2Prefs.height;
    _noise = v2Prefs.noise;
    if (widget.phone && widget.embedded) unawaited(_discover());
    _camera = widget.phone && widget.videoPreset == true;
    _microphone = widget.phone && widget.videoPreset == false;
    WidgetsBinding.instance.addObserver(this);
    if (!widget.phone && defaultTargetPlatform == TargetPlatform.macOS) {
      // A meeting covering the app produces Flutter's 'hidden' event too.
      // The host distinguishes that from an actual hide, sleep or lock.
      final devices = MacDevices()..onHidden(_suspend);
      _mac = devices;
      _macCamera = MacOutput(MacKind.video, devices, () {
        final feed = _feed();
        return feed == null ? null : MacFeed(feed.source, mirror: feed.mirror);
      })..addListener(_outputChanged);
      _macAudio = MacOutput(MacKind.audio, devices, () {
        final feed = _audioFeed();
        return feed == null
            ? null
            : MacFeed(
                feed.source,
                muted: feed.muted,
                muteEpoch: feed.muteEpoch,
              );
      })..addListener(_outputChanged);
      unawaited(_macCamera!.check());
      unawaited(_macAudio!.check());
    } else if (!widget.phone &&
        defaultTargetPlatform == TargetPlatform.windows) {
      _windows = WindowsCamera(_feed)..addListener(_outputChanged);
      _audio = WindowsMicrophone(_audioFeed)..addListener(_outputChanged);
      _checkWindowsDevices();
    }
  }

  CameraFeed? _feed() {
    final session = _session;
    if (session == null || !session.canOutputCamera) return null;
    final engine = session.rtc!;
    final track = engine.receivedVideo;
    final id = track?.id;
    final connection = engine.connectionId;
    if (track == null ||
        !track.enabled ||
        track.kind != 'video' ||
        id == null ||
        id.isEmpty ||
        connection == null ||
        connection == 'local') {
      return null;
    }
    return (
      source: (connection: connection, track: id, identity: track),
      mirror: session.mirror,
    );
  }

  MicrophoneFeed? _audioFeed() {
    final session = _session;
    if (session == null ||
        !session.canOutputMicrophone ||
        session.monitor ||
        session.monitorBusy) {
      return null;
    }
    final engine = session.rtc!;
    final track = engine.receivedAudio;
    final id = track?.id;
    final connection = engine.audioConnectionId;
    if (track == null ||
        !track.enabled ||
        track.kind != 'audio' ||
        id == null ||
        id.isEmpty ||
        connection == null ||
        connection.isEmpty ||
        connection == 'local') {
      return null;
    }
    return (
      source: (connection: connection, track: id, identity: track),
      muted: session.muted,
      muteEpoch: session.muteEpoch,
    );
  }

  void _outputChanged() {
    if (mounted) setState(() {});
  }

  // Both controllers ignore checks while installing, starting, stopping or
  // using an output. No return from Settings or a UAC prompt can start one.
  void _checkWindowsDevices() {
    unawaited(_windows?.check());
    unawaited(_audio?.check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _windows != null &&
        !_settingUp &&
        !_busy &&
        _session == null) {
      _checkWindowsDevices();
    }
    // A runtime permission prompt can briefly cause "inactive".
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.hidden && widget.phone)) {
      if (state != AppLifecycleState.detached &&
          _backgroundConsent &&
          ForegroundTasks.mediaReady &&
          _session?.active == true) {
        return;
      }
      _suspend();
    }
  }

  bool _backgroundConsent = false;
  void _notification(String action) {
    if (!mounted) return;
    final session = _session;
    if (action == 'stopMedia' || action == 'stopAll') session?.end();
    if (action == 'mute' && session != null && !session.muted) {
      unawaited(session.toggleMute());
    }
    if (action == 'cameraOff' && session != null && session.camera) {
      unawaited(session.stopOne(video: true));
    }
    if (action == 'unavailable' && _backgroundConsent) {
      _backgroundConsent = false;
      ForegroundTasks.media(0, false);
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        _suspend();
      }
    }
    if (mounted) setState(() {});
  }

  void _suspend() {
    if (!mounted) return;
    _session?.end(tr('已停止共享并断开设备。需要预览时请重新配对。'));
    if (_busy) _reset();
  }

  bool _dimmed = false;
  Future<void> _dim(bool enabled) async {
    if (!Platform.isAndroid || enabled == _dimmed) return;
    _dimmed = enabled;
    try {
      await ForegroundTasks.channel.invokeMethod<void>('dim', enabled);
    } on Exception {
      _dimmed = false;
    }
    if (mounted && enabled) {
      setState(() {});
    }
  }

  final _mediaScreen = ScreenAwake();
  void _clean() {
    unawaited(_dim(false));
    if (widget.phone) {
      _backgroundConsent = false;
      ForegroundTasks.mediaAction = null;
      ForegroundTasks.media(0, false);
    }
    _mediaScreen.set(false);
    _attempt++;
    unawaited(_windows?.stop());
    unawaited(_audio?.stop());
    unawaited(_macCamera?.stop());
    unawaited(_macAudio?.stop());
    _session?.dispose();
    _session = null;
    unawaited(_host?.close());
    _host = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _mac?.onHidden(null);
    _macCamera?.dispose();
    _macCamera = null;
    _macAudio?.dispose();
    _macAudio = null;
    _windows?.dispose();
    _windows = null;
    _audio?.dispose();
    _audio = null;
    _clean();
    super.dispose();
  }

  void _reset() {
    _clean();
    setState(() {
      _error = null;
      _busy = false;
      _camera = widget.phone && widget.videoPreset == true;
      _outputCamera = false;
      _height = 720;
      _microphone = widget.phone && widget.videoPreset == false;
      _outputMicrophone = false;
      _noise = v2Prefs.noise;
      _height = v2Prefs.height;
      _echo = _gain = true;
    });
  }

  Future<String?> _selectComputer(bool scan) =>
      scan ? scanQrText(context) : MediaHost.pickComputer(context);

  Future<void> _pair({bool scan = false, String? invitation}) async {
    if (_busy || _session != null || _settingUp) return;
    setState(_stopSearch);
    if (widget.phone && scan && invitation == null) {
      invitation = await scanQrText(context);
      if (!mounted || invitation == null || engaged) return;
    }
    final attempt = ++_attempt;
    setState(() {
      _busy = true;
      _error = null;
    });
    bool cancelled() => !mounted || attempt != _attempt;
    try {
      final MediaSignal signal;
      if (widget.phone) {
        final code = invitation ?? await _selectComputer(scan);
        if (code == null || cancelled()) return;
        signal = await MediaSignal.connect(code, alias: widget.alias);
      } else {
        final host = await MediaHost.create(alias: widget.alias);
        if (cancelled()) {
          await host.close();
          return;
        }
        setState(() => _host = host);
        signal = await host.accept();
      }
      if (cancelled()) {
        await signal.close();
        return;
      }
      _session = PreviewSession(
        phone: widget.phone,
        remoteAlias: signal.remoteAlias,
        checkCode: signal.checkCode,
        messages: signal.messages,
        send: signal.send,
        disconnect: signal.close,
      )..addListener(_refresh);
    } on FormatException {
      if (!cancelled()) _error = tr('请扫描电脑上的音视频配对码。文件收件码不能用于预览。');
    } catch (_) {
      if (cancelled()) return;
      _error = _host != null && !DateTime.now().isBefore(_host!.expiresAt)
          ? tr('配对已过期，请重新生成配对码。')
          : tr('配对失败。请确认两端在同一局域网，允许本地网络访问，再重试。');
    } finally {
      if (!cancelled()) {
        unawaited(_host?.close());
        setState(() {
          _host = null;
          _busy = false;
        });
      }
    }
  }

  void _refresh() {
    if (_session?.active != true) {
      unawaited(_dim(false));
    }
    _mediaScreen.set(
      widget.phone &&
          (_session?.active == true ||
              _session?.phase == PreviewPhase.connecting),
    );
    if (widget.phone) {
      final s = _session;
      ForegroundTasks.mediaAction = _notification;
      if (s != null && s.active && _backgroundConsent) {
        ForegroundTasks.media(
          (s.camera ? 2 : 0) | (s.microphone ? 4 : 0),
          s.muted,
        );
      } else {
        ForegroundTasks.media(0, false);
      }
    }
    _audio?.reconcile();
    _windows?.reconcile();
    _macAudio?.reconcile();
    _macCamera?.reconcile();
    if (mounted) setState(() {});
  }

  Future<void> _openSettings() async {
    try {
      await const MethodChannel(
        'io.easylinklabs.easylink/settings',
      ).invokeMethod<void>('open');
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('请打开系统设置，在「应用」中选择 EasyLink，再进入「权限」。'))),
      );
    }
  }

  String _liveLabel(PreviewSession session) {
    return [
      widget.phone ? tr('正在共享') : tr('正在预览'),
      session.remoteAlias,
      session.sources,
      if (session.microphone && session.muted) tr('已静音'),
      if (widget.phone && session.allowCamera) tr('已授权电脑摄像头'),
      if (widget.phone && session.allowMicrophone) tr('已授权电脑麦克风'),
      if (_windows?.phase == CameraPhase.live || _macCamera?.live == true)
        tr('虚拟摄像头已开启'),
      if (_audio?.phase == MicrophonePhase.live || _macAudio?.live == true)
        tr('虚拟麦克风已开启'),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = _session;
    final sharing = session != null && !session.ended;
    final phone = widget.phone;
    return PreviewWorkspace(
      embedded: widget.embedded,
      files: widget.files,
      hasRequest: widget.hasRequest,
      onClose: () {
        _session?.end();
        final close = widget.onClose;
        if (close != null) {
          close();
        } else {
          Navigator.of(context).pop();
        }
      },
      liveLabel: session != null && session.active ? _liveLabel(session) : null,
      phone: phone,
      preview: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: session == null && widget.embedded ? 1072 : 720,
            ),
            child: ListView(
              padding: pageInsets(context),
              children: [
                if (!widget.embedded)
                  Text(
                    tr('本机 · {0}', [widget.alias]),
                    style: theme.textTheme.labelLarge,
                  ),
                if (!widget.embedded) const SizedBox(height: 8),
                if (session == null)
                  ..._pairing()
                else if (session.ended) ...[
                  Text(
                    session.reason ?? tr('已断开'),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 20),
                  if (phone && session.showSettings)
                    OutlinedButton.icon(
                      onPressed: _openSettings,
                      icon: const Icon(Icons.settings_outlined),
                      label: Text(tr('去设置')),
                    ),
                  FilledButton(onPressed: _reset, child: Text(tr('重新配对'))),
                ] else ...[
                  Text(
                    phone
                        ? tr('目标电脑 · {0}', [session.remoteAlias])
                        : tr('安卓手机 · {0}', [session.remoteAlias]),
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 18),
                  if (session.active ||
                      session.phase == PreviewPhase.connecting)
                    ..._preview(session)
                  else
                    ..._confirm(session),
                ],
                if (session != null || !widget.embedded) ...[
                  const SizedBox(height: 20),
                  Text(
                    phone && ForegroundTasks.mediaReady
                        ? tr('后台共享已开启，可从通知栏停止。')
                        : tr('手机切到后台或退出预览会停止共享。重新连接需要再次确认。'),
                    style: theme.textTheme.bodySmall,
                  ),
                  if (_mac != null)
                    Text(
                      tr('可以切到会议软件。隐藏、最小化或关闭易连窗口会断开共享。'),
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
      controls: sharing || _busy
          ? SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                ),
                onPressed: sharing ? () => session.end() : _reset,
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(
                  !sharing
                      ? tr('取消配对')
                      : session.phase == PreviewPhase.review
                      ? tr('拒绝连接')
                      : session.active ||
                            session.phase == PreviewPhase.connecting
                      ? phone
                            ? tr('停止共享')
                            : _hasOutput
                            ? tr('关闭所有输出并停止预览')
                            : tr('停止预览')
                      : tr('断开连接'),
                ),
              ),
            )
          : null,
    );
  }

  List<Widget> _pairing() {
    final host = _host;
    final phone = widget.phone;
    final camera = widget.videoPreset != false;
    final icon = camera ? 'video' : 'mic';
    final c = Theme.of(context).colorScheme;
    final offers = _computers.values.toList();
    final names = [
      for (final offer in offers) (jsonDecode(offer) as Map)['alias'] as String,
    ];
    final labels = displayNames(names);
    if (widget.embedded && host == null && !_busy) {
      return [
        cornerAction(
          Semantics(label: tr('参数设置'), child: Glyph(icon, size: 24)),
          () async {
            await mediaOptions(context, camera);
            applyOptions();
          },
        ),
        const SizedBox(height: 32),
        Center(
          child: Container(
            width: 182,
            height: 182,
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: c.surfaceContainerLow,
            ),
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Glyph(icon, size: 62, color: c.primary),
            ),
          ),
        ),
        const SizedBox(height: 34),
        Text(
          phone
              ? (camera ? tr('手机变成电脑摄像头') : tr('手机变成电脑麦克风'))
              : (camera ? tr('使用手机摄像头') : tr('使用手机麦克风')),
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        const SizedBox(height: 40),
        if (_error != null) Text(_error!, style: TextStyle(color: c.error)),
        if (phone) ...[
          NearbyHeader(
            title: tr('附近电脑'),
            searching: _finding,
            refresh: _discover,
            scanLabel: tr('扫码连接'),
            scan: () => _pair(scan: true),
          ),
          const SizedBox(height: 8),
          NearbyGrid([
            for (final (i, name) in names.indexed)
              NearbyCard(
                name: name,
                label: labels[i],
                kind: 'laptop',
                onTap: () => _pair(invitation: offers[i]),
              ),
          ]),
          if (!_finding && names.isEmpty)
            EmptyNearby(
              () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(tr('找不到设备？')),
                  content: Text(tr('请连接同一网络，并在电脑上打开音视频配对页。也可以扫码连接。')),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(tr('知道了')),
                    ),
                  ],
                ),
              ),
            ),
        ] else ...[
          Text(
            tr('附近手机'),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          const SizedBox(height: 12),
          Center(
            child: FilledButton(
              onPressed: _settingUp ? null : _pair,
              child: Text(tr('允许手机配对')),
            ),
          ),
          const SizedBox(height: 20),
          if (_windows != null)
            ExpansionTile(title: Text(tr('会议设备设置')), children: _meetingCards()),
        ],
      ];
    }
    return [
      Text(
        widget.videoPreset == null
            ? (phone ? tr('将手机连接到电脑') : tr('在电脑上预览安卓手机'))
            : widget.videoPreset!
            ? tr('手机摄像头')
            : tr('手机麦克风'),
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 12),
      Text(
        phone
            ? tr('请先在电脑的音视频预览页点「允许手机配对」。查找电脑无需打开摄像头。')
            : tr('配对时，局域网内的手机可以找到这台电脑。核对两端的配对码后，再由你决定是否接收。'),
      ),
      const SizedBox(height: 18),
      if (_error != null) ...[
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        const SizedBox(height: 12),
      ],
      if (host != null) ...[
        Center(
          child: ColoredBox(
            color: Colors.white,
            child: QrImageView(
              data: host.qrText,
              size: 264,
              padding: const EdgeInsets.all(18),
              semanticsLabel: tr('音视频配对二维码'),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(tr('请在安卓手机的音视频预览页点「查找电脑」或「扫码连接」。此码仅可配对一次，2 分钟内有效。')),
      ] else if (_busy) ...[
        const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Text(phone ? tr('正在连接电脑…') : tr('正在准备配对…')),
      ] else ...[
        FilledButton.icon(
          onPressed: _settingUp ? null : _pair,
          icon: Icon(phone ? Icons.computer_rounded : Icons.smartphone_rounded),
          label: Text(phone ? tr('查找电脑') : tr('允许手机配对')),
        ),
        if (phone) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _pair(scan: true),
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(tr('扫码连接')),
          ),
          const SizedBox(height: 8),
          Text(tr('扫码需要相机权限。共享画面或声音还需单独确认。')),
        ],
        ..._meetingCards(),
      ],
    ];
  }

  List<Widget> _meetingCards() {
    return [
      if (_windows case final windows?) ...[
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(tr('会议设备设置'), style: Theme.of(context).textTheme.titleLarge),
            TextButton.icon(
              onPressed: windows.idle && _audio!.idle
                  ? _checkWindowsDevices
                  : null,
              icon: const Icon(Icons.refresh),
              label: Text(tr('全部检测')),
            ),
          ],
        ),
        Text(tr('按需安装，配对后再开启。只传文件、看画面或试听时可跳过。')),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final video = CameraCard(camera: windows);
            final audio = MicrophoneCard(
              microphone: _audio!,
              allowInstall: !_settingUp,
            );
            if (constraints.maxWidth >= 580 &&
                MediaQuery.textScalerOf(context).scale(16) <= 20) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: video),
                  const SizedBox(width: 12),
                  Expanded(child: audio),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [video, const SizedBox(height: 12), audio],
            );
          },
        ),
      ],
      if (_mac != null) ...[
        const SizedBox(height: 16),
        const MacIPhoneGuide(),
        const SizedBox(height: 16),
        Text(
          tr('在会议软件中使用安卓手机'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(tr('以下组件按需启用。只在易连里预览或试听，无需安装。')),
        const SizedBox(height: 12),
        MacOutputCard(output: _macCamera!),
        const SizedBox(height: 12),
        MacOutputCard(output: _macAudio!),
      ],
    ];
  }

  List<Widget> _confirm(PreviewSession s) {
    final theme = Theme.of(context);
    return [
      Material(
        borderRadius: BorderRadius.circular(20),
        color: theme.colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              Text(tr('请逐位核对两端的配对码')),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  s.checkCode,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(tr('号码不一致请立即断开。')),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      if (s.phase == PreviewPhase.choosing) ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.videocam_outlined),
          title: Text(tr('摄像头')),
          value: _camera,
          onChanged: (v) => setState(() {
            _camera = v;
            if (!v) {
              _outputCamera = false;
              _height = 720;
            }
          }),
        ),
        if (_camera) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('允许用作电脑摄像头')),
            subtitle: Text(tr('仅本次连接。电脑开启后，有相机权限的其他应用可使用你的画面。仅预览请留空。')),
            value: _outputCamera,
            onChanged: (v) => setState(() => _outputCamera = v == true),
          ),
          DropdownButtonFormField<int>(
            initialValue: _height,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: tr('预览画质'),
              helperText: tr('虚拟摄像头最高 720p'),
            ),
            items: [
              DropdownMenuItem(value: 480, child: Text('480p · 15 fps')),
              DropdownMenuItem(value: 720, child: Text('720p · 24 fps')),
              DropdownMenuItem(value: 1080, child: Text('1080p · 30 fps')),
            ],
            onChanged: (v) => setState(() => _height = v ?? 720),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.mic_none_outlined),
          title: Text(tr('麦克风')),
          value: _microphone,
          onChanged: (v) => setState(() {
            _microphone = v;
            if (!v) {
              _outputMicrophone = false;
              _noise = v2Prefs.noise;
              _height = v2Prefs.height;
              _echo = _gain = true;
            }
          }),
        ),
        if (_microphone)
          PhoneMicrophoneOptions(
            grant: _outputMicrophone,
            noise: _noise,
            echo: _echo,
            gain: _gain,
            onGrant: (grant) => setState(() => _outputMicrophone = grant),
            onProcessing: (noise, echo, gain) => setState(() {
              _noise = noise;
              _echo = echo;
              _gain = gain;
            }),
          ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: !_camera && !_microphone
              ? null
              : () => s.request(
                  (camera: _camera, microphone: _microphone),
                  outputCamera: _outputCamera,
                  outputMicrophone: _outputMicrophone,
                  noiseSuppression: _noise,
                  echoCancellation: _echo,
                  autoGainControl: _gain,
                  fullHd: _height == 1080,
                  lowBandwidth: _height == 480,
                ),
          child: Text(tr('提交预览请求')),
        ),
        const SizedBox(height: 8),
        Text(tr('提交请求不会采集画面或声音。电脑同意后，请在这里点「开始共享」。')),
      ] else if (s.phase == PreviewPhase.review) ...[
        Text(tr('手机请求预览{0}。声音默认不外放。', [s.sources])),
        if (s.allowCamera && (_windows != null || _mac != null))
          Text(tr('手机也已授权用作电脑摄像头。允许预览不会自动开启虚拟摄像头。')),
        if (s.allowMicrophone && (_audio != null || _mac != null))
          Text(tr('手机申请用作电脑麦克风。允许预览不会自动开启虚拟麦克风。')),
        const SizedBox(height: 14),
        FilledButton(onPressed: s.approve, child: Text(tr('配对码一致，允许预览'))),
      ] else if (s.phase == PreviewPhase.ready && s.phone) ...[
        Text(tr('电脑已同意。确认后将使用{0}，并向这台电脑发送实时内容。', [s.sources])),
        if (Platform.isAndroid)
          CheckboxListTile(
            value: _backgroundConsent,
            title: Text(tr('本次允许后台和锁屏期间继续共享')),
            subtitle: Text(tr('需开启通知。系统可能限制摄像头，退出预览仍会停止。')),
            onChanged: (value) async {
              final ok = value == true && await ForegroundTasks.permission();
              if (!mounted || _session != s || s.phase != PreviewPhase.ready) {
                return;
              }
              setState(() => _backgroundConsent = ok);
              if (value == true && !ok) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(tr('请先开启通知权限'))));
              }
            },
          ),
        if (s.allowCamera) Text(tr('你已允许电脑将画面提供给其他应用。共享后可以单独撤销授权。')),
        if (s.allowMicrophone) Text(tr('你已允许电脑将声音提供给其他应用。撤销麦克风授权会停止手机采集声音。')),
        const SizedBox(height: 14),
        FilledButton(onPressed: s.startSharing, child: Text(tr('配对码一致，开始共享'))),
      ] else ...[
        const LinearProgressIndicator(),
        const SizedBox(height: 12),
        Text(
          s.phone
              ? tr('等待电脑确认{0}预览请求，尚未开始采集。', [s.sources])
              : s.phase == PreviewPhase.ready
              ? tr('等待手机主动开始共享{0}。', [s.sources])
              : tr('等待手机选择摄像头或麦克风。'),
        ),
      ],
    ];
  }

  List<Widget> _preview(PreviewSession s) {
    final engine = s.rtc!;
    final view = engine.renderer;
    final stats = engine.stats;
    final level = stats.level;
    Future<void> adjust({double? x, double? y, double? factor}) async {
      final ok = await engine.lens(x: x, y: y, factor: factor);
      if (!mounted || _session != s || !s.active) return;
      if (ok) {
        setState(() {});
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('当前镜头不支持此操作'))));
      }
    }

    final phone = s.phone;
    return [
      if (phone && s.active && Platform.isAndroid) ...[
        if (engine.hot && s.camera) Text(tr('手机温度偏高，已请求降低视频码率。请注意散热。')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('共享时调暗屏幕')),
          value: _dimmed,
          onChanged: (v) {
            setState(() {
              unawaited(_dim(v));
            });
          },
        ),
      ],
      if (!s.active) ...[
        const LinearProgressIndicator(),
        const SizedBox(height: 8),
        Text(phone ? tr('正在开启{0}，请保持在前台。', [s.sources]) : tr('正在建立连接…')),
      ] else
        Text(
          '${phone ? tr('正在共享') : tr('正在预览')} · ${s.sources}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      if (s.camera && s.active && !engine.firstFrame) Text(tr('等待第一帧画面…')),
      if (s.microphone && s.active && _audio != null) ...[
        const SizedBox(height: 12),
        MicrophoneCard(
          microphone: _audio!,
          level: level,
          allowed: s.allowMicrophone,
          monitoring: s.monitor || s.monitorBusy,
          muted: s.muted,
          ready: _audioFeed() != null,
        ),
      ],
      if (s.camera && s.active && _windows != null) ...[
        const SizedBox(height: 12),
        CameraCard(
          camera: _windows!,
          allowed: s.allowCamera,
          ready: _feed() != null,
        ),
      ],
      if (s.microphone && s.active && _macAudio != null) ...[
        const SizedBox(height: 12),
        MacOutputCard(
          output: _macAudio!,
          allowed: s.allowMicrophone,
          monitoring: s.monitor || s.monitorBusy,
          muted: s.muted,
          ready: _audioFeed() != null,
        ),
      ],
      if (s.camera && s.active && _macCamera != null) ...[
        const SizedBox(height: 12),
        MacOutputCard(
          output: _macCamera!,
          allowed: s.allowCamera,
          ready: _feed() != null,
        ),
      ],
      if (phone && s.microphone && s.active) ...[
        const SizedBox(height: 12),
        if (!s.camera)
          Center(
            child: IconButton.filled(
              iconSize: 54,
              padding: const EdgeInsets.all(24),
              tooltip: s.muted ? tr('取消静音') : tr('静音'),
              onPressed: s.busy ? null : s.toggleMute,
              icon: Icon(s.muted ? Icons.mic_off : Icons.mic),
            ),
          )
        else
          FilledButton.tonalIcon(
            onPressed: s.busy ? null : s.toggleMute,
            icon: Icon(s.muted ? Icons.mic : Icons.mic_off),
            label: Text(s.muted ? tr('取消静音') : tr('静音')),
          ),
        if (s.allowMicrophone)
          OutlinedButton.icon(
            icon: const Icon(Icons.voice_over_off_outlined),
            onPressed: s.revokeMicrophoneOutput,
            label: Text(tr('撤销麦克风授权')),
          ),
      ],
      if (phone && s.allowCamera && s.active)
        OutlinedButton.icon(
          icon: const Icon(Icons.no_photography_outlined),
          onPressed: s.revokeCameraOutput,
          label: Text(tr('撤销摄像头授权')),
        ),
      if (s.camera && view != null && view.renderVideo) ...[
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ColoredBox(
            color: Colors.black,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .44,
              ),
              child: AspectRatio(
                aspectRatio: view.value.aspectRatio > 0
                    ? view.value.aspectRatio
                    : 16 / 9,
                child: LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: !phone || !s.active || s.busy
                        ? null
                        : (e) {
                            final x = (e.localPosition.dx / box.maxWidth).clamp(
                              0.0,
                              1.0,
                            );
                            final y = (e.localPosition.dy / box.maxHeight)
                                .clamp(0.0, 1.0);
                            adjust(x: s.mirror ? 1 - x : x, y: y);
                          },
                    child: RTCVideoView(view, mirror: s.mirror),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (phone && s.active) ...[
          Text(tr('轻点画面对焦')),
          Wrap(
            spacing: 8,
            children: [
              for (final z in [1.0, 1.5, 2.0])
                ChoiceChip(
                  label: Text('$z×'),
                  selected: engine.zoom == z,
                  onSelected: s.busy ? null : (_) => adjust(factor: z),
                ),
              TextButton(
                onPressed: s.busy ? null : () => adjust(),
                child: Text(tr('恢复自动对焦')),
              ),
            ],
          ),
        ],
      ],
      if (s.active) ...[
        if (engine.loss.percent case final loss?)
          Text(tr('近期丢包率 {0}%', [loss.toStringAsFixed(1)])),
        if (stats.rttMs != null)
          Text(
            tr('网络往返 {0} 毫秒 · {1}', [
              stats.rttMs,
              stats.rttMs! >= 200
                  ? tr('延迟较高')
                  : stats.rttMs! >= 100
                  ? tr('延迟稍高')
                  : tr('连接良好'),
            ]),
          ),
      ],
      if (s.camera && view != null && view.renderVideo) ...[
        if (stats.frames != null)
          Text(
            tr('{0} {1} 帧{2}{3}', [
              phone ? tr('已编码') : tr('已解码'),
              stats.frames,
              stats.width != null && stats.height != null
                  ? ' · ${stats.width} × ${stats.height}'
                  : '',
              stats.fps != null ? ' · ${stats.fps} fps' : '',
            ]),
          ),
      ],
      if (s.active && s.microphone) ...[
        const SizedBox(height: 16),
        Text(
          s.muted
              ? tr('麦克风已静音')
              : level == null
              ? tr('麦克风已开启，等待电平数据。')
              : tr('麦克风电平 {0}%', [(level * 100).round()]),
        ),
        if (!s.muted && level != null) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 32,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < 24; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Container(
                        height: i < 24 - engine.levels.length
                            ? 1
                            : 2 +
                                  30 *
                                      engine
                                          .levels[i - 24 + engine.levels.length]
                                          .clamp(0.0, 1.0),
                        color: i < 24 - engine.levels.length
                            ? Theme.of(context).dividerColor
                            : Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          LinearProgressIndicator(value: level, semanticsLabel: tr('麦克风电平')),
        ],
        if (!phone)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: s.monitor,
            title: Text(tr('在电脑上试听')),
            subtitle: Text(
              _listeningBlocked
                  ? tr('虚拟麦克风正在使用。关闭输出后可戴耳机试听。')
                  : tr('建议戴上耳机，避免产生回声。'),
            ),
            onChanged: engine.canMonitor && !s.monitorBusy && !_listeningBlocked
                ? s.setMonitor
                : null,
          ),
        if (!phone && s.monitorError != null)
          Text(
            s.monitorError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
      if (s.active && phone) ...[
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            if (s.camera)
              OutlinedButton.icon(
                onPressed: s.busy ? null : s.switchCamera,
                icon: const Icon(Icons.flip_camera_android_outlined),
                label: Text(tr('切换镜头')),
              ),
            if (s.canMirror)
              OutlinedButton.icon(
                onPressed: s.busy ? null : s.toggleMirror,
                icon: const Icon(Icons.flip),
                label: Text(s.mirror ? tr('取消镜像') : tr('开启镜像')),
              ),
            if (s.camera && engine.hasTorch)
              OutlinedButton.icon(
                onPressed: s.busy ? null : s.toggleTorch,
                icon: Icon(
                  engine.torch
                      ? Icons.flashlight_off_outlined
                      : Icons.flashlight_on_outlined,
                ),
                label: Text(engine.torch ? tr('关闭补光灯') : tr('打开补光灯')),
              ),
            if (s.camera && s.microphone) ...[
              TextButton(
                onPressed: s.busy ? null : () => s.stopOne(video: true),
                child: Text(tr('关闭摄像头')),
              ),
              TextButton(
                onPressed: s.busy ? null : () => s.stopOne(video: false),
                child: Text(tr('关闭麦克风')),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text(tr('点右上方「传文件」可同时收发。退出预览或切到后台会停止共享。已关闭的设备需要重新配对才能开启。')),
      ],
    ];
  }
}

/// The session remains owned by the same foreground page. Only its body
/// switches. The stop control always remains outside the scrollable content.
class PreviewWorkspace extends StatefulWidget {
  const PreviewWorkspace({
    super.key,
    required this.phone,
    required this.hasRequest,
    required this.onClose,
    required this.preview,
    this.liveLabel,
    this.files,
    this.embedded = false,
    this.controls,
  });

  final bool phone;
  final bool hasRequest;
  final VoidCallback onClose;
  final String? liveLabel;
  final Widget preview;
  final Widget? files;
  final bool embedded;
  final Widget? controls;

  @override
  State<PreviewWorkspace> createState() => _PreviewWorkspaceState();
}

class _PreviewWorkspaceState extends State<PreviewWorkspace> {
  bool _files = false;
  bool get canSwitch => widget.files != null && widget.liveLabel != null;

  @override
  void didUpdateWidget(covariant PreviewWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!canSwitch) _files = false;
  }

  void _back() {
    if (_files) {
      setState(() => _files = false);
    } else {
      widget.onClose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.embedded) {
      return Column(
        children: [
          Expanded(child: widget.preview),
          ?widget.controls,
        ],
      );
    }
    final notice = _files
        ? widget.liveLabel
        : widget.hasRequest
        ? canSwitch
              ? tr('有新收件请求，点右上方处理。')
              : tr('有新收件请求，请返回文件页处理。')
        : null;
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(_files ? tr('文件互传') : tr('音视频预览')),
          actions: [
            if (canSwitch)
              TextButton(
                onPressed: () => setState(() => _files = !_files),
                child: Text(
                  _files
                      ? tr('回到预览')
                      : widget.hasRequest
                      ? tr('收文件')
                      : tr('传文件'),
                ),
              ),
          ],
        ),
        body: Column(
          children: [
            if (notice != null)
              Material(
                color: theme.colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 9,
                    horizontal: 16,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _files ? Icons.sensors : Icons.file_download_outlined,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(notice, style: theme.textTheme.labelLarge),
                      ),
                    ],
                  ),
                ),
              ),
            if (_files && widget.phone)
              Padding(
                padding: EdgeInsets.all(8),
                child: Text(tr('可接收或发送已选文件。打开系统选择器时，手机切到后台会停止共享。')),
              ),
            Expanded(child: _files ? widget.files! : widget.preview),
          ],
        ),
        bottomNavigationBar: widget.controls,
      ),
    );
  }
}
