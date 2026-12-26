import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'strings.dart';
import 'file_invite.dart';
import 'native_job.dart';
import 'pairing_code.dart';
import 'transfer.dart';

export 'pairing_code.dart' show VerifiedReceiver;

bool get canScanReceiveCode => Platform.isAndroid || Platform.isIOS;

/// No network access or navigation based on the QR contents. The media
/// workflow validates its own payload before acting on the returned text.
Future<String?> scanQrText(BuildContext context) =>
    _scan<String>(context, (text, _) async => text);

Future<VerifiedReceiver?> scanReceiveCode(BuildContext context) =>
    _scan<VerifiedReceiver>(context, (text, cancelled) async {
      final code = ReceiveCode.parse(text, DateTime.now());
      final core = NativeCore.load();
      if (core == null) {
        throw FormatException(tr('未加载文件传输组件，请安装包含 EasyLink Core 的版本。'));
      }
      return code.verify(core: core, cancelled: cancelled);
    });

typedef _Check<T> = Future<T?> Function(String text, bool Function() cancelled);

Future<T?> _scan<T>(BuildContext context, _Check<T> check) async {
  if (!canScanReceiveCode) return null;
  return Navigator.of(
    context,
  ).push<T>(MaterialPageRoute(builder: (_) => _ScanPage<T>(check)));
}

class _ScanPage<T> extends StatefulWidget {
  const _ScanPage(this.check);
  final _Check<T> check;
  @override
  State<_ScanPage<T>> createState() => _ScanPageState<T>();
}

class _ScanPageState<T> extends State<_ScanPage<T>>
    with WidgetsBindingObserver {
  bool _checking = false;
  int _attempt = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A permission prompt can temporarily make the app inactive. Allow
    // MobileScanner to manage the camera and cancel any in-flight handshake.
    if (_checking && state != AppLifecycleState.resumed) {
      setState(() {
        _attempt++;
        _checking = false;
        _error = tr('已暂停连接，请重新扫码。');
      });
    }
  }

  Future<void> _detect(BarcodeCapture event) async {
    if (!mounted ||
        _checking ||
        _error != null ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final codes = event.barcodes.where((b) => b.format == BarcodeFormat.qrCode);
    if (codes.isEmpty) return;
    if (codes.length != 1 || codes.single.rawValue == null) {
      setState(() => _error = tr('请对准一个清晰完整的易连二维码。'));
      return;
    }
    final attempt = _attempt;
    bool cancelled() =>
        !mounted ||
        attempt != _attempt ||
        ModalRoute.of(context)?.isCurrent != true;
    setState(() => _checking = true);
    try {
      final result = await widget.check(codes.single.rawValue!, cancelled);
      if (mounted && !cancelled()) Navigator.pop(context, result);
    } catch (error) {
      if (!cancelled()) {
        setState(() {
          _checking = false;
          _error = error is FormatException
              ? error.message
              : tr('无法验证连接，请重新扫码。');
        });
      }
    }
  }

  Widget _retry(String message, {bool settings = false}) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.no_photography_outlined, size: 36),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          if (settings)
            TextButton(
              onPressed: () async {
                try {
                  await const MethodChannel(
                    'io.easylinklabs.easylink/settings',
                  ).invokeMethod<void>('open');
                } on Exception {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('请从系统设置打开易连的权限页面。'))),
                    );
                  }
                }
              },
              child: Text(tr('去设置')),
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => setState(() {
              _attempt++;
              _error = null;
            }),
            child: Text(tr('重试')),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('扫码连接'))),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: _error != null
                ? _retry(_error!)
                : _checking
                ? Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: tr('正在验证设备'),
                    ),
                  )
                // No external controller: the plugin stops on inactive, resumes on
                // foreground and releases the camera when the preview leaves the tree.
                : MobileScanner(
                    key: ValueKey(_attempt),
                    onDetect: _detect,
                    errorBuilder: (_, error) => _retry(
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? tr('扫码需要相机权限。请在系统设置中允许易连使用相机，再返回重试。')
                          : tr('无法启动相机，请关闭占用相机的应用后重试。'),
                      settings:
                          error.errorCode ==
                          MobileScannerErrorCode.permissionDenied,
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _checking ? tr('正在验证设备…') : tr('请对准另一台设备上的易连二维码。仅在本机识别，不保存画面。'),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<Map<String, String>> _networks() async {
  final networks = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return {
    for (final network in networks)
      for (final ip in network.addresses) ip.address: network.name,
  };
}

// AlertDialog measures intrinsic dimensions before layout. QrImageView reads
// its size inside a LayoutBuilder, so the surrounding box must supply both.
Widget _fileQrCode({
  required String data,
  required double dimension,
  required String label,
}) => Center(
  child: SizedBox.square(
    dimension: dimension,
    // Let the QR choose the shorter side when a narrow window limits width.
    child: Center(
      child: QrImageView(
        data: data,
        backgroundColor: Colors.white,
        padding: const EdgeInsets.all(20),
        semanticsLabel: label,
      ),
    ),
  ),
);

Future<void> showReceiveCode(
  BuildContext context,
  Transfer transfer, {
  Future<void> Function()? reverse,
  Future<Map<String, String>> Function() networks = _networks,
}) async {
  if (!transfer.receiving ||
      transfer.offer != null ||
      transfer.fingerprint == null ||
      transfer.listeningPort == null) {
    return;
  }
  final scan = await showDialog<bool>(
    context: context,
    builder: (_) => _ReceiveDialog(transfer, networks, reverse != null),
  );
  if (scan == true && context.mounted && reverse != null) await reverse();
}

class _ReceiveDialog extends StatefulWidget {
  const _ReceiveDialog(this.transfer, this.networks, this.reverse);
  final bool reverse;
  final Future<Map<String, String>> Function() networks;
  final Transfer transfer;
  @override
  State<_ReceiveDialog> createState() => _ReceiveDialogState();
}

class _ReceiveDialogState extends State<_ReceiveDialog>
    with WidgetsBindingObserver {
  late final String? _pin;
  final _interfaces = <String, String>{};
  String? _address;
  DateTime _issued = DateTime.now();
  bool _loading = true;
  bool _hidden = false;
  late final Timer _clock;
  int get _seconds =>
      receiveCodeLifetime.inSeconds -
      DateTime.now().difference(_issued).inSeconds;

  @override
  void initState() {
    super.initState();
    _pin = widget.transfer.fingerprint;
    widget.transfer.addListener(_dismissIfChanged);
    WidgetsBinding.instance.addObserver(this);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_hidden && _address != null) setState(() {});
    });
    _refresh();
  }

  @override
  void dispose() {
    _clock.cancel();
    widget.transfer.removeListener(_dismissIfChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _dismissIfChanged() {
    if ((widget.transfer.offer != null ||
            widget.transfer.fingerprint != _pin) &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _hidden = state != AppLifecycleState.resumed);
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final addresses = <String, String>{};
    try {
      for (final entry in (await widget.networks()).entries) {
        if (isLanAddress(entry.key)) addresses[entry.key] = entry.value;
      }
    } on Exception {
      // Treat permission and enumeration failures as unavailable. Never
      // fall back to public addresses, host names or loopback.
    }
    if (!mounted) return;
    setState(() {
      _interfaces
        ..clear()
        ..addAll(addresses);
      if (!addresses.containsKey(_address)) {
        _address = addresses.keys.firstOrNull;
      }
      _issued = DateTime.now();
      _loading = false;
    });
  }

  Widget _content() {
    final ip = _address;
    final port = widget.transfer.listeningPort;
    if (_hidden ||
        _pin == null ||
        widget.transfer.fingerprint != _pin ||
        port == null) {
      return Text(tr('收件码已隐藏'));
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (ip == null) {
      return Text(tr('没有找到可用的局域网地址。请接入 Wi-Fi 或有线网络，允许本地网络访问，再刷新。'));
    }
    if (_seconds <= 0 || _seconds > receiveCodeLifetime.inSeconds) {
      return Text(tr('收件码已过期，请刷新。'));
    }
    final String code;
    try {
      code = ReceiveCode.encode(
        address: ip,
        port: port,
        fingerprint: _pin,
        alias: widget.transfer.alias,
        now: _issued,
      );
    } on FormatException {
      return Text(tr('无法生成收件码，请关闭接收后重新开启。'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('在发送手机上选好文件，用易连扫码。接收前仍需你确认。')),
        const SizedBox(height: 12),
        if (_interfaces.length > 1)
          ExpansionTile(
            title: Text(ip),
            subtitle: Text(tr('切换网络')),
            tilePadding: EdgeInsets.zero,
            children: [
              for (final item in _interfaces.entries)
                ListTile(
                  title: Text(item.key),
                  subtitle: Text(item.value),
                  selected: item.key == ip,
                  onTap: () => setState(() {
                    _address = item.key;
                    _issued = DateTime.now();
                  }),
                ),
            ],
          ),
        _fileQrCode(data: code, dimension: 276, label: tr('易连收件码')),
        const SizedBox(height: 12),
        Text(
          tr('{0} · {1} 秒后过期', [widget.transfer.alias, _seconds]),
          textAlign: TextAlign.center,
        ),
        if (_interfaces.length > 1) Text(tr('连接失败时，请切换到与手机同一网络的地址后重扫。')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('二维码')),
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    content: SizedBox(width: 320, child: _content()),
    actions: [
      if (widget.reverse)
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr("扫码收文件")),
        ),
      TextButton(onPressed: _loading ? null : _refresh, child: Text(tr('刷新'))),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('关闭')),
      ),
    ],
  );
}

/// Return this phone's already-enabled receiver address to a desktop sender.
/// The normal incoming-offer dialog still decides whether any files are saved.
Future<String?> scanDesktopInvite(BuildContext context, Transfer rx) {
  final pin = rx.fingerprint;
  final port = rx.listeningPort;
  if (pin == null || port == null) return Future.value();
  return _scan<String>(context, (text, cancelled) async {
    final invite = FileInvite.parse(text, DateTime.now());
    return invite.reply(
      fingerprint: pin,
      port: port,
      alias: rx.alias,
      cancelled: () => cancelled() || rx.fingerprint != pin || rx.offer != null,
    );
  });
}

Future<VerifiedReceiver?> invitePhone(BuildContext context, String alias) =>
    showDialog<VerifiedReceiver>(
      context: context,
      builder: (_) => _InviteDialog(alias),
    );

class _InviteDialog extends StatefulWidget {
  const _InviteDialog(this.alias);
  final String alias;
  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog>
    with WidgetsBindingObserver {
  FileInviteHost? _host;
  String? _error;
  int _attempt = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _begin();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A desktop QR contains a one-time invitation. Revoke it while hidden.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _attempt++;
      unawaited(_host?.close());
      setState(() {
        _host = null;
        _error = tr('已离开此页，请刷新连接码。');
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_host?.close());
    super.dispose();
  }

  Future<void> _begin() async {
    final attempt = ++_attempt;
    setState(() {
      _error = null;
    });
    try {
      final host = await FileInviteHost.create(widget.alias);
      if (!mounted || _attempt != attempt) {
        await host.close();
        return;
      }
      setState(() => _host = host);
      final result = await host.match;
      if (!mounted || _attempt != attempt) return;
      if (result != null && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, result);
      } else {
        setState(() {
          _error = tr('连接码已过期，请刷新。');
          _host = null;
        });
      }
    } on Exception {
      if (mounted && _attempt == attempt) {
        setState(() => _error = tr('无法生成连接码，请检查局域网和防火墙权限。'));
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('让手机扫码接收')),
    scrollable: true,
    content: SizedBox(
      width: 326,
      child: _error != null
          ? Text(_error!)
          : _host == null
          ? const LinearProgressIndicator()
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('在手机上开启「允许接收文件」，点「扫码收文件」。此码仅可使用一次，2 分钟内有效。')),
                const SizedBox(height: 12),
                _fileQrCode(
                  data: _host!.qrText,
                  dimension: 290,
                  label: tr('电脑发件连接码'),
                ),
                Text(tr('扫码后请在这里确认发送。')),
              ],
            ),
    ),
    actions: [
      if (_error != null) TextButton(onPressed: _begin, child: Text(tr('刷新'))),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
    ],
  );
}
