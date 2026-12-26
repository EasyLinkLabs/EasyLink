import 'meeting_check.dart';
import 'package:material_ui/material_ui.dart';

import 'strings.dart';
import 'windows_camera.dart';
import 'windows_device_title.dart';
import 'windows_meeting_link.dart';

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
    final repair =
        install &&
        (camera.status?.installed == true ||
            camera.status?.canUninstall == true);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          !install
              ? tr('卸载组件？')
              : repair
              ? tr('更新或修复摄像头？')
              : tr('安装虚拟摄像头？'),
        ),
        content: Text(
          install
              ? tr(
                  '{0}Windows 会请求管理员权限，为这台电脑上的所有用户安装 EasyLink Camera。\n\n组件未签名。请核对来源，若系统拦截请取消，不要关闭安全保护。连接获准后会自动开启输出。',
                  [repair ? tr('请先关闭虚拟摄像头和会议软件。') : tr('只传文件或看预览可以取消。')],
                )
              : tr(
                  '请先让其他用户停止使用摄像头并退出会议软件。Windows 会请求管理员权限，从整台电脑移除 EasyLink Camera。传文件和预览不受影响。',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              !install
                  ? tr('确认卸载')
                  : repair
                  ? tr('继续修复')
                  : tr('继续安装'),
            ),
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
    // A managed uninstall record can survive a missing or unusable DLL.
    final incomplete = !installed && status?.canUninstall == true;
    final description = switch (camera.phase) {
      CameraPhase.checking => tr('正在检查摄像头组件…'),
      CameraPhase.setup => tr('请完成 Windows 管理员授权和组件操作。'),
      CameraPhase.starting => tr('正在开启虚拟摄像头…'),
      CameraPhase.stopping => tr('正在关闭虚拟摄像头…'),
      CameraPhase.live => tr(
        '已开启 · 请在会议软件的摄像头列表中选择 EasyLink Camera。关闭后仍可在易连内预览。',
      ),
      CameraPhase.idle when status == null => tr('暂时无法读取组件状态。'),
      CameraPhase.idle when !status!.supported => tr(
        '此功能需要 Windows 11 x64 和媒体功能包。仍可在易连内预览。',
      ),
      CameraPhase.idle when allowed == false => tr(
        '仅在易连中预览。如需用于会议，请重新配对并在手机上勾选「允许用作电脑摄像头」。',
      ),
      CameraPhase.idle when incomplete && status!.canInstall => tr(
        '检测到已安装的组件暂不可用。先退出会议软件，再点「更新或修复」。若仍有问题，可卸载组件后重装。',
      ),
      CameraPhase.idle when !installed =>
        status!.canInstall
            ? tr('安装随易连提供的 EasyLink Camera，需管理员确认。')
            : tr('未找到可信的组件安装包。请从官网下载并安装完整的 Windows 版易连。'),
      CameraPhase.idle when allowed == null => tr(
        '组件已安装。配对时在手机勾选「允许用作电脑摄像头」。开会时选 EasyLink Camera。',
      ),
      CameraPhase.idle when !ready => tr('手机已授权。收到实时画面后可以开启。'),
      CameraPhase.idle => tr('开启后，有相机权限的其他应用可使用这路画面。输出为 720p，不含声音。'),
    };
    final label = switch (camera.phase) {
      CameraPhase.checking => tr('检测中'),
      CameraPhase.setup => tr('操作中'),
      _ when status == null => tr('待检测'),
      _ when !status.supported => tr('暂不支持'),
      _ when installed => tr('已安装'),
      _ when !status.canInstall => tr('缺少安装包'),
      _ when incomplete => tr('需要修复'),
      _ => tr('未安装'),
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
            WindowsDeviceTitle(
              icon: live ? Icons.videocam : Icons.video_camera_front_outlined,
              title: tr('虚拟摄像头'),
              status: allowed == null ? label : null,
              ready: camera.idle && installed && status!.supported,
            ),
            const SizedBox(height: 8),
            Text(description),
            if (allowed == true) MeetingCheck(video: true, live: live),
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
                label: Text(live ? tr('关闭虚拟摄像头') : tr('取消开启')),
              ),
            ] else if (camera.idle) ...[
              if (status?.supported == true &&
                  allowed != false &&
                  !installed &&
                  status!.canInstall) ...[
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () => _setup(context, true),
                  child: Text(incomplete ? tr('更新或修复') : tr('安装虚拟摄像头')),
                ),
              ] else if (status?.supported == true &&
                  installed &&
                  allowed == true &&
                  ready) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: camera.start,
                  icon: const Icon(Icons.videocam),
                  label: Text(tr('开启虚拟摄像头')),
                ),
              ],
              if (allowed != false &&
                  (allowed == null || camera.message != null || !installed))
                Wrap(
                  spacing: 4,
                  children: [
                    if (installed && camera.message != null)
                      TextButton(
                        onPressed: () => MeetingLink.camera.open(context),
                        child: Text(tr('检查相机权限')),
                      ),
                    if (installed && status!.canInstall && status.supported)
                      TextButton(
                        onPressed: () => _setup(context, true),
                        child: Text(tr('更新或修复')),
                      ),
                    if (status?.canUninstall == true)
                      TextButton(
                        onPressed: () => _setup(context, false),
                        child: Text(tr('卸载组件')),
                      ),
                    TextButton(
                      onPressed: camera.check,
                      child: Text(tr('重新检查')),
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
