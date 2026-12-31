/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:yunx/data/auth/account_repository.dart';
import 'package:yunx/data/download/download_headers.dart';
import 'package:yunx/data/network/baidu_api.dart';
import 'package:yunx/data/network/c139_api.dart';
import 'package:yunx/data/network/guangya_api.dart';
import 'package:yunx/data/network/ilanzou_api.dart';
import 'package:yunx/data/network/lanzou_api.dart';
import 'package:yunx/data/network/pan115_api.dart';
import 'package:yunx/data/network/pan123_api.dart';
import 'package:yunx/data/network/quark_constants.dart';
import 'package:yunx/data/network/quark_models.dart';
import 'package:yunx/data/network/share_platform.dart';
import 'package:yunx/data/network/uc_constants.dart';
import 'package:yunx/data/network/xunlei_api.dart';

Account _account(String cookie) {
  return Account(
    id: 'account',
    platform: 'uc',
    nickname: '测试',
    remark: '',
    isPrimary: true,
    kind: CredentialKind.cookie,
    credential: {'cookie': cookie},
    status: AccountStatus.active,
    updatedAt: DateTime(2026),
  );
}

DownloadLink _link(String cookie) {
  return DownloadLink(
    fid: 'fid',
    fileName: 'video.mp4',
    url: 'https://cdn.example.com/video.mp4',
    size: 1,
    cookie: cookie,
  );
}

void main() {
  test('UC 游客预览头与下载头一致', () {
    final link = _link('guest-cookie');
    final headers = buildDownloadHeaders(
      platform: SharePlatform.uc,
      link: link,
    );
    expect(headers['Cookie'], 'guest-cookie');
    expect(headers['User-Agent'], UCConstants.guestUa);
    expect(headers['Referer'], UCConstants.downloadReferer);
    expect(headers['Origin'], UCConstants.webOrigin);
    expect(headers['Sec-Ch-Ua'], UCConstants.guestSecChUa);
  });

  test('UC 登录态优先使用账号 Cookie', () {
    final headers = buildDownloadHeaders(
      platform: SharePlatform.uc,
      account: _account('user-cookie'),
      link: _link('guest-cookie'),
    );
    expect(headers['Cookie'], 'user-cookie');
    expect(headers['User-Agent'], UCConstants.userAgent);
    expect(headers.containsKey('Sec-Ch-Ua'), isFalse);
  });

  test('夸克登录与蓝奏静态头', () {
    final quark = buildDownloadHeaders(
      platform: SharePlatform.quark,
      account: _account('quark-cookie'),
      link: _link(''),
    );
    expect(quark['Cookie'], 'quark-cookie');
    expect(quark['User-Agent'], QuarkConstants.apiUserAgent);
    expect(quark['Referer'], 'https://pan.quark.cn/');

    final lanzou = buildDownloadHeaders(
      platform: SharePlatform.lanzou,
      link: _link(''),
    );
    expect(lanzou['User-Agent'], LanzouApi.webUa);
    expect(lanzou['Cookie'], LanzouApi.downloadCookie);
    expect(lanzou['Referer'], endsWith('/'));
  });

  test('迅雷下载使用 Android 运行时 UA，适配视频通道路由', () {
    final headers = buildDownloadHeaders(
      platform: SharePlatform.xunlei,
      link: _link(''),
    );
    expect(headers['User-Agent'], XunleiApi.downloadUa);
  });

  test('百度与 139 下载头携带各自账号 Cookie/UA', () {
    final baidu = buildDownloadHeaders(
      platform: SharePlatform.baidu,
      account: _account('BDUSS=1'),
      link: _link(''),
    );
    expect(baidu['Cookie'], 'BDUSS=1');
    expect(baidu['User-Agent'], BaiduApi.uaNetdisk);

    final c139 = buildDownloadHeaders(
      platform: SharePlatform.c139,
      account: _account('139-cookie'),
      link: _link(''),
    );
    expect(c139['User-Agent'], C139Api.pcUa);
    expect(c139.containsKey('Cookie'), isFalse);
  });

  test('115 合并账号与直链 Cookie，123/光鸭/蓝奏优享使用网页下载头', () {
    final pan115 = buildDownloadHeaders(
      platform: SharePlatform.pan115,
      account: _account('UID=1'),
      link: _link('CDN=2'),
    );
    expect(pan115['Cookie'], 'UID=1; CDN=2');
    expect(pan115['User-Agent'], Pan115Api.clientUa);
    expect(pan115['Referer'], Pan115Api.downloadReferer);

    final pan123 = buildDownloadHeaders(
      platform: SharePlatform.pan123,
      link: _link(''),
    );
    expect(pan123['User-Agent'], Pan123Api.webUserAgent);
    expect(pan123['Referer'], Pan123Api.downloadReferer);

    final guangya = buildDownloadHeaders(
      platform: SharePlatform.guangya,
      link: _link(''),
    );
    expect(guangya['User-Agent'], GuangYaApi.webUserAgent);
    expect(guangya['Referer'], '${GuangYaApi.webSite}/');

    final ilanzou = buildDownloadHeaders(
      platform: SharePlatform.ilanzou,
      link: _link(''),
    );
    expect(ilanzou['User-Agent'], ILanzouApi.webUa);
    expect(ilanzou['Referer'], '${ILanzouApi.webSite}/');
    expect(ilanzou['Origin'], ILanzouApi.webSite);
  });

  test('蓝奏下载头 Referer 跟随直链域名', () {
    final headers = buildDownloadHeaders(
      platform: SharePlatform.lanzou,
      link: DownloadLink(
        fid: 'fid',
        fileName: 'a.zip',
        url: 'https://abc.lanzoui.com/file/1',
        size: 1,
        cookie: '',
      ),
    );
    expect(headers['Referer'], 'https://abc.lanzoui.com/');
    expect(headers['Cookie'], LanzouApi.downloadCookie);
  });

  test('夸克游客 Cookie 回退到直链捕获的 __pugs', () {
    final headers = buildDownloadHeaders(
      platform: SharePlatform.quark,
      link: _link('__pugs=GUEST'),
    );
    expect(headers['Cookie'], '__pugs=GUEST');
    expect(headers['User-Agent'], QuarkConstants.apiUserAgent);
  });

  test('下载请求头直接复用预览头构造器', () {
    final link = _link('guest-cookie');
    final request = buildDownloadRequest(
      platform: SharePlatform.uc,
      link: link,
    );
    final headers = buildDownloadHeaders(
      platform: SharePlatform.uc,
      link: link,
    );
    expect(request.headers, headers);
    expect(request.isHls, isFalse);
  });
}