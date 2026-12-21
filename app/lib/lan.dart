import 'dart:io';

/// Direct IPv4 connections only. Reject ambiguous textual forms, possible
/// broadcast/network addresses and non-LAN ranges before starting a native job.
bool isLanAddress(String host) {
  final ip = InternetAddress.tryParse(host);
  if (ip == null ||
      ip.type != InternetAddressType.IPv4 ||
      ip.rawAddress.join('.') != host) {
    return false;
  }
  final b = ip.rawAddress;
  if (b[3] == 0 || b[3] == 255) return false;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168);
}
