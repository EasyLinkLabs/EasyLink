import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'strings.dart';
import 'update_service.dart';

final _local = UpdateTarget.local == null
    ? null
    : UpdateController(UpdateTarget.local!);

class UpdateBadge extends StatelessWidget {
  const UpdateBadge({super.key, required this.child, this.controller});
  final Widget child;
  final UpdateController? controller;

  @override
  Widget build(BuildContext context) {
    final service = controller ?? _local;
    if (service == null) return child;
    return ListenableBuilder(
      listenable: service,
      child: child,
      builder: (context, icon) {
        final update = service.notification;
        return Semantics(
          label: update == null ? null : tr('可更新至 v{0}', [update.version]),
          child: Badge(
            isLabelVisible: update != null,
            backgroundColor: Colors.red,
            smallSize: 8,
            child: icon,
          ),
        );
      },
    );
  }
}

class UpdateSettings extends StatelessWidget {
  const UpdateSettings({
    super.key,
    this.controller,
    this.preferencesOnly = false,
  });
  final bool preferencesOnly;
  final UpdateController? controller;

  @override
  Widget build(BuildContext context) {
    final service = controller ?? _local;
    if (service == null) return Text(tr('易连 v{0}', [currentVersion]));
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final update = service.available;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!preferencesOnly) ...[
              Text(
                tr('版本与更新'),
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(tr('当前版本 v{0}', [service.target.installed])),
            ],
            SwitchListTile(
              secondary: preferencesOnly
                  ? const Icon(Icons.system_update_alt)
                  : null,
              contentPadding: preferencesOnly
                  ? const EdgeInsets.symmetric(horizontal: 16, vertical: 6)
                  : EdgeInsets.zero,
              title: Text(tr('启动时检查更新')),
              subtitle: Text(tr('检查时会访问 GitHub，不发送设备名、文件或传输记录，不会自动安装。')),
              value: service.automatic,
              onChanged: !service.loaded || service.saving
                  ? null
                  : (v) => service.configure(enable: v),
            ),
            if (service.storageError) Text(tr('无法保存偏好，本次修改仅在当前运行时生效。')),
            if (!preferencesOnly && service.status != null)
              Text(service.status!),
            if (!preferencesOnly)
              Wrap(
                spacing: 12,
                children: [
                  OutlinedButton.icon(
                    onPressed: !service.loaded || service.busy
                        ? null
                        : () => service.check(),
                    icon: const Icon(Icons.refresh),
                    label: Text(service.busy ? tr('检查中…') : tr('检查更新')),
                  ),
                  if (update != null)
                    FilledButton(
                      onPressed: () => _details(context, service, update),
                      child: Text(tr('查看 v{0}', [update.version])),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

Future<void> checkNow(
  BuildContext context, {
  UpdateController? controller,
}) async {
  final service = controller ?? _local;
  void notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  if (service == null) {
    notify(tr('暂时无法检查更新'));
    return;
  }
  await service.ready;
  if (!context.mounted) return;
  if (service.busy) {
    notify(tr('检查中…'));
    return;
  }
  notify(tr('检查中…'));
  await service.check();
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  if (service.status != null) {
    notify(service.status!);
    return;
  }
  if (service.available != null) {
    await _details(context, service, service.available!);
  }
}

Future<void> _details(
  BuildContext context,
  UpdateController service,
  AvailableUpdate update,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _UpdateDialog(service, update),
);

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog(this.service, this.update);
  final UpdateController service;
  final AvailableUpdate update;
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  UpdateDownload? _task;
  double _progress = 0;
  bool _verifying = false;
  bool _blocked = false;
  String? _message;

  @override
  void dispose() {
    _task?.cancel();
    super.dispose();
  }

  Future<void> _website() async {
    try {
      if (await launchUrl(
        Uri.parse(
          'https://easylinklabs.github.io/EasyLink-Web/${useEnglish ? "en.html" : ""}${widget.update.target.apple ? '#apple' : ''}',
        ),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Keep the official address available for manual copying.
    }
    if (mounted) {
      setState(
        () => _message = tr(
          '请在浏览器打开 https://easylinklabs.github.io/EasyLink-Web/',
        ),
      );
    }
  }

  Future<void> _save({bool install = false}) async {
    final task = UpdateDownload();
    setState(() {
      _task = task;
      _progress = 0;
      _message = null;
    });
    String result;
    try {
      result = await task.save(
        widget.update,
        (value) {
          if (mounted && value - _progress >= .01) {
            setState(() => _progress = value);
          }
        },
        () {
          if (mounted) setState(() => _verifying = true);
        },
        install: install,
      );
    } on FormatException {
      result = 'invalid';
    } catch (_) {
      result = 'error';
    }
    if (!mounted) return;
    final android = widget.update.target == UpdateTarget.android;
    setState(() {
      _task = null;
      _verifying = false;
      _blocked = result == 'signerMismatch' || result == 'invalid';
      _message = switch (result) {
        'launched' when widget.update.target == UpdateTarget.windows =>
          tr('已打开安装程序。请右键点击系统托盘中的 EasyLink 图标，选择「退出」后继续安装。'),
        'launched' => tr('已打开安装程序，请按系统提示确认。'),
        'denied' => tr('未获得安装权限。可以重试，或选择仅保存安装包。'),
        'unavailable' => tr('无法打开安装程序，请选择仅保存安装包。'),
        'checksumOnly' => tr('安装包已保存，大小和 SHA-256 已核对。未验证发布者，请确认来源后手动安装。'),
        'saved' => tr('已核对文件和签名并保存。请在传输结束后手动打开安装包。'),
        'cancelled' => tr('操作已取消。'),
        'signerMismatch' =>
          android
              ? tr('安装签名与本机不一致，已停止升级。请先把重要收件另存并确认能打开，再阅读官网的换版说明。')
              : tr('无法确认安装包的发布者，已停止升级。'),
        'invalid' => tr('文件、版本或签名未通过核验，已停止升级。'),
        _ => tr('下载或保存失败，请检查网络和存储空间后重试。'),
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final update = widget.update;
    final busy = _task != null;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Row(
          children: [
            Expanded(child: Text(tr('易连 v{0}', [update.version]))),
            if (!busy)
              PopupMenuButton<String>(
                tooltip: tr('更新选项'),
                onSelected: (value) {
                  if (value == 'save') {
                    _save();
                    return;
                  }
                  if (value == 'website') {
                    _website();
                    return;
                  }
                  widget.service.configure(skip: true);
                  Navigator.pop(context);
                },
                itemBuilder: (_) => [
                  if (update.canInstall && !_blocked)
                    PopupMenuItem(value: 'save', child: Text(tr('仅保存安装包'))),
                  if (update.target == UpdateTarget.windows)
                    PopupMenuItem(value: 'website', child: Text(tr('查看官网说明'))),
                  PopupMenuItem(value: 'skip', child: Text(tr('跳过此版本'))),
                ],
              ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!busy && _message == null) ...[
              Text(update.summary),
              if (update.target.canSave)
                Text('${(update.size / 1048576).toStringAsFixed(1)} MB'),
              const SizedBox(height: 12),
              Text(switch (update.target) {
                UpdateTarget.android => tr('核验后打开系统安装界面。请勿直接卸载旧版。'),
                UpdateTarget.windows =>
                  update.canInstall
                      ? tr('请先结束传输和共享。核验更新签名后打开安装程序，Windows 可能提示未知发布者。')
                      : tr('可在易连内下载并核对文件。未验证发布者，请手动安装。'),
                UpdateTarget.mac => tr('Mac 开发版未经公证，系统可能阻止打开。请先阅读官网说明。'),
                UpdateTarget.ios => tr('iPhone 开发包未签名，不能直接安装。请查看官网的签名要求。'),
              }, style: Theme.of(context).textTheme.bodySmall),
            ],
            if (busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _verifying ? null : _progress),
              Text(
                _verifying
                    ? update.canInstall
                          ? tr('正在核验签名或等待系统确认…')
                          : tr('请选择保存位置')
                    : tr('正在下载 {0}%', [(_progress * 100).floor()]),
              ),
            ],
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SelectableText(_message!),
              ),
          ],
        ),
        actions: [
          Row(
            children: [
              if (busy) ...[
                if (!_verifying)
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: () {
                        _task?.cancel();
                        Navigator.pop(context);
                      },
                      child: Text(tr('取消下载')),
                    ),
                  ),
              ] else ...[
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () => Navigator.pop(context),
                    child: Text(tr('关闭')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: update.target.canSave && !_blocked
                        ? () => _save(install: update.canInstall)
                        : _website,
                    child: Text(
                      update.target.canSave && !_blocked
                          ? update.canInstall
                                ? tr('立即更新')
                                : tr('下载安装包')
                          : tr('查看官网说明'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
