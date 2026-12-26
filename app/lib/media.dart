import 'v2.dart';
import 'sky.dart';
import 'dart:convert';
import 'background.dart';
import 'screen_awake.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'strings.dart';
import 'camera_card.dart';
import 'mac_output.dart';
import 'mac_output_card.dart';
import 'media_call.dart';
import 'media_session.dart';
import 'media_access.dart';
import 'media_signal.dart';
import 'microphone_card.dart';
import 'pairing.dart' show scanQrText;
import 'windows_camera.dart';
import 'windows_microphone.dart';
import 'windows_meeting_link.dart';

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
    this.onAccepted,
    this.onPhoneCall,
    this.onMinimize,
    this.visible = true,
    this.onLiveMask,
    this.onCode,
    this.onEnded,
  });
  final VoidCallback? onAccepted, onMinimize;
  final ValueChanged<bool>? onPhoneCall;
  final bool visible;
  final ValueChanged<int>? onLiveMask;
  final ValueChanged<String?>? onCode;
  final bool? videoPreset;
  final Widget? files;
  final bool embedded;
  final bool hasRequest;
  final VoidCallback? onClose, onEnded;
  final String alias;
  final bool phone;

  @override
  State<MediaPreviewPage> createState() => MediaPreviewPageState();
}

class MediaPreviewPageState extends State<MediaPreviewPage>
    with WidgetsBindingObserver {
  PreviewSession? _extra;
  StreamController<SignalMessage>? _extraMessages;
  int _channel = 0;
  bool _extraReview = false;
  final _clock = Stopwatch();
  Completer<bool?>? _inlineDecision;
  DialogRoute<void>? _optionsRoute;
  bool _immersive = false;
  void _publishCall() {
    if (!widget.embedded || !widget.phone) return;
    final active = _busy || _session?.ended == false;
    if (active == _immersive) return;
    _immersive = active;
    scheduleMicrotask(() {
      if (mounted && active == _immersive) widget.onPhoneCall?.call(active);
    });
  }

  String? get pairingCode =>
      _session?.ended == false ? _session?.checkCode : null;
  bool get canAdd => _session?.active == true && _signal?.supportsExtra == true;
  bool _current(PreviewSession s) => s == _session || s == _extra;

  // Only the phone initiates a second stream. It has independent consent,
  // media tracks and teardown, and shares the already pinned TLS connection.
  bool _dispatch(MediaSignal link, SignalMessage frame) {
    if (frame['type'] != 'extra') return true;
    if (link != _signal || !canAdd) return false;
    final id = frame['id'];
    final data = frame['message'];
    if (id is! int || data is! SignalMessage) return false;
    if (!widget.phone &&
        data['type'] == 'request' &&
        id > _channel &&
        _extra == null) {
      final main = _session!;
      if (data['camera'] != !main.camera ||
          data['microphone'] != !main.microphone ||
          main.camera == main.microphone) {
        return false;
      }
      _openExtra(id, !main.camera);
    }
    if (_channel != id) return false;
    if (data['type'] == 'close') {
      _extra?.end();
    } else {
      _extraMessages?.add(data);
    }
    return false;
  }

  void _openExtra(int id, bool video) {
    if (!canAdd || _extra != null || !_foreground) return;
    final signal = _signal!;
    final incoming = StreamController<SignalMessage>();
    _extraMessages = incoming;
    _channel = id;
    _extraReview = false;
    if (video) {
      _sentVideo = false;
    } else {
      _sentAudio = false;
      _outputMuted = false;
    }
    Future<void> send(SignalMessage data) =>
        signal.send({'type': 'extra', 'id': id, 'message': data});
    final extra = PreviewSession(
      phone: widget.phone,
      remoteAlias: signal.remoteAlias,
      checkCode: signal.checkCode,
      messages: incoming.stream,
      send: send,
      disconnect: () async {
        await incoming.close();
        await send({'type': 'close'});
      },
    )..addListener(_refresh);
    _extra = extra;
    if (widget.phone) {
      extra.request(
        (camera: video, microphone: !video),
        outputCamera: video && v2Prefs.videoOutput,
        outputMicrophone: !video && v2Prefs.audioOutput,
        echoCancellation: v2Prefs.echo,
        autoGainControl: v2Prefs.gain,
        noiseSuppression: v2Prefs.noise,
        fullHd: v2Prefs.height == 1080,
        lowBandwidth: v2Prefs.height == 480,
      );
    }
  }

  void _clearExtra() {
    _finishInline(false);
    final extra = _extra;
    _extra = null;
    _extraMessages = null;
    extra?.removeListener(_refresh);
    extra?.dispose();
  }

  void _handleExtra() {
    final extra = _extra;
    if (extra == null) return;
    if (extra.ended) {
      _clearExtra();
      _refresh();
    } else if (extra.phase == PreviewPhase.review && !_extraReview) {
      _extraReview = true;
      unawaited(_review(extra));
    } else if (widget.phone &&
        extra.phase == PreviewPhase.ready &&
        _foreground) {
      unawaited(extra.startSharing());
    } else if (extra.active && !widget.phone) {
      _routeOutputs(extra);
    }
  }

  final _access = MediaAccess();
  final _changes = ValueNotifier<int>(0);
  Timer? _retry;
  MediaSignal? _signal;
  bool _consent = false,
      _reviewing = false,
      _sentVideo = false,
      _sentAudio = false;
  String _targetName = '';
  bool _foreground = true;
  bool _outputMuted = false;
  int _muteEpoch = 0;
  bool get _desktopHost => widget.embedded && !widget.phone;
  void _schedule([int seconds = 0]) {
    _retry?.cancel();
    if (!_desktopHost || !_foreground || !v2Prefs.discoverable) return;
    _retry = Timer(Duration(seconds: seconds), () {
      if (!mounted || _session != null || _busy) return;
      if (_settingUp) {
        _schedule(2);
        return;
      }
      unawaited(_pair());
    });
  }

  void _request(PreviewSession s) {
    if (_session != s || s.phase != PreviewPhase.choosing || !_foreground) {
      return;
    }
    _consent = true;
    s.request(
      (camera: _camera, microphone: _microphone),
      outputCamera: _camera && _outputCamera,
      outputMicrophone: _microphone && _outputMicrophone,
      noiseSuppression: _noise,
      echoCancellation: _echo,
      autoGainControl: _gain,
      fullHd: _height == 1080,
      lowBandwidth: _height == 480,
    );
  }

  void _handleSession() {
    final s = _session;
    if (!mounted || !widget.embedded || s == null) return;
    if (s.ended) {
      _publishCode();
      _closeOptions();
      _extra?.end();
      _clearExtra();
      if (!widget.phone) {
        _reset();
        widget.onEnded?.call();
        _schedule();
      }
      return;
    }
    _handleExtra();
    if (widget.phone) {
      if (s.phase == PreviewPhase.ready && _consent && _foreground) {
        _consent = false;
        // Persist the phone identity for desktop grants, never a phone shortcut.
        unawaited(_signal?.remember(false));
        unawaited(s.startSharing());
      }
      return;
    }
    if (s.phase == PreviewPhase.review && !_reviewing) {
      _reviewing = true;
      unawaited(_review(s));
    }
    if (s.active) _routeOutputs(s);
  }

  // An additional source is reviewed in place while the call is visible.
  // Details, navigating away or a request on another tab use the same full
  // review dialog as the initial connection, never an implied acceptance.
  void _finishInline(bool? decision) {
    final pending = _inlineDecision;
    _inlineDecision = null;
    if (pending != null && !pending.isCompleted) pending.complete(decision);
  }

  Widget _extraBanner(PreviewSession s) {
    final theme = Theme.of(context);
    final permission = s.camera ? s.allowCamera : s.allowMicrophone;
    final pending = _inlineDecision;
    void respond(bool? answer) {
      if (pending == null || pending != _inlineDecision || s != _extra) return;
      setState(() => _finishInline(answer));
    }

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('请求共享{0}', [s.sources]),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          [
            tr('{0}将继续共享', [_session!.sources]),
            permission ? tr('允许后自动启用已就绪的会议设备') : tr('仅在易连中预览'),
          ].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 6,
      children: [
        IconButton(
          onPressed: () => respond(null),
          tooltip: tr('核对配对码'),
          icon: const Icon(Icons.verified_user_outlined),
        ),
        TextButton(onPressed: () => respond(false), child: Text(tr('拒绝'))),
        FilledButton(onPressed: () => respond(true), child: Text(tr('允许'))),
      ],
    );
    return Material(
      color: theme.colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth >= 560 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 17
              ? Row(
                  children: [
                    Icon(
                      s.camera
                          ? Icons.videocam_outlined
                          : Icons.mic_none_rounded,
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: text),
                    actions,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [text, actions],
                ),
        ),
      ),
    );
  }

  Future<void> _review(PreviewSession s) async {
    final id = _signal?.peerId;
    final output =
        (!s.camera || s.allowCamera) && (!s.microphone || s.allowMicrophone);
    final trusted =
        output &&
        (!s.camera || _access.allows(id, true)) &&
        (!s.microphone || _access.allows(id, false));
    var remember = false;
    bool? decision;
    if (!trusted &&
        s == _extra &&
        widget.visible &&
        ModalRoute.isCurrentOf(context) == true) {
      final reply = Completer<bool?>();
      setState(() => _inlineDecision = reply);
      decision = await reply.future;
      if (!mounted || !_current(s) || s.ended) return;
    }
    if (!trusted && decision == null) {
      final route = DialogRoute<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, redraw) => AlertDialog(
            scrollable: true,
            constraints: const BoxConstraints(maxWidth: 480),
            title: Row(
              children: [
                Portrait(s.remoteAlias, size: 54, kind: 'phone'),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    s.remoteAlias,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 380,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        s.camera
                            ? Icons.videocam_outlined
                            : Icons.mic_none_rounded,
                        color: Theme.of(ctx).colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tr('请求共享{0}', [s.sources]),
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (s == _extra && _session != null)
                    Text(tr('{0}将继续共享', [_session!.sources])),
                  Text(
                    output
                        ? tr('允许后自动启用已就绪的会议设备')
                        : s.allowCamera
                        ? tr('仅摄像头可用于会议')
                        : s.allowMicrophone
                        ? tr('仅麦克风可用于会议')
                        : tr('仅在易连中预览'),
                  ),
                  _verification(s),
                  if (id != null && output)
                    CheckboxListTile(
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      value: remember,
                      onChanged: (v) => redraw(() => remember = v == true),
                      title: Text(tr('以后自动接受此手机的{0}', [s.sources])),
                    ),
                ],
              ),
            ),
            actions: [
              FilledButton.tonal(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('拒绝')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('允许')),
              ),
            ],
          ),
        ),
      );
      final nav = Navigator.of(context);
      void expired() {
        if (s.ended && route.isActive) nav.removeRoute(route);
      }

      s.addListener(expired);
      decision = await nav.push(route);
      s.removeListener(expired);
      if (!mounted || !_current(s) || s.ended) return;
    }
    if (!trusted && decision != true) {
      s.end();
      return;
    }
    if (!mounted ||
        !_current(s) ||
        s.ended ||
        !_foreground ||
        !v2Prefs.discoverable) {
      if (_current(s) && !s.ended) s.end();
      return;
    }
    widget.onAccepted?.call();
    s.approve();
    if ((s.allowCamera && !_installed(true)) ||
        (s.allowMicrophone && !_installed(false))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('会议设备尚未就绪，可先在易连中预览。')),
          action: SnackBarAction(
            label: tr('设置'),
            onPressed: () {
              if (mounted) openDevices();
            },
          ),
        ),
      );
    }
    if (remember && id != null) {
      for (final video in [if (s.camera) true, if (s.microphone) false]) {
        final saved = await _access.set(
          MediaAccess.scope(id, video),
          s.remoteAlias,
        );
        if (!mounted) return;
        if (!saved) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(tr('无法保存自动接受设置'))));
        }
        _changes.value++;
      }
    }
  }

  bool _installed(bool video) => video
      ? (_windows?.status?.installed == true ||
            _macCamera?.device == MacDevice.ready)
      : (_audio?.device == MicrophoneDevice.ready ||
            _macAudio?.device == MacDevice.ready);
  bool _live(bool video) => video
      ? (_windows?.phase == CameraPhase.live || _macCamera?.live == true)
      : (_audio?.phase == MicrophonePhase.live || _macAudio?.live == true);

  void _routeOutputs(PreviewSession s) {
    if (s.camera &&
        !_sentVideo &&
        _feed() != null &&
        _installed(true) &&
        (_windows?.idle ?? _macCamera?.idle ?? false)) {
      _sentVideo = true;
      unawaited(_startOutput(true, s));
    }
    if (s.microphone &&
        !_sentAudio &&
        !s.muted &&
        _audioFeed() != null &&
        _installed(false) &&
        (_audio?.idle ?? _macAudio?.idle ?? false)) {
      _sentAudio = true;
      unawaited(_startOutput(false, s));
    }
  }

  Future<void> _startOutput(bool video, PreviewSession s) async {
    if (video) {
      await (_windows?.start() ?? _macCamera?.start());
    } else {
      await (_audio?.start() ?? _macAudio?.start());
    }
    if (!mounted || !_current(s) || !s.active || !_live(video)) return;
    if (v2Prefs.hints.add(video)) {
      unawaited(v2Prefs.save());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(
            tr('请在会议软件中选择 {0}', [
              video
                  ? 'EasyLink Camera'
                  : _windows != null
                  ? 'CABLE Output'
                  : 'EasyLink Microphone',
            ]),
          ),
        ),
      );
    }
  }

  Future<void> openDevices() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: Text(tr('会议设备'))),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: ValueListenableBuilder<int>(
                valueListenable: _changes,
                builder: (_, _, _) => ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    SwitchListTile(
                      title: Text(tr('允许附近手机发现此电脑')),
                      value: v2Prefs.discoverable,
                      onChanged: (v) async {
                        v2Prefs.discoverable = v;
                        if (!v && _session?.active != true) {
                          _session?.end();
                          _reset();
                        }
                        if (v) _schedule();
                        _changes.value++;
                        setState(() {});
                        if (!await v2Prefs.save() && ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(tr('无法保存偏好，本次修改仅在当前运行时生效。')),
                            ),
                          );
                        }
                      },
                    ),
                    ..._meetingCards(),
                    if (_access.grants.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Text(
                        tr('自动接受'),
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                      for (final item in _access.grants.entries)
                        ListTile(
                          title: Text(item.value),
                          subtitle: Text(
                            item.key.startsWith('video.')
                                ? tr('摄像头')
                                : tr('麦克风'),
                          ),
                          trailing: TextButton(
                            onPressed: () async {
                              final ok = await _access.set(item.key, null);
                              if (!mounted) return;
                              _changes.value++;
                              if (!ok && ctx.mounted) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(content: Text(tr('无法保存自动接受设置'))),
                                );
                              }
                            },
                            child: Text(tr('移除')),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  int _attempt = 0;
  void leaveTab() {
    if (_extra != null && !_extra!.active) _extra!.end();
    if (widget.phone && _session?.active != true && engaged) {
      _reset();
    }
  }

  bool get engaged =>
      (_busy && !_desktopHost) ||
      _settingUp ||
      (_session != null && !_session!.ended);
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

  void _readOptions() {
    _height = v2Prefs.height;
    _noise = v2Prefs.noise;
    _echo = v2Prefs.echo;
    _gain = v2Prefs.gain;
    _outputCamera = _camera && v2Prefs.videoOutput;
    _outputMicrophone = _microphone && v2Prefs.audioOutput;
  }

  void applyOptions() {
    if (!mounted ||
        !widget.phone ||
        !widget.embedded ||
        (_session != null && _session!.phase != PreviewPhase.choosing)) {
      return;
    }
    setState(_readOptions);
  }

  Future<void> _options() async {
    await mediaOptions(context, active: engaged);
    applyOptions();
  }

  Widget _gear() => IconButton(
    tooltip: tr('参数设置'),
    onPressed: _busy ? null : _options,
    icon: const Icon(Icons.tune_rounded),
  );

  @override
  void didUpdateWidget(covariant MediaPreviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible && _inlineDecision != null) _finishInline(null);
    if (_desktopHost && oldWidget.alias != widget.alias && _session == null) {
      _reset();
      _schedule();
    }
    if (widget.phone &&
        oldWidget.videoPreset != widget.videoPreset &&
        !engaged) {
      _stopSearch();
      _selectPreset();
      _reset();
      unawaited(_discover());
    }
  }

  void _selectPreset() {
    _camera = widget.phone && widget.videoPreset == true;
    _microphone =
        widget.phone &&
        (widget.embedded
            ? !_camera || v2Prefs.withMic
            : widget.videoPreset == false);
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
    _selectPreset();
    WidgetsBinding.instance.addObserver(this);
    if (_desktopHost) {
      _access.load().then((_) {
        if (mounted) {
          _changes.value++;
          _schedule();
        }
      });
    }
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
      _audio = WindowsMicrophone(_audioFeed)
        ..watchRoutes()
        ..addListener(_outputChanged);
      _checkWindowsDevices();
    }
  }

  CameraFeed? _feed() {
    final session = _extra?.camera == true ? _extra : _session;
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
    final session = _extra?.microphone == true ? _extra : _session;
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
      muted: session.muted || _outputMuted,
      muteEpoch: session.muteEpoch + _muteEpoch,
    );
  }

  void _outputChanged() {
    if (mounted) {
      _changes.value++;
      scheduleMicrotask(_handleSession);
    }
    if (mounted) setState(() {});
  }

  // Do not retry a stopped or failed output on focus changes.
  void _checkWindowsDevices() {
    unawaited(_windows?.check());
    unawaited(_audio?.check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      if (_desktopHost && _audio?.idle == true) {
        unawaited(_audio?.check());
      }
      _schedule();
    }
    if (state == AppLifecycleState.resumed &&
        _windows != null &&
        !_settingUp &&
        (!_busy || _desktopHost) &&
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
      _foreground = false;
      _suspend();
    }
  }

  bool _backgroundConsent = false;
  void _notification(String action) {
    if (!mounted) return;
    final session =
        action == 'mute' && _extra?.microphone == true ||
            action == 'cameraOff' && _extra?.camera == true
        ? _extra
        : _session;
    if (action == 'stopMedia' || action == 'stopAll') session?.end();
    if (action == 'mute' && session != null && !session.muted) {
      unawaited(session.toggleMute());
    }
    if (action == 'cameraOff' && session != null && session.camera) {
      unawaited(session.stopOne(video: true));
    }
    if (action == 'unavailable' && _backgroundConsent) {
      _backgroundConsent = false;
      if (_foreground) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('后台共享未开启，请保持易连在前台。'))));
      }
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
    if (_busy) {
      _reset();
      _schedule(2);
    }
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
    _retry?.cancel();
    _closeOptions();
    _clearExtra();
    _channel = 0;
    _signal = null;
    _consent = false;
    _targetName = '';
    _reviewing = false;
    _sentVideo = _sentAudio = false;
    _outputMuted = false;
    _muteEpoch = 0;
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
    _session?.removeListener(_refresh);
    _session?.dispose();
    _session = null;
    _publishCode();
    _syncBadges();
    _hideQr();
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
    _changes.dispose();
    super.dispose();
  }

  void _reset() {
    _clean();
    setState(() {
      _error = null;
      _busy = false;
      if (!widget.embedded || (!_camera && !_microphone)) _selectPreset();
      _outputCamera = false;
      _outputMicrophone = false;
      _noise = v2Prefs.noise;
      _height = v2Prefs.height;
      _echo = _gain = true;
    });
    _publishCall();
  }

  Future<String?> _selectComputer(bool scan) =>
      scan ? scanQrText(context) : MediaHost.pickComputer(context);

  Future<void> _pair({bool scan = false, String? invitation}) async {
    if (_busy || _session != null || _settingUp) return;
    if (widget.phone && widget.embedded && !_camera && !_microphone) return;
    setState(_stopSearch);
    if (widget.phone && scan && invitation == null) {
      invitation = await scanQrText(context);
      if (!mounted || invitation == null || engaged) return;
    }
    if (widget.phone && widget.embedded) {
      if (invitation == null || !_foreground) return;
      try {
        _targetName = MediaSignal.takeInvitation(invitation, _computers);
      } on FormatException {
        setState(() {
          if (!scan) _computers.removeWhere((_, value) => value == invitation);
          _error = scan
              ? tr('请扫描电脑上的音视频配对码。文件收件码不能用于预览。')
              : tr('配对已过期，请重新生成配对码。');
        });
        unawaited(_discover());
        return;
      }
      _readOptions();
      _backgroundConsent = Platform.isAndroid && v2Prefs.backgroundMedia;
    }
    final attempt = ++_attempt;
    setState(() {
      _busy = true;
      _error = null;
    });
    _publishCall();
    bool cancelled() => !mounted || attempt != _attempt;
    try {
      final MediaSignal signal;
      if (widget.phone) {
        final code = invitation ?? await _selectComputer(scan);
        if (code == null || cancelled()) return;
        signal = await MediaSignal.connect(
          code,
          alias: widget.alias,
          scope: widget.embedded ? (_camera ? 'video' : 'audio') : null,
        );
      } else {
        final host = await MediaHost.create(
          alias: widget.alias,
          persistent: _desktopHost,
        );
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
      _signal = signal;
      if (_desktopHost) unawaited(_audio?.check());
      _session = PreviewSession(
        phone: widget.phone,
        remoteAlias: signal.remoteAlias,
        checkCode: signal.checkCode,
        messages: signal.messages.where((frame) => _dispatch(signal, frame)),
        send: signal.send,
        disconnect: signal.close,
      )..addListener(_refresh);
      _publishCode();
      if (widget.embedded && widget.phone) {
        _request(_session!);
      }
    } on FormatException {
      if (!cancelled()) _error = tr('请扫描电脑上的音视频配对码。文件收件码不能用于预览。');
    } catch (_) {
      if (cancelled()) return;
      _error = _host != null && !DateTime.now().isBefore(_host!.expiresAt)
          ? tr('配对已过期，请重新生成配对码。')
          : tr('配对失败。请确认两端在同一局域网，允许本地网络访问，再重试。');
    } finally {
      if (!cancelled()) {
        if (_desktopHost && _session == null) {
          final expired =
              _host != null && !DateTime.now().isBefore(_host!.expiresAt);
          if (expired) _error = null;
          _schedule(expired ? 0 : 5);
        }
        _hideQr();
        unawaited(_host?.close());
        setState(() {
          _host = null;
          _busy = false;
        });
        _publishCall();
        if (widget.phone &&
            widget.embedded &&
            _session == null &&
            _foreground) {
          unawaited(_discover());
        }
      }
    }
  }

  int get _liveMask {
    if (_session?.active != true) return 0;
    var mask = 0;
    for (final s in [_session, _extra]) {
      if (s == null || !s.active) continue;
      if (s.camera) mask |= 2;
      if (s.microphone) mask |= 4;
    }
    return mask;
  }

  int _lastMask = 0;
  void _publishCode() {
    final callback = widget.onCode;
    scheduleMicrotask(() => callback?.call(pairingCode));
  }

  void _syncBadges() {
    if (_lastMask == _liveMask) return;
    if (_lastMask == 0) {
      _clock
        ..reset()
        ..start();
    } else if (_liveMask == 0) {
      _clock.stop();
    }
    _lastMask = _liveMask;
    scheduleMicrotask(() {
      if (mounted) widget.onLiveMask?.call(_liveMask);
    });
  }

  void _refresh() {
    _syncBadges();
    _publishCall();
    if (_optionsRoute != null) _changes.value++;
    if (widget.embedded) scheduleMicrotask(_handleSession);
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
        ForegroundTasks.media(_liveMask, s.muted || _extra?.muted == true);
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

  void _hangUp() {
    _extra?.end();
    final s = _session;
    s?.end();
    if (s == null || (widget.phone && widget.embedded)) {
      _reset();
      if (widget.phone && widget.embedded) unawaited(_discover());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = _session;
    final sharing = session != null && !session.ended;
    final phone = widget.phone;
    final pending =
        phone && widget.embedded && (_busy || (sharing && !session.active));
    final active = session != null && session.active;
    final Widget body;
    if (active) {
      body = _activeCall(session);
    } else if (pending) {
      body = _waiting(session);
    } else {
      body = SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: !widget.embedded
                  ? 720
                  : session == null
                  ? 1072
                  : 520,
            ),
            child: ListView(
              key: ValueKey(session?.phase),
              padding: pageInsets(context),
              children: [
                if (!widget.embedded) ...[
                  Text(
                    tr('本机 · {0}', [widget.alias]),
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                ],
                if (session == null)
                  ..._pairing()
                else if (session.ended)
                  ..._ended(session)
                else ...[
                  _tools(session),
                  const SizedBox(height: 24),
                  if (session.phase == PreviewPhase.connecting) ...[
                    const SizedBox(height: 44),
                    const Center(child: CircularProgressIndicator()),
                    const SizedBox(height: 20),
                    Text(
                      phone
                          ? tr('正在开启{0}，请保持在前台。', [session.sources])
                          : tr('正在建立连接…'),
                      textAlign: TextAlign.center,
                    ),
                  ] else
                    ..._confirm(session),
                ],
                if (!widget.embedded) ...[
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
      );
    }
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
      liveLabel: active ? _liveLabel(session) : null,
      phone: phone,
      preview: body,
      controls: pending
          ? SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 10, 16, 32),
              child: Center(
                heightFactor: 1,
                child: CallButton(
                  icon: Icons.call_end_rounded,
                  label: tr('取消连接'),
                  alert: true,
                  size: 62,
                  onPressed: _hangUp,
                ),
              ),
            )
          : (sharing || (_busy && !_desktopHost)) &&
                (!active || !widget.embedded)
          ? SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.colorScheme.error,
                        foregroundColor: theme.colorScheme.onError,
                      ),
                      onPressed: _hangUp,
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
                  ),
                ),
              ),
            )
          : null,
    );
  }

  DialogRoute<void>? _qrRoute;
  void _hideQr() {
    final route = _qrRoute;
    _qrRoute = null;
    if (route != null) {
      scheduleMicrotask(() {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }

  Future<void> _showQr(MediaHost host) async {
    if (_qrRoute != null || _host != host) return;
    final route = DialogRoute<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(tr('扫码连接'), textAlign: TextAlign.center),
        content: SizedBox(
          width: 256,
          height: 256,
          child: ColoredBox(
            color: Colors.white,
            child: QrImageView(
              data: host.qrText,
              padding: const EdgeInsets.all(16),
              semanticsLabel: tr('音视频配对二维码'),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('关闭')),
          ),
        ],
      ),
    );
    _qrRoute = route;
    await Navigator.of(context).push(route);
    if (_qrRoute == route) _qrRoute = null;
  }

  Widget _waiting(PreviewSession? s) {
    final name = s?.remoteAlias ?? _targetName;
    final sources = _camera
        ? (_microphone ? tr('摄像头和麦克风') : tr('摄像头'))
        : tr('麦克风');
    final theme = Theme.of(context);
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, box) => Center(
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CallPortrait(
                    name,
                    size: (box.maxHeight * .24).clamp(66, 138),
                  ),
                  const SizedBox(height: 30),
                  Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _camera
                            ? Icons.videocam_outlined
                            : Icons.mic_none_rounded,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          tr('请求共享{0}', [sources]),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          s == null
                              ? tr('正在连接电脑…')
                              : s.phase == PreviewPhase.waiting
                              ? tr('等待电脑允许')
                              : tr('正在建立共享…'),
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (s != null) _verification(s),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tools(PreviewSession? session) {
    final c = Theme.of(context).colorScheme;
    return Row(
      children: [
        Portrait(
          session?.remoteAlias ?? _targetName,
          size: 46,
          kind: widget.phone ? 'laptop' : 'phone',
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                session?.remoteAlias ?? _targetName,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              if (session?.active == true)
                Text(tr('已连接'), style: TextStyle(color: c.primary)),
            ],
          ),
        ),
        if (widget.phone)
          _gear()
        else
          IconButton(
            tooltip: tr('会议设备'),
            onPressed: openDevices,
            icon: const Icon(Icons.settings_outlined),
          ),
      ],
    );
  }

  List<Widget> _ended(PreviewSession session) {
    final theme = Theme.of(context);
    return [
      SizedBox(
        height: (MediaQuery.sizeOf(context).height * .12).clamp(32, 108),
      ),
      Center(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Opacity(
              opacity: .68,
              child: Portrait(session.remoteAlias, size: 104),
            ),
            Positioned(
              bottom: -3,
              right: -4,
              child: CircleAvatar(
                backgroundColor: theme.colorScheme.surfaceContainer,
                child: Icon(
                  Icons.link_off_rounded,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 28),
      Text(
        session.remoteAlias,
        textAlign: TextAlign.center,
        style: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.bold,
        ),
      ),
      const SizedBox(height: 10),
      Text(
        tr('连接已断开'),
        textAlign: TextAlign.center,
        style: theme.textTheme.titleMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 28),
      Center(
        child: FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size(200, 50)),
          onPressed: () {
            _reset();
            unawaited(_discover());
          },
          icon: const Icon(Icons.refresh_rounded),
          label: Text(tr('重新查找设备')),
        ),
      ),
      if (widget.phone && session.showSettings)
        Center(
          child: TextButton(onPressed: _openSettings, child: Text(tr('去设置'))),
        ),
      if (session.reason != null)
        Center(
          child: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                scrollable: true,
                title: Text(tr('断开原因')),
                content: Text(session.reason!),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(tr('关闭')),
                  ),
                ],
              ),
            ),
            child: Text(tr('断开原因')),
          ),
        ),
    ];
  }

  List<Widget> _pairing() {
    final host = _host;
    final phone = widget.phone;
    final selected = _camera || _microphone;
    final c = Theme.of(context).colorScheme;
    final offers = _computers.values.toList();
    final names = [
      for (final offer in offers) (jsonDecode(offer) as Map)['alias'] as String,
    ];
    final labels = displayNames(names);
    final heading = Expanded(
      child: Text(
        tr('音视频'),
        style: Theme.of(
          context,
        ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
    if (_desktopHost) {
      return [
        Row(
          children: [
            heading,
            IconButton(
              tooltip: tr('扫码连接'),
              onPressed: host == null ? null : () => _showQr(host),
              icon: const Icon(Icons.qr_code_rounded),
            ),
            IconButton(
              tooltip: tr('会议设备'),
              onPressed: openDevices,
              icon: const Icon(Icons.tune_rounded),
            ),
          ],
        ),
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * .13).clamp(24, 146),
        ),
        Center(
          child: CircleAvatar(
            radius: 70,
            backgroundColor: c.primaryContainer,
            child: Icon(
              Icons.phone_android_rounded,
              size: 58,
              color: c.primary,
            ),
          ),
        ),
        const SizedBox(height: 26),
        Text(
          !v2Prefs.discoverable ? tr('附近发现已关闭') : tr('等待手机连接'),
          textAlign: TextAlign.center,
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        if (host != null)
          Text(
            tr('在手机上选择「{0}」', [widget.alias]),
            textAlign: TextAlign.center,
            style: TextStyle(color: c.onSurfaceVariant),
          ),
        const SizedBox(height: 18),
        if (_error != null) Text(_error!, textAlign: TextAlign.center),
        if (!_installed(true) || !_installed(false) || !v2Prefs.discoverable)
          Center(
            child: TextButton.icon(
              onPressed: openDevices,
              icon: const Icon(Icons.settings_outlined),
              label: Text(tr('会议设备')),
            ),
          ),
      ];
    }
    if (widget.embedded && phone) {
      return [
        Row(children: [heading, _gear()]),
        const SizedBox(height: 24),
        MediaSourcePicker(
          choice: (camera: _camera, microphone: _microphone),
          withMic: v2Prefs.withMic,
          onChanged: (choice) {
            if (engaged) return;
            setState(() {
              _camera = choice.camera;
              _microphone = choice.microphone;
            });
          },
        ),
        if (Platform.isAndroid && v2Prefs.backgroundMedia) ...[
          const SizedBox(height: 10),
          Text(
            tr('后台和锁屏时继续共享'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 24),
        if (_error != null) Text(_error!, textAlign: TextAlign.center),
        NearbyHeader(
          title: tr('附近电脑'),
          searching: _finding,
          refresh: _discover,
          scanLabel: tr('扫码连接'),
          scan: selected ? () => _pair(scan: true) : null,
        ),
        const SizedBox(height: 8),
        if (names.isNotEmpty) const Divider(height: 1),
        for (final (i, name) in names.indexed) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Portrait(name, size: 52),
            title: Text(
              labels[i],
              style: const TextStyle(fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(tr('在线')),
            trailing: const Icon(Icons.chevron_right_rounded),
            enabled: selected,
            onTap: selected ? () => _pair(invitation: offers[i]) : null,
          ),
          const Divider(indent: 68, height: 1),
        ],
        if (!_finding && names.isEmpty)
          EmptyNearby(
            () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(tr('找不到设备？')),
                content: Text(tr('请连接同一网络，在电脑上打开易连并允许附近发现。')),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(tr('知道了')),
                  ),
                ],
              ),
            ),
          ),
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
        if (!widget.embedded) Text(tr('按需安装，配对后再开启。只传文件、看画面或试听时可跳过。')),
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

  Widget _verification(PreviewSession s) => ExpansionTile(
    key: ValueKey(s),
    leading: const Icon(Icons.verified_user_outlined, size: 20),
    title: Text(tr('核对配对码')),
    shape: const Border(),
    collapsedShape: const Border(),
    childrenPadding: const EdgeInsets.only(bottom: 16),
    children: [
      SelectableText(
        s.checkCode,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 6),
      Text(tr('号码不一致请立即断开。')),
    ],
  );
  bool _asking = false;
  Widget _backgroundSwitch(PreviewSession primary) => SwitchListTile(
    key: const ValueKey('background-sharing'),
    secondary: const Icon(Icons.phonelink_lock_outlined),
    title: Text(tr('后台和锁屏时继续共享')),
    subtitle: _backgroundConsent && primary.active
        ? Text(
            ForegroundTasks.mediaReady ? tr('后台共享已开启，可从通知栏停止。') : tr('正在开启…'),
          )
        : null,
    value: _backgroundConsent,
    onChanged: _asking
        ? null
        : (enabled) async {
            setState(() => _asking = true);
            if (_optionsRoute != null) _changes.value++;
            final ok = enabled && await ForegroundTasks.permission();
            if (!mounted) return;
            setState(() => _asking = false);
            if (_session != primary || primary.ended) return;
            _backgroundConsent = ok;
            _refresh();
            if (enabled && !ok) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(tr('请先开启通知权限'))));
            }
          },
  );
  List<Widget> _confirm(PreviewSession s) {
    final theme = Theme.of(context);
    if (widget.embedded) {
      return [
        const SizedBox(height: 20),
        Text(
          tr('等待手机开始共享'),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 22),
        const Center(
          child: SizedBox(width: 128, child: LinearProgressIndicator()),
        ),
      ];
    }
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

  Widget _activeCall(PreviewSession s) {
    final tracks = MediaTracks(s, _extra);
    if (widget.phone) {
      return PhoneCall(
        tracks: tracks,
        clock: _clock,
        onMinimize: widget.onMinimize,
        onMore: () => _showOptions(s),
        onLens: _adjustLens,
        onHangUp: _hangUp,
        onAdd: !canAdd
            ? null
            : (video) {
                if (_session != s ||
                    !s.active ||
                    s.busy ||
                    _extra != null ||
                    s.camera == s.microphone ||
                    s.camera == video) {
                  return;
                }
                _openExtra(_channel + 1, video);
              },
      );
    }
    final camera = tracks.video, audio = tracks.audio;
    final extra = _extra;
    return DesktopCall(
      tracks: tracks,
      clock: _clock,
      onDevices: openDevices,
      onHangUp: _hangUp,
      outputMuted: _outputMuted,
      onMute: audio != null && _live(false) ? _toggleOutputMute : null,
      review:
          extra != null &&
              _inlineDecision != null &&
              extra.phase == PreviewPhase.review
          ? _extraBanner(extra)
          : null,
      outputs: [
        if (camera != null) _outputRow(camera, true),
        if (camera != null && audio != null) const Divider(height: 1),
        if (audio != null) ...[
          _outputRow(audio, false),
          if (camera != null) CompactMeter(audio, outputMuted: _outputMuted),
          const Divider(height: 1),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.headphones_outlined),
            value: audio.monitor,
            title: Text(tr('在电脑上试听')),
            subtitle: Text(
              _listeningBlocked ? tr('请先关闭虚拟麦克风输出') : tr('建议戴上耳机，避免产生回声。'),
            ),
            onChanged:
                !_listeningBlocked &&
                    audio.rtc!.canMonitor &&
                    !audio.monitorBusy
                ? audio.setMonitor
                : null,
          ),
          if (audio.monitorError != null)
            Text(
              audio.monitorError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_windows != null &&
              _audio?.device != MicrophoneDevice.bridgeMissing)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => MeetingLink.sound.open(context),
                icon: const Icon(Icons.volume_up_outlined, size: 19),
                label: Text(tr('打开声音设置')),
              ),
            ),
        ],
        if (extra != null && !extra.ended && extra.phase != PreviewPhase.review)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: extra.end,
              icon: const Icon(Icons.stop_circle_outlined, size: 19),
              label: Text(tr('停止共享{0}', [extra.sources])),
            ),
          ),
      ],
    );
  }

  void _toggleOutputMute() {
    setState(() {
      _outputMuted = !_outputMuted;
      if (_outputMuted) _muteEpoch++;
    });
    _audio?.reconcile();
    _macAudio?.reconcile();
  }

  bool get _recheckAudio =>
      _audio != null &&
      switch (_audio!.device) {
        MicrophoneDevice.changed ||
        MicrophoneDevice.busy ||
        MicrophoneDevice.defaultPlayback ||
        MicrophoneDevice.defaultCommunications ||
        MicrophoneDevice.defaultOutput ||
        MicrophoneDevice.unavailable => true,
        _ => false,
      };

  Future<void> _switchOutput(PreviewSession s, bool video) async {
    if (!_current(s) ||
        !s.active ||
        !(video ? s.allowCamera : s.allowMicrophone)) {
      return;
    }
    if (!video && _recheckAudio) {
      await _audio!.check();
      return;
    }
    if (!_installed(video)) {
      await openDevices();
      return;
    }
    if (!video) _sentAudio = true;
    if (!_live(video)) {
      await _startOutput(video, s);
      return;
    }
    if (video) {
      await (_windows?.stop() ?? _macCamera?.stop());
    } else {
      await (_audio?.stop() ?? _macAudio?.stop());
      if (mounted && _current(s)) setState(() => _outputMuted = false);
    }
  }

  Widget _outputRow(PreviewSession s, bool video) {
    final allowed = video ? s.allowCamera : s.allowMicrophone;
    final live = _live(video), installed = _installed(video);
    final idle = video
        ? (_windows?.idle ?? _macCamera?.idle ?? true)
        : (_audio?.idle ?? _macAudio?.idle ?? true);
    final muted = !video && (s.muted || _outputMuted);
    final ready = video ? _feed() != null : _audioFeed() != null;
    final canSwitch =
        allowed && (live || (idle && (!installed || (ready && !muted))));
    final message = video
        ? _windows?.message ?? _macCamera?.message
        : _audio?.message ?? _macAudio?.message;
    final subtitle = !allowed
        ? tr('仅在易连中预览')
        : live
        ? (video
              ? 'EasyLink Camera'
              : _windows != null
              ? 'CABLE Output'
              : 'EasyLink Microphone')
        : message ??
              (video && installed && !ready
                  ? tr('等待第一帧画面…')
                  : !video &&
                        _audio != null &&
                        !(idle && installed && ready && !muted)
                  ? MicrophoneCard.description(
                      _audio!,
                      allowed: true,
                      monitoring: s.monitor || s.monitorBusy,
                      muted: muted,
                      ready: ready,
                    )
                  : tr('未开启'));
    final label = video ? tr('虚拟摄像头') : tr('虚拟麦克风');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Icon(video ? Icons.videocam_outlined : Icons.mic_none_rounded),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (allowed && !installed && !live)
            TextButton(
              onPressed: canSwitch ? () => _switchOutput(s, video) : null,
              child: Text(!video && _recheckAudio ? tr('重新检测') : tr('会议设备')),
            )
          else
            Semantics(
              label: label,
              child: Tooltip(
                message: !allowed
                    ? tr('仅在易连中预览')
                    : live
                    ? tr('停止输出')
                    : tr('开启输出'),
                child: Switch.adaptive(
                  value: live,
                  onChanged: canSwitch ? (_) => _switchOutput(s, video) : null,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _adjustLens(
    PreviewSession s, {
    double? x,
    double? y,
    double? factor,
  }) async {
    if (!_current(s) || !s.active || !s.camera || s.busy) return;
    final ok = await s.rtc!.lens(x: x, y: y, factor: factor);
    if (!mounted || !_current(s) || !s.active) return;
    if (ok) {
      setState(() {});
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('当前镜头不支持此操作'))));
    }
  }

  void _closeOptions() {
    final route = _optionsRoute;
    _optionsRoute = null;
    if (route != null) {
      scheduleMicrotask(() {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }

  Future<void> _showOptions(PreviewSession primary) async {
    if (primary != _session || !primary.active || _optionsRoute != null) return;
    final route = DialogRoute<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        constraints: const BoxConstraints(maxWidth: 430),
        child: ValueListenableBuilder<int>(
          valueListenable: _changes,
          builder: (ctx, _, _) {
            if (!mounted || _session != primary || !primary.active) {
              return const SizedBox.shrink();
            }
            final tracks = MediaTracks(primary, _extra);
            final camera = tracks.video, audio = tracks.audio;
            final view = camera?.rtc;
            final microphoneAllowed = audio?.allowMicrophone == true;
            final c = Theme.of(ctx).colorScheme;
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 15),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('更多选项'),
                            style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          tooltip: tr('关闭'),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  if (camera != null && audio != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: CompactMeter(audio, outputMuted: false),
                    ),
                  if (camera != null && view != null) ...[
                    if (camera.canMirror)
                      SwitchListTile.adaptive(
                        secondary: const Icon(Icons.flip),
                        title: Text(tr('画面镜像')),
                        value: camera.mirror,
                        onChanged: camera.busy
                            ? null
                            : (_) => camera.toggleMirror(),
                      ),
                    if (view.hasTorch)
                      SwitchListTile.adaptive(
                        secondary: const Icon(Icons.flashlight_on_outlined),
                        title: Text(tr('补光灯')),
                        value: view.torch,
                        onChanged: camera.busy
                            ? null
                            : (_) => camera.toggleTorch(),
                      ),
                    ListTile(
                      leading: const Icon(Icons.center_focus_strong),
                      title: Text(tr('恢复自动对焦')),
                      subtitle: Text(tr('轻点画面对焦')),
                      onTap: camera.busy
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _adjustLens(camera);
                            },
                    ),
                    const Divider(height: 1),
                  ],
                  if (Platform.isAndroid) ...[
                    SwitchListTile.adaptive(
                      title: Text(tr('共享时调暗屏幕')),
                      secondary: const Icon(Icons.brightness_4_outlined),
                      value: _dimmed,
                      onChanged: (v) async {
                        await _dim(v);
                        if (mounted) _changes.value++;
                      },
                    ),
                    _backgroundSwitch(primary),
                  ],
                  if (camera?.allowCamera == true || microphoneAllowed)
                    ExpansionTile(
                      leading: const Icon(Icons.verified_user_outlined),
                      title: Text(tr('会议设备授权')),
                      children: [
                        if (camera != null && camera.allowCamera)
                          ListTile(
                            title: Text(tr('撤销摄像头授权')),
                            subtitle: Text(tr('关闭后仅在易连中预览')),
                            onTap: camera.revokeCameraOutput,
                          ),
                        if (audio != null && microphoneAllowed)
                          ListTile(
                            title: Text(tr('撤销麦克风授权')),
                            subtitle: Text(
                              audio == primary && tracks.extra?.active == true
                                  ? tr('这将停止两项共享并断开连接。')
                                  : tr('撤销后停止采集声音。'),
                            ),
                            onTap: audio.revokeMicrophoneOutput,
                          ),
                      ],
                    ),
                  if (widget.embedded)
                    ListTile(
                      leading: const Icon(Icons.tune_rounded),
                      title: Text(tr('音视频设置')),
                      subtitle: Text(tr('更改在下次共享时生效')),
                      onTap: () {
                        Navigator.pop(ctx);
                        _options();
                      },
                    ),
                  if (camera != null && audio != null) ...[
                    const Divider(height: 1),
                    if (tracks.canStop(false))
                      ListTile(
                        leading: Icon(Icons.mic_off_outlined, color: c.error),
                        title: Text(tr('关闭麦克风')),
                        onTap: audio.busy
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                tracks.stop(false);
                              },
                      ),
                    if (tracks.extra?.active == true)
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          tr('先开启的{0}用于维持连接，挂断将停止两项共享。', [primary.sources]),
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
    _optionsRoute = route;
    await Navigator.of(context).push(route);
    if (_optionsRoute == route) _optionsRoute = null;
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
