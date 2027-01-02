import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/pages/editor.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

/// Thrown by an `apply` the user called off, which keeps the editor open.
class QuickEditCancelled implements Exception {
  const QuickEditCancelled();
}

/// Edits a list as text; a [FormatException] from [apply] reads as
/// [invalidMessage].
Future<void> showQuickEdit(
  BuildContext context, {
  required String title,
  required String content,
  Language language = Language.yaml,
  EditorSchema schema = EditorSchema.config,
  String? invalidMessage,
  required FutureOr<void> Function(String content) apply,
}) {
  final page = EditorPage(
    title: title,
    content: content,
    readOnly: false,
    language: language,
    schema: schema,
    onPop: (_, _, edited) async {
      final next = await edited.readText();
      if (next == content) {
        return true;
      }
      try {
        await apply(next);
        return true;
      } on QuickEditCancelled {
        return false;
      } catch (error) {
        final message = error is FormatException && invalidMessage != null
            ? invalidMessage
            : compactError(error);
        final res = await dialogs.showMessage(
          message: TextSpan(
            text: '$message\n\n${currentAppLocalizations.discardChanges}',
          ),
          destructive: true,
        );
        return res == true;
      }
    },
  );
  return sheetNavigatorOf(context).push(
    context.isMobileView
        ? CardPageRoute(builder: (_) => page)
        : FadePageRoute(builder: (_) => page),
  );
}

const _maxShownIssues = 3;

void _throwIssues<T>(
  ParsedInput<T> parsed,
  String Function(InputIssue issue) messageOf,
) {
  if (parsed.isValid) {
    return;
  }
  throw MessageException(
    parsed.issues
        .take(_maxShownIssues)
        .map(
          (issue) => currentAppLocalizations.lineIssueTip(
            issue.line,
            messageOf(issue),
          ),
        )
        .join('\n'),
  );
}

/// One item a line.
Future<void> showListQuickEdit(
  BuildContext context, {
  required String title,
  required List<String> items,
  int? itemMaxLength,
  String? Function(String item)? itemValidator,
  required FutureOr<void> Function(List<String>) onChanged,
}) {
  return showQuickEdit(
    context,
    title: title,
    content: items.join('\n'),
    language: Language.text,
    apply: (content) async {
      final appLocalizations = currentAppLocalizations;
      final parsed = parseListInput(
        content,
        maxLength: itemMaxLength,
        isValid: itemValidator == null
            ? null
            : (item) => itemValidator(item) == null,
      );
      _throwIssues(
        parsed,
        (issue) => switch (issue.kind) {
          InputIssueKind.invalidValue => itemValidator!(issue.raw)!,
          _ => appLocalizations.maxLengthTip(
            appLocalizations.value,
            itemMaxLength!,
          ),
        },
      );
      await onChanged(parsed.entries);
    },
  );
}
