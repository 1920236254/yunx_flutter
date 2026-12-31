/*
 * YunX (云析) - A network drive share-link parser and high-speed downloader.
 * Copyright (C) 2026 CYQawa
 *
 * 本文件以 GNU Affero General Public License v3.0 或更新版本授权。
 * 详见项目根目录 LICENSE。
 */

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'download_models.dart';
import 'download_path_policy.dart';

enum ApkInstallResult { opened, permissionRequired, notFound, failed }

/// 打开/导出本地文件的结果。
///
/// iOS 导出到「文件」App 需要区分用户保存成功与取消选择，用于页面反馈提示。
enum DownloadOpenResult { opened, saved, cancelled }

/// 下载文件落盘。
///
/// Android 走 MediaStore / SAF；Windows / macOS 直接落到本地文件系统
/// （桌面端复制到用户选择的文件夹）；iOS 通过原生 `UIDocumentPicker` 选择
/// 自定义下载目录，下载完成后可直接导出到「文件」App 的任意位置。
class DownloadStorage {
  const DownloadStorage({this.desktopOverride, this.iosOverride});

  static const _channel = MethodChannel('yunx/download_storage');

  /// 测试可强制走桌面分支；为空时在 Windows / macOS / iOS 上启用。
  final bool? desktopOverride;

  /// 测试可强制走 iOS 分支（普通单测运行在 Windows 上）。
  final bool? iosOverride;

  bool get usesIOS => iosOverride ?? Platform.isIOS;

  bool get usesLocalFiles =>
      desktopOverride ??
      (Platform.isWindows || Platform.isMacOS || Platform.isIOS);

  Future<SavedDownload> save({
    required String path,
    required String fileName,
    required String mimeType,
    String treeUri = '',
  }) async {
    if (usesLocalFiles) {
      return _saveLocal(
        path: path,
        fileName: fileName,
        targetDirectory: treeUri,
      );
    }
    final result = await _channel.invokeMapMethod<String, Object?>('saveFile', {
      'path': path,
      'fileName': fileName,
      'mimeType': mimeType,
      if (treeUri.isNotEmpty) 'treeUri': treeUri,
    });
    if (result == null || (result['uri'] as String? ?? '').isEmpty) {
      throw const DownloadException('保存到下载目录失败');
    }
    return SavedDownload(
      uri: result['uri'] as String,
      fileName: result['fileName'] as String? ?? fileName,
    );
  }

  Future<SavedDirectory?> pickDirectory() async {
    if (usesIOS) {
      // iOS 通过 UIDocumentPicker 选择文件夹，原生侧保存 security-scoped bookmark。
      final result = await _channel.invokeMapMethod<String, Object?>(
        'pickDirectory',
      );
      if (result == null) return null;
      final uri = result['uri'] as String? ?? '';
      if (uri.isEmpty) return null;
      return SavedDirectory(
        uri: uri,
        name: result['name'] as String? ?? 'Download',
      );
    }
    if (usesLocalFiles) {
      final picked = await FilePicker.pickDirectory(dialogTitle: '选择下载目录');
      if (picked == null) return null;
      final path = picked.scheme == 'file'
          ? picked.toFilePath()
          : picked.toString();
      if (path.trim().isEmpty) return null;
      return SavedDirectory(uri: path, name: p.basename(path));
    }
    final result = await _channel.invokeMapMethod<String, Object?>(
      'pickDirectory',
    );
    if (result == null) return null;
    final uri = result['uri'] as String? ?? '';
    if (uri.isEmpty) return null;
    return SavedDirectory(
      uri: uri,
      name: result['name'] as String? ?? 'Download',
    );
  }

  /// iOS：读取原生书签恢复后的当前下载目录路径。
  /// 应用容器路径在重装/升级后可能变化，原生恢复书签后以它返回的路径为准。
  Future<String?> currentIOSDirectoryPath() async {
    if (!usesIOS) return null;
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'currentDownloadFolder',
      );
      final uri = result?['uri'] as String? ?? '';
      return uri.trim().isEmpty ? null : uri;
    } catch (_) {
      return null;
    }
  }

  /// iOS：清除原生侧保存的下载目录书签并停止 security-scoped 访问。
  Future<void> clearIOSDirectoryBookmark() async {
    if (!usesIOS) return;
    try {
      await _channel.invokeMethod<void>('clearDownloadDirectory');
    } catch (_) {
      // 老版本原生壳没有该通道时忽略。
    }
  }

  Future<void> delete({String uri = '', String path = ''}) async {
    if (usesLocalFiles) {
      final target = _localPath(uri.isNotEmpty ? uri : path);
      if (target == null) return;
      try {
        final file = File(target);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 删除失败不阻断任务清理
      }
      return;
    }
    try {
      await _channel.invokeMethod<void>('deleteFile', {
        'uri': uri,
        'path': path,
      });
    } catch (_) {}
  }

  Future<DownloadOpenResult> open({
    String uri = '',
    String path = '',
    String mimeType = '',
  }) async {
    if (usesIOS) {
      // iOS 弹出系统「存储到文件」选择器，把已下载文件导出到「文件」App。
      final target = _localPath(uri.isNotEmpty ? uri : path);
      if (target == null) {
        throw const DownloadException('文件路径为空');
      }
      final result = await _channel.invokeMethod<String>('openFile', {
        'path': target,
        'mimeType': mimeType,
      });
      return switch (result) {
        'saved' => DownloadOpenResult.saved,
        'cancelled' => DownloadOpenResult.cancelled,
        _ => DownloadOpenResult.opened,
      };
    }
    if (usesLocalFiles) {
      final target = _localPath(uri.isNotEmpty ? uri : path);
      if (target != null) {
        await Process.start(Platform.isWindows ? 'explorer.exe' : 'xdg-open', [
          target,
        ], mode: ProcessStartMode.detached);
      }
      return DownloadOpenResult.opened;
    }
    await _channel.invokeMethod<void>('openFile', {
      'uri': uri,
      'path': path,
      'mimeType': mimeType,
    });
    return DownloadOpenResult.opened;
  }

  /// 调起系统分享面板（iOS/Android），桌面端在文件管理器中定位文件。
  Future<void> share({
    String uri = '',
    String path = '',
    String mimeType = '',
  }) async {
    final target = _localPath(uri.isNotEmpty ? uri : path);
    if (target == null) {
      throw const DownloadException('文件路径为空');
    }
    if (usesIOS || Platform.isAndroid) {
      await _channel.invokeMethod<void>('shareFile', {
        'uri': uri,
        'path': target,
        'mimeType': mimeType,
      });
      return;
    }
    if (Platform.isWindows || Platform.isMacOS) {
      await reveal(target);
      return;
    }
    await _channel.invokeMethod<void>('shareFile', {
      'uri': uri,
      'path': target,
      'mimeType': mimeType,
    });
  }

  /// 在资源管理器中选中文件（Windows）。
  Future<void> reveal(String path) async {
    final target = _localPath(path);
    if (target == null) return;
    try {
      if (Platform.isWindows) {
        if (await File(target).exists()) {
          await Process.start('explorer.exe', [
            '/select,',
            target,
          ], mode: ProcessStartMode.detached);
        } else {
          await Process.start('explorer.exe', [
            target,
          ], mode: ProcessStartMode.detached);
        }
      } else if (Platform.isMacOS) {
        await Process.start('open', [
          '-R',
          target,
        ], mode: ProcessStartMode.detached);
      } else {
        await open(path: target);
      }
    } catch (_) {
      // 资源管理器不可用时静默失败，不影响下载完成
    }
  }

  /// 打开当前下载根目录（设置页「打开下载文件夹」）。
  Future<void> openDownloadFolder(String targetDirectory) async {
    final root = await _localDownloadRoot(targetDirectory);
    await reveal(root.path);
  }

  Future<ApkInstallResult> installApk({
    String uri = '',
    String path = '',
    String fileName = '',
    int? taskId,
  }) async {
    if (usesLocalFiles) return ApkInstallResult.failed;
    final result = await _channel.invokeMethod<String>('installApk', {
      'uri': uri,
      'path': path,
      'fileName': fileName,
      'taskId': ?taskId,
    });
    return switch (result) {
      'ok' => ApkInstallResult.opened,
      'permission_required' => ApkInstallResult.permissionRequired,
      'not_found' => ApkInstallResult.notFound,
      _ => ApkInstallResult.failed,
    };
  }

  Future<SavedDownload> _saveLocal({
    required String path,
    required String fileName,
    required String targetDirectory,
  }) async {
    final root = await _localDownloadRoot(targetDirectory);
    final parts = DownloadPathPolicy.splitRelative(
      fileName,
      fallback: p.basename(path),
    );
    final directory = parts.directory.isEmpty
        ? root
        : Directory(p.joinAll([root.path, ...parts.directory.split('/')]));
    await directory.create(recursive: true);

    final existing = <String>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File) existing.add(p.basename(entity.path));
    }
    final name = DownloadPathPolicy.uniqueName(
      parts.fileName,
      existing,
      fallback: '下载文件',
    );
    final destination = File(p.join(directory.path, name));
    try {
      if (p.equals(File(path).absolute.path, destination.absolute.path)) {
        return SavedDownload(uri: destination.path, fileName: name);
      }
      await File(path).copy(destination.path);
    } catch (error) {
      throw DownloadException('保存文件失败：$error');
    }
    return SavedDownload(uri: destination.path, fileName: name);
  }

  Future<Directory> _localDownloadRoot(String targetDirectory) async {
    var trimmed = targetDirectory.trim();
    if (trimmed.startsWith('file://')) {
      try {
        trimmed = Uri.parse(trimmed).toFilePath();
      } catch (_) {
        trimmed = '';
      }
    }
    if (usesIOS && trimmed.isNotEmpty && !trimmed.startsWith('content://')) {
      // iOS 自定义目录以原生书签解析出的实时路径为准，避免容器路径迁移后写入旧路径。
      final resolved = await currentIOSDirectoryPath();
      if (resolved != null && resolved.isNotEmpty) trimmed = resolved;
    }
    if (trimmed.isNotEmpty && !trimmed.startsWith('content://')) {
      final directory = Directory(trimmed);
      try {
        await directory.create(recursive: true);
      } on FileSystemException {
        if (usesIOS) {
          throw const DownloadException('自定义下载目录已失效，请到设置页重新选择');
        }
        rethrow;
      }
      return directory;
    }
    // iOS 使用应用文档目录（Info.plist 开启 UIFileSharingEnabled 后可在「文件」App 看到）。
    if (Platform.isIOS) {
      final documents = await getApplicationDocumentsDirectory();
      final directory = Directory(p.join(documents.path, 'Downloads'));
      await directory.create(recursive: true);
      return directory;
    }
    final downloads = await getDownloadsDirectory();
    if (downloads != null) {
      await downloads.create(recursive: true);
      return downloads;
    }
    final support = await getApplicationSupportDirectory();
    final fallback = Directory(p.join(support.path, 'Downloads'));
    await fallback.create(recursive: true);
    return fallback;
  }

  static String? _localPath(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    if (!trimmed.startsWith('file://')) return trimmed;
    try {
      return Uri.parse(trimmed).toFilePath();
    } catch (_) {
      return null;
    }
  }
}
