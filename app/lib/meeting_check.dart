import 'package:material_ui/material_ui.dart';
import 'strings.dart';
import 'windows_meeting_link.dart';

/// The phone meter measures the incoming WebRTC track only.
/// No mic is opened on Windows and no meeting output is enabled.
class MeetingCheck extends StatelessWidget {
  const MeetingCheck({
    super.key,
    required this.video,
    required this.live,
    this.level,
    this.muted = false,
  });
  final bool video, live, muted;
  final double? level;
  @override
  Widget build(BuildContext context) {
    final device = video ? 'EasyLink Camera' : 'CABLE Output';
    final title = video ? tr('检查会议画面') : tr('检查会议收音');
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(title),
      leading: Icon(video ? Icons.video_settings : Icons.graphic_eq),
      children: [
        if (!video) ...[
          Text(
            muted
                ? tr('手机已静音')
                : level == null
                ? tr('等待手机电平数据')
                : tr('手机传来的音量 {0}% ', [(level! * 100).round()]),
          ),
          if (!muted && level != null)
            LinearProgressIndicator(value: level!.clamp(0, 1)),
          Text(tr('先对手机说话。这里测到的是手机声音，会议软件的输入需单独验证。')),
        ],
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            live ? Icons.check_circle_outline : Icons.pause_circle_outline,
          ),
          title: Text(live ? tr('易连已开启虚拟设备') : tr('易连尚未开启虚拟设备')),
          subtitle: SelectableText(device),
        ),
        Text(
          video
              ? tr('在会议软件中选择 EasyLink Camera。若没有画面，检查相机权限并重新打开会议软件。')
              : tr(
                  '会议麦克风选 CABLE Output，扬声器选耳机。不要选 CABLE Input 或 16ch。在 Windows 声音设置中选择 CABLE Output 并开始麦克风测试。',
                ),
        ),
        Wrap(
          children: [
            if (!video)
              TextButton(
                onPressed: () => MeetingLink.sound.open(context),
                child: Text(tr('测试系统输入')),
              ),
            TextButton(
              onPressed: () =>
                  (video ? MeetingLink.camera : MeetingLink.microphone).open(
                    context,
                  ),
              child: Text(tr('检查访问权限')),
            ),
          ],
        ),
      ],
    );
  }
}
