// 课表页职责：课表导出（JPG/PNG/HTML）、导出目录与 JPG 后台编码。
part of 'schedule_page.dart';

enum _ScheduleExportFormat { jpg, png, html, ics }

/// 页面关闭、切换学期或课表刷新后，不再交付上一份课表的导出结果。
class ScheduleExportGuard {
  ScheduleExportGuard(this._isCurrent);

  final bool Function() _isCurrent;
  bool _cancelled = false;

  bool get active => !_cancelled && _isCurrent();

  /// 先写临时文件，再检查当前页面并在同一目录原子改名。
  Future<bool> write(File file, Future<void> Function(File) save) async {
    if (!active) return false;
    final pending = File('${file.path}.part');
    await pending.create(exclusive: true);
    var published = false;
    try {
      if (!active) return false;
      await save(pending);
      if (!active) return false;
      pending.renameSync(file.path);
      published = true;
      return true;
    } finally {
      if (!published && await pending.exists()) await pending.delete();
    }
  }

  void dispose() {
    _cancelled = true;
  }
}

mixin _ScheduleExportSection on _SchedulePageDataSection {
  bool _exporting = false;

  bool get _canStartExport =>
      mounted &&
      !_exporting &&
      !widget.preview &&
      _lastRawHtml.isNotEmpty;

  Future<void> _chooseScheduleExport() async {
    if (!_canStartExport) return;
    final format = await showDialog<_ScheduleExportFormat>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择课表导出格式'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _ScheduleExportFormat.jpg),
            child: const ListTile(
              leading: Icon(Icons.photo, color: Colors.deepOrange),
              title: Text('JPG（默认）'),
              subtitle: Text('适合手机相册与分享，按当前窗口尺寸导出'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _ScheduleExportFormat.png),
            child: const ListTile(
              leading: Icon(Icons.image),
              title: Text('PNG'),
              subtitle: Text('无损图片，保留当前窗口尺寸'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _ScheduleExportFormat.ics),
            child: const ListTile(
              leading: Icon(Icons.calendar_month, color: Colors.blue),
              title: Text('日历文件 (.ics)'),
              subtitle: Text('可直接导入系统日历（小米/华为/苹果等）生成全学期上课日程'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _ScheduleExportFormat.html),
            child: const ListTile(
              leading: Icon(Icons.code),
              title: Text('HTML'),
              subtitle: Text('导出教务系统返回的原始课表页面'),
            ),
          ),
        ],
      ),
    );
    if (format == null || !mounted) return;
    await _exportSchedule(format);
  }

  Future<Directory> _scheduleExportDirectory(ScheduleExportGuard guard) async {
    if (defaultTargetPlatform == TargetPlatform.linux) {
      return appDocumentsDirectory();
    }
    if (Platform.isWindows) {
      // 必须用 **exe 所在目录**，不能用 Directory.current。
      // 双击 exe 时两者碰巧一致，但从快捷方式（"起始位置"不同）、开始菜单、
      // 终端或 IDE 启动时 CWD 会是别处，导出会落到用户找不到的地方；CWD 不可写
      // （如装在 Program Files）时 dir.create() 直接抛异常、导出失败。
      // 与 zongce_page.dart 的 _exportDirectory() 保持同一约定。
      final exeDir = File(Platform.resolvedExecutable).parent;
      final dir = Directory('${exeDir.path}${Platform.pathSeparator}screen');
      if (!await dir.exists() && guard.active) {
        await dir.create(recursive: true);
      }
      return dir;
    }
    return getApplicationDocumentsDirectory();
  }

  String _scheduleFileStamp() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final y = now.year;
    final mo = two(now.month);
    final d = two(now.day);
    final h = two(now.hour);
    final mi = two(now.minute);
    final s = two(now.second);
    final ms = now.millisecond.toString().padLeft(3, '0');
    return '$y$mo${d}_$h$mi${s}_$ms';
  }

  /// 导出课表：Windows 存到 exe 同级 screen/；Linux 存到用户文档；Android 存到相册；
  /// 毫秒时间戳避免连续导出互相覆盖。
  Future<void> _exportSchedule(_ScheduleExportFormat format) async {
    if (!_canStartExport) return;
    final term = _selectedTerm;
    final courses = _courses;
    final route = ModalRoute.of(context);
    final guard = ScheduleExportGuard(
      () =>
          mounted &&
          !widget.preview &&
          (route == null || route.isCurrent) &&
          _selectedTerm == term &&
          identical(_courses, courses),
    );
    void notify(String message) {
      if (!guard.active) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }

    _exporting = true;
    try {
      final stamp = _scheduleFileStamp();
      final safeTerm = term.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
      final baseName = 'jizhicha_schedule_${safeTerm}_$stamp';
      final extension = switch (format) {
        _ScheduleExportFormat.jpg => 'jpg',
        _ScheduleExportFormat.png => 'png',
        _ScheduleExportFormat.html => 'html',
        _ScheduleExportFormat.ics => 'ics',
      };
      final fileName = '$baseName.$extension';
      final linux = defaultTargetPlatform == TargetPlatform.linux;

      if (format == _ScheduleExportFormat.html) {
        final dir = await _scheduleExportDirectory(guard);
        final file = File(dir.path + Platform.pathSeparator + fileName);
        if (await guard.write(
          file,
          (f) => f.writeAsString(_lastRawHtml, flush: true),
        )) {
          notify(
            linux
                ? '课表网页已保存到：${file.path}'
                : Platform.isWindows
                ? '课表网页已保存到程序目录下的 screen 文件夹'
                : '课表网页已保存到应用文档目录',
          );
        }
        return;
      }

      if (format == _ScheduleExportFormat.ics) {
        if (_courses.isEmpty) throw '当前学期没有可导出的课程';
        final semesterStart = _weekSelection.tableStart;
        if (semesterStart == null) {
          notify(
            _weekSelection.isHistorical
                ? '缺少该学期的开学日期，无法导出日历'
                : '请先在设置中填写第一周的周一，再导出日历',
          );
          return;
        }
        final icsContent = generateScheduleIcs(
          courses: _courses,
          term: term,
          semesterStart: semesterStart,
          mode: _s.scheduleTimeMode,
          peakShift: _s.peakShiftEnabled,
        );
        if (!linux && Platform.isAndroid) {
          final cache = await getTemporaryDirectory();
          final dir = Directory(
            '${cache.path}${Platform.pathSeparator}exports',
          );
          if (!await dir.exists() && guard.active) {
            await dir.create(recursive: true);
          }
          final file = File('${dir.path}${Platform.pathSeparator}$fileName');
          if (!await guard.write(
                file,
                (f) => f.writeAsString(icsContent, flush: true),
              ) ||
              !guard.active) {
            return;
          }
          await shareFile(
            path: file.path,
            mimeType: 'text/calendar',
            subject: '课表日历 ($term)',
          );
          notify('日历文件已生成，请选择日历应用打开导入');
          return;
        } else {
          final dir = await _scheduleExportDirectory(guard);
          final file = File(dir.path + Platform.pathSeparator + fileName);
          if (await guard.write(
            file,
            (f) => f.writeAsString(icsContent, flush: true),
          )) {
            notify(
              linux ? '日历文件已保存到：${file.path}' : '日历文件已保存到程序目录下的 screen 文件夹',
            );
          }
          return;
        }
      }

      if (_courses.isEmpty) throw '当前学期没有可导出的课程';
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !guard.active) return;
      final renderObject = _scheduleTableRepaintKey.currentContext
          ?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) {
        throw '课表尚未完成渲染，请稍后再试';
      }
      final media = MediaQuery.of(context);
      final ratio = media.devicePixelRatio.clamp(1.0, 3.0).toDouble();
      final image = await renderObject.toImage(pixelRatio: ratio);
      try {
        if (!guard.active) return;
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (!guard.active) return;
        if (byteData == null) throw '无法生成课表图片';
        final pngBytes = byteData.buffer.asUint8List();
        // PNG 直接落盘；JPG 需要解码 + 重新编码，放到后台 isolate 里做，
        // 否则数兆像素的编解码会把 UI 线程冻住数秒。
        final bytes = format == _ScheduleExportFormat.png
            ? pngBytes
            : await Isolate.run(() => _encodeScheduleJpg(pngBytes));

        if (!guard.active) return;
        if (!linux && Platform.isAndroid) {
          final tmpDir = await getTemporaryDirectory();
          final tmp = File(tmpDir.path + Platform.pathSeparator + fileName);
          if (!await guard.write(
            tmp,
            (f) => f.writeAsBytes(bytes, flush: true),
          )) {
            return;
          }
          try {
            if (!guard.active) return;
            await Gal.putImage(tmp.path, album: '稽之查');
          } finally {
            if (await tmp.exists()) await tmp.delete();
          }
          notify('已保存到手机相册');
        } else {
          final dir = await _scheduleExportDirectory(guard);
          final file = File(dir.path + Platform.pathSeparator + fileName);
          if (await guard.write(
            file,
            (f) => f.writeAsBytes(bytes, flush: true),
          )) {
            notify(
              linux ? '课表图片已保存到：${file.path}' : '课表图片已保存到程序目录下的 screen 文件夹',
            );
          }
        }
      } finally {
        image.dispose();
      }
    } catch (_) {
      notify('导出失败，请重试');
    } finally {
      guard.dispose();
      _exporting = false;
    }
  }
}

/// 把课表 PNG 解码后重新编码成 JPG（导出流程用）。
///
/// 大课表是数兆像素，解码 + 编码在 UI isolate 上会冻结界面数秒，因此放进
/// [Isolate.run]。`package:image` 的 `Image` 对象不能跨 isolate 传递，所以解码与
/// 编码都留在同一个 isolate 内，只把 `Uint8List` 传进传出。
Uint8List _encodeScheduleJpg(Uint8List pngBytes) {
  final decoded = img.decodePng(pngBytes);
  if (decoded == null) {
    // 旧实现是 `decodePng(...)!`：返回 null 时抛出无信息量的空断言错误。
    // 这里给一个可读错误，由导出流程统一提示"导出失败"，不再静默崩溃。
    throw const FormatException('课表图片解码失败，无法生成 JPG');
  }
  return img.encodeJpg(decoded, quality: 92);
}
