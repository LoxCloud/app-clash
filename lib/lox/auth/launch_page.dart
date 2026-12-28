import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/auth/lox_auth_repository.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Every tab stays usable signed out: a profile of one's own needs no account.
Future<void> openLoxSignInOnLaunch(ProviderContainer container) async {
  if (container.read(profilesProvider).isNotEmpty) return;
  final session = await container
      .read(loxAuthRepositoryProvider)
      .peekStoredSession();
  if (session != null) return;
  final page = container.read(currentPageLabelProvider.notifier);
  page.toPage(PageLabel.account);
  late final ProviderSubscription<AsyncValue<LoxAuthState>> subscription;
  subscription = container.listen(loxAuthStateProvider, (_, next) {
    if (!(next.value?.isLoggedIn ?? false)) return;
    subscription.close();
    if (container.read(currentPageLabelProvider) == PageLabel.account) {
      page.toPage(PageLabel.dashboard);
    }
  });
}
