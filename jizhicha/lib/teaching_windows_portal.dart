import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The HWND is a child of the Flutter view, not a composited Flutter layer.
/// Park it outside the client area whenever a Flutter panel or menu covers it.
class TeachingWindowsPortal extends StatefulWidget {
  const TeachingWindowsPortal({
    super.key,
    required this.viewType,
    required this.studentId,
    required this.assisted,
    required this.visible,
    required this.onCreated,
    required this.onFailure,
  });

  final String viewType, studentId;
  final bool assisted, visible;
  final ValueChanged<int> onCreated;
  final VoidCallback onFailure;

  @override
  State<TeachingWindowsPortal> createState() => _TeachingWindowsPortalState();
}

class _TeachingWindowsPortalState extends State<TeachingWindowsPortal> {
  MethodChannel? _channel;
  List<Object>? _bounds;

  @override
  void initState() {
    super.initState();
    unawaited(_create());
  }

  Future<void> _create() async {
    final id = widget.studentId.trim();
    final type = widget.viewType;
    final random = Random.secure();
    final profile = sha256.convert(
      id.isEmpty
          ? List.generate(32, (_) => random.nextInt(256))
          : utf8.encode(id),
    );
    try {
      final view = await MethodChannel(type).invokeMethod<int>('create', {
        'profile': profile.toString(),
        'assisted': widget.assisted,
      });
      if (view == null) throw StateError('Missing view');
      final channel = MethodChannel('$type/$view');
      if (!mounted) {
        await channel.invokeMethod<bool>('destroyWeb');
        return;
      }
      setState(() => _channel = channel);
      // Once attached, the evaluation page owns destroyWeb, including retries.
      widget.onCreated(view);
    } catch (_) {
      if (mounted) widget.onFailure();
    }
  }

  Future<void> _layout(bool visible, double ratio) async {
    final channel = _channel;
    if (!mounted || channel == null) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final origin = box.localToGlobal(Offset.zero);
    final bounds = <Object>[
      (origin.dx * ratio).round(),
      (origin.dy * ratio).round(),
      (box.size.width * ratio).round(),
      (box.size.height * ratio).round(),
      visible && !box.size.isEmpty,
    ];
    if (listEquals(_bounds, bounds)) return;
    _bounds = bounds;
    try {
      await channel.invokeMethod<void>('setBounds', bounds);
    } on Exception {
      if (mounted) widget.onFailure();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final route = ModalRoute.of(context)!;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 412),
        child: AnimatedBuilder(
          animation: route.animation!,
          builder: (_, _) => LayoutBuilder(
            builder: (_, _) {
              final visible =
                  widget.visible &&
                  route.isCurrent &&
                  route.animation!.isCompleted;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => unawaited(_layout(visible, ratio)),
              );
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
  }
}
