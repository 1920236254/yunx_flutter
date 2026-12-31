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
    final host = bindAddress != null ? bindAddress!.address : await _localAddress();
    if (host == null) {
      throw const DownloadException('未连接到局域网，请先连接 Wi-Fi 后再发送到电脑');
    }
    final server = await HttpServer.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      0,
      shared: true,
    );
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
      ({int start, int end})? range;
      try {
        range = _parseRange(request.headers.value(HttpHeaders.rangeHeader), length);
      } on FormatException {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        await request.response.close();
        return;
      }
      // HTTP 头按 Latin-1 编码：filename 放 ASCII 兜底名，中文名放在 filename*。
      final asciiName = fileName
          .replaceAll(RegExp(r'[^\x20-\x7E]'), '_')
          .replaceAll(RegExp(r'["\\\r\n]'), '_');
      final encoded = Uri.encodeComponent(fileName);
      final start = range?.start ?? 0;
      final end = range?.end ?? (length > 0 ? length - 1 : -1);
      final contentLength = range == null ? length : range.end - range.start + 1;
      request.response.statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentTypeHeader,
        lookupMimeType(fileName) ?? 'application/octet-stream',
      );
      request.response.headers.set(
        'content-disposition',
        'attachment; filename="$asciiName"; filename*=UTF-8\'\'$encoded',
      );
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.set(HttpHeaders.contentLengthHeader, contentLength);
      request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (range != null) {
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${range.start}-${range.end}/$length',
        );
      }
      if (request.method == 'GET' && contentLength > 0) {
        if (range == null) {
          await request.response.addStream(file.openRead());
        } else {
          await request.response.addStream(file.openRead(start, end + 1));
        }
      }
      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  /// 解析单个 `Range: bytes=start-end` 请求；返回 null 表示按完整文件响应。
  ///
  /// 多段 Range 按 RFC 允许降级为 200 完整响应；越界或格式错误抛 [FormatException]，
  /// 由调用方返回 416 并附带 `Content-Range: bytes */总长度`。
  static ({int start, int end})? _parseRange(String? header, int total) {
    final raw = header?.trim() ?? '';
    if (raw.isEmpty) return null;
    if (!raw.toLowerCase().startsWith('bytes=')) return null;
    final spec = raw.substring(6).trim();
    if (spec.isEmpty || spec.contains(',')) return null;
    final dash = spec.indexOf('-');
    if (dash < 0) throw const FormatException('invalid range');
    final startRaw = spec.substring(0, dash).trim();
    final endRaw = spec.substring(dash + 1).trim();
    if (total <= 0) throw const FormatException('empty file');
    if (startRaw.isEmpty) {
      final suffix = int.tryParse(endRaw);
      if (suffix == null || suffix <= 0) throw const FormatException('invalid suffix');
      final start = suffix >= total ? 0 : total - suffix;
      return (start: start, end: total - 1);
    }
    final start = int.tryParse(startRaw);
    if (start == null || start < 0 || start >= total) {
      throw const FormatException('range out of bounds');
    }
    final int end;
    if (endRaw.isEmpty) {
      end = total - 1;
    } else {
      final parsed = int.tryParse(endRaw);
      if (parsed == null || parsed < start) throw const FormatException('invalid end');
      end = parsed >= total ? total - 1 : parsed;
    }
    return (start: start, end: end);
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
            name.startsWith('wi-fi') ||
            name.startsWith('wifi');
        final isCellularOrVpn =
            name.startsWith('pdp_ip') ||
            name.startsWith('rmnet') ||
            name.startsWith('ccmni') ||
            name.startsWith('wwan') ||
            name.startsWith('tun') ||
            name.startsWith('utun') ||
            name.startsWith('ipsec');
        if (isCellularOrVpn) continue;
        for (final address in interface.addresses) {
          if (address.isLoopback) continue;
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
