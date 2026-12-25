import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'teaching_evaluation_plan.dart';

/// 内嵌在辅助页中，进度、成功后的页面切换和返回操作都由父页负责。
class TeachingSelectionPanel extends StatelessWidget {
  const TeachingSelectionPanel({
    super.key,
    required this.plan,
    required this.apply,
    this.fixedGrades = const {},
  });

  final Set<String> fixedGrades;

  final TeachingEvaluationPlan plan;
  final Future<String?> Function() apply;

  @override
  Widget build(BuildContext context) => _EvaluationSheet.embedded(
    key: ObjectKey(plan),
    plan: plan,
    apply: apply,
    fixedGrades: fixedGrades,
  );
}

Future<void> showTeachingEvaluationSheet(
  BuildContext context,
  TeachingEvaluationPlan plan, {
  Future<String?> Function()? save,
  Future<String?> Function()? apply,
  String saveLabel = '保存并核对',
  String savingLabel = '核对中',
  String? incompleteLabel,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  enableDrag: false,
  showDragHandle: false,
  constraints: const BoxConstraints(maxWidth: 560),
  backgroundColor: Theme.of(context).colorScheme.surface,
  clipBehavior: Clip.antiAlias,
  builder: (_) => _EvaluationSheet(
    plan,
    save,
    apply,
    saveLabel,
    savingLabel,
    incompleteLabel,
  ),
);

class _EvaluationSheet extends StatefulWidget {
  const _EvaluationSheet(
    this.plan,
    this.save,
    this.apply,
    this.saveLabel,
    this.savingLabel,
    this.incompleteLabel,
  ) : embedded = false,
      fixedGrades = const {};

  const _EvaluationSheet.embedded({
    required super.key,
    required this.plan,
    required this.apply,
    required this.fixedGrades,
  }) : embedded = true,
       save = null,
       saveLabel = '',
       savingLabel = '',
       incompleteLabel = null;

  final bool embedded;
  final Set<String> fixedGrades;
  final TeachingEvaluationPlan plan;
  final Future<String?> Function()? save;
  final Future<String?> Function()? apply;
  final String saveLabel;
  final String savingLabel;
  final String? incompleteLabel;

  @override
  State<_EvaluationSheet> createState() => _EvaluationSheetState();
}

class _EvaluationSheetState extends State<_EvaluationSheet> {
  bool _review = false;
  bool _saving = false;
  String? _feedback;
  double _selectionOffset = 0;
  String? _copied;
  String? _failed;

  bool get _direct => widget.apply != null;
  bool get _ready =>
      widget.plan.pending.isNotEmpty && widget.plan.availableExcellent == 0;

  void _switchView(ScrollController scroll) {
    if (!_review) _selectionOffset = scroll.offset;
    setState(() {
      _review = !_review;
      _feedback = null;
      _copied = _failed = null;
    });
    scroll.jumpTo(_review ? 0 : _selectionOffset);
  }

  Future<void> _save() async {
    final action = widget.apply ?? widget.save;
    if (_saving || action == null || (_direct && !_ready)) return;
    setState(() {
      _saving = true;
      _feedback = null;
    });
    String? message;
    try {
      message = await action();
    } catch (_) {
      message = _direct ? '填写失败，请重试' : '保存失败，请重试';
    }
    if (!mounted) return;
    if (message == null && !widget.embedded) {
      Navigator.pop(context);
    } else {
      setState(() {
        _saving = false;
        _feedback = message;
      });
    }
  }

  Future<void> _copy(String label, String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) {
        setState(() {
          _copied = label;
          _failed = null;
        });
      }
    } on Exception {
      if (mounted) setState(() => _failed = label);
    }
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    final plan = widget.plan;
    final quota = plan.remainingExcellent;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = _review
        ? '拟分清单'
        : quota == null
        ? '选择优秀'
        : '优秀 ${plan.excellentCount} / $quota';
    if (widget.embedded) return _panel(theme, title);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .8,
      minChildSize: .5,
      maxChildSize: .98,
      builder: (context, scroll) => PopScope<void>(
        canPop: !_review && !_saving,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _review && !_saving) _switchView(scroll);
        },
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: AbsorbPointer(
                  absorbing: _saving,
                  child: CustomScrollView(
                    controller: scroll,
                    scrollBehavior: behavior.copyWith(
                      dragDevices: {
                        ...behavior.dragDevices,
                        PointerDeviceKind.mouse,
                      },
                    ),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Center(
                          child: Container(
                            margin: const EdgeInsets.only(top: 10, bottom: 4),
                            width: 32,
                            height: 4,
                            decoration: BoxDecoration(
                              color: colors.outlineVariant,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                      SliverAppBar(
                        pinned: true,
                        primary: false,
                        backgroundColor: colors.surface,
                        automaticallyImplyLeading: false,
                        centerTitle: false,
                        title: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(title),
                        ),
                        actions: [
                          IconButton(
                            tooltip: '关闭',
                            onPressed: _saving
                                ? null
                                : () => Navigator.pop(context),
                            icon: const Icon(Icons.close),
                          ),
                          const SizedBox(width: 4),
                        ],
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverList.list(
                          children: [
                            if (plan.pending.isEmpty)
                              const Text('暂无待评问卷')
                            else if (_review)
                              ..._preview(theme)
                            else ...[
                              Wrap(
                                spacing: 8,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    quota == null
                                        ? '未读取到优秀名额'
                                        : _direct
                                        ? '其余为良好 · 89 分'
                                        : '勾选优秀，其余为良好 · 89 分',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                  if (_direct)
                                    TextButton.icon(
                                      onPressed: _saving ? null : () => _edit(),
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 18,
                                      ),
                                      label: const Text('通用评语'),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              for (final survey in plan.pending)
                                _selection(theme, survey),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_feedback != null) _feedbackText(theme),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: _direct
                    ? _applyButton()
                    : _review && widget.save != null
                    ? Row(
                        children: [
                          TextButton(
                            onPressed: _saving
                                ? null
                                : () => _switchView(scroll),
                            child: const Text('返回修改'),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: _saving ? null : _save,
                              child: FittedBox(
                                child: Text(
                                  _saving
                                      ? widget.savingLabel
                                      : plan.availableExcellent != 0
                                      ? widget.incompleteLabel ??
                                            widget.saveLabel
                                      : widget.saveLabel,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : FilledButton(
                        onPressed: plan.pending.isEmpty
                            ? null
                            : () => _switchView(scroll),
                        child: Text(_review ? '返回修改' : '核对清单'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _feedbackText(ThemeData theme) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 80),
      child: SingleChildScrollView(
        child: Semantics(
          liveRegion: true,
          child: Text(
            _feedback!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: _direct ? theme.colorScheme.error : null,
            ),
          ),
        ),
      ),
    ),
  );

  Widget _applyButton() {
    final plan = widget.plan;
    final incomplete =
        !widget.embedded &&
        plan.pending.isNotEmpty &&
        (plan.availableExcellent ?? 0) > 0;
    return FilledButton(
      onPressed: _saving || !_ready ? null : _save,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          _saving
              ? '填写中'
              : incomplete
              ? '还需选择 ${plan.availableExcellent} 个优秀'
              : '一键填写',
        ),
      ),
    );
  }

  Widget _panel(ThemeData theme, String title) {
    final plan = widget.plan;
    final available = plan.availableExcellent;
    final colors = theme.colorScheme;
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.scaleDown,
                        child: Text(title, style: theme.textTheme.titleMedium),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _saving || plan.pending.isEmpty
                          ? null
                          : () => _edit(),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('通用评语'),
                    ),
                  ],
                ),
                if (plan.pending.isNotEmpty)
                  Wrap(
                    spacing: 12,
                    children: [
                      Text(
                        available == null ? '未读取到优秀名额' : '还可选 $available 人',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.primary,
                        ),
                      ),
                      Text(
                        '其余为良好 · 89 分',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Expanded(
            child: plan.pending.isEmpty
                ? const Center(child: Text('暂无待评问卷'))
                : CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        sliver: SliverList.builder(
                          itemCount: plan.pending.length,
                          itemBuilder: (_, i) =>
                              _selection(theme, plan.pending[i]),
                        ),
                      ),
                    ],
                  ),
          ),
          if (_feedback != null) _feedbackText(theme),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: _applyButton(),
          ),
        ],
      ),
    );
  }

  Widget _selection(ThemeData theme, TeachingSurvey survey) {
    final plan = widget.plan;
    final score = plan.scoreFor(survey.id);
    final selected = score != 89;
    final fixed = widget.fixedGrades.contains(survey.id);
    final enabled = !_saving && !fixed && (selected || plan.canSelectExcellent);
    final colors = theme.colorScheme;
    void toggle() => setState(() {
      _feedback = null;
      plan.setExcellent(survey.id, !selected);
    });

    return Padding(
      key: ValueKey(survey.id),
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? colors.primaryContainer : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            InkWell(
              onTap: enabled ? toggle : null,
              child: Padding(
                padding: widget.embedded
                    ? const EdgeInsets.symmetric(vertical: 4, horizontal: 2)
                    : EdgeInsets.fromLTRB(0, 10, _direct ? 2 : 14, 10),
                child: Row(
                  children: [
                    if (fixed)
                      const SizedBox.square(
                        dimension: 48,
                        child: Tooltip(
                          message: '平台已选，保留当前等级',
                          child: Icon(Icons.lock_outline, size: 19),
                        ),
                      )
                    else
                      Checkbox(
                        semanticLabel: '${survey.teacher} · ${survey.course}优秀',
                        value: selected,
                        onChanged: enabled ? (_) => toggle() : null,
                      ),
                    Expanded(child: _teacher(theme, survey, compact: !_direct)),
                    if (!selected) ...[
                      const SizedBox(width: 8),
                      Text(
                        '89 分',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (_direct)
                      IconButton(
                        tooltip: '编辑${survey.teacher} · ${survey.course}',
                        onPressed: _saving ? null : () => _edit(survey.id),
                        icon: Icon(
                          plan.hasCustomReview(survey.id)
                              ? Icons.edit_note
                              : Icons.edit_outlined,
                          size: 20,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 160),
              alignment: Alignment.topCenter,
              child: selected
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: SegmentedButton<int>(
                        expandedInsets: EdgeInsets.zero,
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          backgroundColor: colors.surface,
                          foregroundColor: colors.onSurface,
                          selectedBackgroundColor: colors.primary,
                          selectedForegroundColor: colors.onPrimary,
                        ),
                        segments: const [
                          ButtonSegment(value: 99, label: Text('99 分')),
                          ButtonSegment(value: 100, label: Text('100 分')),
                        ],
                        selected: {score},
                        onSelectionChanged: _saving
                            ? null
                            : (scores) => setState(() {
                                _feedback = null;
                                plan.setExcellent(
                                  survey.id,
                                  true,
                                  score: scores.single,
                                );
                              }),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _teacher(
    ThemeData theme,
    TeachingSurvey survey, {
    bool compact = false,
  }) {
    final lines = compact ? 1 : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          survey.teacher,
          maxLines: lines,
          overflow: compact ? TextOverflow.ellipsis : null,
          style: theme.textTheme.titleMedium,
        ),
        Text(
          survey.course,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  List<Widget> _preview(ThemeData theme) {
    final plan = widget.plan;
    final entries = plan.entries;
    final groups = <int, List<TeachingEvaluationEntry>>{};
    for (final entry in entries) {
      (groups[entry.score] ??= []).add(entry);
    }
    return [
      if (widget.save != null)
        Text(
          '优秀 ${plan.excellentCount} · 良好 ${entries.length - plan.excellentCount}',
          style: theme.textTheme.titleMedium,
        ),
      Row(
        children: [
          Expanded(child: Text('通用评语', style: theme.textTheme.titleSmall)),
          TextButton.icon(
            icon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: () => _edit(),
            label: const Text('统一修改'),
          ),
        ],
      ),
      if (groups.containsKey(100))
        _copyField('满分理由', plan.defaultFullScoreReason),
      _copyField('末尾评价', plan.defaultComment),
      for (final score in [100, 99, 89])
        if (groups[score] case final group?) ...[
          const Divider(height: 24),
          Text(
            '$score 分 · ${group.length} 份',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          for (final entry in group) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: _teacher(theme, entry.survey),
              onTap: () => _edit(entry.id),
              trailing: Tooltip(
                message: '编辑${entry.survey.teacher} · ${entry.survey.course}',
                child: const Icon(Icons.edit_outlined, size: 20),
              ),
            ),
            if (entry.score == 100 &&
                entry.fullScoreReason != plan.defaultFullScoreReason)
              _copyField('满分理由', entry.fullScoreReason, id: entry.id),
            if (entry.comment != plan.defaultComment)
              _copyField('末尾评价', entry.comment, id: entry.id),
          ],
        ],
    ];
  }

  Future<void> _edit([String? id]) async {
    if (_saving) return;
    if (await editTeachingReview(
          context,
          widget.plan,
          id: id,
          showDefaultReason: _direct,
        ) &&
        mounted) {
      setState(() => _copied = _failed = _feedback = null);
    }
  }

  Widget _copyField(String label, String value, {String? id}) {
    final key = '$id/$label';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () => _edit(id),
      title: Text(_failed == key ? '$label · 复制失败' : label),
      subtitle: Text(value),
      trailing: IconButton(
        tooltip: '复制$label',
        icon: Icon(
          _copied == key && _failed != key ? Icons.check : Icons.copy_outlined,
        ),
        onPressed: () => _copy(key, value),
      ),
    );
  }
}

Future<bool> editTeachingReview(
  BuildContext context,
  TeachingEvaluationPlan plan, {
  String? id,
  bool showDefaultReason = false,
}) async {
  final entry = id == null ? null : plan.entryFor(id);
  final showReason = entry == null
      ? showDefaultReason || plan.entries.any((item) => item.score == 100)
      : entry.score == 100;
  final form = GlobalKey<FormState>();
  String? reason;
  String? comment;
  return await showDialog<bool>(
        context: context,
        builder: (dialog) {
          void save() {
            if (!form.currentState!.validate()) return;
            form.currentState!.save();
            if (id == null) {
              plan.updateDefaults(fullScoreReason: reason, comment: comment);
            } else {
              plan.updateReview(id, fullScoreReason: reason, comment: comment);
            }
            Navigator.pop(dialog, true);
          }

          Widget field(
            String label,
            String initial, {
            int? limit,
            required FormFieldSetter<String> onSaved,
          }) => TextFormField(
            initialValue: initial,
            decoration: InputDecoration(
              labelText: label,
              alignLabelWithHint: true,
            ),
            minLines: 2,
            maxLines: 5,
            maxLength: limit,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            selectAllOnFocus: true,
            validator: (text) =>
                text == null || text.trim().isEmpty ? '请填写$label' : null,
            onSaved: onSaved,
          );

          return AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            title: Text(entry?.survey.teacher ?? '通用评语'),
            content: SizedBox(
              width: 420,
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (entry != null) ...[
                      Text(
                        entry.survey.course,
                        style: Theme.of(dialog).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (showReason) ...[
                      field(
                        '满分理由',
                        entry?.fullScoreReason ?? plan.defaultFullScoreReason,
                        onSaved: (value) => reason = value,
                      ),
                      const SizedBox(height: 16),
                    ],
                    field(
                      '末尾评价',
                      entry?.comment ?? plan.defaultComment,
                      limit: 300,
                      onSaved: (value) => comment = value,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              if (id != null && plan.hasCustomReview(id))
                TextButton(
                  onPressed: () {
                    plan.resetReview(id);
                    Navigator.pop(dialog, true);
                  },
                  child: const Text('使用通用评语'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              FilledButton(onPressed: save, child: const Text('保存')),
            ],
          );
        },
      ) ??
      false;
}
