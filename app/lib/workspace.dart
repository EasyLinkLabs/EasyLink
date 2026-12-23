import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'strings.dart';
import 'device_profile.dart';

final appearance = ValueNotifier(ThemeMode.system);

class ThemeSwitch extends StatelessWidget {
  const ThemeSwitch({super.key});
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: tr('切换明暗模式'),
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
      onPressed: () =>
          appearance.value = dark ? ThemeMode.light : ThemeMode.dark,
    );
  }
}

enum Section {
  files(Icons.home_outlined, '文件互传'),
  inbox(Icons.inbox_outlined, '收件箱'),
  history(Icons.history_rounded, '传输记录'),
  preview(Icons.videocam_outlined, '音视频预览');

  const Section(this.icon, this._label);
  final IconData icon;
  final String _label;
  String get label => tr(_label);
}

IconData deviceIcon(String icon) => switch (icon) {
  'phone' => Icons.smartphone_rounded,
  'tablet' => Icons.tablet_mac_rounded,
  'laptop' => Icons.laptop_mac_rounded,
  _ => Icons.desktop_windows_rounded,
};

ThemeData easyTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff086557),
    brightness: brightness,
    primary: light ? const Color(0xff007966) : const Color(0xff74e1c7),
    surface: light ? Colors.white : const Color(0xff182426),
    onSurface: light ? const Color(0xff132f36) : const Color(0xffeefaf7),
    onSurfaceVariant: light ? const Color(0xff61747b) : const Color(0xffabc5c0),
    surfaceContainerLow: light
        ? const Color(0xfff5f8f9)
        : const Color(0xff111b1c),
    surfaceContainer: light ? const Color(0xffe9efec) : const Color(0xff253732),
    primaryContainer: light ? const Color(0xffdcf6ee) : const Color(0xff153d36),
    outlineVariant: light ? const Color(0xffe2ebea) : const Color(0xff314343),
  );
  return ThemeData(
    colorScheme: colors.copyWith(onPrimary: colors.surface),
    scaffoldBackgroundColor: colors.surface,
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    useMaterial3: true,
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.primaryContainer,
      elevation: 0,
      height: 62,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(
          color: colors.onSurface,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dividerTheme: DividerThemeData(color: colors.outlineVariant, thickness: 1),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
  );
}

class Workspace extends StatelessWidget {
  const Workspace({
    super.key,
    required this.sections,
    this.onMedia,
    required this.current,
    required this.onSelect,
    required this.onSettings,
    required this.profile,
    required this.hasRequest,
    required this.child,
  });

  final List<Section> sections;
  final ValueChanged<bool>? onMedia;
  final Section current;
  final ValueChanged<Section> onSelect;
  final VoidCallback? onSettings;
  final DeviceProfile profile;
  final bool hasRequest;
  final Widget child;

  Widget _brand(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset(
        'assets/brand/easylink.png',
        width: 28,
        height: 28,
        excludeFromSemantics: true,
      ),
      const SizedBox(width: 9),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            'EasyLink',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -.9,
            ),
          ),
        ),
      ),
    ],
  );

  Widget _settings(BuildContext context, bool wide) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tr('本机设置'),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onSettings,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: wide ? 16 : 10,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(deviceIcon(profile.icon), size: 20, color: colors.primary),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    profile.alias,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 7),
                Icon(
                  Icons.tune_rounded,
                  size: 17,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _icon(Section item) => Badge(
    isLabelVisible: hasRequest && item == Section.files,
    child: Icon(item.icon),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 1080;
    final split =
        sections.contains(Section.inbox) &&
        sections.contains(Section.preview) &&
        onMedia != null;
    final actions = <(String, IconData, VoidCallback?)>[
      (tr('首页'), Icons.home_outlined, () => onSelect(Section.files)),
      (tr('传输'), Icons.swap_vert_rounded, () => onSelect(Section.history)),
      (tr('摄像头'), Icons.videocam_outlined, () => onMedia?.call(true)),
      (tr('麦克风'), Icons.mic_none_rounded, () => onMedia?.call(false)),
      (tr('设置'), Icons.settings_outlined, onSettings),
    ];
    return PopScope(
      canPop: current == Section.files,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) onSelect(Section.files);
      },
      child: Scaffold(
        backgroundColor: colors.surfaceContainerLow,
        bottomNavigationBar: wide
            ? null
            : split
            ? NavigationBar(
                selectedIndex: current == Section.files ? 0 : 1,
                onDestinationSelected: (i) => actions[i].$3?.call(),
                destinations: [
                  for (final a in actions)
                    NavigationDestination(
                      icon: a == actions.first
                          ? _icon(Section.files)
                          : Icon(a.$2, size: 21),
                      label: a.$1,
                    ),
                ],
              )
            : NavigationBar(
                selectedIndex: sections.indexOf(current),
                onDestinationSelected: (i) => onSelect(sections[i]),
                destinations: [
                  for (final item in sections)
                    NavigationDestination(icon: _icon(item), label: item.label),
                ],
              ),
        body: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                Material(
                  color: colors.surface,
                  child: SizedBox(
                    width: 221,
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(15, 30, 15, 16),
                          sliver: SliverList.list(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 12,
                                  bottom: 36,
                                ),
                                child: _brand(context),
                              ),
                              for (final item in sections)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: ListTile(
                                    selected: current == item,
                                    selectedTileColor: colors.primaryContainer,
                                    leading: _icon(item),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    title: Text(
                                      item.label,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    onTap: () => onSelect(item),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: _settings(context, true),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  children: [
                    if (!wide)
                      Material(
                        color: colors.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(child: _brand(context)),
                              const SizedBox(width: 12),
                              Flexible(child: _settings(context, false)),
                              const ThemeSwitch(),
                            ],
                          ),
                        ),
                      ),
                    Expanded(child: child),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The drop target and the file picker always operate on the same queue.
class SendSurface extends StatelessWidget {
  const SendSurface({
    super.key,
    required this.description,
    required this.action,
    required this.onPick,
    required this.hover,
    required this.selected,
  });
  final String description, action;
  final VoidCallback? onPick;
  final bool hover, selected;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: hover
              ? const [Color(0xff0b6048), Color(0xff137d52)]
              : const [Color(0xff075448), Color(0xff086759), Color(0xff0c7761)],
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: CustomPaint(
          painter: const _FlightPath(),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 21,
              vertical: selected ? 14 : 20,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!selected)
                  Text(
                    tr('发送文件'),
                    style: text.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                if (!selected) const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 78),
                  child: Text(
                    description,
                    style: (selected ? text.titleSmall : text.bodyMedium)
                        ?.copyWith(
                          color: const Color(0xffe2fff5),
                          fontWeight: selected ? FontWeight.w700 : null,
                        ),
                  ),
                ),
                SizedBox(height: selected ? 10 : 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    foregroundColor: const Color(0xff073d33),
                    backgroundColor: const Color(0xffb9f9a5),
                    disabledBackgroundColor: const Color(0x44ffffff),
                    disabledForegroundColor: Colors.white,
                    minimumSize: const Size(130, 46),
                    textStyle: text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: onPick,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(action),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FlightPath extends CustomPainter {
  const _FlightPath();

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width;
    final u = math.min(size.height * .86, size.width * .37);
    canvas.save();
    canvas.translate(x - u * .50, size.height * .54);
    canvas.scale(u / 120);
    final ring = Paint()
      ..color = const Color(0x28c6ffdf)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9;
    for (final r in [40.0, 65.0, 94.0]) {
      canvas.drawCircle(Offset.zero, r, ring);
    }
    canvas.drawCircle(
      const Offset(-21, -55),
      3,
      Paint()..color = const Color(0x82d3ffae),
    );
    final trail = Path()
      ..moveTo(-108, 65)
      ..cubicTo(-64, 36, -27, 71, -21, 18);
    ring
      ..strokeWidth = 1.6
      ..color = const Color(0xaaffffff);
    for (final part in trail.computeMetrics()) {
      for (var i = 0.0; i < part.length; i += 8) {
        canvas.drawPath(part.extractPath(i, i + 4), ring);
      }
    }
    canvas.rotate(-.12);
    void face(Color c, List<Offset> points) =>
        canvas.drawPath(Path()..addPolygon(points, true), Paint()..color = c);
    const tip = Offset(36, -34);
    face(const Color(0xffb9f9a5), [
      tip,
      const Offset(-14, 28),
      const Offset(-15, 6),
    ]);
    face(Colors.white, [tip, const Offset(-37, -4), const Offset(-15, 6)]);
    face(const Color(0xff69bc92), [
      tip,
      const Offset(-14, 28),
      const Offset(-6, 11),
    ]);
    face(const Color(0xffd5ffc8), [
      tip,
      const Offset(-6, 11),
      const Offset(19, 29),
    ]);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlightPath oldDelegate) => false;
}
