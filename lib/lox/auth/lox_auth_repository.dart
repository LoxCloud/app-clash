import 'dart:async';

import 'package:fl_clash/lox/lox.dart';

/// The LoxCloud user `api.v1.UserService/GetMe` returns.
final class LoxUser {
  const LoxUser({
    required this.id,
    required this.email,
    this.name = '',
    this.money,
    this.role = '',
    this.avatar = '',
    this.isEmailVerify = false,
    this.is2faEnabled = false,
    this.telegramBound = false,
    this.channel = '',
    this.refBy = '',
  });

  final String id;
  final String email;
  final String name;

  /// The account balance, in whatever unit the backend reports.
  final num? money;

  final String role;
  final String avatar;
  final bool isEmailVerify;
  final bool is2faEnabled;
  final bool telegramBound;
  final String channel;
  final String refBy;

  /// The name to show: the chosen one, else the email's local part.
  String get displayName => name.isNotEmpty
      ? name
      : (email.contains('@') ? email.split('@').first : email);

  static LoxUser? fromResponse(Map<String, Object?> body) {
    final user = protoMessage(body['user']);
    // `id` is an int64, which Proto3 JSON writes as a string but an encoder may
    // write as a number; both are accepted, as `LoxOrder._id` does.
    final id = switch (user['id']) {
      final String text when text.isNotEmpty => text,
      final int number => '$number',
      _ => null,
    };
    final email = protoString(user['email']);
    if (id == null || email == null) return null;
    return LoxUser(
      id: id,
      email: email,
      name: protoString(user['name']) ?? '',
      money: switch (user['money']) {
        final num value => value,
        final String text => num.tryParse(text),
        _ => null,
      },
      role: protoString(user['role']) ?? '',
      avatar: protoString(user['avatar']) ?? '',
      isEmailVerify: protoBool(user['isEmailVerify']) ?? false,
      is2faEnabled: protoBool(user['is2faEnabled']) ?? false,
      telegramBound: protoBool(user['telegramBound']) ?? false,
      channel: protoString(user['channel']) ?? '',
      refBy: protoString(user['refBy']) ?? '',
    );
  }

  @override
  String toString() => 'LoxUser($id, $email)';
}

/// Why a login attempt did not produce a session.
enum LoxAuthFailure {
  /// The email and password do not match.
  badCredentials,

  /// The account needs a TOTP code, or the one sent was wrong.
  twoFactorRequired,
  invalidTwoFactorCode,

  /// Too many attempts; the backend limits five a minute per email.
  rateLimited,

  /// The backend was unreachable, or answered something unexpected.
  unavailable,
}

/// A login that needs more than one round trip.
sealed class LoxLoginResult {
  const LoxLoginResult();
}

final class LoxLoginSuccess extends LoxLoginResult {
  const LoxLoginSuccess(this.session, this.user);

  final LoxSession session;
  final LoxUser? user;
}

/// The account has 2FA on and wants a code. Resubmit with [code].
final class LoxLoginNeedsTwoFactor extends LoxLoginResult {
  const LoxLoginNeedsTwoFactor({this.message = ''});

  final String message;
}

final class LoxLoginFailed extends LoxLoginResult {
  const LoxLoginFailed(this.failure, {this.message = ''});

  final LoxAuthFailure failure;
  final String message;
}

/// Called after the local session is gone, so a feature can drop what it kept.
///
/// Stage 4 registers one to stop the managed proxy and delete the managed
/// profiles. It runs on every logout, including one the backend never saw, and
/// a failure in one hook must not stop the others.
typedef LoxLogoutHook = Future<void> Function();

/// Owns the session, the single-flight refresh, and login/logout.
///
/// The refresh lock is the important part. The backend deletes a refresh token
/// the moment it is redeemed, with no grace period, so two concurrent refreshes
/// would make the second one fail and log the user out. Every caller that needs
/// a new token waits on the same [Future].
///
/// Not `final`: a widget test seeds a signed-in page by overriding the
/// repository with one whose session is already in place, because a real socket
/// does not complete inside `testWidgets`' fake-async zone. The HTTP paths are
/// covered by `test/lox/auth/`, which runs as plain `test()`.
class LoxAuthRepository {
  LoxAuthRepository({
    required LoxApiClient client,
    required LoxTokenStore store,
    DateTime Function()? now,
  }) : _client = client,
       _store = store,
       _now = now ?? DateTime.now;

  static const _authService = 'api.v1.AuthService';
  static const _userService = 'api.v1.UserService';

  /// How long before expiry an access token is refreshed proactively.
  static const refreshWindow = Duration(minutes: 2);

  final LoxApiClient _client;
  final LoxTokenStore _store;
  final DateTime Function() _now;

  LoxSession? _session;
  LoxUser? _user;
  final _logoutHooks = <LoxLogoutHook>[];

  /// The in-flight refresh, shared by every caller that needs one.
  Future<LoxSession?>? _refreshInFlight;

  /// Notifies the UI when the session or the user changes.
  final _changes = StreamController<LoxAuthState>.broadcast();
  Stream<LoxAuthState> get changes => _changes.stream;

  LoxSession? get session => _session;
  LoxUser? get user => _user;
  bool get isLoggedIn => _session != null;

  /// The current state, for a listener that arrives late.
  LoxAuthState get state => LoxAuthState(session: _session, user: _user);

  /// Registers a hook to run after the session is cleared. Returns a function
  /// that removes it again.
  void Function() addLogoutHook(LoxLogoutHook hook) {
    _logoutHooks.add(hook);
    return () => _logoutHooks.remove(hook);
  }

  /// Loads a stored session at startup and makes it usable.
  ///
  /// A session whose access token is expired, or about to expire, is refreshed
  /// before anything reads it — through the same single-flight lock, so a
  /// concurrent caller shares that one refresh. A refresh token the backend
  /// rejects ends the session rather than leaving a half state.
  Future<LoxUser?> restore() async {
    final stored = await _store.read();
    if (stored == null) {
      _emit();
      return null;
    }
    if (stored.isRefreshExpired(_now())) {
      await _clearSession();
      return null;
    }
    _session = stored;
    if (stored.isAccessExpiring(_now(), window: refreshWindow)) {
      final renewed = await refresh();
      if (renewed == null) {
        // refresh() already cleared the session when the backend refused it.
        return null;
      }
    }
    _emit();
    return loadUser();
  }

  /// Reads the stored session without a request, for the gate that decides
  /// which page a launch opens on. Null when nothing is stored, when the
  /// refresh token has expired, or when the keystore cannot be read.
  ///
  /// The token is not made usable here: [restore] is what refreshes an access
  /// token that is about to expire and ends a session the backend refuses.
  Future<LoxSession?> peekStoredSession() async {
    try {
      final stored = await _store.read();
      if (stored == null || stored.isRefreshExpired(_now())) return null;
      return stored;
    } catch (_) {
      return null;
    }
  }

  /// Logs in with a password, and with a TOTP code when the account needs one.
  ///
  /// Returns [LoxLoginNeedsTwoFactor] when the backend asks for a code, so the
  /// caller can show the TOTP step; submitting again with [mfaCode] completes
  /// it. A wrong code keeps the caller on that step.
  Future<LoxLoginResult> login({
    required String email,
    required String password,
    String? mfaCode,
  }) async {
    final body = <String, Object?>{
      'email': email.trim(),
      'password': password,
      if (mfaCode != null && mfaCode.isNotEmpty) 'mfaCode': mfaCode.trim(),
    };
    final Map<String, Object?> response;
    try {
      // No refresh: Auth is how a session starts, and it has no token yet.
      response = await _client.unary(
        _authService,
        'Auth',
        body: body,
        allowRefresh: false,
      );
    } on LoxRpcException catch (error) {
      return _loginFailure(
        error,
        hasCode: mfaCode != null && mfaCode.isNotEmpty,
      );
    }
    final session = LoxSession.fromAuthResponse(response);
    if (session == null) {
      return const LoxLoginFailed(
        LoxAuthFailure.unavailable,
        message: 'the server answered without a session',
      );
    }
    await _adopt(session);
    final user = await loadUser();
    return LoxLoginSuccess(session, user);
  }

  /// Runs `GetMe` with the current access token and stores the answer.
  ///
  /// The client already retries once through the refresh lock when a call comes
  /// back `unauthenticated`, so this does not refresh again on top of that: a
  /// second round would redeem the one-shot refresh token twice for one user
  /// action, and the backend deletes it on first use.
  Future<LoxUser?> loadUser() async {
    final current = _session;
    if (current == null) return null;
    try {
      final body = await _client.unary(
        _userService,
        'GetMe',
        accessToken: current.accessToken,
      );
      final user = LoxUser.fromResponse(body);
      _user = user;
      _emit();
      return user;
    } on LoxRpcException {
      // A refused token has already been through the lock; the session is
      // either renewed by now or gone. Either way there is nothing to add here.
      return null;
    }
  }

  /// The single-flight refresh.
  ///
  /// Every concurrent caller shares one [Future], so the backend sees exactly
  /// one `RefreshToken` call — which is what its one-shot rotation requires.
  /// A refusal ends the session; a transport failure keeps it, because the
  /// token may still be good once the network comes back.
  Future<LoxSession?> refresh() {
    return _refreshInFlight ??= _refreshOnce().whenComplete(
      () => _refreshInFlight = null,
    );
  }

  Future<LoxSession?> _refreshOnce() async {
    final current = _session;
    if (current == null) return null;
    if (current.isRefreshExpired(_now())) {
      await _clearSession();
      return null;
    }
    final Map<String, Object?> response;
    try {
      // No refresh: this call *is* the refresh, so letting it trigger one
      // would have it await the future it is running inside.
      response = await _client.unary(
        _authService,
        'RefreshToken',
        body: {'refreshToken': current.refreshToken},
        allowRefresh: false,
      );
    } on LoxRpcException catch (error) {
      if (error.isTransportFailure) {
        // The token was not necessarily rejected; do not log the user out over
        // a dead connection. The next call tries again.
        return null;
      }
      // Both of these mean the refresh token is gone: the backend answers a
      // used-up or expired one with invalid_argument, not unauthenticated.
      if (error.connectCode == LoxConnectCode.unauthenticated ||
          error.connectCode == LoxConnectCode.invalidArgument) {
        await _clearSession();
      }
      return null;
    }
    final renewed = LoxSession.fromAuthResponse(response);
    if (renewed == null) return null;
    await _adopt(renewed);
    return renewed;
  }

  /// Logs out: tells the backend, then clears everything locally regardless.
  ///
  /// The backend reads `token` from the JSON body, not from the Authorization
  /// header, so both tokens go in the body explicitly. A failure — an expired
  /// token, a dead network — never stops the local cleanup, and never stops the
  /// logout hooks Stage 4 registers.
  Future<void> logout() async {
    final current = _session;
    if (current != null) {
      try {
        await _client.unary(
          _authService,
          'Logout',
          body: {
            'token': current.accessToken,
            'refreshToken': current.refreshToken,
          },
          // No refresh: the session is being thrown away, so a renewal would
          // only mint a token nothing will use.
          allowRefresh: false,
        );
      } on LoxRpcException {
        // Best effort by contract: the local session is going either way.
      }
    }
    await _clearSession();
  }

  Future<void> _adopt(LoxSession session) async {
    _session = session;
    await _store.write(session);
    _emit();
  }

  /// Drops the session from memory and the keystore, then runs the hooks.
  Future<void> _clearSession() async {
    _session = null;
    _user = null;
    await _store.clear();
    _emit();
    // The hooks always run, even with no session in memory. A container that
    // was just built has not restored yet, so its `_session` is null — but a
    // managed profile from a previous run may still be on disk, and this is the
    // only thing that deletes it.
    for (final hook in List<LoxLogoutHook>.of(_logoutHooks)) {
      try {
        await hook();
      } catch (_) {
        // One feature failing to clean up must not stop the rest, and must not
        // leave the user logged in.
      }
    }
  }

  LoxLoginResult _loginFailure(LoxRpcException error, {required bool hasCode}) {
    // The backend has no business codes for these yet; it answers
    // invalid_argument with a fixed message. A bizCode, when one appears, wins
    // over the message so a future backend needs no client change.
    if (error.bizCode case final code?) {
      return switch (code) {
        1001 => const LoxLoginFailed(LoxAuthFailure.badCredentials),
        1002 => const LoxLoginFailed(LoxAuthFailure.badCredentials),
        _ => _loginFailureByMessage(error, hasCode: hasCode),
      };
    }
    return _loginFailureByMessage(error, hasCode: hasCode);
  }

  LoxLoginResult _loginFailureByMessage(
    LoxRpcException error, {
    required bool hasCode,
  }) {
    if (error.isTransportFailure) {
      return LoxLoginFailed(LoxAuthFailure.unavailable, message: error.message);
    }
    return switch (error.message) {
      '2fa code is required' => const LoxLoginNeedsTwoFactor(
        message: '2fa code is required',
      ),
      'invalid 2fa code' => const LoxLoginFailed(
        LoxAuthFailure.invalidTwoFactorCode,
        message: 'invalid 2fa code',
      ),
      'too many requests' => const LoxLoginFailed(
        LoxAuthFailure.rateLimited,
        message: 'too many requests',
      ),
      'password not match' => const LoxLoginFailed(
        LoxAuthFailure.badCredentials,
        message: 'password not match',
      ),
      _ when hasCode => LoxLoginFailed(
        LoxAuthFailure.invalidTwoFactorCode,
        message: error.message,
      ),
      _ => LoxLoginFailed(LoxAuthFailure.unavailable, message: error.message),
    };
  }

  void _emit() {
    if (_changes.isClosed) return;
    _changes.add(LoxAuthState(session: _session, user: _user));
  }

  Future<void> dispose() async {
    await _changes.close();
  }
}

/// What the UI shows: whether anyone is logged in, and who.
final class LoxAuthState {
  const LoxAuthState({this.session, this.user});

  final LoxSession? session;
  final LoxUser? user;

  bool get isLoggedIn => session != null;

  @override
  String toString() => 'LoxAuthState(loggedIn: $isLoggedIn, user: $user)';
}
