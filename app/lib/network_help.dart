import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'strings.dart';
import 'pairing_code.dart';

Future<bool?> hasLanAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    ).timeout(const Duration(seconds: 3));
    return interfaces
        .expand((n) => n.addresses)
        .any((a) => isLanAddress(a.address));
  } on Exception {
    return null;
  }
}

/// A private address is a hint for QR discovery only. In particular, it cannot
/// establish reachability through an access point or diagnose OS permissions.
class NetworkHelp extends StatefulWidget {
  const NetworkHelp({super.key, this.check = hasLanAddress});
  final Future<bool?> Function() check;
  @override
  State<NetworkHelp> createState() => _NetworkHelpState();
}

class _NetworkHelpState extends State<NetworkHelp> {
  late Future<bool?> _check = widget.check();

  Future<void> _settings() async {
    try {
      await const MethodChannel(
        'io.easylinklabs.easylink/settings',
      ).invokeMethod<void>('open');
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('请在系统设置中找到易连并检查网络权限。'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mobile = Platform.isAndroid || Platform.isIOS;
    return AlertDialog(
      scrollable: true,
      title: Text(tr('找不到设备？')),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FutureBuilder<bool?>(
              future: _check,
              builder: (context, result) => Text(
                result.connectionState != ConnectionState.done
                    ? tr('正在检查本机网络…')
                    : switch (result.data) {
                        true => tr('本机有可用于扫码的局域网地址，仍需对方允许接收。'),
                        false => tr('未找到适合扫码的本机地址。请检查 Wi-Fi、热点或网线。'),
                        null => tr('无法读取本机网络，请检查连接和网络权限。'),
                      },
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const SizedBox(height: 14),
            Text(tr('1. 两端打开易连，接收方开启「允许接收文件」，保持应用在前台。')),
            const SizedBox(height: 10),
            Text(tr('2. 连到同一路由器或热点。电脑插网线也可以。访客网络或热点可能禁止设备互访，这时扫码也连不上，请换一个网络。')),
            const SizedBox(height: 10),
            Text(
              Platform.isWindows
                  ? tr('3. 在 Windows 防火墙中允许易连访问专用网络，无需关闭防火墙。')
                  : Platform.isAndroid
                  ? tr('3. 在系统设置中确认易连能使用 Wi-Fi 或局域网。部分机型会限制热点下的发现。')
                  : tr('3. 在系统设置中允许易连访问「本地网络」，再回来查找。'),
            ),
            if (mobile)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _settings,
                  child: Text(tr('打开应用设置')),
                ),
              ),
            const Divider(height: 22),
            Text(
              tr(
                '手机发送时，点附近设备旁的扫码图标，扫描接收方的二维码。电脑发送时，点同一位置的图标，手机点「接收 → 二维码 → 扫码收文件」。',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('关闭')),
        ),
        TextButton(
          onPressed: () => setState(() {
            _check = widget.check();
          }),
          child: Text(tr('检查网络')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('重新查找')),
        ),
      ],
    );
  }
}
