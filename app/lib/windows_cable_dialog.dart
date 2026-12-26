import 'package:material_ui/material_ui.dart';

import 'strings.dart';
import 'windows_cable_setup.dart';
import 'windows_meeting_link.dart';
import 'windows_microphone.dart';

Future<void> requestCableSetup(
  BuildContext context,
  WindowsMicrophone microphone,
  WindowsCableSetup Function() createSetup,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CableDialog(microphone, createSetup),
  );
  if (context.mounted) await microphone.check();
}

class _CableDialog extends StatefulWidget {
  const _CableDialog(this.microphone, this.createSetup);

  final WindowsMicrophone microphone;
  final WindowsCableSetup Function() createSetup;

  @override
  State<_CableDialog> createState() => _CableDialogState();
}

class _CableDialogState extends State<_CableDialog> {
  WindowsCableSetup? _task;
  CableStage? _stage;
  CableResult? _result;
  bool _cancelling = false;

  Future<void> _start() async {
    if (_task != null ||
        !widget.microphone.idle ||
        widget.microphone.device != MicrophoneDevice.missing) {
      return;
    }
    final task = widget.createSetup();
    setState(() {
      _result = null;
      _stage = CableStage.downloading;
      _task = task;
      _cancelling = false;
    });
    CableResult result;
    try {
      result = await task.run((stage) {
        if (mounted) setState(() => _stage = stage);
      });
    } catch (_) {
      result = CableResult.launchFailed;
    }
    if (!mounted) return;
    setState(() {
      _task = null;
      _result = result;
      _stage = null;
    });
  }

  void _cancel() {
    if (_stage == CableStage.installing || _cancelling) return;
    setState(() => _cancelling = true);
    _task?.cancel();
  }

  @override
  void dispose() {
    if (_stage != CableStage.installing) _task?.cancel();
    super.dispose();
  }

  String _feedback(CableResult value) => switch (value) {
    CableResult.closed => tr(
      '安装程序已关闭。若已安装，请保存工作并重启电脑，再打开易连检查设备。请将默认输出和默认通信输出设为耳机或扬声器，以免把电脑声音传进会议。',
    ),
    CableResult.cancelled => tr('已取消。仍可在易连里试听。'),
    CableResult.networkError => tr('无法下载。请检查网络后重试，或到 VB-Audio 官网查看安装说明。'),
    CableResult.invalidPackage => tr(
      '下载内容与核准的版本不符，已停止。请更新易连或到 VB-Audio 官网核对版本。',
    ),
    CableResult.untrusted => tr('无法核实发布者，已停止。请保留系统安全设置，不要运行来源不明的安装程序。'),
    CableResult.launchFailed => tr('安装程序未能正常完成。请检查可用空间和管理员权限，若系统拦截请保留安全设置。'),
    CableResult.unsupported => tr('需要 Windows 11 x64。其他系统可继续在易连里试听。'),
  };

  @override
  Widget build(BuildContext context) {
    final busy = _task != null;
    final result = _result;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(tr('安装虚拟麦克风')),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_stage case final stage?) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 16),
                Text(
                  _cancelling
                      ? tr('正在取消…')
                      : switch (stage) {
                          CableStage.downloading => tr('正在从 VB-Audio 官网下载…'),
                          CableStage.verifying => tr('正在核对文件和发布者…'),
                          CableStage.installing => tr(
                            '请在系统窗口核对发布者并确认授权，再点「Install Driver」。如果系统拦截，请取消并保留安全设置。',
                          ),
                        },
                ),
              ] else ...[
                if (result == null) ...[
                  Text(
                    tr(
                      '只在易连里试听可跳过。会议收音需要 VB-CABLE 标准版，这是 VB-Audio 提供的第三方非开源软件。个人使用欢迎捐赠，专业使用需按厂商要求取得许可。',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr(
                      '同意后，易连会从 download.vb-audio.com 下载约 1.3 MB 的安装包，核验后打开 VBCABLE_Setup_x64.exe。',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr(
                      '安装会添加系统音频设备，需要管理员确认。核对发布者后点「Install Driver」，安装完成后保存工作并重启电脑。若系统拦截，请取消。',
                    ),
                  ),
                ] else
                  Text(_feedback(result)),
                const SizedBox(height: 8),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => MeetingLink.vendor.open(context),
                      child: Text(tr('打开 VB-Audio 官网')),
                    ),
                    TextButton(
                      onPressed: () => MeetingLink.license.open(context),
                      child: Text(tr('许可与捐赠')),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (busy) ...[
            if (_stage != CableStage.installing)
              TextButton(
                onPressed: _cancelling ? null : _cancel,
                child: Text(tr('取消下载')),
              ),
          ] else ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(result == null ? tr('取消') : tr('关闭')),
            ),
            if (result == null)
              ListenableBuilder(
                listenable: widget.microphone,
                builder: (context, _) {
                  final mic = widget.microphone;
                  return FilledButton(
                    onPressed: !mic.idle
                        ? null
                        : mic.device == MicrophoneDevice.missing
                        ? _start
                        : () => Navigator.pop(context),
                    child: Text(
                      !mic.idle
                          ? tr('正在检测…')
                          : mic.device == MicrophoneDevice.missing
                          ? tr('下载并打开安装程序')
                          : tr('返回查看设备状态'),
                    ),
                  );
                },
              ),
            if (result == CableResult.closed)
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('重新检测')),
              ),
          ],
        ],
      ),
    );
  }
}
