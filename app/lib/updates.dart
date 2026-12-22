import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'strings.dart';
import 'update_service.dart';

final _local = UpdateTarget.local == null
    ? null
    : UpdateController(UpdateTarget.local!);

class UpdateNotice extends StatelessWidget {
  const UpdateNotice({super.key, this.controller});
  final UpdateController? controller;

  @override
  Widget build(BuildContext context) {
    final service = controller ?? _local;
    if (service == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final update = service.available;
        if (update == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(16),
            child: ListTile(
              leading: const Icon(Icons.system_update_alt),
              title: Text(tr('可更新至 v{0}', [update.version])),
              subtitle: Text(tr('查看更新内容和安装说明')),
              onTap: () => _details(context, service, update),
              trailing: IconButton(
                tooltip: tr('稍后再看'),
                icon: const Icon(Icons.close),
                onPressed: service.dismiss,
              ),
            ),
          ),
        );
      },
    );
  }
}

class UpdateSettings extends StatelessWidget {
  const UpdateSettings({super.key, this.controller});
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
            Text(
              tr('版本与更新'),
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(tr('当前版本 v{0}', [service.target.installed])),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('启动时检查更新')),
              subtitle: Text(tr('检查时会访问 GitHub，不发送设备名、文件或传输记录，不会自动安装。')),
              value: service.automatic,
              onChanged: !service.loaded || service.saving
                  ? null
                  : (v) => service.configure(enable: v),
            ),
            if (service.storageError) Text(tr('无法保存偏好，本次修改仅在当前运行时生效。')),
            if (service.status != null) Text(service.status!),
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
        'launched' => tr('已打开安装程序，请按系统提示确认。'),
        'denied' => tr('未获得安装权限。可以重试，或选择仅保存安装包。'),
        'unavailable' => tr('无法打开安装程序，请选择仅保存安装包。'),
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
        title: Text(tr('易连 v{0}', [update.version])),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(update.summary),
            const SizedBox(height: 16),
            Text(switch (update.target) {
              UpdateTarget.android => tr(
                '请先结束传输和共享。核验通过后将打开系统安装界面。首次可能需要允许易连安装应用，授权后请返回。请勿直接卸载旧版。',
              ),
              UpdateTarget.windows =>
                update.target.canSave
                    ? tr('请先结束传输和共享。核验发布者签名后将打开安装程序，请按系统提示确认。')
                    : tr('此版本未配置发布者证书核验。请通过官网手动下载并核对来源，保留系统安全防护。'),
              UpdateTarget.mac => tr('Mac 开发版未经公证，系统可能阻止打开。请先阅读官网说明。'),
              UpdateTarget.ios => tr('iPhone 开发包未签名，不能直接安装。请查看官网的签名要求。'),
            }),
            if (busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(value: _verifying ? null : _progress),
              Text(
                _verifying
                    ? tr('正在核验签名或等待系统确认…')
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
        actions: busy
            ? [
                if (!_verifying)
                  TextButton(
                    onPressed: () {
                      _task?.cancel();
                      Navigator.pop(context);
                    },
                    child: Text(tr('取消下载')),
                  ),
              ]
            : [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('关闭')),
                ),
                TextButton(
                  onPressed: () {
                    widget.service.configure(skip: true);
                    Navigator.pop(context);
                  },
                  child: Text(tr('跳过此版本')),
                ),
                if (update.target.canSave && !_blocked) ...[
                  TextButton(
                    onPressed: () => _save(),
                    child: Text(tr('仅保存安装包')),
                  ),
                  FilledButton(
                    onPressed: () => _save(install: true),
                    child: Text(
                      tr('立即更新（{0} MB）', [
                        (update.size / 1048576).toStringAsFixed(1),
                      ]),
                    ),
                  ),
                ] else
                  FilledButton(onPressed: _website, child: Text(tr('查看官网说明'))),
              ],
      ),
    );
  }
}
