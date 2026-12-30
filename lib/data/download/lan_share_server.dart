/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:async';
import 'dart:io';

import 'package:mime/mime.dart';

import 'download_models.dart';

/// 临时局域网文件服务：把已下载文件通过 HTTP 发给同一 Wi-Fi 下的电脑浏览器。
class LanShareServer {
  LanShareServer({this.bindAddress});

  static final LanShareServer instance = LanShareServer();

  final InternetAddress? bindAddress;
  HttpServer? _server;
  File? _file;
  String? _fileName;
  String? _url;

  bool get isRunning => _server != null;
  String? get url => _url;
  String? get fileName => _fileName;

  Future<String> start({required String path, required String fileName}) async {
    await stop();
    final file = File(path);
    if (!await file.exists()) {
      throw const DownloadException('文件不存在');
    }
    final server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      0,
      shared: true,
    );
    final host = bindAddress != null
        ? server.address.address
        : (await _localAddress() ?? '127.0.0.1');
    final safeName = fileName.trim().isEmpty
        ? file.uri.pathSegments.last
        : fileName.trim();
    final url = 'http://$host:${server.port}/${Uri.encodeComponent(safeName)}';
    _server = server;
    _file = file;
    _fileName = safeName;
    _url = url;
    unawaited(_serve(server));
    return url;
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _file = null;
    _fileName = null;
    _url = null;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }
  }

  Future<void> _serve(HttpServer server) async {
    try {
      await for (final request in server) {
        unawaited(_handle(request));
      }
    } catch (_) {
      // 服务关闭时 addStream/监听循环可能抛出，忽略即可。
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final file = _file;
    final fileName = _fileName;
    if (file == null || fileName == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    if (request.uri.path == '/favicon.ico') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await request.response.close();
      return;
    }
    try {
      final length = await file.length();
      // HTTP 头按 Latin-1 编码：filename 放 ASCII 兜底名，中文名放在 filename*。
      final asciiName = fileName
          .replaceAll(RegExp(r'[^\x20-\x7E]'), '_')
          .replaceAll(RegExp(r'["\\\r\n]'), '_');
      final encoded = Uri.encodeComponent(fileName);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.set(
        HttpHeaders.contentTypeHeader,
        lookupMimeType(fileName) ?? 'application/octet-stream',
      );
      request.response.headers.set(
        'content-disposition',
        'attachment; filename="$asciiName"; filename*=UTF-8\'\'$encoded',
      );
      request.response.headers.set(HttpHeaders.contentLengthHeader, length);
      request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (request.method == 'GET') {
        await request.response.addStream(file.openRead());
      }
      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<String?> _localAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final preferred = <InternetAddress>[];
      final others = <InternetAddress>[];
      for (final interface in interfaces) {
        final name = interface.name.toLowerCase();
        final isWifi =
            name == 'en0' ||
            name == 'en1' ||
            name.startsWith('wlan') ||
            name.startsWith('wi-fi');
        for (final address in interface.addresses) {
          (isWifi ? preferred : others).add(address);
        }
      }
      for (final address in [...preferred, ...others]) {
        if (_isPrivateIpv4(address.address)) return address.address;
      }
      if (preferred.isNotEmpty) return preferred.first.address;
      if (others.isNotEmpty) return others.first.address;
    } catch (_) {}
    return null;
  }

  static bool _isPrivateIpv4(String raw) {
    final parts = raw.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((e) => e == null)) return false;
    final a = parts[0]!;
    final b = parts[1]!;
    return a == 10 ||
        (a == 192 && b == 168) ||
        (a == 172 && b >= 16 && b <= 31);
  }
}
