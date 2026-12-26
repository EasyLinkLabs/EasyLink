import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'strings.dart';

enum MeetingLink {
  vendor('https://vb-audio.com/Cable/'),
  license('https://vb-audio.com/Services/licensing.htm'),
  sound('ms-settings:sound'),
  microphone('ms-settings:privacy-microphone'),
  camera('ms-settings:privacy-webcam');

  const MeetingLink(this.url);
  final String url;

  Future<void> open(BuildContext context) async {
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Keep a manual route available if the system has no URL handler.
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(tr('请手动打开')),
        content: SelectableText(switch (this) {
          sound => tr('Windows 设置 → 系统 → 声音'),
          microphone => tr('Windows 设置 → 隐私和安全性 → 麦克风'),
          camera => tr('Windows 设置 → 隐私和安全性 → 相机'),
          _ => url,
        }),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }
}
