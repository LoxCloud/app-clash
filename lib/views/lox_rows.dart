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
