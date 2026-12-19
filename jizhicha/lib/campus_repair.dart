import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';

const _account = '湘科院线上报修平台';
const _qr = 'assets/campus_repair.png';
const _channel = MethodChannel('com.one.huaji/campus_repair');

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<bool> _request(String method) async {
  try {
    return await _channel.invokeMethod<bool>(method) ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

class CampusRepairTile extends StatefulWidget {
  const CampusRepairTile({super.key});

  @override
  State<CampusRepairTile> createState() => _CampusRepairTileState();
}

class _CampusRepairTileState extends State<CampusRepairTile> {
  bool _opening = false;

  Future<void> _open({bool showCode = false}) async {
    if (_opening) return;
    _opening = true;
    try {
      if (!showCode && _android) {
        if (await _request('openAccount')) return;
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        if (await _request('openWeChat')) return;
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('未能打开微信'),
              action: SnackBarAction(
                label: '查看二维码',
                onPressed: () {
                  if (mounted) _open(showCode: true);
                },
              ),
            ),
          );
        return;
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      await showDialog<void>(
        context: context,
        builder: (_) => const _RepairCodeDialog(),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.home_repair_service_outlined),
    title: const Text('报修'),
    subtitle: const Text(_account),
    trailing: IconButton(
      tooltip: '报修二维码',
      icon: const Icon(Icons.qr_code_2),
      onPressed: () => _open(showCode: true),
    ),
    onTap: _open,
  );
}

class _RepairCodeDialog extends StatefulWidget {
  const _RepairCodeDialog();

  @override
  State<_RepairCodeDialog> createState() => _RepairCodeDialogState();
}

class _RepairCodeDialogState extends State<_RepairCodeDialog> {
  bool _busy = false;
  String? _feedback;

  Future<void> _act({required bool save}) async {
    if (_busy) return;
    setState(() => _busy = true);
    String message;
    try {
      if (save) {
        final data = await rootBundle.load(_qr);
        if (!mounted) return;
        await Gal.putImageBytes(Uint8List.sublistView(data), name: _account);
        message = '已保存到相册';
      } else {
        await Clipboard.setData(const ClipboardData(text: _account));
        if (!mounted) return;
        message = _android && !await _request('openWeChat')
            ? '名称已复制，未能打开微信'
            : '名称已复制';
      }
    } on Exception {
      message = save ? '保存失败，可截图后在微信识别' : '复制失败，请在微信搜索服务号名称';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _feedback = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      title: const Text(_account, textAlign: TextAlign.center),
      titleTextStyle: theme.textTheme.titleMedium,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ColoredBox(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Image.asset(
                _qr,
                width: 202,
                height: 202,
                filterQuality: FilterQuality.none,
                semanticLabel: '服务号二维码',
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _android ? '用微信扫一扫，或保存后从相册识别' : '用手机微信扫一扫',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : () => _act(save: false),
            child: Text(_android ? '复制名称并打开微信' : '复制名称'),
          ),
          if (_android)
            TextButton(
              onPressed: _busy ? null : () => _act(save: true),
              child: const Text('保存二维码'),
            ),
          if (_feedback != null)
            Semantics(liveRegion: true, child: Text(_feedback!)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
