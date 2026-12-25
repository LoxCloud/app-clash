import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/release_version.dart';

/// What an update source answers: the release to offer, or nothing when the
/// running build is current.
///
/// Upstream FlClash asked GitHub Releases directly, which [repository] names.
/// LoxCloud is a private repository with no public releases, so that path is
/// gone: [loxUpdateChecker] is the single seam a future backend
/// `ClientService/CheckUpdate` plugs into.
sealed class LoxUpdate {
  const LoxUpdate();
}

/// A newer release is available.
final class LoxUpdateAvailable extends LoxUpdate {
  const LoxUpdateAvailable({
    required this.version,
    this.notes = '',
    this.downloadUrl,
  });

  /// The release version, without a leading `v`.
  final ReleaseVersion version;

  /// Release notes, as the source formats them. Empty when it sends none.
  final String notes;

  /// Where to fetch the build. Null leaves the install to a page the checker
  /// opens itself.
  final Uri? downloadUrl;
}

/// The running build is the newest one.
final class LoxUpdateCurrent extends LoxUpdate {
  const LoxUpdateCurrent();
}

/// The source could not be reached or did not answer in a form we understand.
final class LoxUpdateUnavailable extends LoxUpdate {
  const LoxUpdateUnavailable({this.reason = ''});

  /// A message safe to log. Never carries a credential.
  final String reason;
}

/// The seam between the app and whatever answers "is there a newer build?".
///
/// Implementations must not touch the network when the app is built to avoid
/// it; the shipped [DisabledLoxUpdateChecker] is a pure no-op, so no build of
/// LoxCloud can reach `api.github.com` or `github.com/concord-net/FlClash` to
/// update itself over the upstream project.
abstract interface class LoxUpdateChecker {
  /// Whether this build has an update source at all. False for every build
  /// today, which is what hides the About page's check button.
  bool get isEnabled;

  /// Asks the source. Must not throw: failures come back as
  /// [LoxUpdateUnavailable] so the caller has one shape to handle.
  Future<LoxUpdate> check();
}

/// The checker every LoxCloud build ships with: it answers "nothing" without
/// making a request.
///
/// Upstream's GitHub self-update is deliberately not reachable from here. A
/// LoxCloud install must never be replaced by an upstream `concord-net/FlClash`
/// build, so this stays the default until the backend serves
/// `ClientService/CheckUpdate`.
final class DisabledLoxUpdateChecker implements LoxUpdateChecker {
  const DisabledLoxUpdateChecker();

  @override
  bool get isEnabled => false;

  @override
  Future<LoxUpdate> check() async => const LoxUpdateCurrent();
}

/// The checker the app uses. Swapped in tests, and later by a checker that
/// talks to the backend.
LoxUpdateChecker loxUpdateChecker = const DisabledLoxUpdateChecker();

/// The project page an About link opens, kept so the GPL-3.0 attribution can
/// point at the upstream sources this app derives from.
const upstreamRepository = repository;
