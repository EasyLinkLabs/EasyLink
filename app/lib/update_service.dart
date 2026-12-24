import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as signatures;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:url_launcher/url_launcher.dart';

import 'strings.dart';

// Tested against pubspec.yaml. Apple developer previews have a separate counter.
const currentVersion = '0.11.13';
const currentApplePreview = 1;
const _repository = 'EasyLinkLabs/EasyLink';
const _api = 'https://api.github.com/repos/$_repository/releases';
const _windowsPin = String.fromEnvironment('EASYLINK_PUBLISHER_SHA256');
final _hash = RegExp(r'^[a-f0-9]{64}$');

enum UpdateTarget {
  android('EasyLink-Android.apk'),
  windows('EasyLink-Setup-x64.exe'),
  mac('EasyLink-macOS.dmg'),
  ios('EasyLink-iOS-unsigned.ipa');

  const UpdateTarget(this.fileName);
  final String fileName;
  bool get apple => this == mac || this == ios;
  bool get canSave => this == android || this == windows;
  String get installed =>
      apple ? '$currentVersion-dev.$currentApplePreview' : currentVersion;
  Uri get feed => Uri.parse(apple ? '$_api?per_page=30' : '$_api/latest');

  static UpdateTarget? get local {
    if (Platform.isAndroid) return android;
    if (Platform.isWindows) return windows;
    if (Platform.isMacOS) return mac;
    if (Platform.isIOS) return ios;
    return null;
  }
}

final _version = RegExp(
  r'^(0|[1-9]\d{0,7})\.(0|[1-9]\d{0,7})\.(0|[1-9]\d{0,7})(?:-dev\.([1-9]\d{0,7}))?$',
);

int compareVersions(String a, String b) {
  final left = _version.firstMatch(a)!;
  final right = _version.firstMatch(b)!;
  for (var i = 1; i <= 4; i++) {
    final order = int.parse(
      left[i] ?? '100000000',
    ).compareTo(int.parse(right[i] ?? '100000000'));
    if (order != 0) return order;
  }
  return 0;
}

class AvailableUpdate {
  const AvailableUpdate(
    this.target,
    this.version,
    this.summary,
    this.uri,
    this.size,
    this.digest, [
    this.signature,
  ]);

  final UpdateTarget target;
  final String version;
  final String summary;
  final Uri uri;
  final int size;
  final String digest;
  final String? signature;
  bool get canInstall =>
      target == UpdateTarget.android ||
      (target == UpdateTarget.windows &&
          (_hash.hasMatch(_windowsPin) || signature != null));

  Future<bool> verifyWindowsSignature() async {
    if (target != UpdateTarget.windows || signature == null) return false;
    final key = signatures.SimplePublicKey(
      base64Decode('18qGNkBXkUHvzkGu2qTY+DXZnxZGYicGWcvj2SqQph0='),
      type: signatures.KeyPairType.ed25519,
    );
    final message =
        'EasyLinkLabs/EasyLink|windows-x64|v$version|${target.fileName}|$size|$digest';
    return signatures.Ed25519().verify(
      utf8.encode(message),
      signature: signatures.Signature(base64Decode(signature!), publicKey: key),
    );
  }

  // Never interpret release notes as markup, commands or download URLs.
  static AvailableUpdate fromFeed(UpdateTarget target, Object? data) {
    final releases = target.apple && data is List ? data : [data];
    AvailableUpdate? newest;
    for (final item in releases.whereType<Map>()) {
      if (item['draft'] != false || item['prerelease'] != target.apple) {
        continue;
      }
      final tag = item['tag_name'];
      final prefix = target.apple ? 'apple-v' : 'v';
      if (tag is! String || !tag.startsWith(prefix)) continue;
      final version = tag.substring(prefix.length);
      final match = _version.firstMatch(version);
      if (match == null || (match[4] != null) != target.apple) continue;
      if (newest != null && compareVersions(version, newest.version) <= 0) {
        continue;
      }
      final url =
          'https://github.com/$_repository/releases/download/$tag/${target.fileName}';
      final assets = item['assets'];
      if (assets is! List) continue;
      final matches = assets.whereType<Map>().where(
        (a) => a['name'] == target.fileName,
      );
      if (matches.length != 1) continue;
      final asset = matches.single;
      final digest = asset['digest'];
      final size = asset['size'];
      if (asset['state'] != 'uploaded' ||
          asset['browser_download_url'] != url ||
          digest is! String ||
          !digest.startsWith('sha256:') ||
          !_hash.hasMatch(digest.substring(7)) ||
          size is! int ||
          size <= 0 ||
          size > 512 * 1024 * 1024) {
        continue;
      }
      final line = RegExp(
        useEnglish
            ? r"^\*\*What's new\*\*[^\S\r\n]*([^\r\n]+)"
            : r'^\*\*本轮更新\*\*[^\S\r\n]*([^\r\n]+)',
        multiLine: true,
      ).firstMatch(item['body']?.toString() ?? '')?[1];
      final summary =
          line == null ||
              line.length > 400 ||
              line.contains(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'))
          ? tr('请在官网查看本次更新内容。')
          : line;
      final signed = RegExp(
        r'^<!-- EasyLink-Ed25519: ([A-Za-z0-9+/]{86}==) -->$',
        multiLine: true,
      ).firstMatch(item['body']?.toString() ?? '');
      newest = AvailableUpdate(
        target,
        version,
        summary,
        Uri.parse(url),
        size,
        digest.substring(7),
        target == UpdateTarget.windows ? signed?.group(1) : null,
      );
    }
    if (newest == null) throw const FormatException('No matching release');
    return newest;
  }
}

HttpClient _client() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 8)
  ..userAgent = 'EasyLink-Updates';

Future<AvailableUpdate> fetchUpdate(UpdateTarget target) async {
  final client = _client();
  Future<AvailableUpdate> read() async {
    final request = await client.getUrl(target.feed);
    request.followRedirects = false;
    final response = await request.close();
    if (response.statusCode != 200) {
      throw const HttpException('Release unavailable');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const FormatException('Feed too large');
      }
      bytes.add(chunk);
    }
    return AvailableUpdate.fromFeed(
      target,
      jsonDecode(utf8.decode(bytes.takeBytes())),
    );
  }

  try {
    return await read().timeout(const Duration(seconds: 15));
  } finally {
    client.close(force: true);
  }
}

class UpdateController extends ChangeNotifier {
  UpdateController(
    this.target, {
    this.fetch = fetchUpdate,
    this.directory = getApplicationSupportDirectory,
  }) {
    ready = _load();
  }
  final UpdateTarget target;
  final Future<AvailableUpdate> Function(UpdateTarget) fetch;
  final Future<Directory> Function() directory;
  late final Future<void> ready;
  bool automatic = false;
  bool busy = false;
  bool saving = false;
  bool loaded = false;
  bool storageError = false;
  String? _skipped;
  AvailableUpdate? available;
  String? status;

  Future<File> _file() async =>
      File(p.join((await directory()).path, 'updates-v1.json'));

  Future<void> _load() async {
    try {
      final prefs = jsonDecode(await (await _file()).readAsString());
      if (prefs is Map &&
          prefs['automatic'] is bool &&
          (prefs['skipped'] == null || prefs['skipped'] is String)) {
        automatic = prefs['automatic'];
        _skipped = prefs['skipped'];
      }
    } catch (_) {
      // First run, missing storage or bad preferences: stay offline.
    }
    loaded = true;
    notifyListeners();
    if (automatic) await check(manual: false);
  }

  Future<void> configure({bool? enable, bool skip = false}) async {
    if (!loaded || saving) return;
    saving = true;
    if (enable != null) automatic = enable;
    if (skip) {
      _skipped = available?.version;
      available = null;
      status = tr('已跳过此版本。手动检查可再次查看。');
    }
    notifyListeners();
    try {
      await (await _file()).writeAsString(
        jsonEncode({'automatic': automatic, 'skipped': _skipped}),
        flush: true,
      );
      storageError = false;
    } catch (_) {
      storageError = true;
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<void> check({bool manual = true}) async {
    if (!loaded || busy) return;
    busy = true;
    status = null;
    notifyListeners();
    try {
      final latest = await fetch(target);
      final newer = compareVersions(latest.version, target.installed) > 0;
      available = newer && (manual || latest.version != _skipped)
          ? latest
          : null;
      if (!newer && manual) status = tr('已是最新版本。');
    } catch (_) {
      if (manual) status = tr('暂时无法从 GitHub 获取更新。可稍后重试，局域网传输不受影响。');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  // Manual checks can show skipped releases without restoring the dot.
  AvailableUpdate? get notification =>
      automatic && available?.version != _skipped ? available : null;
}

bool validDownloadHost(Uri uri) =>
    uri.scheme == 'https' &&
    uri.userInfo.isEmpty &&
    uri.port == 443 &&
    const {
      'github.com',
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
    }.contains(uri.host);

Future<void> writeVerifiedPackage(
  Stream<List<int>> bytes,
  File file,
  AvailableUpdate update,
  ValueChanged<double> progress,
) async {
  var total = 0;
  final sink = await file.open(mode: FileMode.write);
  try {
    await for (final part in bytes) {
      total += part.length;
      if (total > update.size) throw const FormatException('Oversize update');
      await sink.writeFrom(part);
      progress(total / update.size);
    }
  } finally {
    await sink.close();
  }
  if (total != update.size ||
      (await sha256.bind(file.openRead()).single).toString() != update.digest) {
    throw const FormatException('Package integrity mismatch');
  }
}

// The system installer opens the file asynchronously, possibly after returning
// to EasyLink. Retire old private staging directories on subsequent updates.
Future<Directory> stageUpdate(Directory root, {DateTime? now}) async {
  final staging = await Directory(
    p.join(root.path, 'verified-updates'),
  ).create(recursive: true);
  final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 1));
  await for (final entry in staging.list(followLinks: false)) {
    if (entry is! Directory ||
        !p.basename(entry.path).startsWith('el-update-')) {
      continue;
    }
    try {
      if ((await entry.stat()).modified.isBefore(cutoff)) {
        for (final target in [UpdateTarget.android, UpdateTarget.windows]) {
          final installer = File(p.join(entry.path, target.fileName));
          if (await installer.exists()) await installer.delete();
        }
        await entry.delete();
      }
    } on FileSystemException {
      // Still in use.
    }
  }
  return staging.createTemp('el-update-');
}

Future<String> handOffApk(
  File file,
  String version, {
  required bool install,
}) async {
  return await const MethodChannel('easylink/updates').invokeMethod<String>(
        install ? 'verifyAndInstallApk' : 'verifyAndSaveApk',
        {'path': file.path, 'version': version},
      ) ??
      'invalid';
}

class UpdateDownload {
  final _http = _client();
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _http.close(force: true);
  }

  Future<HttpClientResponse> _open(Uri uri) async {
    for (var i = 0; i < 4 && validDownloadHost(uri); i++) {
      final req = await _http.getUrl(uri);
      req.followRedirects = false;
      final response = await req.close().timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) return response;
      final next = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || next == null) break;
      uri = uri.resolve(next);
      await response.listen(null).cancel();
    }
    throw const HttpException('Unexpected download response');
  }

  Future<String> save(
    AvailableUpdate update,
    ValueChanged<double> progress,
    VoidCallback verifying, {
    bool install = false,
  }) async {
    Directory? scratch;
    bool keep = false;
    try {
      if (!update.target.canSave || update.target != UpdateTarget.local) {
        return 'invalid';
      }
      scratch = await stageUpdate(
        Platform.isWindows
            ? await getApplicationSupportDirectory()
            : await getTemporaryDirectory(),
      );
      final file = File(p.join(scratch.path, update.target.fileName));
      final source = await _open(update.uri);
      await writeVerifiedPackage(
        source.timeout(const Duration(seconds: 30)),
        file,
        update,
        progress,
      );
      if (_cancelled) return 'cancelled';
      verifying();
      if (update.target == UpdateTarget.android) {
        final outcome = await handOffApk(
          file,
          update.version,
          install: install,
        );
        keep = outcome == 'launched';
        return outcome;
      }
      // A configured Authenticode pin remains mandatory. Never auto-run
      // a download authenticated only by the release feed's checksum.
      if (compareVersions(update.version, currentVersion) <= 0 ||
          (update.signature != null &&
              !await update.verifyWindowsSignature()) ||
          (_windowsPin.isNotEmpty && !await _trustedInstaller(file)) ||
          (install && !update.canInstall)) {
        return 'signerMismatch';
      }
      // Preserve Windows Attachment Manager / SmartScreen checks.
      await File(
        '${file.path}:Zone.Identifier',
      ).writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n', flush: true);
      if (_cancelled) return 'cancelled';
      if (install) {
        try {
          keep = await launchUrl(
            file.uri,
            mode: LaunchMode.externalApplication,
          );
        } on Exception {
          return 'unavailable';
        }
        return keep ? 'launched' : 'unavailable';
      }
      final location = await getSaveLocation(
        suggestedName: update.target.fileName,
        acceptedTypeGroups: [
          XTypeGroup(label: tr('Windows 安装程序'), extensions: ['exe']),
        ],
      );
      if (location == null) return 'cancelled';
      if (!location.path.toLowerCase().endsWith('.exe')) return 'invalid';
      await file.copy(location.path);
      return update.canInstall ? 'saved' : 'checksumOnly';
    } finally {
      _http.close(force: true);
      try {
        if (!keep) await scratch?.delete(recursive: true);
      } on FileSystemException {
        // OS can reclaim a locked cache entry later.
      }
    }
  }

  // A valid Authenticode chain alone could belong to any publisher.
  Future<bool> _trustedInstaller(File file) async {
    if (!Platform.isWindows || !_hash.hasMatch(_windowsPin)) return false;
    final shell = p.join(
      Platform.environment['SystemRoot']!,
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    final result = await Process.run(
      shell,
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'''
$ErrorActionPreference = 'Stop'
$sig = Get-AuthenticodeSignature -LiteralPath $env:EASYLINK_FILE
if ($sig.Status -ne 'Valid') {exit 1}
$sha = [System.Security.Cryptography.SHA256]::Create()
[BitConverter]::ToString($sha.ComputeHash($sig.SignerCertificate.RawData)).Replace('-','').ToLowerInvariant()
''',
      ],
      environment: {'EASYLINK_FILE': file.path},
    ).timeout(const Duration(seconds: 30));
    return result.exitCode == 0 &&
        result.stdout.toString().trim() == _windowsPin;
  }
}
