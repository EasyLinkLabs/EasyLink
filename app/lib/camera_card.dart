import 'package:flutter/material.dart';

import 'windows_camera.dart';

/// null means the phone hasn't paired yet. Only a live, authorized video
/// session offers a start button. Installing never enables the feed.
class CameraCard extends StatelessWidget {
  const CameraCard({
    super.key,
    required this.camera,
    this.allowed,
    this.ready = false,
  });
  final WindowsCamera camera;
  final bool? allowed;
  final bool ready;

  Future<void> _setup(BuildContext context, bool install) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(install ? '安装虚拟摄像头？' : '卸载组件？'),
        content: Text(
          install
              ? 'Windows 会请求管理员权限，为这台电脑安装 EasyLink Camera。组件只在你开启时提供画面。当前测试组件尚未签名，请核对来源。不安装也能传文件和预览。'
              : '将从这台电脑移除 EasyLink Camera。其他用户也会受影响。请先退出正在使用它的会议应用。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(install ? '继续安装' : '确认卸载'),
          ),
        ],
      ),
    );
    if (context.mounted && confirm == true) {
      await camera.check(install: install);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = camera.status;
    final installed = status?.installed == true;
    final live = camera.phase == CameraPhase.live;
    final description = switch (camera.phase) {
      CameraPhase.checking => '正在检查摄像头组件…',
      CameraPhase.setup => '请完成 Windows 管理员授权和组件操作。',
      CameraPhase.starting => '正在开启虚拟摄像头…',
      CameraPhase.stopping => '正在关闭虚拟摄像头…',
      CameraPhase.live => '已开启 · 请在会议软件的摄像头列表中选择 EasyLink Camera。关闭后仍可在易连内预览。',
      CameraPhase.idle when status == null => '暂时无法读取组件状态。',
      CameraPhase.idle when !status!.supported =>
        '此功能需要 Windows 11 x64 和媒体功能包。仍可在易连内预览。',
      CameraPhase.idle when !installed =>
        status!.canInstall
            ? '想在会议中用手机摄像头？首次使用需管理员安装组件，之后每次通话单独开启。'
            : '未找到可信的组件安装包。请从官网下载并安装完整的 Windows 版易连。',
      CameraPhase.idle when allowed == null => '组件已安装。配对时请在手机上勾选「允许用作电脑摄像头」。',
      CameraPhase.idle when allowed == false =>
        '仅在易连中预览。如需用于会议，请重新配对并在手机上勾选「允许用作电脑摄像头」。',
      CameraPhase.idle when !ready => '手机已授权。收到实时画面后可以开启。',
      CameraPhase.idle => '开启后，有相机权限的其他应用可使用这路画面。输出为 720p，不含声音。',
    };
    return Card(
      margin: EdgeInsets.zero,
      color: live
          ? theme.colorScheme.primaryContainer
          : theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(live ? Icons.videocam : Icons.video_camera_front_outlined),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'EasyLink Camera',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(description),
            if (camera.message case final message?) ...[
              const SizedBox(height: 8),
              Text(message, style: TextStyle(color: theme.colorScheme.error)),
            ],
            if (!camera.idle && !live) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (camera.active) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: camera.stop,
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(live ? '关闭虚拟摄像头' : '取消开启'),
              ),
            ] else if (camera.idle) ...[
              if (status?.supported == true &&
                  !installed &&
                  status!.canInstall) ...[
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => _setup(context, true),
                  child: const Text('安装虚拟摄像头'),
                ),
              ] else if (status?.supported == true &&
                  installed &&
                  allowed == true &&
                  ready) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: camera.start,
                  icon: const Icon(Icons.videocam),
                  label: const Text('开启虚拟摄像头'),
                ),
              ],
              if (allowed == null || camera.message != null || !installed)
                Wrap(
                  spacing: 4,
                  children: [
                    if (installed && status!.canInstall && status.supported)
                      TextButton(
                        onPressed: () => _setup(context, true),
                        child: const Text('更新或修复'),
                      ),
                    if (status?.canUninstall == true)
                      TextButton(
                        onPressed: () => _setup(context, false),
                        child: const Text('卸载组件'),
                      ),
                    TextButton(
                      onPressed: camera.check,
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
