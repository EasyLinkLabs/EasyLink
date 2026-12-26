import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart'
    show RTCVideoView, RTCVideoViewObjectFit;

import 'media_rtc.dart';
import 'media_session.dart';
import 'strings.dart';
import 'v2.dart';

/// A view of existing sessions. A simultaneous request has one owner for
/// both tracks. An added source has its own controls and lifetime.
class MediaTracks {
  const MediaTracks(this.primary, [this.extra]);

  final PreviewSession primary;
  final PreviewSession? extra;

  PreviewSession? _source(bool video) {
    if (!primary.active) return null;
    bool carries(PreviewSession s) => video ? s.camera : s.microphone;
    if (carries(primary)) return primary;
    final other = extra;
    return other != null && other.active && carries(other) ? other : null;
  }

  PreviewSession? get video => _source(true);
  PreviewSession? get audio => _source(false);
  PreviewSession? get pending {
    final other = extra;
    return other != null && !other.active && !other.ended ? other : null;
  }

  // Ending the original single-source session also closes the shared
  // signaling connection. Never expose that as a single-track action.
  bool canStop(bool camera) {
    final owner = _source(camera);
    return owner != null &&
        (owner == extra || (owner.camera && owner.microphone));
  }

  void stop(bool camera) {
    final owner = _source(camera);
    if (owner == null || owner.busy || !canStop(camera)) return;
    if (owner == extra) {
      owner.end();
    } else {
      unawaited(owner.stopOne(video: camera));
    }
  }
}

class _Elapsed extends StatefulWidget {
  const _Elapsed(this.clock);

  final Stopwatch clock;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    if (TickerMode.valuesOf(context).enabled) {
      _timer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock.elapsed;
    String two(int v) => v.toString().padLeft(2, '0');
    return Text(
      [
        if (t.inHours != 0) two(t.inHours),
        two(t.inMinutes % 60),
        two(t.inSeconds % 60),
      ].join(':'),
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
    );
  }
}

class CallPortrait extends StatelessWidget {
  const CallPortrait(this.name, {super.key, required this.size});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent.withValues(alpha: .035),
        border: Border.all(color: accent.withValues(alpha: .12)),
      ),
      child: Padding(
        padding: EdgeInsets.all(size * .09),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: accent.withValues(alpha: .07),
          ),
          child: Padding(
            padding: EdgeInsets.all(size * .12),
            child: Portrait(name, size: size),
          ),
        ),
      ),
    );
  }
}

class CallButton extends StatelessWidget {
  const CallButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.video = false,
    this.alert = false,
    this.selected = false,
    this.size = 54,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool video, alert, selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final bg = alert
        ? const Color(0xffe63442)
        : selected
        ? c.primaryContainer
        : video
        ? Colors.black54
        : c.surfaceContainer;
    return Opacity(
      opacity: onPressed == null ? .5 : 1,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: bg),
                  child: Icon(
                    icon,
                    size: size * .47,
                    color: alert || (video && !selected)
                        ? Colors.white
                        : selected
                        ? c.primary
                        : c.onSurface,
                  ),
                ),
                const SizedBox(height: 7),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: video ? Colors.white : c.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CallTitle extends StatelessWidget {
  const _CallTitle(
    this.name,
    this.status,
    this.clock, {
    this.phone = false,
    this.video = false,
  });

  final String name, status;
  final Stopwatch clock;
  final bool phone, video;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Column(
      crossAxisAlignment: phone
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
            color: video ? Colors.white : c.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        DefaultTextStyle(
          style: theme.textTheme.bodyMedium!.copyWith(
            color: video ? Colors.white : c.onSurfaceVariant,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.circle, color: Color(0xff25be80), size: 9),
                const SizedBox(width: 6),
                Text(status),
                const SizedBox(width: 9),
                _Elapsed(clock),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Only the meter listens to the high-frequency samples. No periodic
/// animations or generated levels when a microphone is silent.
class MicrophoneLevel extends StatelessWidget {
  const MicrophoneLevel(
    this.engine, {
    super.key,
    required this.muted,
    this.compact = false,
  });

  final PreviewRtc engine;
  final bool muted, compact;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return ValueListenableBuilder<int>(
      valueListenable: engine.meterTick,
      builder: (context, _, _) {
        final level = engine.displayLevel;
        final height = compact ? 40.0 : 64.0;
        final readings = engine.levels;
        Widget bar(int i) {
          final j = readings.length - 24 + i;
          final value = muted || level == null || j < 0
              ? 0.0
              : math.sqrt(readings[j].clamp(0.0, 1.0));
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: AnimatedContainer(
                duration: Duration(milliseconds: engine.phone ? 100 : 60),
                curve: Curves.easeOut,
                height: 4 + (height - 4) * value,
                decoration: BoxDecoration(
                  color: muted || level == null
                      ? c.outlineVariant
                      : Color.lerp(c.primary, c.primaryContainer, value * .55),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: height,
              child: Row(children: [for (var i = 0; i < 24; i++) bar(i)]),
            ),
            SizedBox(height: compact ? 4 : 12),
            Text(
              muted
                  ? tr('麦克风已静音')
                  : level == null
                  ? tr('麦克风已开启，等待电平数据。')
                  : tr('麦克风电平 {0}%', [(level * 100).round()]),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: c.onSurfaceVariant,
                fontSize: compact ? 12 : 14,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _VoiceView extends StatelessWidget {
  const _VoiceView(this.session, {this.muted = false});
  final PreviewSession session;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final engine = session.rtc!;
    return LayoutBuilder(
      builder: (context, box) {
        final across = box.maxHeight < 300 && box.maxWidth >= 410;
        final side = math
            .min(box.maxWidth * .46, box.maxHeight * .34)
            .clamp(56.0, 152.0);
        final avatar = CallPortrait(session.remoteAlias, size: side);
        final meter = ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(370, box.maxWidth * .84),
          ),
          child: MicrophoneLevel(engine, muted: session.muted || muted),
        );
        return Center(
          child: SingleChildScrollView(
            primary: false,
            child: across
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      avatar,
                      const SizedBox(width: 16),
                      Flexible(child: meter),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      avatar,
                      SizedBox(height: (box.maxHeight * .12).clamp(16, 66)),
                      meter,
                    ],
                  ),
          ),
        );
      },
    );
  }
}

/// Convert the tap on a center-cropped, possibly mirrored feed back to
/// the normalized coordinates the existing camera controls expect.
Offset cameraFocusPoint(Size viewport, double aspect, Offset tap, bool mirror) {
  final source = Size(aspect, 1);
  final shown = applyBoxFit(BoxFit.cover, source, viewport).source;
  final rect = Alignment.center.inscribe(shown, Offset.zero & source);
  final x = ((rect.left + tap.dx / viewport.width * rect.width) / source.width)
      .clamp(0.0, 1.0);
  final y = (rect.top + tap.dy / viewport.height * rect.height).clamp(0.0, 1.0);
  return Offset(mirror ? 1 - x : x, y);
}

class _Picture extends StatefulWidget {
  const _Picture(this.session, {super.key, this.onFocus});
  final PreviewSession session;
  final ValueChanged<Offset>? onFocus;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  Offset? _focus;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final view = s.rtc?.renderer;
    final fill = widget.onFocus != null;
    if (view == null || !view.renderVideo) {
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Text(
            tr('等待第一帧画面…'),
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: !fill || s.busy
            ? null
            : (e) {
                if (!s.active || s.busy || !s.camera) return;
                final aspect = view.value.aspectRatio;
                if (!aspect.isFinite || aspect <= 0 || box.biggest.isEmpty) {
                  return;
                }
                final p = e.localPosition;
                widget.onFocus!(
                  cameraFocusPoint(box.biggest, aspect, p, s.mirror),
                );
                setState(() => _focus = p);
                _hide?.cancel();
                _hide = Timer(const Duration(milliseconds: 1100), () {
                  if (mounted) setState(() => _focus = null);
                });
              },
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RTCVideoView(
                view,
                mirror: s.mirror,
                objectFit: fill
                    ? RTCVideoViewObjectFit.RTCVideoViewObjectFitCover
                    : RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
              ),
              if (_focus case final p?)
                Positioned(
                  left: p.dx - 26,
                  top: p.dy - 26,
                  child: const Icon(
                    Icons.crop_free,
                    size: 52,
                    color: Colors.white,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _quality(PreviewSession session) {
  final engine = session.rtc!;
  final stats = engine.stats;
  final w = stats.width, h = stats.height;
  if (w != null && h != null && w > 0 && h > 0) return '${math.min(w, h)}p';
  return engine.fullHd
      ? '1080p'
      : engine.lowBandwidth
      ? '480p'
      : '720p';
}

class VideoQuality extends StatelessWidget {
  const VideoQuality(this.session, {super.key, this.compact = false});
  final PreviewSession session;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final stats = session.rtc!.stats;
    final details = [
      if (stats.width != null && stats.height != null)
        '${stats.width} × ${stats.height}'
      else
        _quality(session),
      if (stats.fps != null) '${stats.fps} fps',
    ].join(' · ');
    return Tooltip(
      message: details,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black45,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(
            compact ? _quality(session) : details,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ),
    );
  }
}

/// The phone chooses capture. A peer can approve an offer but never
/// toggle a sensor. Requests on the second channel leave this page live.
class PhoneCall extends StatelessWidget {
  const PhoneCall({
    super.key,
    required this.tracks,
    required this.clock,
    required this.onHangUp,
    required this.onMore,
    required this.onLens,
    this.onMinimize,
    this.onAdd,
  });

  final MediaTracks tracks;
  final Stopwatch clock;
  final VoidCallback onMore, onHangUp;
  final VoidCallback? onMinimize;
  final ValueChanged<bool>? onAdd;
  final void Function(PreviewSession, {double? x, double? y, double? factor})
  onLens;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final audio = tracks.audio, camera = tracks.video;
    final pending = tracks.pending;
    final video = camera != null;
    final fg = video ? Colors.white : c.onSurface;
    final active = tracks.primary;
    final status = audio == null
        ? tr('仅摄像头')
        : audio.muted
        ? tr('已静音')
        : tr('共享中');
    final add = pending == null && !active.busy ? onAdd : null;
    final videoEngine = camera?.rtc;

    Widget button(
      IconData icon,
      String label,
      VoidCallback? pressed, {
      bool selected = false,
      bool alert = false,
    }) => Expanded(
      child: CallButton(
        icon: icon,
        label: label,
        onPressed: pressed,
        selected: selected,
        video: video,
        alert: alert,
        size: video ? 50 : 56,
      ),
    );

    final bottom = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (audio != null)
          button(
            audio.muted ? Icons.mic_off_outlined : Icons.mic_none_rounded,
            audio.muted ? tr('取消静音') : tr('静音'),
            audio.busy ? null : audio.toggleMute,
            selected: audio.muted,
          )
        else if (onAdd != null)
          button(
            Icons.mic_none_rounded,
            tr('开麦'),
            add == null ? null : () => add(false),
          ),
        if (camera == null && onAdd != null)
          button(
            Icons.videocam_outlined,
            tr('开视频'),
            add == null ? null : () => add(true),
          ),
        if (camera != null && tracks.canStop(true))
          button(
            Icons.videocam_off_outlined,
            tr('关视频'),
            camera.busy ? null : () => tracks.stop(true),
          ),
        if (camera != null)
          button(
            Icons.flip_camera_android_outlined,
            tr('翻转'),
            camera.busy ? null : camera.switchCamera,
          ),
        button(Icons.more_horiz_rounded, tr('更多'), onMore),
        button(Icons.call_end_rounded, tr('挂断'), onHangUp, alert: true),
      ],
    );
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Align(
            alignment: Alignment.centerLeft,
            child: onMinimize == null
                ? null
                : IconButton(
                    color: fg,
                    onPressed: onMinimize,
                    tooltip: tr('收起音视频'),
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 30,
                    ),
                  ),
          ),
        ),
        Expanded(
          child: _CallTitle(
            active.remoteAlias,
            status,
            clock,
            phone: true,
            video: video,
          ),
        ),
        SizedBox(
          width: 72,
          height: 46,
          child: Align(
            alignment: Alignment.centerRight,
            child: camera == null
                ? null
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: VideoQuality(camera, compact: true),
                  ),
          ),
        ),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: video || c.brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (camera != null) ...[
            _Picture(
              camera,
              key: ObjectKey(camera),
              onFocus: (point) => onLens(camera, x: point.dx, y: point.dy),
            ),
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black54,
                      Colors.transparent,
                      Colors.transparent,
                      Colors.black87,
                    ],
                    stops: [0, .24, .6, 1],
                  ),
                ),
              ),
            ),
          ],
          SafeArea(
            minimum: const EdgeInsets.fromLTRB(10, 12, 10, 16),
            child: LayoutBuilder(
              builder: (context, box) {
                final compact = box.maxHeight < 440;
                final zoom = camera == null
                    ? null
                    : _LensZoom(
                        key: ObjectKey(camera),
                        current: videoEngine?.zoom ?? 1,
                        compact: audio != null,
                        onChange: camera.busy
                            ? null
                            : (factor) => onLens(camera, factor: factor),
                      );
                return Column(
                  children: [
                    header,
                    Expanded(
                      child: !video && audio != null
                          ? _VoiceView(audio)
                          : Align(
                              alignment: Alignment.bottomCenter,
                              child: Padding(
                                padding: EdgeInsets.only(
                                  bottom: compact ? 4 : 16,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (videoEngine?.hot == true)
                                      Flexible(
                                        child: Text(
                                          tr('手机温度偏高，已请求降低视频码率。请注意散热。'),
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            backgroundColor: Colors.black54,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    if (zoom != null)
                                      Flexible(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: zoom,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                    ),
                    if (pending != null)
                      Container(
                        margin: const EdgeInsets.only(
                          bottom: 8,
                          left: 6,
                          right: 6,
                        ),
                        padding: const EdgeInsets.only(left: 12),
                        constraints: const BoxConstraints(maxWidth: 450),
                        decoration: BoxDecoration(
                          color: video ? Colors.black54 : c.primaryContainer,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              pending.camera
                                  ? Icons.videocam_outlined
                                  : Icons.mic_none_rounded,
                              color: fg,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                pending.phase == PreviewPhase.waiting
                                    ? tr('等待电脑允许共享{0}', [pending.sources])
                                    : tr('正在开启{0}…', [pending.sources]),
                                style: TextStyle(color: fg, fontSize: 13),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            TextButton(
                              onPressed: pending.end,
                              style: TextButton.styleFrom(
                                foregroundColor: video
                                    ? Colors.white
                                    : c.primary,
                              ),
                              child: Text(tr('取消')),
                            ),
                          ],
                        ),
                      ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 470),
                      child: bottom,
                    ),
                    if (!compact)
                      SizedBox(height: (box.maxHeight * .03).clamp(0.0, 28.0)),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Leave the live picture clear in a video call. In camera-only mode
/// the full zoom range is always one tap away.
class _LensZoom extends StatefulWidget {
  const _LensZoom({
    super.key,
    required this.current,
    required this.compact,
    required this.onChange,
  });
  final double current;
  final bool compact;
  final ValueChanged<double>? onChange;
  @override
  State<_LensZoom> createState() => _LensZoomState();
}

class _LensZoomState extends State<_LensZoom> {
  bool expanded = false;
  Timer? hide;

  @override
  void dispose() {
    hide?.cancel();
    super.dispose();
  }

  void select(double factor) {
    hide?.cancel();
    if (widget.compact && !expanded) {
      setState(() => expanded = true);
      hide = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => expanded = false);
      });
      return;
    }
    widget.onChange?.call(factor);
    if (expanded) setState(() => expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final collapsed = widget.compact && !expanded;
    Widget button(double factor) {
      final selected = !collapsed && widget.current == factor;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TextButton(
          onPressed: widget.onChange == null ? null : () => select(factor),
          style: TextButton.styleFrom(
            minimumSize: const Size(44, 42),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            foregroundColor: selected ? c.onPrimary : Colors.white,
            backgroundColor: selected ? c.primary : Colors.black54,
            shape: const StadiumBorder(),
          ),
          child: Text(factor == 1.5 ? '1.5×' : '${factor.toInt()}×'),
        ),
      );
    }

    if (collapsed) return button(widget.current);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final z in [1.0, 1.5, 2.0]) button(z),
      ],
    );
  }
}

/// The preview is independent of the virtual device switches. Keep the
/// disconnect action visible even if a driver error needs multiple lines.
class DesktopCall extends StatefulWidget {
  const DesktopCall({
    super.key,
    required this.tracks,
    required this.clock,
    required this.outputs,
    required this.onDevices,
    required this.onHangUp,
    this.review,
    this.onMute,
    this.outputMuted = false,
  });
  final MediaTracks tracks;
  final Stopwatch clock;
  final List<Widget> outputs;
  final Widget? review;
  final VoidCallback onDevices, onHangUp;
  final VoidCallback? onMute;
  final bool outputMuted;
  @override
  State<DesktopCall> createState() => _DesktopCallState();
}

class _DesktopCallState extends State<DesktopCall> {
  bool expanded = false;

  @override
  void didUpdateWidget(DesktopCall oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tracks.video == null || widget.tracks.pending != null) {
      expanded = false;
    }
  }

  Widget _preview(BuildContext context) {
    final tracks = widget.tracks;
    final camera = tracks.video;
    if (camera == null) {
      final audio = tracks.audio;
      return audio == null
          ? const SizedBox.shrink()
          : _VoiceView(audio, muted: widget.outputMuted);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _Picture(camera, key: ObjectKey(camera)),
          Positioned(
            left: 10,
            top: 10,
            right: 10,
            child: Align(
              alignment: Alignment.topLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: VideoQuality(camera),
              ),
            ),
          ),
          Positioned(
            bottom: 8,
            right: 8,
            child: IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: Colors.black45,
                foregroundColor: Colors.white,
              ),
              tooltip: expanded ? tr('恢复预览大小') : tr('放大预览'),
              onPressed: () => setState(() => expanded = !expanded),
              icon: Icon(
                expanded
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tracks = widget.tracks;
    final controls = LayoutBuilder(
      builder: (context, size) {
        final shortLabels =
            size.maxWidth < 326 ||
            MediaQuery.textScalerOf(context).scale(14) > 17;
        final muteLabel = widget.outputMuted ? tr('取消静音') : tr('静音');
        final muteIcon = Icon(
          widget.outputMuted ? Icons.mic_off_outlined : Icons.mic_none_rounded,
          size: 20,
        );
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.onMute != null) ...[
              if (shortLabels)
                IconButton.filledTonal(
                  tooltip: muteLabel,
                  onPressed: widget.onMute,
                  icon: muteIcon,
                )
              else
                FilledButton.tonalIcon(
                  onPressed: widget.onMute,
                  icon: muteIcon,
                  label: Text(muteLabel),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                  ),
                ),
              const SizedBox(width: 12),
            ],
            Flexible(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(175, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  backgroundColor: const Color(0xffd92e3c),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.call_end_rounded),
                onPressed: widget.onHangUp,
                label: Text(tr('断开连接'), textAlign: TextAlign.center),
              ),
            ),
          ],
        );
      },
    );
    final panel = [
      Text(
        tr('会议输出'),
        style: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.bold,
        ),
      ),
      const SizedBox(height: 8),
      ...widget.outputs,
    ];
    final name = tracks.primary.remoteAlias;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final font = MediaQuery.textScalerOf(context).scale(14);
          final wide =
              box.maxWidth >= (font <= 16 ? 544 : 670) &&
              box.maxHeight >= 400 &&
              font <= 20;
          final stacked = !wide && !expanded;
          final pad = wide && box.maxWidth >= 700 ? 28.0 : 14.0;
          final short = box.maxHeight < 440;
          final header = Row(
            children: [
              Portrait(name, size: short ? 40 : 50),
              const SizedBox(width: 13),
              Expanded(child: _CallTitle(name, tr('已连接'), widget.clock)),
              if (box.maxWidth >= 520)
                TextButton.icon(
                  onPressed: widget.onDevices,
                  icon: const Icon(Icons.tune_rounded),
                  label: Text(tr('会议设备')),
                )
              else
                IconButton(
                  onPressed: widget.onDevices,
                  tooltip: tr('会议设备'),
                  icon: const Icon(Icons.tune_rounded),
                ),
            ],
          );
          return Padding(
            padding: EdgeInsets.fromLTRB(
              pad,
              short ? 8 : 20,
              pad,
              short ? 10 : 24,
            ),
            child: Column(
              children: [
                if (!short || widget.review == null) header,
                if (widget.review case final request?) ...[
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * .36),
                    child: SingleChildScrollView(
                      primary: false,
                      child: request,
                    ),
                  ),
                ],
                SizedBox(height: short ? 8 : 18),
                Expanded(
                  child: expanded
                      ? _preview(context)
                      : wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 11, child: _preview(context)),
                            SizedBox(width: box.maxWidth >= 700 ? 26 : 16),
                            Expanded(
                              flex: 10,
                              child: Column(
                                children: [
                                  Expanded(
                                    child: ListView(
                                      primary: false,
                                      padding: EdgeInsets.zero,
                                      children: panel,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  controls,
                                ],
                              ),
                            ),
                          ],
                        )
                      : ListView(
                          primary: false,
                          padding: EdgeInsets.zero,
                          children: [
                            SizedBox(
                              height: (box.maxHeight * .41).clamp(220, 420),
                              child: _preview(context),
                            ),
                            const SizedBox(height: 16),
                            ...panel,
                          ],
                        ),
                ),
                if (stacked || expanded) ...[
                  const SizedBox(height: 10),
                  controls,
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class CompactMeter extends StatelessWidget {
  const CompactMeter(this.session, {super.key, required this.outputMuted});
  final PreviewSession session;
  final bool outputMuted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 3, 4, 14),
    child: MicrophoneLevel(
      session.rtc!,
      muted: session.muted || outputMuted,
      compact: true,
    ),
  );
}

class MediaSourcePicker extends StatelessWidget {
  const MediaSourcePicker({
    super.key,
    required this.choice,
    required this.onChanged,
    required this.withMic,
  });
  final MediaChoice choice;
  final ValueChanged<MediaChoice> onChanged;
  final bool withMic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final camera = choice.camera, microphone = choice.microphone;
    final both = camera && microphone;
    Widget source(bool video) {
      final selected = video ? camera : microphone;
      final label = video ? tr('摄像头') : tr('麦克风');
      final color = selected ? c.primary : c.onSurfaceVariant;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: Material(
            color: selected ? c.primaryContainer : c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(15),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onChanged((
                camera: video ? !camera : camera,
                microphone: video
                    ? (microphone || (!camera && withMic))
                    : !microphone,
              )),
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 10,
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        video
                            ? Icons.videocam_outlined
                            : Icons.mic_none_rounded,
                        color: color,
                        size: 23,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                      if (selected) ...[
                        const SizedBox(width: 7),
                        Icon(Icons.check, size: 18, color: color),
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

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          children: [
            CircleAvatar(
              radius: (MediaQuery.sizeOf(context).height * .085).clamp(42, 72),
              backgroundColor: c.primaryContainer,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    camera
                        ? Icons.videocam_outlined
                        : microphone
                        ? Icons.mic_none_rounded
                        : Icons.devices_rounded,
                    size: 58,
                    color: c.primary,
                  ),
                  if (both)
                    Positioned(
                      bottom: -3,
                      right: -7,
                      child: CircleAvatar(
                        radius: 15,
                        backgroundColor: c.primary,
                        child: Icon(
                          Icons.mic_none_rounded,
                          size: 20,
                          color: c.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Text(
              tr('选择共享内容'),
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              camera || microphone ? tr('点击电脑或扫码请求共享') : tr('请至少选择一项'),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                source(false),
                const SizedBox(width: 10),
                source(true),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
