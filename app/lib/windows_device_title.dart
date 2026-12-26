import 'package:material_ui/material_ui.dart';

/// Pre-pairing status describes the component only. It never grants access to
/// a camera or microphone, or implies that the phone is already connected.
class WindowsDeviceTitle extends StatelessWidget {
  const WindowsDeviceTitle({
    super.key,
    required this.icon,
    required this.title,
    this.status,
    this.ready = false,
  });

  final IconData icon;
  final String title;
  final String? status;
  final bool ready;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon),
            const SizedBox(width: 10),
            Flexible(child: Text(title, style: theme.textTheme.titleMedium)),
          ],
        ),
        if (status case final label?)
          DecoratedBox(
            decoration: BoxDecoration(
              color: ready ? colors.primaryContainer : colors.surface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: ready
                      ? colors.onPrimaryContainer
                      : colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
