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
import 'package:yunx/data/auth/account_repository.dart';
import 'package:yunx/data/cloud/baidu_drive_provider.dart';
import 'package:yunx/data/cloud/lanzou_drive_provider.dart';
import 'package:yunx/data/cloud/quark_drive_provider.dart';
import 'package:yunx/data/cloud/uc_drive_provider.dart';
import 'package:yunx/data/network/aes_ecb.dart';
import 'package:yunx/data/network/baidu_api.dart';
import 'package:yunx/data/network/c139_api.dart';
import 'package:yunx/data/network/guangya_api.dart';
import 'package:yunx/data/network/ilanzou_api.dart';
import 'package:yunx/data/network/lanzou_api.dart';
import 'package:yunx/data/network/pan115_api.dart';
import 'package:yunx/data/network/pan123_api.dart';
import 'package:yunx/data/network/quark_api.dart';
import 'package:yunx/data/network/quark_constants.dart';
import 'package:yunx/data/network/quark_models.dart';
import 'package:yunx/data/network/uc_api.dart';
import 'package:yunx/data/network/uc_constants.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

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

ResponseBody _json(
  Object payload, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  jsonEncode(payload),
  statusCode,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
    ...?headers,
  },
);

ResponseBody _text(
  String body, {
  int statusCode = 200,
  String contentType = 'text/html',
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  body,
  statusCode,
  headers: {
    Headers.contentTypeHeader: [contentType],
    ...?headers,
  },
);

Dio _dioWith(_Adapter adapter) {
  final dio = Dio(BaseOptions(responseType: ResponseType.plain, validateStatus: (_) => true));
  dio.httpClientAdapter = adapter;
  return dio;
}

Map<String, dynamic> _body(RequestOptions options) {
  final data = options.data;
  if (data is Map<String, dynamic>) return data;
  if (data is Map) return Map<String, dynamic>.from(data);
  if (data is String && data.trimLeft().startsWith('{')) {
    final decoded = jsonDecode(data);
    if (decoded is Map<String, dynamic>) return decoded;
  }
  return const {};
}

Account _account(String platform, Map<String, String> credential) => Account(
  id: '$platform:1',
  platform: platform,
  nickname: platform,
  remark: '',
  isPrimary: true,
  kind: CredentialKind.cookie,
  credential: credential,
  status: AccountStatus.active,
  updatedAt: DateTime(2026),
);

const _file = ShareFile(
  fid: 'f1',
  name: '视频.mp4',
  size: 2048,
  isDir: false,
  fidToken: 'ft1',
  updatedAt: '',
);

const _session = ShareSession(shareId: 'share1', stoken: 'ST-1', title: '分享');

void main() {
  test('夸克：免转存取链请求头 + 失败后回退转存', () async {
    var noSaveCalls = 0;
    final adapter = _Adapter((options) {
      final path = options.uri.path;
      if (path == '/1/clouddrive/config') {
        return _json({'status': 200, 'data': <String, dynamic>{}});
      }
      if (path == '/1/clouddrive/file/sort') {
        return _json({
          'status': 200,
          'data': {
            'list': [
              {
                'fid': 'tmp',
                'file_name': QuarkConstants.tempDirName,
                'dir': true,
              },
            ],
          },
        });
      }
      if (path == '/1/clouddrive/file') {
        expect(_body(options)['file_name'], startsWith('tr_'));
        return _json({
          'status': 200,
          'data': {'fid': 'sub'},
        });
      }
      if (path == '/1/clouddrive/share/sharepage/save') {
        expect(options.headers['Cookie'], '__pus=a; __puus=b');
        return _json({
          'status': 200,
          'data': {'task_id': 'task1'},
        });
      }
      if (path == '/1/clouddrive/task') {
        return _json({
          'status': 200,
          'data': {
            'finished_at': 1,
            'save_as': {
              'save_as_top_fids': ['saved'],
            },
          },
        });
      }
      if (path == '/1/clouddrive/file/download') {
        final body = _body(options);
        if (body['pwd_id'] != null) {
          noSaveCalls++;
          expect(options.headers['Cookie'], '__pus=a; __puus=b');
          expect(options.headers['User-Agent'], QuarkConstants.apiUserAgent);
          expect(options.headers['Content-Type'], 'application/json');
          return _json({
            'status': 400,
            'code': 23018,
            'message': 'guest limit',
          });
        }
        expect(body['fids'], ['saved']);
        return _json({
          'status': 200,
          'data': [
            {
              'fid': 'saved',
              'file_name': '视频.mp4',
              'download_url': 'https://cdn.example.com/quark-fallback',
              'size': 2048,
            },
          ],
        });
      }
      return _json({'status': 404}, statusCode: 404);
    });
    final provider = QuarkDriveProvider(api: QuarkApi(dio: _dioWith(adapter)));

    final link = await provider.getShareDownloadLink(
      session: _session,
      file: _file,
      account: _account('quark', const {'cookie': '__pus=a; __puus=b'}),
    );
    expect(noSaveCalls, 1);
    expect(link.url, 'https://cdn.example.com/quark-fallback');
    expect(link.cleanupDirFid, 'sub');
  });

  test('UC：登录态视频预览失败后回退普通取链，并携带登录头', () async {
    var previewCalls = 0;
    var downloadCalls = 0;
    final adapter = _Adapter((options) {
      final path = options.uri.path;
      if (path.endsWith('/video_preview')) {
        previewCalls++;
        return _text('<html>error</html>', statusCode: 500, contentType: 'text/html');
      }
      if (path.endsWith('/file/download')) {
        downloadCalls++;
        expect(options.headers['Cookie'], '__pus=user');
        expect(options.headers['User-Agent'], UCConstants.userAgent);
        expect(options.headers['Content-Type'], 'application/json');
        expect(_body(options)['pwd_id'], 'share1');
        return _json({
          'status': 200,
          'data': [
            {
              'fid': 'f1',
              'file_name': '视频.mp4',
              'download_url': 'https://cdn.example.com/uc-fallback',
              'size': 2048,
            },
          ],
        });
      }
      return _json({'status': 404}, statusCode: 404);
    });
    final provider = UCDriveProvider(api: UCApi(dio: _dioWith(adapter)));
    addTearDown(provider.dispose);

    final link = await provider.getShareDownloadLink(
      session: _session,
      file: _file,
      account: _account('uc', const {'cookie': '__pus=user'}),
    );
    expect(previewCalls, 1);
    expect(downloadCalls, 1);
    expect(link.url, 'https://cdn.example.com/uc-fallback');
  });

  test('百度：临时目录创建失败回退根目录，清理失败不阻断取链', () async {
    var locateCalls = 0;
    final adapter = _Adapter((options) {
      final path = options.uri.path;
      if (path == '/api/gettemplatevariable') {
        return _json({
          'errno': 0,
          'result': {'bdstoken': 'BT'},
        });
      }
      if (path == '/rest/2.0/xpan/share') {
        return _json({
          'errno': 0,
          'share_id': '123',
          'uk': '456',
          'list': [
            {
              'isdir': '0',
              'fs_id': '789',
              'path': '/视频.mp4',
              'server_filename': '视频.mp4',
              'size': 2048,
            },
          ],
        });
      }
      if (path == '/api/list') {
        return _json({'errno': 0, 'list': []});
      }
      if (path == '/api/create') {
        return _json({'errno': 1});
      }
      if (path == '/share/transfer') {
        expect(_formValue(options, 'path'), '/');
        return _json({
          'errno': 0,
          'extra': {
            'list': [
              {'to_fs_id': '900', 'to': '/视频.mp4'},
            ],
          },
        });
      }
      if (path == '/rest/2.0/pcs/file') {
        locateCalls++;
        expect(options.headers['User-Agent'], BaiduApi.uaNetdisk);
        expect(options.headers['Cookie'], 'BDUSS=bdu');
        expect(options.headers['Content-Type'], 'application/x-www-form-urlencoded');
        return _json({
          'errno': 0,
          'urls': [
            {
              'url': 'https://appall02.baidupcs.com/video',
              'encrypt': 0,
            },
          ],
        });
      }
      if (path == '/api/filemanager') {
        return _json({'errno': -9});
      }
      return _json({'errno': 1});
    });
    final provider = BaiduDriveProvider(api: BaiduApi(dio: _dioWith(adapter)));
    final account = _account('baidu', const {'cookie': 'BDUSS=bdu'});

    final session = await provider.createShareSession(shareId: 's1');
    final files = await provider.listShareFiles(session: session, dirFid: '/');
    final link = await provider.getShareDownloadLink(
      session: session,
      file: files.single,
      account: account,
    );
    expect(locateCalls, 1);
    expect(link.url, 'https://appall02.baidupcs.com/video');
  });

  test('139：取链加密请求头 + 失败后重试成功', () async {
    var calls = 0;
    final adapter = _Adapter((options) {
      calls++;
      expect(options.uri.path, endsWith('/dlFromOutLinkV3'));
      expect(options.headers['Authorization'], 'Basic abc');
      expect(options.headers['mcloud-sign'], isNotEmpty);
      expect(options.headers['User-Agent'], C139Api.mobileUa);
      expect(options.headers['Origin'], 'https://yun.139.com');
      expect(options.headers['Referer'], 'https://yun.139.com/');
      expect(options.headers['Content-Type'], 'application/json;charset=UTF-8');
      final payload = calls == 1
          ? {'success': false, 'resultCode': '1', 'desc': '服务繁忙'}
          : {
              'success': true,
              'resultCode': '0',
              'data': {
                'redrUrl': 'https://cdn.example.com/139-retry',
                'fileName': '视频.mp4',
                'coSize': 2048,
              },
            };
      return _text(
        AesEcb.encryptCbcBase64(jsonEncode(payload), C139Api.shareAesKey),
        contentType: 'application/json',
      );
    });
    final api = C139Api(dio: _dioWith(adapter));

    await expectLater(
      api.getShareDownloadLink(
        coId: 'f1',
        linkId: 'share1',
        account: '13800138000',
        authorization: 'Basic abc',
      ),
      throwsA(isA<C139Exception>()),
    );
    final link = await api.getShareDownloadLink(
      coId: 'f1',
      linkId: 'share1',
      account: '13800138000',
      authorization: 'Basic abc',
    );
    expect(calls, 2);
    expect(link.url, 'https://cdn.example.com/139-retry');
  });

  test('123：取链签名头 + 探测到 redirect_url 后跟随到最终 CDN', () async {
    final target = base64.encode(utf8.encode('https://download.cjjd19.com/redirect'));
    final adapter = _Adapter((options) {
      if (options.uri.path == '/b/api/share/download/info') {
        expect(options.headers['platform'], 'android');
        expect(options.headers['app-version'], '39');
        expect(options.headers['authorization'], 'Bearer AT');
        expect(options.headers['auth-key'], isNotEmpty);
        expect(options.headers['auth-value'], isNotEmpty);
        expect(options.headers['User-Agent'], Pan123Api.webUserAgent);
        expect(options.headers['Content-Type'], 'application/json;charset=UTF-8');
        return _json({
          'code': 0,
          'data': {'DownloadURL': target},
        });
      }
      if (options.uri.toString() == 'https://download.cjjd19.com/redirect') {
        expect(options.headers['Referer'], Pan123Api.downloadReferer);
        expect(options.headers['User-Agent'], Pan123Api.dartUserAgent);
        return _text(
          jsonEncode({
            'data': {'redirect_url': 'https://cdn.example.com/123-final'},
          }),
          contentType: 'application/json',
        );
      }
      if (options.uri.toString() == 'https://cdn.example.com/123-final') {
        return _text('x', contentType: 'application/octet-stream');
      }
      return _text('{}', contentType: 'application/json');
    });
    final api = Pan123Api(dio: _dioWith(adapter));

    final link = await api.getShareDownloadLink(
      shareKey: 'share1',
      file: const ShareFile(
        fid: '2',
        name: '视频.mp4',
        size: 2048,
        isDir: false,
        fidToken: 'k|etag|n',
        updatedAt: '',
      ),
      token: 'AT',
    );
    expect(link.url, 'https://cdn.example.com/123-final');
  });

  test('115：分享直链携带电脑端 UA/Cookie，失败后可重试成功', () async {
    var calls = 0;
    final adapter = _Adapter((options) {
      calls++;
      expect(options.uri.path, '/share/downurl');
      expect(options.headers['User-Agent'], Pan115Api.clientUa);
      expect(options.headers['Cookie'], 'UID=123');
      if (calls == 1) return _json({'state': false, 'errno': 50029, 'error': 'busy'});
      return _json({
        'state': true,
        'data': {
          'file_url_302': 'https://cdn.example.com/115-retry',
          'fn': '视频.mp4',
          'fs': '2048',
        },
      });
    });
    final api = Pan115Api(dio: _dioWith(adapter));

    await expectLater(
      api.getShareDownloadLink(
        shareCode: 'swabc',
        receiveCode: '',
        userId: '9988',
        file: _file,
        cookie: 'UID=123',
      ),
      throwsA(isA<Pan115Exception>()),
    );
    final link = await api.getShareDownloadLink(
      shareCode: 'swabc',
      receiveCode: '',
      userId: '9988',
      file: _file,
      cookie: 'UID=123',
    );
    expect(calls, 2);
    expect(link.url, 'https://cdn.example.com/115-retry');
  });

  test('光鸭：取链网页头 + 207 受限失败后重试成功', () async {
    var calls = 0;
    final adapter = _Adapter((options) {
      calls++;
      expect(options.headers['User-Agent'], GuangYaApi.webUserAgent);
      expect(options.headers['Origin'], GuangYaApi.webSite);
      expect(options.headers['Referer'], '${GuangYaApi.webSite}/');
      expect(options.headers['Content-Type'], 'application/json');
      if (calls == 1) return _json({'code': '207'});
      return _json({
        'code': 0,
        'data': {'signedURL': 'https://cdn.example.com/guangya-retry'},
      });
    });
    final api = GuangYaApi(dio: _dioWith(adapter));

    await expectLater(
      api.getShareDownloadUrl(file: _file, accessToken: 'SHARE'),
      throwsA(isA<GuangYaShareRestrictedException>()),
    );
    final link = await api.getShareDownloadUrl(file: _file, accessToken: 'SHARE');
    expect(calls, 2);
    expect(link.url, 'https://cdn.example.com/guangya-retry');
  });

  test('蓝奏：域名解析失败切换备用域名，取链 ajax 携带网页头', () async {
    const html = '''
<html><head><title>测试文件 - 蓝奏云</title></head><body>
<a href="/ajaxm.php?file=123">下载</a>
<script>
var filename = '测试文件';
var sign = 'SIGN';
var ajaxdata = 'AJAX';
data : {action:'downprocess',sign:'SIGN',signs:'AJAX',websignkey:'KEY',websign:'WEB'};
</script>
文件大小：1.5 M
</body></html>
''';
    final hosts = <String>[];
    final adapter = _Adapter((options) {
      hosts.add(options.uri.host);
      if (options.method == 'GET' && options.uri.host == 'www.lanzoui.com') {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          message: 'dns fail',
        );
      }
      if (options.method == 'GET') return _text(html);
      if (options.method == 'POST') {
        expect(options.uri.path, '/ajaxm.php');
        expect(options.headers['User-Agent'], LanzouApi.webUa);
        expect(options.headers['Origin'], 'https://www.lanzoux.com');
        expect(options.headers['Referer'], startsWith('https://www.lanzoux.com/'));
        final data = options.data is Map ? options.data as Map : const {};
        expect(data['action'], 'downprocess');
        expect(data['sign'], 'SIGN');
        return _json({'zt': 1, 'dom': 'https://cdn.example.com', 'url': 'abc123'});
      }
      if (options.method == 'HEAD') {
        expect(options.headers['User-Agent'], LanzouApi.webUa);
        return ResponseBody.fromString(
          '',
          200,
          headers: {
            Headers.contentLengthHeader: ['1024'],
            Headers.contentTypeHeader: ['application/octet-stream'],
          },
        );
      }
      return _json({'zt': 0});
    });
    final api = LanzouApi(dio: _dioWith(adapter));
    final provider = LanzouDriveProvider(api: api);

    final session = await provider.createShareSession(shareId: 'abc');
    expect(session.title, '测试文件');
    expect(hosts.take(2), ['www.lanzoui.com', 'www.lanzoux.com']);
    final files = await provider.listShareFiles(session: session, dirFid: '0');
    final link = await provider.getShareDownloadLink(
      session: session,
      file: files.single,
    );
    expect(link.url, 'https://cdn.example.com/file/abc123');
    expect(link.size, 1024);
  });

  test('蓝奏优享：302 跳转携带网页头 + 分享列表失败后重试成功', () async {
    var listCalls = 0;
    final adapter = _Adapter((options) {
      if (options.uri.path == '/unproved/share/list') {
        listCalls++;
        expect(options.headers['User-Agent'], ILanzouApi.webUa);
        expect(options.headers['Origin'], ILanzouApi.webSite);
        expect(options.headers['Referer'], '${ILanzouApi.webSite}/');
        if (listCalls == 1) {
          return _text('<html>verify</html>', statusCode: 409, contentType: 'text/html');
        }
        return _json({
          'code': 200,
          'list': [
            {
              'fileType': 1,
              'fileId': 789,
              'fileName': '视频.mp4',
              'fileSize': 2,
            },
          ],
          'totalPage': 1,
        });
      }
      if (options.uri.path == '/unproved/file/redirect') {
        expect(options.headers['User-Agent'], ILanzouApi.webUa);
        expect(options.headers['Origin'], ILanzouApi.webSite);
        expect(options.headers['Referer'], '${ILanzouApi.webSite}/');
        expect(options.uri.queryParameters['shareId'], 'share1');
        return _text(
          '',
          statusCode: 302,
          headers: {
            'location': ['/cdn/file.zip'],
          },
        );
      }
      return _json({'code': 404});
    });
    final api = ILanzouApi(dio: _dioWith(adapter));

    await expectLater(
      api.shareList(
        shareId: 'share1',
        folderId: '',
        uuid: 'uuid-12345678',
      ),
      throwsA(isA<ILanzouException>()),
    );
    final files = await api.shareList(
      shareId: 'share1',
      folderId: '',
      uuid: 'uuid-12345678',
    );
    expect(listCalls, 2);
    expect(files.single.name, '视频.mp4');

    final link = await api.shareDownload(
      shareId: 'share1',
      fileId: '789',
      userId: '',
      uuid: 'uuid-12345678',
    );
    expect(link.url, 'https://apix.ilanzou.com/cdn/file.zip');
  });
}

String _formValue(RequestOptions options, String key) {
  final data = '${options.data ?? ''}';
  return Uri.splitQueryString(data)[key] ?? '';
}
