import 'package:flutter/material.dart';
import 'strings.dart';

class QuickActions extends StatelessWidget {
  const QuickActions({super.key, required this.files, required this.media});
  final VoidCallback? files;
  final ValueChanged<bool> media;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final actions = <(String, IconData, Color, Color, VoidCallback?)>[
      (
        tr('发文件'),
        Icons.upload_file_rounded,
        colors.primaryContainer,
        colors.onPrimaryContainer,
        files,
      ),
      (
        tr('手机摄像头'),
        Icons.videocam_outlined,
        colors.secondaryContainer,
        colors.onSecondaryContainer,
        () => media(true),
      ),
      (
        tr('手机麦克风'),
        Icons.mic_none_rounded,
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
        () => media(false),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final unit = MediaQuery.textScalerOf(context).scale(14);
        final stack = box.maxWidth < unit * 20;
        final horizontal = stack || box.maxWidth > unit * 43;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final a in actions)
              SizedBox(
                width: stack ? box.maxWidth : (box.maxWidth - 16) / 3,
                child: Material(
                  color: a.$3,
                  borderRadius: BorderRadius.circular(18),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: a.$5,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 6,
                      ),
                      child: Flex(
                        direction: horizontal ? Axis.horizontal : Axis.vertical,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            a.$2,
                            color: a.$5 == null
                                ? Theme.of(context).disabledColor
                                : a.$4,
                            size: 26,
                          ),
                          const SizedBox(width: 8, height: 6),
                          Flexible(
                            fit: FlexFit.loose,
                            flex: horizontal ? 1 : 0,
                            child: Text(
                              a.$1,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(
                                    color: a.$4,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
