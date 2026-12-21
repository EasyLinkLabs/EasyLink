import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

enum CableStage { downloading, verifying, installing }

enum CableResult {
  closed,
  cancelled,
  networkError,
  invalidPackage,
  untrusted,
  launchFailed,
  unsupported,
}

// Verified against https://vb-audio.com/Cable/ and the Windows x64 INF
// (3.5.2.0). Never follow a redirect or guess a newer package name.
const _url =
    'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip';
const _size = 1324680;
const _zipSha256 =
    'bc44e8974191a5a2427d6c979e2dab08dbb09925f3f435dfa2f0ba3e45b6eb90';
const _publisher =
    '6c37d5dda6b7e880b38339e233689c302e7d26ccfdac019b3c3f4bd16330a794';

/// Single-use, only after explicit confirmation in the meeting device UI.
/// The vendor installer remains interactive. Closing it never proves success.
class WindowsCableSetup {
  bool _cancelled = false;
  bool _started = false;
  HttpClient? _http;
  Process? _verification;

  void cancel() {
    _cancelled = true;
    _http?.close(force: true);
    _verification?.kill();
  }

  Future<CableResult> run(ValueChanged<CableStage> onStage) =>
      _run(onStage, launch: true);

  Future<CableResult> _run(
    ValueChanged<CableStage> onStage, {
    required bool launch,
  }) async {
    if (_cancelled || _started) return CableResult.cancelled;
    _started = true;
    if (!Platform.isWindows ||
        Platform.environment['PROCESSOR_ARCHITECTURE']?.toLowerCase() !=
            'amd64') {
      return CableResult.unsupported;
    }
    late final Uint8List bytes;
    final http = _http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..autoUncompress = false;
    try {
      onStage(CableStage.downloading);
      bytes = await _download(http).timeout(const Duration(seconds: 45));
    } on FormatException {
      return _cancelled ? CableResult.cancelled : CableResult.invalidPackage;
    } catch (_) {
      return _cancelled ? CableResult.cancelled : CableResult.networkError;
    } finally {
      http.close(force: true);
      _http = null;
    }
    if (_cancelled) return CableResult.cancelled;
    onStage(CableStage.verifying);
    if (!isVendorCablePackage(bytes)) return CableResult.invalidPackage;

    Directory? work;
    try {
      work = await Directory.systemTemp.createTemp('EasyLink-Cable-');
      if (_cancelled) return CableResult.cancelled;
      return await _verifyAndOpen(work, bytes, onStage, launch: launch);
    } catch (_) {
      return _cancelled ? CableResult.cancelled : CableResult.launchFailed;
    } finally {
      try {
        await work?.delete(recursive: true);
      } on FileSystemException {
        // Leave locked vendor files to Windows temp cleanup.
      }
    }
  }

  Future<Uint8List> _download(HttpClient http) async {
    final request = await http.getUrl(Uri.parse(_url));
    request.followRedirects = false;
    final response = await request.close();
    if (response.statusCode != 200) {
      throw const HttpException('Package unavailable');
    }
    if (response.contentLength != -1 && response.contentLength != _size) {
      throw const FormatException();
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (data.length + chunk.length > _size) throw const FormatException();
      data.add(chunk);
    }
    return data.takeBytes();
  }

  Future<CableResult> _verifyAndOpen(
    Directory work,
    Uint8List bytes,
    ValueChanged<CableStage> onStage, {
    required bool launch,
  }) async {
    // Do not stream the ZIP over the Windows console pipe. Only the final
    // four-byte consent message uses stdin, immediately followed by EOF.
    final archive = File(p.join(work.path, 'vendor.zip'));
    await archive.create(exclusive: true);
    await archive.writeAsBytes(bytes, flush: true);
    if (_cancelled) return CableResult.cancelled;
    final shell = p.join(
      Platform.environment['SystemRoot']!,
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    final process = await Process.start(
      shell,
      [
        '-NoProfile',
        '-NonInteractive',
        '-OutputFormat',
        'Text',
        '-EncodedCommand',
        // Windows PowerShell takes a UTF-16LE script in this mode. Keep the
        // executable command separate from the binary input pipe.
        base64Encode(
          cableCommand(
            launch: launch,
          ).codeUnits.expand((unit) => [unit & 255, unit >> 8]).toList(),
        ),
      ],
      workingDirectory: p.dirname(shell),
      environment: {
        'EASYLINK_CABLE_DIR': work.path,
        'EASYLINK_CABLE_ZIP': _zipSha256,
        'EASYLINK_CABLE_CERT': _publisher,
      },
    );
    // No paths, shell errors or local account details in logs or UI messages.
    unawaited(process.stderr.drain<void>().catchError((Object _) {}));
    unawaited(process.stdin.done.catchError((Object _) {}));
    final ready = Completer<void>();
    var approved = false;
    final listener = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (!launch &&
                const {
                  'START',
                  'RECEIVED',
                  'EXTRACTED',
                  'VERIFIED',
                }.contains(line)) {
              debugPrint('Vendor check: $line');
            }
            if (line == 'VERIFIED' && !ready.isCompleted) ready.complete();
          },
          onError: (Object _) {},
          onDone: () {
            if (!ready.isCompleted) {
              ready.completeError(const FormatException());
            }
          },
        );
    try {
      if (_cancelled) return CableResult.cancelled;
      _verification = process;
      await ready.future.timeout(const Duration(seconds: 75));
      if (_cancelled) return CableResult.cancelled;
      if (launch) {
        _verification = null;
        onStage(CableStage.installing);
        if (_cancelled) return CableResult.cancelled;
        // A cancelled verification, closed client, or closed stdin cannot
        // authorize elevation. Only the verified vendor EXE ever requests it.
        process.stdin.add(ascii.encode('OPEN'));
        approved = true;
      } else {
        process.stdin.add(ascii.encode('TEST'));
      }
      unawaited(process.stdin.close().catchError((Object _) {}));
      final code = launch
          ? await process.exitCode
          : await process.exitCode.timeout(const Duration(seconds: 10));
      if (code == 1223) return CableResult.cancelled;
      return code == 0 ? CableResult.closed : CableResult.launchFailed;
    } on FormatException {
      return _cancelled ? CableResult.cancelled : CableResult.untrusted;
    } finally {
      _verification = null;
      if (!approved) process.kill();
      await listener.cancel();
      unawaited(process.stdin.close().catchError((Object _) {}));
    }
  }
}

@visibleForTesting
bool isVendorCablePackage(Uint8List bytes) =>
    bytes.length == _size && sha256.convert(bytes).toString() == _zipSha256;

/// The CI dry check cannot pass an approval or ask for elevation.
@visibleForTesting
Future<CableResult> verifyVendorCableDownload() =>
    WindowsCableSetup()._run((_) {}, launch: false);

// Static command. Recheck the staged file under an exclusive read handle,
// then extract only from the verified bytes in memory, never from the path.
// Keep read handles open for all files, including INF/CAT/SYS dependencies,
// across signature verification, UAC, and the lifetime of the installer.
@visibleForTesting
String cableCommand({required bool launch}) =>
    _verify + (launch ? _open : _dry) + _finish;

const _verify = r'''
$ErrorActionPreference = 'Stop'
function Report([string] $name) {
    [Console]::WriteLine($name)
    [Console]::Out.Flush()
}
Report 'START'
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
Add-Type -AssemblyName System.IO.Compression
$root = [IO.DirectoryInfo]::new($env:EASYLINK_CABLE_DIR)
if ($root.FullName -notmatch '^[a-zA-Z]:\\' -or
    $root.Attributes -band [IO.FileAttributes]::ReparsePoint -or
    $root.GetFileSystemInfos().Count -ne 1) {exit 2}
$sha = [Security.Cryptography.SHA256]::Create()
function Hash($value) {
    return [BitConverter]::ToString($sha.ComputeHash($value)).Replace('-','')
}
$archive = [IO.Path]::Combine($root.FullName, 'vendor.zip')
if ([IO.File]::GetAttributes($archive) -band [IO.FileAttributes]::ReparsePoint) {exit 2}
$stream = [IO.File]::Open($archive, 'Open', 'Read', 'None')
try {
    if ($stream.Length -ne 1324680) {exit 2}
    $bytes = [IO.BinaryReader]::new($stream).ReadBytes(1324680)
} finally { $stream.Dispose() }
if ($bytes.Length -ne 1324680 -or (Hash $bytes) -ne $env:EASYLINK_CABLE_ZIP) {exit 2}
[IO.File]::Delete($archive)
if ($root.GetFileSystemInfos().Count -ne 0) {exit 2}
Report 'RECEIVED'
$zip = [IO.Compression.ZipArchive]::new([IO.MemoryStream]::new($bytes))
$locks = @()
try {
    if ($zip.Entries.Count -ne 31) {exit 2}
    $total = 0
    foreach ($entry in $zip.Entries) {
        $total += $entry.Length
        if ($total -gt 3475230 -or
            $entry.FullName -cnotmatch '^(?:[vV][bB][a-zA-Z0-9_]+\.(?:exe|inf|cat|sys)|pin_(?:in|out)\.ico|readme\.txt)$' -or
            (($entry.ExternalAttributes -shr 16) -band 61440) -eq 40960 -or
            ($entry.ExternalAttributes -band [IO.FileAttributes]::ReparsePoint)) {exit 2}
        $file = [IO.Path]::Combine($root.FullName, $entry.FullName)
        $dst = [IO.File]::Open($file, 'CreateNew', 'Write', 'None')
        try {
            $src = $entry.Open()
            try { $src.CopyTo($dst) } finally { $src.Dispose() }
        } finally { $dst.Dispose() }
        if ($entry.FullName -ceq 'VBCABLE_Setup_x64.exe') {
            $exe = $file
            Set-Content -LiteralPath $exe -Stream Zone.Identifier -Encoding Ascii -Value @('[ZoneTransfer]', 'ZoneId=3')
        }
        if ([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint) {exit 2}
        $lock = [IO.File]::Open($file, 'Open', 'Read', 'Read')
        $locks += $lock
        $src = $entry.Open()
        try { if ((Hash $src) -ne (Hash $lock)) {exit 2} } finally { $src.Dispose() }
    }
    Report 'EXTRACTED'
    $sig = Get-AuthenticodeSignature -LiteralPath $exe
    if ($sig.Status -ne 'Valid' -or
        (Hash $sig.SignerCertificate.RawData) -ne $env:EASYLINK_CABLE_CERT) {exit 2}
    Report 'VERIFIED'
    $reader = [IO.BinaryReader]::new([Console]::OpenStandardInput())
    $reply = [Text.Encoding]::ASCII.GetString($reader.ReadBytes(4))
''';

const _dry = r'''
    if ($reply -cne 'TEST') {exit 2}
''';

const _open = r'''
    if ($reply -cne 'OPEN') {exit 2}
    if ($root.GetFileSystemInfos().Count -ne $locks.Count) {exit 2}
    try {
        Start-Process -FilePath $exe -WorkingDirectory $root.FullName -Verb RunAs -Wait
    } catch {
        $e = $_.Exception
        while ($null -ne $e) {
            if ($e.NativeErrorCode -eq 1223) {exit 1223}
            $e = $e.InnerException
        }
        exit 3
    }
''';

const _finish = r'''
} finally {
    foreach ($lock in $locks) { $lock.Dispose() }
    $zip.Dispose()
    $sha.Dispose()
}
exit 0
''';
