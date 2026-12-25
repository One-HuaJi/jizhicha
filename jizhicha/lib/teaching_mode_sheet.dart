import 'package:flutter/material.dart';

enum TeachingMode { manual, assisted }

Future<TeachingMode?> chooseTeachingMode(BuildContext context) =>
    showModalBottomSheet<TeachingMode>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (sheet) {
        final theme = Theme.of(sheet);
        final colors = theme.colorScheme;
        final dark = theme.brightness == Brightness.dark;

        Widget option(TeachingMode mode) {
          final manual = mode == TeachingMode.manual;
          final accent = manual
              ? dark
                    ? const Color(0xff9ccfc3)
                    : const Color(0xff286b61)
              : dark
              ? const Color(0xffffcf82)
              : const Color(0xff945b12);
          return Material(
            color: colors.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: colors.outlineVariant.withAlpha(120)),
              borderRadius: BorderRadius.circular(18),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                if (ModalRoute.isCurrentOf(sheet) == true) {
                  Navigator.pop(sheet, mode);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 16,
                ),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: accent.withAlpha(dark ? 38 : 24),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(11),
                        child: Icon(
                          manual
                              ? Icons.edit_note_rounded
                              : Icons.auto_fix_high_rounded,
                          color: accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            manual ? '自主填写' : '我帮你填',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            manual ? '进入平台，自己填写问卷' : '确认方案后，自动填写并提交',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '教学评价',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 18),
                option(TeachingMode.manual),
                const SizedBox(height: 12),
                option(TeachingMode.assisted),
              ],
            ),
          ),
        );
      },
    );
