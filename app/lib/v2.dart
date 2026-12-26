import 'dart:math' as math;
import 'background.dart';
import 'device_profile.dart';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'sky.dart';
import 'motion_send.dart';
import 'strings.dart';
import 'workspace.dart';
import 'updates.dart';

final v2Prefs = Preferences();

class Preferences {
  MotionSendPreference motion = const MotionSendPreference.original();
  int height = 720;
  bool noise = true,
      echo = true,
      gain = true,
      videoOutput = true,
      audioOutput = true,
      withMic = false;
  bool backgroundMedia = false;
  bool discoverable = true;
  final hints = <bool>{};
  Future<File> file() async =>
      File('${(await getApplicationSupportDirectory()).path}/v2.txt');
  Future<void> load() async {
    try {
      final data = await (await file()).readAsLines();
      restoreMedia(data);
      appearance.value = ThemeMode.values.byName(data[0]);
    } catch (_) {
      /* use defaults */
    }
  }

  void restoreMedia(List<String> data) {
    final h = int.tryParse(data[1]);
    if ([480, 720, 1080].contains(h)) height = h!;
    noise = data[2] != 'off';
    discoverable = data.length < 4 || data[3] != 'off';
    if (data.length > 4 && data[4] == 'yes') hints.add(true);
    if (data.length > 5 && data[5] == 'yes') hints.add(false);
    echo = data.length < 7 || data[6] != 'off';
    gain = data.length < 8 || data[7] != 'off';
    videoOutput = data.length < 9 || data[8] != 'off';
    audioOutput = data.length < 10 || data[9] != 'off';
    backgroundMedia = data.length > 11 && data[11] == 'on';
    withMic = data.length > 10 && data[10] == 'on';
    motion = MotionSendPreference.parse(data.elementAtOrNull(12));
  }

  String serialize() => [
    appearance.value.name,
    '$height',
    noise ? 'on' : 'off',
    discoverable ? 'on' : 'off',
    hints.contains(true) ? 'yes' : 'no',
    hints.contains(false) ? 'yes' : 'no',
    for (final value in [
      echo,
      gain,
      videoOutput,
      audioOutput,
      withMic,
      backgroundMedia,
    ])
      value ? 'on' : 'off',
    motion.serialize(),
  ].join('\n');

  Future<bool> save() async {
    try {
      await (await file()).writeAsString(serialize(), flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }
}

class Glyph extends StatelessWidget {
  const Glyph(this.id, {super.key, this.size = 22, this.color});
  final String id;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/v2/$id.png',
    width: size,
    height: size,
    color:
        color ??
        IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurface,
    excludeFromSemantics: true,
  );
}

class Portrait extends StatelessWidget {
  const Portrait(this.name, {super.key, this.size = 46, this.kind});
  final String name;
  final double size;
  final String? kind;
  @override
  Widget build(BuildContext context) {
    final index = portraitIndex(name);
    final scheme = Theme.of(context).colorScheme;
    final symbol = switch (kind) {
      'tablet' => 'tablet',
      'phone' => 'smartphone',
      'laptop' => 'laptop',
      _ => 'monitor',
    };
    final label = switch (kind) {
      'tablet' => tr('平板'),
      'phone' => tr('手机'),
      _ => tr('电脑'),
    };
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Image.asset(
            index < 0 ? 'assets/brand/easylink.png' : 'assets/v2/p$index.png',
            width: index < 0 ? size * .74 : size,
            excludeFromSemantics: true,
          ),
          if (kind != null)
            Positioned(
              right: 1,
              bottom: 1,
              child: Semantics(
                label: label,
                child: Container(
                  width: 29,
                  height: 29,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.surface,
                    border: Border.all(color: scheme.outlineVariant),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x180f2436),
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: RotatedBox(
                    quarterTurns: kind == 'tablet' ? 1 : 0,
                    child: Glyph(symbol, size: 17, color: scheme.onSurface),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class NearbyCard extends StatelessWidget {
  const NearbyCard({
    super.key,
    required this.name,
    required this.label,
    required this.kind,
    required this.onTap,
    this.onLongPress,
    this.trusted = false,
    this.changed = false,
  });
  final String name, label, kind;
  final VoidCallback? onLongPress;
  final bool trusted, changed;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final mobile = MediaQuery.sizeOf(context).width <= 760;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: mobile ? 6 : 20, horizontal: 2),
        child: Column(
          children: [
            Portrait(name, kind: kind, size: mobile ? 74 : 86),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: mobile ? 13 : 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              changed
                  ? tr('同名设备，指纹不同')
                  : '●  ${trusted ? tr("已信任") : tr("在线")}',
              style: TextStyle(
                fontSize: 12,
                color: changed ? c.error : c.primary,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class NearbyGrid extends StatelessWidget {
  const NearbyGrid(this.cards, {super.key});
  final List<Widget> cards;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final gap = box.maxWidth > 500 ? 16.0 : 2.0;
      final columns = box.maxWidth < MediaQuery.textScalerOf(context).scale(250)
          ? 2
          : 3;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final card in cards)
            SizedBox(
              width: (box.maxWidth - gap * (columns - 1)) / columns,
              child: card,
            ),
        ],
      );
    },
  );
}

class V2Frame extends StatelessWidget {
  const V2Frame({
    super.key,
    required this.page,
    required this.select,
    required this.receiving,
    required this.child,
    this.liveMask = 0,
    this.immersive = false,
    this.onHistory,
    this.collapseProgress,
    this.request = false,
  });
  final int page;
  final int liveMask;
  final bool immersive;
  final VoidCallback? onHistory;
  final VoidCallback? collapseProgress;
  final ValueChanged<int> select;
  final Widget child;
  final bool receiving, request;
  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width > 760;
    final pinSettings =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    final c = Theme.of(context).colorScheme;
    final items = [
      (tr('发送'), 'upload'),
      (tr('接收'), 'download'),
      (tr('音视频'), 'video'),
      (tr('传输历史'), 'history'),
      (tr('设置'), 'settings'),
    ];
    Widget item(int i) {
      final active = i == page;
      final color = active ? c.primary : c.onSurfaceVariant;
      final label = Text(
        items[i].$1,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: wide ? 15 : 12,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      );
      final glyph = i == 3
          ? Icon(Icons.history_rounded, size: 22, color: color)
          : Glyph(items[i].$2, color: color);
      final icon = i == 4
          ? UpdateBadge(child: glyph)
          : Badge(
              isLabelVisible:
                  i == 1 && receiving || i == 2 && (liveMask & 6) != 0,
              backgroundColor: request && i == 1
                  ? c.error
                  : const Color(0xff14bf92),
              child: glyph,
            );
      return Semantics(
        selected: active,
        button: true,
        child: Material(
          color: active ? c.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: i == 3 ? onHistory : () => select(i),
            child: Padding(
              padding: wide
                  ? const EdgeInsets.symmetric(horizontal: 20, vertical: 15)
                  : const EdgeInsets.symmetric(vertical: 8),
              child: wide
                  ? Row(
                      children: [
                        icon,
                        const SizedBox(width: 15),
                        Expanded(
                          child: FittedBox(
                            alignment: Alignment.centerLeft,
                            fit: BoxFit.scaleDown,
                            child: label,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        icon,
                        const SizedBox(height: 4),
                        FittedBox(fit: BoxFit.scaleDown, child: label),
                      ],
                    ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: page == 1 && collapseProgress == null,
      onPopInvokedWithResult: (pop, _) {
        if (pop) return;
        if (collapseProgress != null) {
          collapseProgress!();
        } else {
          select(1);
        }
      },
      child: Scaffold(
        backgroundColor: c.surface,
        body: SafeArea(
          top: !immersive,
          left: !immersive,
          right: !immersive,
          bottom: !immersive,
          child: Row(
            children: [
              if (wide && !immersive)
                Container(
                  width: 216,
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: c.outlineVariant)),
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: ListView(
                          primary: false,
                          padding: EdgeInsets.fromLTRB(
                            18,
                            30,
                            18,
                            pinSettings ? 0 : 30,
                          ),
                          children: [
                            if (onHistory != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  0,
                                  0,
                                  26,
                                ),
                                child: Row(
                                  children: [
                                    Image.asset(
                                      c.brightness == Brightness.dark
                                          ? 'assets/v2/link-dark.png'
                                          : 'assets/v2/link-light.png',
                                      width: 36,
                                      height: 36,
                                    ),
                                    const SizedBox(width: 9),
                                    const Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          'EasyLink',
                                          style: TextStyle(
                                            fontSize: 21,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            for (final i in [
                              1,
                              0,
                              2,
                              if (onHistory != null) 3,
                              if (!pinSettings) 4,
                            ])
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: item(i),
                              ),
                          ],
                        ),
                      ),
                      if (pinSettings)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 8, 18, 30),
                          child: item(4),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: immersive ? double.infinity : 1072,
                    ),
                    child: Column(
                      children: [
                        if (page != 2 && liveMask != 0)
                          Material(
                            color: c.primaryContainer,
                            child: InkWell(
                              onTap: () => select(2),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      (liveMask & 2) != 0
                                          ? Icons.videocam_outlined
                                          : Icons.mic_none_rounded,
                                      color: c.primary,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        liveMask == 6
                                            ? tr('音视频共享中')
                                            : liveMask == 2
                                            ? tr('摄像头共享中')
                                            : tr('麦克风共享中'),
                                        style: TextStyle(
                                          color: c.primary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.expand_more_rounded,
                                      color: c.primary,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        Expanded(child: child),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: wide || immersive
            ? null
            : DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.outlineVariant)),
                ),
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.all(6),
                  child: Row(
                    children: [
                      for (final i in const [1, 0, 2, 4])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            child: item(i),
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

Widget cornerAction(Widget icon, VoidCallback onTap) => Align(
  alignment: Alignment.centerRight,
  child: SizedBox.square(
    dimension: 48,
    child: IconButton(padding: EdgeInsets.zero, onPressed: onTap, icon: icon),
  ),
);

EdgeInsets pageInsets(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return w > 760
      ? EdgeInsets.fromLTRB(
          (w * .06).clamp(32, 96),
          28,
          (w * .06).clamp(32, 96),
          50,
        )
      : EdgeInsets.fromLTRB(w < 351 ? 12 : 18, 12, w < 351 ? 12 : 18, 30);
}

class Beacon extends StatefulWidget {
  const Beacon(this.active, {super.key});
  final bool active;
  @override
  State<Beacon> createState() => _BeaconState();
}

class _BeaconState extends State<Beacon> with SingleTickerProviderStateMixin {
  late final controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 6000),
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animate = widget.active && !MediaQuery.disableAnimationsOf(context);
    if (animate && !controller.isAnimating) {
      controller.repeat();
    } else if (!animate) {
      controller.stop();
    }
    final side = (MediaQuery.sizeOf(context).shortestSide * .56).clamp(
      160.0,
      242.0,
    );
    return Center(
      child: SizedBox.square(
        dimension: side * 1.12,
        child: RepaintBoundary(
          child: Opacity(
            opacity: widget.active ? 1 : .45,
            child: CustomPaint(
              painter: _LinkMark(
                Theme.of(context).brightness == Brightness.dark,
                animate ? controller : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LinkMark extends CustomPainter {
  _LinkMark(this.dark, this.phase) : super(repaint: phase);
  final bool dark;
  final Animation<double>? phase;

  // Original SVG centred at (150,150). Split the U into four cubic
  // segments so every control point has a matching point on the ring.
  static const magnet = [
    Offset(-14, -43),
    Offset(-14 + 28 / 3, -43 - 28 / 3),
    Offset(14 - 28 / 3, -71 + 28 / 3),
    Offset(14, -71),
    Offset(32.5, -89.5),
    Offset(56, -84.5),
    Offset(70.25, -70.25),
    Offset(84.5, -56),
    Offset(89.5, -32.5),
    Offset(71, -14),
    Offset(71 - 28 / 3, -14 + 28 / 3),
    Offset(43 + 28 / 3, 14 - 28 / 3),
    Offset(43, 14),
  ];

  static double smooth(double value) {
    final x = value.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  static Path morph(double bend, double gap, double angle, double length) {
    final step = length / 4;
    final k = 4 / 3 * math.tan(step / 4);
    final shift = Offset(gap, -gap);
    Offset mix(int i, Offset target) =>
        Offset.lerp(magnet[i] + shift, target, bend)!;
    Offset point(int i) =>
        Offset.fromDirection(angle - math.pi / 4 + (i - 2) * step, 88);
    var p = point(0);
    final start = mix(0, p);
    final path = Path()..moveTo(start.dx, start.dy);
    for (var i = 1; i <= 4; i++) {
      final q = point(i);
      final a = mix(3 * i - 2, p + Offset(-p.dy, p.dx) * k);
      final b = mix(3 * i - 1, q - Offset(-q.dy, q.dx) * k);
      final c = mix(3 * i, q);
      path.cubicTo(a.dx, a.dy, b.dx, b.dy, c.dx, c.dy);
      p = q;
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = (phase?.value ?? 0) * 6000 - 1500;
    final end = t - 3900;
    final snap = smooth((end - 310) / 140);
    final bounce = snap - smooth((end - 450) / 150);
    final gap = 10 * smooth(t / 400) * (1 - snap) - 1.6 * bounce;
    final bar = 1 - smooth(t / 350) + smooth((end - 340) / 155);
    final bend = smooth((t - 400) / 500) - smooth((end - 170) / 220);

    // Start turning 180 ms before the morph finishes. Integrating
    // smoothstep avoids stopping at the boundary between the two motions.
    final remaining = (-end).clamp(0.0, 200.0);
    final x = end > -200
        ? 3000 - remaining * remaining * (2 - remaining / 200) / 200
        : t - 900;
    final z = ((x + 180) / 360).clamp(0.0, 1.0);
    final travel = x >= 180 ? x : 360 * z * z * z * (1 - z / 2);
    final turn = travel * 2 * math.pi / 1500;
    final wave = math.sin(turn);
    final angle = turn - .45 * wave;
    final stretch = 1.24 * wave * smooth(travel / 340);
    final upper = dark ? const Color(0xfff6fff8) : const Color(0xff107368);
    final lower = dark ? const Color(0xffb9f9a5) : const Color(0xff1cbaa2);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 30;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 250 * (1 + .06 * bounce));
    canvas.drawPath(
      morph(bend, gap, angle, math.pi - .56 + stretch),
      pen..color = upper,
    );
    canvas.rotate(math.pi);
    canvas.drawPath(
      morph(bend, gap, angle, math.pi - .56 - stretch),
      pen..color = lower,
    );
    if (bar > 0) {
      canvas.drawLine(
        Offset(-19, 19) * bar,
        Offset(19, -19) * bar,
        pen..strokeWidth = 23 * smooth(bar * 3),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LinkMark oldDelegate) =>
      dark != oldDelegate.dark || phase != oldDelegate.phase;
}

String modeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.system => tr('跟随系统'),
  ThemeMode.dark => tr('深色'),
  ThemeMode.light => tr('浅色'),
};
String qualityLabel(int h) => switch (h) {
  480 => tr('流畅'),
  1080 => tr('超清'),
  _ => tr('高清'),
};
Future<void> mediaOptions(BuildContext context, {bool active = false}) async {
  final p = v2Prefs;
  var height = p.height, noise = p.noise, echo = p.echo, gain = p.gain;
  var cameraOutput = p.videoOutput, microphoneOutput = p.audioOutput;
  var both = p.withMic;
  var background = p.backgroundMedia;
  var asking = false;
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final theme = Theme.of(ctx);
        Widget heading(String label) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 5),
          child: Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        );
        Widget toggle(
          String label,
          bool value,
          ValueChanged<bool>? change, {
          String? note,
        }) => SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          title: Text(label),
          subtitle: note == null ? null : Text(note),
          value: value,
          onChanged: change,
        );
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('音视频设置'),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (active)
                          Text(
                            tr('更改在下次共享时生效'),
                            style: theme.textTheme.bodySmall,
                          ),
                        heading(tr('摄像头')),
                        SegmentedButton<int>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          segments: [
                            for (final h in [480, 720, 1080])
                              ButtonSegment(
                                value: h,
                                label: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('${h}p'),
                                ),
                                tooltip: qualityLabel(h),
                              ),
                          ],
                          selected: {height},
                          onSelectionChanged: (v) =>
                              update(() => height = v.single),
                        ),
                        toggle(
                          tr('同时共享麦克风'),
                          both,
                          (v) => update(() => both = v),
                          note: tr('选择摄像头时默认勾选麦克风'),
                        ),
                        const Divider(height: 1),
                        heading(tr('麦克风')),
                        toggle(
                          tr('环境降噪'),
                          noise,
                          (v) => update(() => noise = v),
                        ),
                        toggle(tr('消除回声'), echo, (v) => update(() => echo = v)),
                        toggle(
                          tr('自动调节音量'),
                          gain,
                          (v) => update(() => gain = v),
                        ),
                        const Divider(height: 1),
                        heading(tr('用作会议设备')),
                        toggle(
                          tr('摄像头'),
                          cameraOutput,
                          (v) => update(() => cameraOutput = v),
                        ),
                        toggle(
                          tr('麦克风'),
                          microphoneOutput,
                          (v) => update(() => microphoneOutput = v),
                        ),
                        Text(
                          tr('关闭后仅在易连中预览'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (Platform.isAndroid) ...[
                          const Divider(height: 22),
                          toggle(
                            tr('后台和锁屏时继续共享'),
                            background,
                            asking
                                ? null
                                : (v) async {
                                    update(() => asking = true);
                                    final ok =
                                        v && await ForegroundTasks.permission();
                                    if (!ctx.mounted) return;
                                    update(() {
                                      asking = false;
                                      background = ok;
                                    });
                                    if (v && !ok) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(content: Text(tr('请先开启通知权限'))),
                                      );
                                    }
                                  },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: asking ? null : () => Navigator.pop(ctx, true),
                  child: Text(tr('保存')),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (saved != true) return;
  p
    ..height = height
    ..videoOutput = cameraOutput
    ..audioOutput = microphoneOutput
    ..withMic = both
    ..backgroundMedia = background
    ..noise = noise
    ..echo = echo
    ..gain = gain;
  if (!await p.save() && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr('无法保存偏好，本次修改仅在当前运行时生效。'))));
  }
}

class AliasDialog extends StatefulWidget {
  const AliasDialog(this.initial, {super.key});
  final String initial;
  @override
  State<AliasDialog> createState() => _AliasDialogState();
}

class _AliasDialogState extends State<AliasDialog> {
  late final input = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Row(
      children: [
        Expanded(child: Text(tr('设备名称'))),
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Glyph('x'),
        ),
      ],
    ),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Portrait(input.text, size: 104),
          const SizedBox(height: 18),
          TextField(
            controller: input,
            maxLength: 32,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: tr('设备名称'), counterText: ''),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                icon: const Glyph('refresh-cw'),
                onPressed: () =>
                    setState(() => input.text = nextName(input.text)),
                label: Text(tr('随机换名')),
              ),
              FilledButton(
                onPressed: DeviceProfile.validAlias(input.text)
                    ? () => Navigator.pop(context, input.text.trim())
                    : null,
                child: Text(tr('保存')),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class NearbyHeader extends StatefulWidget {
  const NearbyHeader({
    super.key,
    required this.title,
    required this.searching,
    required this.refresh,
    required this.scan,
    required this.scanLabel,
  });
  final String title, scanLabel;
  final bool searching;
  final VoidCallback? scan, refresh;
  @override
  State<NearbyHeader> createState() => _NearbyHeaderState();
}

class _NearbyHeaderState extends State<NearbyHeader>
    with SingleTickerProviderStateMixin {
  late final spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  @override
  void initState() {
    super.initState();
    if (widget.searching) spin.repeat();
  }

  @override
  void didUpdateWidget(NearbyHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searching != widget.searching) {
      if (widget.searching) {
        spin.repeat();
      } else {
        spin.reset();
      }
    }
  }

  @override
  void dispose() {
    spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          widget.title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
      ),
      IconButton(
        tooltip: widget.scanLabel,
        onPressed: widget.scan,
        icon: Semantics(
          label: widget.scanLabel,
          child: const Glyph('scan-line'),
        ),
      ),
      IconButton(
        tooltip: tr('重新查找'),
        onPressed: widget.searching ? null : widget.refresh,
        icon: RotationTransition(turns: spin, child: const Glyph('refresh-cw')),
      ),
    ],
  );
}

class EmptyNearby extends StatelessWidget {
  const EmptyNearby(this.help, {super.key});
  final VoidCallback help;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 32),
    child: Column(
      children: [
        Text(
          tr('暂未发现设备'),
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        TextButton(onPressed: help, child: Text(tr('找不到设备？'))),
      ],
    ),
  );
}
