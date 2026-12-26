import 'meeting_check.dart';
import 'package:material_ui/material_ui.dart';

import 'strings.dart';
import 'windows_cable_dialog.dart';
import 'windows_cable_setup.dart';
import 'windows_device_title.dart';
import 'windows_meeting_link.dart';
import 'windows_microphone.dart';

/// Selecting capture and granting system access are separate decisions.
class PhoneMicrophoneOptions extends StatelessWidget {
  const PhoneMicrophoneOptions({
    super.key,
    required this.grant,
    required this.noise,
    required this.echo,
    required this.gain,
    required this.onGrant,
    required this.onProcessing,
  });
  final bool grant;
  final bool noise;
  final bool echo;
  final bool gain;
  final ValueChanged<bool> onGrant;
  final void Function(bool noise, bool echo, bool gain) onProcessing;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('允许用作电脑麦克风')),
          subtitle: Text(tr('仅本次连接。电脑开启后，有麦克风权限的其他应用可听到声音。只在易连里试听请留空。')),
          value: grant,
          onChanged: (v) => onGrant(v == true),
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(tr('声音处理')),
          subtitle: Text(
            noise && echo && gain ? tr('自动降噪、消除回声、调节音量') : tr('已自定义'),
          ),
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('降噪')),
              value: noise,
              onChanged: (v) => onProcessing(v, echo, gain),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('回声消除')),
              value: echo,
              onChanged: (v) => onProcessing(noise, v, gain),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('自动增益')),
              value: gain,
              onChanged: (v) => onProcessing(noise, echo, v),
            ),
            Text(tr('实际处理效果取决于手机与音频设备。建议戴耳机，避免电脑的声音被手机再次拾取。')),
          ],
        ),
      ],
    );
  }
}

Future<void> _instructions(
  BuildContext context,
  WindowsMicrophone microphone,
) async {
  final installed = microphone.device != MicrophoneDevice.missing;
  final check = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(installed ? tr('检查会议麦克风') : tr('首次设置电脑麦克风')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (installed)
            Text(
              tr(
                '1. 已有 VB-CABLE 时无需重复安装。在「更多声音设置」中确认 CABLE Input 和 CABLE Output 都已启用。',
              ),
            )
          else ...[
            Text(
              tr('仅试听可跳过。会议收音需要单独安装第三方非开源软件 VB-CABLE 标准版，按 VB-Audio 的许可使用。'),
            ),
            const SizedBox(height: 12),
            Text(
              tr(
                '1. 从官网下载 Windows 标准版并完整解压。核对发布者后，以管理员身份运行 VBCABLE_Setup_x64.exe，点 Install Driver 后重启。若系统拦截请取消。',
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            tr(
              '2. 打开 Windows 声音设置，确保默认输出和默认通信输出是耳机或扬声器。请勿把电脑声音送到 CABLE Input。',
            ),
          ),
          const SizedBox(height: 12),
          Text(
            tr(
              '3. 点「重新检测」。配对时手机勾选「允许用作电脑麦克风」，电脑关闭试听后点「开启虚拟麦克风」。会议麦克风选 CABLE Output，扬声器选耳机。',
            ),
          ),
          const SizedBox(height: 12),
          Text(tr('不再使用时，请退出音频应用，通过 VB-CABLE 安装程序移除驱动。卸载易连会保留它。')),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => MeetingLink.vendor.open(dialog),
            icon: const Icon(Icons.open_in_new),
            label: Text(tr('打开 VB-Audio 官网')),
          ),
          TextButton.icon(
            onPressed: () => MeetingLink.sound.open(dialog),
            icon: const Icon(Icons.volume_up_outlined),
            label: Text(tr('打开声音设置')),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text(tr('知道了')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(tr('重新检测')),
        ),
      ],
    ),
  );
  if (check == true && context.mounted) await microphone.check();
}

class MicrophoneCard extends StatelessWidget {
  const MicrophoneCard({
    super.key,
    required this.microphone,
    this.allowed,
    this.level,
    this.monitoring = false,
    this.muted = false,
    this.ready = false,
    this.allowInstall = true,
    this.createSetup = WindowsCableSetup.new,
  });
  final WindowsMicrophone microphone;
  // null before pairing, false in a preview-only session.
  final bool? allowed;
  final double? level;
  final bool monitoring;
  final bool muted;
  final bool ready;
  final bool allowInstall;
  final WindowsCableSetup Function() createSetup;

  static String description(
    WindowsMicrophone state, {
    bool? allowed,
    bool monitoring = false,
    bool muted = false,
    bool ready = false,
  }) {
    switch (state.phase) {
      case MicrophonePhase.checking:
        return tr('正在检测电脑的音频设备…');
      case MicrophonePhase.starting:
        return tr('正在连接虚拟麦克风…');
      case MicrophonePhase.stopping:
        return tr('正在关闭虚拟麦克风…');
      case MicrophonePhase.live:
        return state.muted
            ? tr('手机已静音。取消静音后将继续向会议传送声音。')
            : tr('已开启。请在会议软件的麦克风列表中选择 CABLE Output，扬声器选耳机。');
      case MicrophonePhase.idle:
        break;
    }
    return switch (state.device) {
      MicrophoneDevice.bridgeMissing => missingAudioBridgeMessage,
      _ when allowed == false => tr('仅限易连内试听。如需用于会议，请重新配对并在手机上勾选「允许用作电脑麦克风」。'),
      MicrophoneDevice.unsupported => tr('虚拟麦克风需要 Windows 11 x64。易连内试听仍可使用。'),
      MicrophoneDevice.missing when allowed != null => tr(
        '请先结束共享，回到「会议设备设置」安装 VB-CABLE 标准版。仅试听可跳过。',
      ),
      MicrophoneDevice.missing => tr('会议收音需安装第三方 VB-CABLE 标准版，完成后要重启电脑。'),
      MicrophoneDevice.driverIdentity => tr(
        '无法确认标准版 VB-CABLE 的设备身份或版本。请确认使用标准版并重启电脑后重新检测。',
      ),
      MicrophoneDevice.driverCatalog => tr(
        '无法核验 VB-CABLE 驱动签名目录。请核对驱动来源，保留 Windows 安全设置。',
      ),
      MicrophoneDevice.portName => tr('检测到无法识别的 VB-CABLE 端口。请核对标准版端口名称。'),
      MicrophoneDevice.portType => tr('CABLE Input 的类型不是扬声器。请核对标准版播放设备。'),
      MicrophoneDevice.pairMissing => tr(
        '缺少配套端口。请在播放中启用 CABLE Input，在录制中启用 CABLE Output。',
      ),
      MicrophoneDevice.incompatible => tr(
        '未识别到配套的 CABLE Input 和 CABLE Output。请检查标准版设备是否都已启用。',
      ),
      MicrophoneDevice.ambiguous => tr(
        '检测到多组虚拟音频设备。请保留一组已启用的标准版 VB-CABLE 后重新检测。',
      ),
      MicrophoneDevice.defaultPlayback => tr(
        '默认播放输出是 VB-CABLE。请将 Windows 输出切换到耳机或音箱。',
      ),
      MicrophoneDevice.defaultCommunications => tr(
        '默认通信输出仍是 VB-CABLE。请在「更多声音设置 → 播放」中右键耳机或音箱，设为默认通信设备。',
      ),
      MicrophoneDevice.defaultOutput => tr(
        '默认播放输出和默认通信输出均为 VB-CABLE。请将耳机或音箱同时设为默认设备和默认通信设备。',
      ),
      MicrophoneDevice.busy => tr('其他应用正在使用 CABLE Input。请关闭占用它的播放应用，再重新检测。'),
      MicrophoneDevice.format => tr('请检查 CABLE Input 是否支持 48 kHz、双声道和独占模式。'),
      MicrophoneDevice.changed => tr('音频设备已变化，输出已停止。请重新检测后手动开启。'),
      MicrophoneDevice.unavailable => tr(
        '无法使用音频设备。请检查 Windows 声音设置，或安装最新的易连 Windows 版。',
      ),
      MicrophoneDevice.ready when allowed == null => tr(
        '已检测到 VB-CABLE。请在手机「音视频设置 → 用作会议设备」中打开麦克风。',
      ),
      MicrophoneDevice.ready when monitoring => tr('请先关掉下方的「在电脑上试听」，再开启虚拟麦克风。'),
      MicrophoneDevice.ready when muted => tr('请先在手机上取消静音。'),
      MicrophoneDevice.ready when !ready => tr(
        '正在等待手机声音。如果一直没有变化，请检查两端版本并重新配对。',
      ),
      MicrophoneDevice.ready => tr(
        '开启后，其他有麦克风权限的应用也可接收手机声音。请勿将系统或其他应用的输出设为 CABLE Input。',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = microphone;
    final theme = Theme.of(context);
    final live = state.phase == MicrophonePhase.live;
    final bridgeMissing = state.device == MicrophoneDevice.bridgeMissing;
    final canStart =
        ready &&
        allowed == true &&
        !monitoring &&
        !muted &&
        state.device == MicrophoneDevice.ready;
    final label = switch (state.device) {
      _ when !state.idle => tr('检测中'),
      MicrophoneDevice.ready => tr('已就绪'),
      MicrophoneDevice.bridgeMissing => tr('缺少插件'),
      MicrophoneDevice.missing => tr('未安装'),
      MicrophoneDevice.unsupported => tr('暂不支持'),
      MicrophoneDevice.busy => tr('使用中'),
      _ => tr('需要检查'),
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
              icon: live && state.muted
                  ? Icons.mic_off
                  : live
                  ? Icons.mic
                  : Icons.mic_none_outlined,
              title: tr('虚拟麦克风'),
              status: allowed == null ? label : null,
              ready: state.idle && state.device == MicrophoneDevice.ready,
            ),
            const SizedBox(height: 8),
            Text(
              description(
                state,
                allowed: allowed,
                monitoring: monitoring,
                muted: muted,
                ready: ready,
              ),
            ),
            if (allowed == true && !bridgeMissing)
              MeetingCheck(
                video: false,
                live: live,
                muted: muted,
                level: level,
              ),
            if (state.message case final message?) ...[
              const SizedBox(height: 8),
              Text(message, style: TextStyle(color: theme.colorScheme.error)),
            ],
            if (!state.idle && !live) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (state.active) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: state.stop,
                icon: const Icon(Icons.stop_circle_outlined),
                label: Text(live ? tr('关闭虚拟麦克风') : tr('取消开启')),
              ),
            ] else if (state.idle && allowed != false && !bridgeMissing) ...[
              if (allowed == null &&
                  state.device == MicrophoneDevice.missing) ...[
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: allowInstall
                      ? () => requestCableSetup(context, state, createSetup)
                      : null,
                  child: Text(tr('安装虚拟麦克风')),
                ),
              ],
              if (canStart) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: state.start,
                  icon: const Icon(Icons.mic),
                  label: Text(tr('开启虚拟麦克风')),
                ),
              ],
              if (!canStart || state.message != null)
                Wrap(
                  spacing: 4,
                  children: [
                    if (switch (state.device) {
                      MicrophoneDevice.defaultPlayback ||
                      MicrophoneDevice.defaultCommunications ||
                      MicrophoneDevice.defaultOutput ||
                      MicrophoneDevice.driverIdentity ||
                      MicrophoneDevice.driverCatalog ||
                      MicrophoneDevice.portName ||
                      MicrophoneDevice.portType ||
                      MicrophoneDevice.pairMissing ||
                      MicrophoneDevice.incompatible ||
                      MicrophoneDevice.ambiguous ||
                      MicrophoneDevice.format ||
                      MicrophoneDevice.unavailable => true,
                      _ => false,
                    })
                      TextButton(
                        onPressed: () => MeetingLink.sound.open(context),
                        child: Text(tr('打开声音设置')),
                      ),
                    if (state.device != MicrophoneDevice.unsupported &&
                        (state.device != MicrophoneDevice.ready ||
                            allowed == null))
                      TextButton(
                        onPressed: () => _instructions(context, state),
                        child: Text(tr('查看安装步骤')),
                      ),
                    TextButton(onPressed: state.check, child: Text(tr('重新检测'))),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
