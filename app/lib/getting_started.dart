import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'strings.dart';
import 'mac_output.dart';
import 'network_help.dart';
import 'windows_camera.dart';
import 'windows_microphone.dart';

/// An empty marker is independent of device identity, trust and transfer history.
class GuidePreference {
  const GuidePreference({this.directory = getApplicationSupportDirectory});

  final Future<Directory> Function() directory;

  Future<File> _marker() async =>
      File(p.join((await directory()).path, 'first-use-v1.dismissed'));

  Future<bool> showHint() async {
    try {
      return !await (await _marker()).exists();
    } catch (_) {
      // Settings still exposes the guide if local storage is unavailable.
      return false;
    }
  }

  Future<void> dismiss() async {
    try {
      await (await _marker()).create();
    } catch (_) {
      // Keep the hint dismissed for this session.
    }
  }
}

class GuideHint extends StatelessWidget {
  const GuideHint({super.key, required this.onOpen, required this.onDismiss});

  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.primaryContainer,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                foregroundColor: colors.onPrimaryContainer,
              ),
              icon: const Icon(Icons.explore_outlined),
              label: Text(tr('新手指南与自检')),
              onPressed: onOpen,
            ),
          ),
          IconButton(
            tooltip: tr('隐藏提示，可在本机设置中找回'),
            icon: const Icon(Icons.close, size: 20),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

class GettingStarted extends StatefulWidget {
  const GettingStarted({
    super.key,
    required this.coreAvailable,
    this.checkNetwork = hasLanAddress,
  });

  final bool coreAvailable;
  final Future<bool?> Function() checkNetwork;

  @override
  State<GettingStarted> createState() => _GettingStartedState();
}

class _GettingStartedState extends State<GettingStarted> {
  late Future<bool?> _network = widget.checkNetwork();

  Future<void> _openSettings() async {
    try {
      await const MethodChannel(
        'io.easylinklabs.easylink/settings',
      ).invokeMethod<void>('open');
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('请在系统设置中找到易连，检查应用权限。'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final platform = theme.platform;
    final mobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final desktop =
        platform == TargetPlatform.windows || platform == TargetPlatform.macOS;
    final permissions = switch (platform) {
      TargetPlatform.android => tr(
        '在应用设置中检查易连能否使用 Wi-Fi。扫码或共享画面才需要相机权限，共享声音才需要麦克风权限。',
      ),
      TargetPlatform.iOS => tr('在设置中允许易连访问「本地网络」。只在扫码时需要相机权限。'),
      TargetPlatform.windows => tr('在 Windows 防火墙中允许易连访问可信的专用网络。请保持防火墙开启。'),
      TargetPlatform.macOS => tr(
        '在「系统设置 → 隐私与安全性 → 本地网络」允许易连访问。若防火墙询问，请允许传入连接。',
      ),
      _ => tr('请检查易连的本地网络权限。'),
    };
    return Scaffold(
      appBar: AppBar(title: Text(tr('使用帮助')), centerTitle: true),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
              children: [
                FutureBuilder<bool?>(
                  future: _network,
                  builder: (ctx, snapshot) {
                    final busy =
                        snapshot.connectionState != ConnectionState.done;
                    final ready = snapshot.data == true && widget.coreAvailable;
                    final c = theme.colorScheme;
                    return Material(
                      color: ready ? c.primaryContainer : c.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(24),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  ready
                                      ? Icons.wifi_rounded
                                      : Icons.wifi_find_rounded,
                                  size: 28,
                                  color: c.primary,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    tr('网络自检'),
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: tr('重新检查网络'),
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                          _network = widget.checkNetwork();
                                        }),
                                  icon: const Icon(Icons.refresh_rounded),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              busy
                                  ? tr('正在读取本机网络…')
                                  : switch (snapshot.data) {
                                      true => tr(
                                        '已找到本机局域网地址。能否连到对方，还要看网络是否允许设备互访。',
                                      ),
                                      false => tr(
                                        '未找到常用的局域网地址。请检查 Wi-Fi、热点或网线后重试。',
                                      ),
                                      null => tr('无法读取本机网络。请检查系统网络权限后重试。'),
                                    },
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 1.55,
                              ),
                            ),
                            if (widget.coreAvailable) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Icon(
                                    Icons.check_circle_outline,
                                    size: 18,
                                    color: c.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      tr('文件传输组件已加载'),
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ),
                                ],
                              ),
                            ] else ...[
                              const SizedBox(height: 10),
                              Text(tr('未加载文件传输组件。请从官网下载对应系统的完整安装包。')),
                            ],
                            if (!ready) ...[
                              const SizedBox(height: 10),
                              Text(permissions),
                              if (mobile)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton(
                                    onPressed: _openSettings,
                                    child: Text(tr('打开应用设置')),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 24),
                Text(
                  tr('常见问题'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                _Topic(
                  title: tr('试发一个文件'),
                  icon: Icons.send_outlined,
                  children: [
                    Text(tr('两端都装好并打开易连，连接同一个可信的 Wi-Fi 或热点。电脑也可以接同一路由器的网线。')),
                    Text(tr('1.  接收方进入「接收」，保持易连在前台。')),
                    Text(tr('2.  发送方点「媒体」，选一张照片，点对方设备名。')),
                    Text(tr('3.  发送前核对设备。接收方确认发送者和文件后点「接收文件」。')),
                  ],
                ),
                _Topic(
                  title: tr('找不到对方？'),
                  icon: Icons.wifi_find,
                  children: [
                    Text(permissions),
                    if (mobile)
                      TextButton(
                        onPressed: _openSettings,
                        child: Text(tr('打开应用设置')),
                      ),
                    Text(tr('在「发送」点刷新。访客网络和部分热点会禁止设备互访，换一个网络再试。')),
                    Text(
                      mobile
                          ? tr(
                              '点「附近设备」旁的扫码图标，扫描接收方的二维码。接收电脑的文件也可点「接收 → 二维码 → 扫码收文件」。',
                            )
                          : tr('电脑接收时点「二维码」。发给手机时，选好文件后点「附近设备」旁的扫码图标。'),
                    ),
                  ],
                ),
                _Topic(
                  title: tr('在哪里核对设备？'),
                  icon: Icons.fingerprint,
                  children: [
                    Text(tr('进入「设置 → 本机核验码」，按前四组字符核对文件传输身份。音视频配对码只在本次连接期间有效。')),
                  ],
                ),
                if (desktop || platform == TargetPlatform.android)
                  _Topic(
                    icon: Icons.videocam_outlined,
                    title: tr('用安卓手机当摄像头或麦克风'),
                    children: [
                      Text(tr('电脑打开易连。手机进入「音视频」，选择麦克风、摄像头或同时共享。')),
                      Text(tr('在手机右上角设置共享选项。点击电脑或扫码发起请求，核对配对码后在电脑点「允许」。')),
                      Text(
                        tr('在电脑「设置 → 会议设备」安装组件或取消自动接受。仅需预览时，在手机右上角关闭「用作会议设备」。'),
                      ),
                      if (desktop) _ComponentCheck(platform: platform),
                    ],
                  ),
                if (platform == TargetPlatform.iOS ||
                    platform == TargetPlatform.macOS)
                  _Topic(
                    title: tr('用 iPhone 在 Mac 上开会'),
                    icon: Icons.phone_iphone,
                    children: [
                      Text(
                        tr(
                          '易连的 iPhone 版支持文件互传。兼容的 Mac 可使用苹果「连续互通相机」。两端登录同一 Apple 账户，开启无线局域网和蓝牙，锁定并固定好 iPhone，在会议软件中选择它。',
                        ),
                      ),
                    ],
                  ),
                _Topic(
                  title: tr('升级或卸载前'),
                  icon: Icons.system_update_alt,
                  children: [
                    Text(tr('先结束共享与传输。系统拦截安装时请保留安全防护。')),
                    Text(switch (platform) {
                      TargetPlatform.android => tr(
                        '先把收件箱里的重要文件另存到应用外，打开备份确认可用。先尝试直接升级。遇到签名冲突且仍有唯一副本时，切勿卸载或清除数据。',
                      ),
                      TargetPlatform.iOS => tr(
                        '删除应用会丢失应用内数据。先将重要收件另存到易连以外的位置，确认备份能打开。测试包需要开发者签名后安装。',
                      ),
                      TargetPlatform.windows => tr(
                        '退出会议软件。移除摄像头请在「设置 → 会议设备」中点「卸载组件」。用 VB-CABLE 的安装程序移除它。在 Windows 的「已安装的应用」卸载易连会保留这两个组件。',
                      ),
                      TargetPlatform.macOS => tr(
                        '退出会议软件。如果曾启用相机扩展，先在「设置 → 会议设备」中停用。单独安装的麦克风组件请按安装说明移除，再退出易连。',
                      ),
                      _ => tr('请先备份需要保留的文件。'),
                    }),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Topic extends StatelessWidget {
  const _Topic({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: c.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(18),
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          leading: Icon(icon, color: c.primary),
          title: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          childrenPadding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
          children: [
            for (final child in children)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: DefaultTextStyle.merge(
                  style: TextStyle(height: 1.55, color: c.onSurfaceVariant),
                  child: child,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Only read installation state on request. Never start a session, enable a
/// driver or ask for administrator privileges from this screen.
class _ComponentCheck extends StatefulWidget {
  const _ComponentCheck({required this.platform});
  final TargetPlatform platform;

  @override
  State<_ComponentCheck> createState() => _ComponentCheckState();
}

class _ComponentCheckState extends State<_ComponentCheck> {
  Future<List<String>>? _result;

  Future<String> _camera() async {
    final status = await const CameraPlatform().status();
    if (!status.supported) return tr('虚拟摄像头需要 Windows 11 x64 和媒体功能包。');
    if (status.installed) return tr('摄像头组件已安装。开会时选择 EasyLink Camera。');
    if (status.canUninstall && status.canInstall) {
      return tr('摄像头组件不完整。先退出会议软件，再到「设置 → 会议设备」点「更新或修复」。');
    }
    return status.canInstall
        ? tr('摄像头组件未安装。在「设置 → 会议设备」点「安装虚拟摄像头」，需管理员确认。')
        : tr('找不到可信的摄像头安装包。请从官网安装完整的 Windows 版易连。');
  }

  Future<String> _microphone() async => switch (await const MicrophonePlatform()
      .status()) {
    MicrophoneDevice.bridgeMissing => missingAudioBridgeMessage,
    MicrophoneDevice.ready => tr('已检测到 VB-CABLE。会议麦克风选 CABLE Output，扬声器选耳机。'),
    MicrophoneDevice.missing => tr(
      '需要 VB-CABLE 标准版。在「设置 → 会议设备」中点「安装虚拟麦克风」，需管理员确认。',
    ),
    MicrophoneDevice.defaultPlayback => tr(
      '默认播放输出是 VB-CABLE。请将 Windows 输出切换到耳机或音箱。',
    ),
    MicrophoneDevice.defaultCommunications => tr(
      '默认通信输出仍是 VB-CABLE。请在「更多声音设置 → 播放」中右键耳机或音箱，设为默认通信设备。',
    ),
    MicrophoneDevice.defaultOutput => tr('请将默认输出和默认通信输出改为耳机或扬声器，避免电脑声音传入会议。'),
    MicrophoneDevice.unsupported => tr('虚拟麦克风需要 Windows 11 x64。'),
    _ => tr('麦克风组件暂不可用。请在「设置 → 会议设备」查看原因并重新检测。'),
  };

  Future<String> _mac(MacDevices devices, MacKind kind) async {
    final label = kind.nameInApps;
    return switch (await devices.installation(kind)) {
      MacDevice.ready => tr('{0} 已安装。请在「设置 → 会议设备」检查能否启用。', [label]),
      MacDevice.unsigned => tr('{0} 缺少 macOS 要求的签名或授权。可继续在易连内预览或试听。', [label]),
      MacDevice.missing when kind == MacKind.video => tr(
        '请在「设置 → 会议设备」中点「启用相机扩展」。',
      ),
      MacDevice.missing => tr('需单独安装已签名的 EasyLink Microphone 组件。'),
      MacDevice.needsApproval => tr('请在系统设置中批准 {0}。', [label]),
      MacDevice.needsRestart => tr('请先保存工作，再重启 Mac 完成 {0} 更改。', [label]),
      MacDevice.unsupported => tr('{0} 需要 macOS 13 或更高版本。', [label]),
      _ => tr('请在「设置 → 会议设备」重新检查 {0}。', [label]),
    };
  }

  Future<String> _read(Future<String> check, String label) async {
    try {
      return await check.timeout(const Duration(seconds: 12));
    } catch (_) {
      return tr('无法读取{0}组件状态。请在「设置 → 会议设备」中重新检查。', [label]);
    }
  }

  Future<List<String>> _check() {
    final windows = widget.platform == TargetPlatform.windows;
    final mac = MacDevices();
    return Future.wait([
      _read(windows ? _camera() : _mac(mac, MacKind.video), tr('摄像头')),
      _read(windows ? _microphone() : _mac(mac, MacKind.audio), tr('麦克风')),
    ]);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<String>>(
    future: _result,
    builder: (context, snapshot) {
      final busy = snapshot.connectionState == ConnectionState.waiting;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    _result = _check();
                  }),
            child: Text(busy ? tr('正在检查…') : tr('检查会议组件')),
          ),
          if (!busy && snapshot.hasData)
            for (final result in snapshot.requireData)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(result),
              ),
        ],
      );
    },
  );
}
