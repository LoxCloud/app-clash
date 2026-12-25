import 'package:fl_clash/common/common.dart';
import 'package:flutter_test/flutter_test.dart';

/// Binds an update source for every test in the calling file, and puts the
/// shipped one back afterwards.
///
/// Every LoxCloud build ships [DisabledLoxUpdateChecker], which makes
/// `UpdateAction.checkUpdate` and `testDownload` no-ops so nothing reaches
/// upstream's GitHub releases. A file that covers the update flow itself needs
/// it to run and calls this once inside `main`; the shipped behaviour is
/// covered by `test/providers/lox_update_disabled_test.dart`.
void useEnabledUpdateChecker() {
  late LoxUpdateChecker shipped;
  setUp(() {
    shipped = loxUpdateChecker;
    loxUpdateChecker = const EnabledLoxUpdateChecker();
  });
  tearDown(() => loxUpdateChecker = shipped);
}

/// The checker a future backend `ClientService/CheckUpdate` will supply: it
/// reports that an update source exists. It answers "current" on its own; the
/// flow under test still reaches the network through `request.releaseDio`,
/// which each test replaces with its own adapter.
final class EnabledLoxUpdateChecker implements LoxUpdateChecker {
  const EnabledLoxUpdateChecker();

  @override
  bool get isEnabled => true;

  @override
  Future<LoxUpdate> check() async => const LoxUpdateCurrent();
}
