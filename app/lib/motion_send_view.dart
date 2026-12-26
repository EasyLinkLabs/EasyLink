import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'motion_bridge.dart';
import 'motion_photos.dart';
import 'motion_send.dart';
import 'motion_view.dart';
import 'strings.dart';

String _format(String target) => tr(motionFormats[target] ?? target);

String _modeLabel(MotionSendMode mode) => switch (mode) {
  MotionSendMode.original => tr('始终保留原件'),
  MotionSendMode.smart => tr('智能适配'),
  MotionSendMode.ask => tr('每次询问'),
  MotionSendMode.target => tr('指定目标格式'),
};

String motionSendLabel(MotionSendPreference preference) =>
    preference.mode == MotionSendMode.target && preference.target != null
    ? _format(preference.target!)
    : _modeLabel(preference.mode);

Future<MotionSendPreference?> motionSettings(
  BuildContext context,
  MotionSendPreference current,
) {
  var draft = current;
  return showDialog<MotionSendPreference>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        final theme = Theme.of(ctx);
        Future<void> choose(MotionSendMode mode) async {
          String? target;
          if (mode == MotionSendMode.target) {
            target = await showDialog<String>(
              context: ctx,
              builder: (inner) => _FormatDialog(
                selected: draft.target ?? current.target,
                choose: (value) => Navigator.pop(inner, value),
              ),
            );
            if (target == null || !ctx.mounted) return;
          }
          refresh(() => draft = MotionSendPreference(mode, target: target));
        }

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr('实况照片设置'),
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                Text(tr('发送方式'), style: theme.textTheme.labelLarge),
                RadioGroup<MotionSendMode>(
                  groupValue: draft.mode,
                  onChanged: (v) {
                    if (v != null) choose(v);
                  },
                  child: Column(
                    children: [
                      for (final mode in MotionSendMode.values)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_modeLabel(mode)),
                          onTap: () => choose(mode),
                          subtitle:
                              mode == MotionSendMode.target &&
                                  draft.target != null
                              ? Text(_format(draft.target!))
                              : null,
                          trailing: Radio<MotionSendMode>(value: mode),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  switch (draft.mode) {
                    MotionSendMode.original => tr('按原格式发送，不转换。'),
                    MotionSendMode.smart => tr('无法识别接收设备时，保留原件。'),
                    MotionSendMode.ask => tr('每次发送前选择原件或转换格式。'),
                    MotionSendMode.target => tr('选择一种格式发送副本，原件保持不变。'),
                  },
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, draft),
                  child: Text(tr('保存')),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _FormatDialog extends StatelessWidget {
  const _FormatDialog({
    required this.choose,
    this.selected,
    this.suggested,
    this.allowOriginal = false,
    this.allowApple = true,
  });
  final void Function(String? target) choose;
  final String? selected, suggested;
  final bool allowOriginal, allowApple;

  @override
  Widget build(BuildContext context) => SimpleDialog(
    title: Text(allowOriginal ? tr('本次发送的实况照片格式') : tr('指定目标格式')),
    children: [
      if (allowOriginal)
        ListTile(title: Text(tr('保留原件')), onTap: () => choose(null)),
      for (final target in {?suggested, ...MotionBridge.targets})
        if (allowApple || target != 'apple')
          ListTile(
            title: Text(_format(target)),
            subtitle: suggested == target
                ? Text(tr('接收设备推荐'))
                : target == 'honor'
                ? Text(tr('荣耀优先使用 Google 格式的 JPEG。旧机型可尝试「华为」。'))
                : const {'oppo', 'oneplus', 'huawei'}.contains(target)
                ? Text(tr('实验性格式。请在目标设备上确认能否播放。'))
                : null,
            trailing: target == selected ? const Icon(Icons.check) : null,
            onTap: () => choose(target),
          ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
    ],
  );
}

/// The preparation dialog owns temporary files until it returns a plan.
/// Dismissal during inspection, peer lookup or staging cancels this send.
class PrepareMotionSend extends StatefulWidget {
  const PrepareMotionSend({
    super.key,
    required this.preference,
    required this.files,
    required this.photos,
    required this.inspection,
    required this.peerTarget,
    this.stage = MotionBridge.stage,
    this.release = MotionBridge.releaseStaged,
  });

  final MotionSendPreference preference;
  final List<XFile> files;
  final MotionPhotos photos;
  final Future<void> inspection;
  final Future<String?> Function() peerTarget;
  final MotionStage stage;
  final MotionRelease release;

  @override
  State<PrepareMotionSend> createState() => _PrepareMotionSendState();
}

class _PrepareMotionSendState extends State<PrepareMotionSend> {
  bool asking = false, choosing = false;
  String? suggested;
  bool _cancelled() => !mounted || ModalRoute.of(context)?.isCurrent != true;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    await widget.inspection;
    if (_cancelled()) return;
    final pref = widget.preference;
    if (widget.photos.photos.isEmpty || pref.mode == MotionSendMode.original) {
      return _choose(null);
    }
    if (pref.mode == MotionSendMode.target) return _choose(pref.target);
    try {
      suggested = motionTarget(await widget.peerTarget());
    } catch (_) {
      suggested = null;
    }
    if (_cancelled()) return;
    if (pref.mode == MotionSendMode.ask) {
      setState(() => asking = true);
      return;
    }
    await _choose(suggested);
  }

  Future<void> _choose(String? target) async {
    if (choosing || _cancelled()) return;
    choosing = true;
    if (asking) setState(() => asking = false);
    if (target == null) {
      Navigator.pop(context, MotionSendPlan(widget.files));
      return;
    }
    final plan = await MotionSendPlan.prepare(
      widget.files,
      widget.photos,
      target,
      cancelled: _cancelled,
      stage: widget.stage,
      release: widget.release,
    );
    if (plan == null) return;
    if (!mounted || _cancelled()) {
      await StagedMotionFile.release(plan.files);
      return;
    }
    Navigator.pop(context, plan);
  }

  @override
  Widget build(BuildContext context) => asking
      ? _FormatDialog(
          choose: _choose,
          suggested: suggested,
          allowOriginal: true,
          allowApple: widget.photos.photos.any((photo) => photo.supportsApple),
        )
      : AlertDialog(
          title: Text(tr('正在准备实况照片…')),
          content: const LinearProgressIndicator(),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
          ],
        );
}

String? motionReviewMessage(MotionSendPlan plan) {
  final target = plan.target;
  if (target == null) return null;
  return [
    if (plan.converted > 0)
      tr('将发送 {0} 张 {1} 格式的副本，原件保持不变。', [plan.converted, _format(target)]),
    if (plan.failed > 0) tr('有 {0} 张无法转换，将发送原件。请核对文件列表。', [plan.failed]),
    if (plan.converted == 0 && plan.failed == 0)
      tr('原件已符合 {0} 格式。', [_format(target)]),
    ...motionCompatibilityNotes(
      target,
      heic: plan.hasHeic,
      nonstandardAudio: plan.nonstandardAudio,
    ),
    if (plan.converted > 0 &&
        const {'oppo', 'oneplus', 'huawei'}.contains(target))
      tr('实验性格式。请在目标设备上确认能否播放。'),
  ].join('\n');
}
