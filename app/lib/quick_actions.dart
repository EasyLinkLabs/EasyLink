import 'package:material_ui/material_ui.dart';
import 'strings.dart';

class QuickActions extends StatelessWidget {
  const QuickActions({
    super.key,
    required this.files,
    required this.media,
    this.showMedia = true,
    this.desktop = false,
    this.hover = false,
    this.busy = false,
    this.wrapDrop,
  });
  final VoidCallback? files;
  final ValueChanged<bool> media;
  final bool showMedia, desktop, hover, busy;
  final Widget Function(Widget)? wrapDrop;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final theme = Theme.of(context);
      final dark = theme.brightness == Brightness.dark;
      final unit = MediaQuery.textScalerOf(context).scale(14);
      final wide = box.maxWidth >= 720 && unit <= 16;
      final stack = box.maxWidth < unit * 18;
      final art = !stack && box.maxWidth >= 310;
      final hero = Container(
        padding: EdgeInsets.all(wide ? 28 : 20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: hover
              ? Border.all(color: theme.colorScheme.primary, width: 2)
              : null,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xff163e37), Color(0xff236758)]
                : const [Color(0xffe2f8f0), Color(0xffc2f0e5)],
          ),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('发送文件'),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hover
                        ? tr('松开鼠标添加文件')
                        : desktop
                        ? tr('选择文件，或拖到这里')
                        : tr('选择文件，发送给附近设备'),
                    style: theme.textTheme.bodySmall,
                  ),
                  SizedBox(height: wide ? 24 : 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                    onPressed: files,
                    icon: const Icon(Icons.add),
                    label: Text(busy ? tr('正在读取…') : tr('选择文件')),
                  ),
                ],
              ),
            ),
            if (art)
              Expanded(
                flex: 5,
                child: Transform.scale(
                  scale: wide ? 1 : 1.18,
                  child: Image.asset(
                    'assets/brand/folder.png',
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
          ],
        ),
      );
      final send = wrapDrop?.call(hero) ?? hero;
      if (!showMedia) return send;
      Widget tile(bool video) {
        final tint = video
            ? (dark ? Colors.lightBlueAccent : const Color(0xff326bd4))
            : (dark
                  ? Colors.deepPurpleAccent.shade100
                  : const Color(0xff7750ce));
        final icon = Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: tint.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            video ? Icons.videocam_outlined : Icons.mic_none_rounded,
            color: tint,
          ),
        );
        final title = Text(
          video ? tr('手机摄像头') : tr('手机麦克风'),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        );
        const arrow = Icon(Icons.arrow_outward_rounded, size: 18);
        return Material(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => media(video),
            child: Padding(
              padding: EdgeInsets.all(wide ? 18 : 12),
              child: wide || stack
                  ? Row(
                      children: [
                        icon,
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              if (wide)
                                Text(
                                  video ? tr('将手机变成电脑镜头') : tr('让电脑使用手机收音'),
                                  style: theme.textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                        arrow,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [icon],
                        ),
                        const SizedBox(height: 8),
                        title,
                      ],
                    ),
            ),
          ),
        );
      }

      const gap = SizedBox(width: 12, height: 12);
      if (wide) {
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 17, child: send),
              gap,
              Expanded(
                flex: 11,
                child: Column(
                  children: [
                    Expanded(child: tile(true)),
                    gap,
                    Expanded(child: tile(false)),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      return Column(
        children: [
          send,
          gap,
          if (stack) ...[
            tile(true),
            gap,
            tile(false),
          ] else
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: tile(true)),
                  gap,
                  Expanded(child: tile(false)),
                ],
              ),
            ),
        ],
      );
    },
  );
}
