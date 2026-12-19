import 'dart:typed_data' show BytesBuilder;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'campus_map_data.dart';

class CampusMapDataDialog extends StatefulWidget {
  const CampusMapDataDialog({super.key, this.data});

  final CampusMapData? data;

  @override
  State<CampusMapDataDialog> createState() => _CampusMapDataDialogState();
}

class _CampusMapDataDialogState extends State<CampusMapDataDialog> {
  late final _data = widget.data ?? CampusMapData.instance;
  String? _version;
  String? _fallback;
  String? _error;
  bool _unchanged = false;
  bool _busy = false;
  bool _custom = false;
  bool _resetting = false;
  CampusDataPack? _candidate;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      if (!_data.allowLocalPacks) {
        final versions = await _data.bundledVersions();
        if (mounted) setState(() => _version = versions.version);
        return;
      }
      final status = await _data.status();
      if (!mounted) return;
      setState(() {
        _custom = status.custom;
        _fallback = status.fallback;
        _version = status.version;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取地图版本。');
    }
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _error = null;
      _unchanged = false;
    });
    try {
      final input = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        dialogTitle: '选择校园地图数据包',
      );
      if (input == null || !mounted) return;
      const tooLarge = FormatException('地图数据包不能超过 4 MiB。');
      if ((input.lengthSync() ?? 0) > CampusMapData.maxFileBytes) {
        throw tooLarge;
      }
      final raw = BytesBuilder();
      await for (final chunk in input.readAsByteStream()) {
        if (raw.length + chunk.length > CampusMapData.maxFileBytes) {
          throw tooLarge;
        }
        raw.add(chunk);
      }
      final bytes = raw.takeBytes();
      if (!mounted) return;
      final candidate = await _data.verify(bytes);
      if (!mounted) return;
      if (candidate.version == _version) {
        setState(() => _unchanged = true);
        return;
      }
      setState(() => _candidate = candidate);
    } on FormatException catch (error) {
      if (mounted) {
        setState(
          () => _error = error.source == null ? error.message : '地图数据包格式不正确。',
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取文件，请选择完整的校园地图数据包。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_resetting) {
        await _data.reset();
      } else {
        await _data.install(_candidate!);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = '更新未完成，原地图仍可使用。请检查存储空间。';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_data.allowLocalPacks) {
      return AlertDialog(
        scrollable: true,
        title: const Text('地图信息'),
        content: _version != null
            ? Text('地图版本 · $_version')
            : _error != null
            ? Text(_error!)
            : const LinearProgressIndicator(),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('关闭'),
          ),
        ],
      );
    }
    final confirming = _resetting || _candidate != null;
    final colors = Theme.of(context).colorScheme;
    return PopScope<bool>(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          _resetting
              ? '恢复内置地图？'
              : confirming
              ? '使用这份地图数据？'
              : '地图数据',
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_version != null)
              Text(
                '${_custom ? '已导入数据包' : '内置地图'} · $_version',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.primary),
              ),
            const SizedBox(height: 12),
            if (_resetting)
              const Text('将移除已导入的数据，恢复安装包内的地图。收藏与最近查看会保留。')
            else if (_candidate != null)
              Text('所选数据 ${_candidate!.version}\n校验通过。将更新校园底图、室内平面和宿舍目录。')
            else if (_unchanged)
              const Text('所选数据与当前地图相同，无需更新。')
            else
              const Text('可导入 JSON 地图数据包，文件大小上限为 4 MiB。'),
            if (!confirming && _fallback != null) ...[
              const SizedBox(height: 12),
              Text('已切换到内置地图。$_fallback'),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: colors.error)),
            ],
            if (!confirming && _custom)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _resetting = true;
                        _error = null;
                      }),
                child: const Text('恢复内置地图'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(confirming ? '取消' : '关闭'),
          ),
          FilledButton(
            onPressed: _busy || _version == null
                ? null
                : confirming
                ? _apply
                : _pick,
            child: Text(
              _resetting
                  ? '恢复'
                  : confirming
                  ? '应用并重载'
                  : '从文件更新',
            ),
          ),
        ],
      ),
    );
  }
}
