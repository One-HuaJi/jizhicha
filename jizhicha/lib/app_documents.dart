import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Linux 的 XDG_DOCUMENTS_DIR 可未配置，或指向尚未创建的目录。
/// 本地缓存和用户导出共用同一个回退位置，不能依赖启动目录可写。
Future<Directory> appDocumentsDirectory() async {
  if (defaultTargetPlatform != TargetPlatform.linux) {
    return getApplicationDocumentsDirectory();
  }
  Directory dir;
  try {
    dir = await getApplicationDocumentsDirectory();
  } on MissingPlatformDirectoryException {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return getApplicationSupportDirectory();
    dir = Directory('$home/Documents');
  }
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}
