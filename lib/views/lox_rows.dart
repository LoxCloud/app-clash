import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';

class LoxErrorRow extends StatelessWidget {
  const LoxErrorRow({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return ListItem(
      leading: GlyphIcon(AppGlyphs.warning, color: context.colorScheme.error),
      title: Text(message),
      subtitle: onRetry == null ? null : Text(context.appLocalizations.retry),
      onTap: onRetry,
    );
  }
}

class LoxChoiceRow extends StatelessWidget {
  const LoxChoiceRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: ListItem(
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: selected ? const SelectionCheck() : null,
        onTap: onTap,
      ),
    );
  }
}

class LoxPaySection extends StatelessWidget {
  const LoxPaySection({
    super.key,
    required this.label,
    required this.busy,
    required this.error,
    required this.onPay,
  });

  final String label;
  final bool busy;
  final String? error;

  final Future<void> Function()? onPay;

  @override
  Widget build(BuildContext context) {
    final onPay = this.onPay;
    return generateSection(
      items: [
        if (error case final error?) LoxErrorRow(message: error),
        if (onPay != null)
          ListItem(
            leading: const GlyphIcon(AppGlyphs.checkCircle),
            title: Text(busy ? context.appLocalizations.loxWorking : label),
            onTap: busy ? null : () => unawaited(onPay()),
          ),
      ],
    );
  }
}
