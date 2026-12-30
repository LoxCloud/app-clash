import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class LicenseView extends StatefulWidget {
  const LicenseView({super.key});

  @override
  State<LicenseView> createState() => _LicenseViewState();
}

class _LicenseViewState extends State<LicenseView> {
  late final _paragraphs = rootBundle
      .loadString('LICENSE')
      .then((text) => text.trimRight().split(RegExp(r'\n\s*\n')));

  @override
  Widget build(BuildContext context) {
    final style = AppTextStyle.footnote
        .of(context)
        .copyWith(color: context.colorScheme.onSurfaceVariant, height: 1.5);
    return Scaffold(
      title: context.appLocalizations.openSourceLicense,
      body: FutureBuilder(
        future: _paragraphs,
        builder: (context, snapshot) {
          final paragraphs = snapshot.data ?? const <String>[];
          return PrismListView(
            padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
              top: context.contentTopPadding,
              bottom: 32 + context.bottomInset,
            ),
            gap: 12,
            itemCount: paragraphs.length,
            itemBuilder: (_, index) => Text(paragraphs[index], style: style),
          );
        },
      ),
    );
  }
}
