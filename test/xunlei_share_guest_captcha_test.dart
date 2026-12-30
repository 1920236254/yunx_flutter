/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yunx/data/network/xunlei_api.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object payload) => ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

Dio _dioWith(_FakeAdapter adapter) {
  final dio = Dio(
    BaseOptions(
      responseType: ResponseType.plain,
      validateStatus: (_) => true,
    ),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

void main() {
  test('匿名分享缺少验证码盾时自动重签，并带 X-Client-Id 重试', () async {
    var shareCalls = 0;
    final adapter = _FakeAdapter((options) {
      if (options.uri.path == '/drive/v1/share') {
        shareCalls++;
        // 验证码盾令牌按 client_id 绑定，缺这个头重试也会被判 captcha_invalid
        expect(options.headers['X-Client-Id'], XunleiApi.appClientId);
        if (shareCalls == 1) {
          expect(options.headers['X-Captcha-Token'], isNull);
          return _json({
            'error': 'captcha_invalid',
            'error_description': '验证码无效',
          });
        }
        expect(options.headers['X-Captcha-Token'], 'GUEST');
        return _json({
          'title': '迅雷分享',
          'share_status': 'PASS_CODE_OK',
          'pass_code_token': 'PCT',
          'next_page_token': '',
          'files': <Object>[],
        });
      }
      if (options.uri.path == '/v1/shield/captcha/init') {
        return _json({'captcha_token': 'GUEST'});
      }
      return _json({'error': 'unexpected'});
    });
    final api = XunleiApi(dio: _dioWith(adapter));

    final result = await api.getShare(
      shareId: 'share1',
      passCode: 'a1B2',
      accessToken: '',
      deviceId: 'DEV',
      captchaToken: '',
    );
    expect(result.title, '迅雷分享');
    expect(shareCalls, 2);
  });
}
