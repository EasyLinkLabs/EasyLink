import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'mac_output.dart';

class MacIPhoneGuide extends StatelessWidget {
  const MacIPhoneGuide({super.key});

  static final _guide = Uri.parse('https://support.apple.com/zh-cn/102546');

  Future<void> _open(BuildContext context) async {
    try {
      if (await launchUrl(_guide, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The sandbox or a missing default browser may prevent launch.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: SelectableText('请在浏览器打开 $_guide')));
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: ExpansionTile(
      leading: const Icon(Icons.phone_iphone),
      title: const Text('想用 iPhone 开会？'),
      subtitle: const Text('兼容的 Mac 可直接使用「连续互通相机」，无需配对易连。'),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('两台设备使用同一 Apple 账户，打开无线局域网和蓝牙。把 iPhone 放在 Mac 附近，锁定并固定好手机。'),
        const SizedBox(height: 8),
        const Text(
          '在会议软件中选择 iPhone 摄像头。只用麦克风时，在 Mac「系统设置 → 声音 → 输入」选择 iPhone。',
        ),
        TextButton.icon(
          onPressed: () => _open(context),
          icon: const Icon(Icons.open_in_new),
          label: const Text('查看 Apple 官方指南'),
        ),
      ],
    ),
  );
}

class MacOutputCard extends StatelessWidget {
  const MacOutputCard({
    super.key,
    required this.output,
    this.allowed,
    this.ready = false,
    this.monitoring = false,
    this.muted = false,
  });

  final MacOutput output;
  // null on the pairing screen. Setup is never permission to start media.
  final bool? allowed;
  final bool ready;
  final bool monitoring;
  final bool muted;

  Future<void> _configure(BuildContext context, bool enable) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(enable ? '启用相机扩展？' : '停用相机扩展？'),
        content: Text(
          enable
              ? 'macOS 可能要求你在系统设置中批准 EasyLink Camera。启用扩展不会传输画面，每次连接仍需手机授权和你手动开启。'
              : '停用后，会议软件将无法选择 EasyLink Camera。请先关闭正在使用它的应用。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(enable ? '继续启用' : '确认停用'),
          ),
        ],
      ),
    );
    if (accepted == true && context.mounted) {
      await output.configure(enable: enable);
    }
  }

  String get _description {
    final kind = output.kind;
    final mic = kind == MacKind.audio;
    final label = kind.label;
    final preview = mic ? '仍可在易连中试听。' : '仍可在易连中预览。';
    switch (output.phase) {
      case MacPhase.checking:
        return '正在检查组件…';
      case MacPhase.setup:
        return '请按 macOS 的提示完成操作。';
      case MacPhase.starting:
        return '正在开启虚拟$label…';
      case MacPhase.stopping:
        return '正在关闭虚拟$label…';
      case MacPhase.live:
        if (mic && output.muted) return '手机已静音。解除静音后，这次通话将恢复声音。';
        return '已开启 · 请在会议软件的$label列表中选择 ${kind.nameInApps}。';
      case MacPhase.idle:
        break;
    }

    return switch (output.device) {
      MacDevice.unsigned => '当前版本缺少 macOS 要求的签名或授权，无法使用虚拟$label。$preview',
      MacDevice.unsupported => '虚拟$label需要 macOS 13 或更高版本。$preview',
      MacDevice.missing when mic =>
        '尚未安装 EasyLink Microphone。需要单独安装官方签名的麦克风组件。$preview',
      MacDevice.missing => '首次使用需在 Mac 上启用相机扩展。启用后仍需手机单独授权。$preview',
      MacDevice.needsApproval => '请在系统设置中批准 ${kind.nameInApps}，然后回来点「重新检查」。',
      MacDevice.needsRestart => '系统需要重启 Mac 才能完成组件更改。请先保存工作。',
      MacDevice.busy => '组件正在使用中。请关闭其他易连窗口，稍后重新检查。',
      MacDevice.unavailable => '暂时无法确认组件是否可用。请检查易连与组件版本后重试。$preview',
      MacDevice.ready when allowed == null =>
        '组件已就绪。配对时请在安卓手机勾选「允许用作电脑$label」。',
      MacDevice.ready when allowed == false =>
        '手机仅允许预览。请重新配对并在安卓手机勾选「允许用作电脑$label」。',
      MacDevice.ready when mic && monitoring => '请先关闭「在电脑上试听」，再开启虚拟麦克风。',
      MacDevice.ready when mic && muted => '请先在安卓手机上解除静音。',
      MacDevice.ready when !ready => mic ? '正在等待可用的音轨…' : '正在等待手机画面…',
      MacDevice.ready =>
        mic ? '开启后，有麦克风权限的其他应用也能听到手机声音。' : '开启后，有相机权限的其他应用也能使用手机画面。输出不含声音。',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mic = output.kind == MacKind.audio;
    final phase = output.phase;
    final device = output.device;
    final canStart =
        allowed == true &&
        ready &&
        device == MacDevice.ready &&
        !monitoring &&
        !muted;
    final label = output.kind.label;
    return Card(
      margin: EdgeInsets.zero,
      color: output.live
          ? theme.colorScheme.primaryContainer
          : theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  mic
                      ? (output.muted ? Icons.mic_off : Icons.mic_none)
                      : Icons.video_camera_front_outlined,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    output.kind.nameInApps,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(_description),
            if (output.message case final message?) ...[
              const SizedBox(height: 8),
              Text(message, style: TextStyle(color: theme.colorScheme.error)),
            ],
            if (!output.idle && !output.live) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (output.active) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: output.stop,
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(phase == MacPhase.starting ? '取消开启' : '关闭虚拟$label'),
              ),
            ] else if (output.idle) ...[
              if (canStart) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: output.start,
                  icon: Icon(mic ? Icons.mic : Icons.videocam),
                  label: Text('开启虚拟$label'),
                ),
              ],
              if (!mic && device == MacDevice.missing) ...[
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => _configure(context, true),
                  child: const Text('启用相机扩展'),
                ),
              ],
              if (allowed == null ||
                  device != MacDevice.ready ||
                  output.message != null)
                Wrap(
                  children: [
                    if (device == MacDevice.needsApproval ||
                        (mic && device == MacDevice.ready))
                      TextButton(
                        onPressed: output.settings,
                        child: Text(mic ? '打开声音设置' : '打开系统设置'),
                      ),
                    if (allowed == null && output.canDisable)
                      TextButton(
                        onPressed: () => _configure(context, false),
                        child: const Text('停用相机扩展'),
                      ),
                    TextButton(
                      onPressed: output.check,
                      child: const Text('重新检查'),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
