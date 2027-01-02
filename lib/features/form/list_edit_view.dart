import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'quick_edit.dart';

class ConfigListEditItem extends ConsumerWidget {
  const ConfigListEditItem({
    super.key,
    required this.selector,
    required this.title,
    required this.onChanged,
    this.itemMaxLength,
    this.itemValidator,
    this.itemSubtitle,
    this.description,
    this.subtitle,
    this.leading,
    this.enabled = true,
    this.confirmAdded,
  });

  final ProviderListenable<List<String>> selector;
  final ConfigLabel title;
  final ConfigWriter<List<String>> onChanged;
  final int? itemMaxLength;
  final ConfigValidator? itemValidator;
  final String? Function(String item, AppLocalizations appLocalizations)?
  itemSubtitle;
  final ConfigLabel? description;
  final ConfigLabel? subtitle;
  final Widget? leading;
  final bool enabled;
  final Future<bool> Function(List<String> added)? confirmAdded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final value = ref.watch(selector);
    final subtitle = this.subtitle;
    final label = title(appLocalizations);
    final itemValidator = this.itemValidator;
    final itemSubtitle = this.itemSubtitle;
    return ListItem.open(
      enabled: enabled,
      leading: leading,
      title: Text(label),
      subtitle: Text(
        subtitle != null
            ? subtitle(appLocalizations)
            : value.isEmpty
            ? appLocalizations.none
            : appLocalizations.itemsCount(value.length),
      ),
      widget: ListEditView(
        title: label,
        description: description?.call(appLocalizations),
        items: value,
        itemMaxLength: itemMaxLength,
        confirmAdded: confirmAdded,
        itemValidator: itemValidator == null
            ? null
            : (item) => itemValidator(item, appLocalizations),
        titleBuilder: (item) => Text(item),
        subtitleBuilder: itemSubtitle == null
            ? null
            : (item) => switch (itemSubtitle(item, appLocalizations)) {
                final text? => Text(text),
                null => null,
              },
      ),
      onChanged: (items) {
        if (items is! List) {
          return;
        }
        final next = List<String>.from(items);
        if (!listEquals(next, value)) {
          onChanged(ref, next);
        }
      },
    );
  }
}

class ListEditView extends ConsumerStatefulWidget {
  final String title;
  final String? description;
  final List<String> items;
  final Widget Function(String item) titleBuilder;
  final Widget? Function(String item)? subtitleBuilder;
  final int? itemMaxLength;
  final String? Function(String item)? itemValidator;

  /// Asked before entries the user adds join the list; those it refuses do not.
  final Future<bool> Function(List<String> added)? confirmAdded;

  const ListEditView({
    super.key,
    required this.title,
    this.description,
    required this.items,
    required this.titleBuilder,
    this.subtitleBuilder,
    this.itemMaxLength,
    this.itemValidator,
    this.confirmAdded,
  });

  @override
  ConsumerState<ListEditView> createState() => _ListEditViewState();
}

class _ListEditViewState extends ConsumerState<ListEditView> {
  late final _initialEntries = List.of(widget.items);
  late List<String> _entries = _initialEntries;
  final _selectionKey = uniqueId;

  void _handleReorder(int oldIndex, int newIndex) {
    _entries = _entries.copyAndReorder(oldIndex, newIndex);
    setState(() {});
  }

  void _handleSelected(String entry) {
    ref.read(itemsProvider(_selectionKey).notifier).update((state) {
      final newState = Set<String>.from(state)..addOrRemove(entry);
      return newState;
    });
  }

  void _handleSelectAll() {
    final ids = _entries.toSet();
    ref.read(itemsProvider(_selectionKey).notifier).update((selected) {
      return selected.containsAll(ids) ? {} : ids;
    });
  }

  Future<void> _handleAdd() async {
    final added = await _showEntryEditor(null);
    if (!mounted || added == null) return;
    _entries = [..._entries, added];
    setState(() {});
  }

  Future<void> _handleQuickEdit() {
    final entries = _entries;
    return showListQuickEdit(
      context,
      title: widget.title,
      items: entries,
      itemMaxLength: widget.itemMaxLength,
      itemValidator: widget.itemValidator,
      onChanged: (next) => _confirmQuickEdit(entries, next),
    );
  }

  Future<void> _handleEdit(String entry) async {
    final next = await _showEntryEditor(entry);
    if (!mounted || next == null) return;
    _entries = [
      for (final current in _entries)
        if (current == entry) next else current,
    ];
    setState(() {});
  }

  Future<void> _handleDelete() async {
    final res = await dialogs.showMessage(
      message: TextSpan(
        text: context.appLocalizations.deleteMultipTip(widget.title),
      ),
      destructive: true,
      confirmText: context.appLocalizations.delete,
    );
    if (res != true || !mounted) {
      return;
    }
    final selected = ref.read(itemsProvider(_selectionKey));
    _entries = _entries.where((entry) => !selected.contains(entry)).toList();
    ref.read(itemsProvider(_selectionKey).notifier).value = {};
    setState(() {});
  }

  void _handleSave() {
    Navigator.of(context).pop(_entries);
  }

  Future<void> _handleBack() async {
    final res = await dialogs.showSaveChanges();
    if (res == null || !mounted) {
      return;
    }
    if (res) {
      _handleSave();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleReset() async {
    final res = await dialogs.showMessage(
      message: TextSpan(text: context.appLocalizations.resetPageChangesTip),
      destructive: true,
      confirmText: context.appLocalizations.reset,
    );
    if (!mounted || res != true) {
      return;
    }
    _entries = _initialEntries;
    setState(() {});
  }

  Future<String?> _showEntryEditor(String? entry) async {
    final next = await showListEntryDialog(
      context,
      entries: _entries,
      entry: entry,
      itemMaxLength: widget.itemMaxLength,
      itemValidator: widget.itemValidator,
    );
    final confirm = widget.confirmAdded;
    if (next == null || next == entry || confirm == null) {
      return next;
    }
    return await confirm([next]) ? next : null;
  }

  Future<void> _confirmQuickEdit(
    List<String> before,
    List<String> after,
  ) async {
    final added = [
      for (final entry in after)
        if (!before.contains(entry)) entry,
    ];
    final confirm = widget.confirmAdded;
    if (added.isEmpty || confirm == null || await confirm(added)) {
      if (mounted) {
        setState(() => _entries = after);
      }
      return;
    }
    throw const QuickEditCancelled();
  }

  Widget? _buildSubtitle(String entry) {
    if (widget.itemValidator?.call(entry) case final error?) {
      return Text(error, style: TextStyle(color: context.colorScheme.error));
    }
    return widget.subtitleBuilder?.call(entry);
  }

  Widget _buildEntry({
    required String entry,
    required int index,
    required int length,
    required bool isSelected,
    required bool isEditing,
  }) {
    final position = ItemPosition.get(index, length);
    return ReorderDragStartListener(
      key: ValueKey(entry),
      index: index,
      child: ItemPositionProvider(
        position: position,
        child: SelectedDecorationListItem(
          title: widget.titleBuilder(entry),
          subtitle: _buildSubtitle(entry),
          isSelected: isSelected,
          isEditing: isEditing,
          onSelected: () {
            _handleSelected(entry);
          },
          onPressed: () {
            _handleEdit(entry);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final selected = ref.watch(itemsProvider(_selectionKey));
    final isEditing = selected.isNotEmpty;
    final hasChanges = !stringListEquality.equals(_entries, _initialEntries);
    return PopGuard(
      onPop: isEditing
          ? (_) {
              ref.read(itemsProvider(_selectionKey).notifier).value = {};
              return false;
            }
          : hasChanges
          ? (_) {
              _handleBack();
              return false;
            }
          : null,
      child: Scaffold(
        title: widget.title,
        confirmationAction: !isEditing && hasChanges
            ? IconButtonData(
                glyph: AppGlyphs.check,
                onPressed: _handleSave,
                tooltip: appLocalizations.save,
              )
            : null,
        selectionActions: [
          if (isEditing) ...[
            IconButtonData(
              glyph: AppGlyphs.delete,
              tooltip: appLocalizations.delete,
              onPressed: _handleDelete,
            ),
            IconButtonData(
              glyph: AppGlyphs.selectAll,
              tooltip: appLocalizations.selectAll,
              onPressed: _handleSelectAll,
            ),
          ],
        ],
        iconActions: [
          if (!isEditing && hasChanges)
            IconButtonData(
              glyph: AppGlyphs.reset,
              tooltip: appLocalizations.reset,
              onPressed: _handleReset,
            ),
        ],
        actions: [
          if (!isEditing)
            _AddAction(onAdd: _handleAdd, onQuickEdit: _handleQuickEdit),
        ],
        body: NullStatusSwitcher(
          isEmpty: _entries.isEmpty,
          nullStatus: NullStatus(
            label: appLocalizations.noData,
            description: widget.description,
            illustration: NullStatusIllustration.data,
          ),
          child: PrismReorderableListView(
            padding: context.listInsets.page(
              top: context.contentTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            itemCount: _entries.length,
            footer: widget.description,
            itemBuilder: (context, index) {
              final entry = _entries[index];
              return _buildEntry(
                entry: entry,
                index: index,
                length: _entries.length,
                isSelected: selected.contains(entry),
                isEditing: isEditing,
              );
            },
            proxyDecorator: (child, index, animation) {
              final entry = _entries[index];
              return commonProxyDecorator(
                _buildEntry(
                  entry: entry,
                  index: index,
                  length: _entries.length,
                  isSelected: selected.contains(entry),
                  isEditing: isEditing,
                ),
                index,
                animation,
              );
            },
            onReorderItem: _handleReorder,
          ),
        ),
      ),
    );
  }
}

Future<String?> showListEntryDialog(
  BuildContext context, {
  required List<String> entries,
  String? entry,
  int? itemMaxLength,
  String? Function(String item)? itemValidator,
}) {
  final appLocalizations = context.appLocalizations;
  final label = appLocalizations.value;

  String? validator(String? value) {
    final parsed = parseListInput(value ?? '', maxLength: itemMaxLength);
    if (!parsed.isValid) {
      return appLocalizations.maxLengthTip(label, itemMaxLength!);
    }
    if (parsed.entries.isEmpty) {
      return appLocalizations.emptyTip(label);
    }
    if (parsed.entries.length > 1) {
      return appLocalizations.singleValueTip(label);
    }
    final next = parsed.entries.single;
    if (next != entry && entries.contains(next)) {
      return appLocalizations.existsTip(label);
    }
    return itemValidator?.call(next);
  }

  return dialogs.showCommonDialog<String>(
    child: EntryDialog<String>(
      title: entry == null ? appLocalizations.add : appLocalizations.edit,
      valueField: Field(label: label, value: entry ?? '', validator: validator),
      valueMaxLength: itemMaxLength,
      toEntry: (value) => parseListInput(value).entries.single,
    ),
  );
}

class _AddAction extends StatelessWidget {
  final VoidCallback onAdd;
  final VoidCallback onQuickEdit;

  const _AddAction({required this.onAdd, required this.onQuickEdit});

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return PopupAnchor(
      targetBuilder: (open) => AppBarActionButton(
        data: IconButtonData(
          glyph: AppGlyphs.addCircle,
          onPressed: open,
          tooltip: appLocalizations.add,
        ),
      ),
      popupBuilder: (_) => PopupMenu(
        items: [
          PopupMenuItem(
            glyph: AppGlyphs.add,
            label: appLocalizations.add,
            onPressed: onAdd,
          ),
          PopupMenuItem(
            glyph: AppGlyphs.compose,
            label: appLocalizations.quickEdit,
            onPressed: onQuickEdit,
          ),
        ],
      ),
    );
  }
}
