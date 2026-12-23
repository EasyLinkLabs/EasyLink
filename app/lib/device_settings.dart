import 'v2.dart';
import 'dart:io';
import 'background.dart';
import 'checkpoints.dart';
import 'diagnostics.dart';
import 'package:flutter/material.dart';

import 'language.dart';
import 'strings.dart';
import 'device_profile.dart';
import 'updates.dart';
import 'workspace.dart';

String shortCode(String value) => [
  for (int i = 0; i < 16; i += 4) value.substring(i, i + 4),
].join(' ').toUpperCase();

class PinText extends StatelessWidget {
  const PinText(this.value, {super.key});
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: SelectableText(
      value.replaceAllMapped(RegExp(r'.{8}'), (chunk) => '${chunk[0]} ').trim(),
      textDirection: TextDirection.ltr,
      style: const TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        height: 1.5,
      ),
    ),
  );
}

class DeviceSettings extends StatefulWidget {
  const DeviceSettings({
    super.key,
    required this.profile,
    required this.editable,
    this.onGettingStarted,
    this.trustFirst = false,
  });
  final bool trustFirst;
  final DeviceProfile profile;
  final bool editable;
  final VoidCallback? onGettingStarted;
  @override
  State<DeviceSettings> createState() => _DeviceSettingsState();
}

class _DeviceSettingsState extends State<DeviceSettings> {
  late final _name = TextEditingController(text: widget.profile.alias);
  late String _icon = widget.profile.icon;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final alias = _name.text.trim();
    if (!DeviceProfile.validAlias(alias)) {
      setState(() => _error = tr('请填写 1 到 32 个字符，去掉换行或隐藏字符。'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.profile.update(alias: alias, icon: _icon);
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _error = tr('未能保存，请检查本机存储空间后重试。');
      });
    }
  }

  Future<void> _annotate(TrustedDevice item) async {
    var value = item.note;
    final note = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('设备备注')),
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          maxLength: 24,
          onChanged: (v) => value = v,
          decoration: InputDecoration(hintText: item.alias),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('取消'))),
          FilledButton(
            onPressed: () => Navigator.pop(c, value),
            child: Text(tr('保存设置')),
          ),
        ],
      ),
    );
    if (note == null || !mounted) return;
    setState(() => _saving = true);
    final saved = await widget.profile.annotate(item, note);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('无法保存备注，请检查名称或重试。'))));
    }
  }

  Future<void> _forget(TrustedDevice device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr('移除信任？')),
        content: Text(tr('将不再标记「{0}」。这不会删除已收到的文件。', [device.alias])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('移除')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _saving = true);
    final ok = await widget.profile.revoke(device.fingerprint);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('移除失败，请检查设备安全存储后重试。'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final title = Theme.of(
      context,
    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold);
    final labels = {
      'phone': tr('手机'),
      'tablet': tr('平板'),
      'laptop': tr('笔记本'),
      'desktop': tr('台式机'),
    };
    final editable = widget.editable && !_saving;
    final options = <Widget>[
      const LanguagePicker(),
      const SizedBox(height: 20),
      Text(tr('附近的人会看到'), style: title),
      const SizedBox(height: 16),
      TextField(
        controller: _name,
        enabled: editable,
        decoration: InputDecoration(
          labelText: tr('设备名称'),
          hintText: tr('例如，我的手机'),
          errorText: _error,
          errorMaxLines: 3,
          prefixIcon: Icon(deviceIcon(_icon)),
        ),
        onSubmitted: (_) => _save(),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final icon in DeviceProfile.icons)
            ChoiceChip(
              showCheckmark: false,
              selected: _icon == icon,
              label: Text(labels[icon]!),
              avatar: Icon(deviceIcon(icon), size: 18),
              onSelected: editable ? (_) => setState(() => _icon = icon) : null,
            ),
        ],
      ),
      const SizedBox(height: 14),
      if (!widget.editable)
        Text(tr('请先完成传输并关闭「允许接收文件」，再修改名称和图标。'))
      else
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(tr('保存设置')),
        ),
      const Divider(height: 40),
      if (widget.onGettingStarted != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          enabled: !_saving,
          leading: const Icon(Icons.help_outline_rounded),
          title: Text(tr('新手指南与自检')),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.onGettingStarted,
        ),
      const UpdateSettings(),
      if (Platform.isAndroid)
        ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: Text(tr('开启传输通知')),
          subtitle: Text(tr('在通知栏查看进度或取消传输。不开启也能收发文件。')),
          onTap: () async {
            final ok = await ForegroundTasks.permission();
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(ok ? tr('已允许通知') : tr('通知未开启，可在系统设置中允许通知。')),
                ),
              );
            }
          },
        ),
      const DiagnosticsTile(),
      const CheckpointsTile(),
      const Divider(height: 40),
    ];
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text(tr(widget.trustFirst ? '可信设备' : '本机设置'))),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  if (!widget.trustFirst) ...options,
                  if (!widget.trustFirst) ...[
                    Text(tr('文件传输身份'), style: title),
                    const SizedBox(height: 8),
                    if (!profile.persistent || profile.fingerprint == null)
                      Text(tr('本机暂时无法安全保存身份。可继续用临时核对码传文件，暂不保存信任关系。'))
                    else ...[
                      Text(tr('本机核对码保存在系统安全存储中。仅在可信网络中开启接收。')),
                      const SizedBox(height: 10),
                      Text(
                        shortCode(profile.fingerprint!),
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      ExpansionTile(
                        title: Text(tr('查看完整指纹')),
                        tilePadding: EdgeInsets.zero,
                        children: [PinText(profile.fingerprint!)],
                      ),
                      const SizedBox(height: 24),
                    ],
                  ],
                  if (widget.trustFirst && profile.trusted.isEmpty)
                    Center(child: Text(tr('暂无可信设备'))),
                  if (!widget.trustFirst) ...[
                    Text(
                      tr('信任的设备 · {0}', [profile.trusted.length]),
                      style: title,
                    ),
                    const SizedBox(height: 8),
                    Text(tr('传输成功后可以手动添加。每次收发仍需确认，摄像头和麦克风需另行授权。')),
                  ],
                  for (final item in profile.trusted)
                    ExpansionTile(
                      key: ValueKey(item.fingerprint),
                      tilePadding: EdgeInsets.zero,
                      leading: Portrait(item.alias, kind: item.icon, size: 46),
                      title: Text(
                        item.note.isEmpty
                            ? item.alias
                            : '${item.note} · ${item.alias}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        shortCode(item.fingerprint),
                        textDirection: TextDirection.ltr,
                      ),
                      children: [
                        PinText(item.fingerprint),
                        TextButton.icon(
                          onPressed: _saving ? null : () => _annotate(item),
                          icon: const Icon(Icons.edit_outlined),
                          label: Text(tr('设备备注')),
                        ),
                        TextButton.icon(
                          onPressed: _saving ? null : () => _forget(item),
                          icon: const Icon(Icons.link_off),
                          label: Text(tr('移除信任')),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<bool> confirmTrust(
  BuildContext context,
  String alias,
  String pin,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(tr('信任这台设备？')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Portrait(alias, size: 72),
            const SizedBox(height: 8),
            Text(
              alias,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(tr('仅记住设备，收发仍需确认。'), textAlign: TextAlign.center),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(tr('核对设备指纹')),
              children: [PinText(pin)],
            ),
          ],
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: FilledButton.tonal(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('取消')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(tr('信任')),
                ),
              ),
            ],
          ),
        ],
      ),
    ) ==
    true;

class AdvancedTools extends StatelessWidget {
  const AdvancedTools({super.key, this.pin});
  final String? pin;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget section(String label, List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 10),
          child: Text(
            label,
            style: TextStyle(
              color: colors.primary,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ),
        Material(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: ListTileTheme(
            data: ListTileThemeData(
              iconColor: colors.primary,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              subtitleTextStyle: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
            child: Column(children: rows),
          ),
        ),
        const SizedBox(height: 22),
      ],
    );
    return Column(
      children: [
        section(tr('传输与安全'), [
          if (pin != null)
            ExpansionTile(
              leading: const Icon(Icons.fingerprint),
              title: Text(tr('文件传输身份')),
              subtitle: Text(tr('与对方核对设备指纹')),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: PinText(pin!),
                ),
              ],
            ),
          if (Platform.isAndroid)
            ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: Text(tr('开启传输通知')),
              subtitle: Text(tr('在通知栏查看进度或取消传输。不开启也能收发文件。')),
              onTap: () async {
                final ok = await ForegroundTasks.permission();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        ok ? tr('已允许通知') : tr('通知未开启，可在系统设置中允许通知。'),
                      ),
                    ),
                  );
                }
              },
            ),

          const CheckpointsTile(),
        ]),
        section(tr('应用更新'), [const UpdateSettings(preferencesOnly: true)]),
        section(tr('故障排查'), [const DiagnosticsTile()]),
      ],
    );
  }
}
