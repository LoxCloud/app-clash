import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const loxMinPasswordLength = 8;

final class LoxLogin {
  const LoxLogin({this.device = '', this.place = '', this.time});

  final String device;
  final String place;
  final DateTime? time;

  static LoxLogin fromJson(Map<String, Object?> json) {
    String first(String field, String fallback) =>
        switch (protoString(json[field])) {
          null || '' => protoString(json[fallback]) ?? '',
          final value => value,
        };
    return LoxLogin(
      device: first('device', 'userAgent'),
      place: first('location', 'ip'),
      time: protoUnixTime(json['loginTime']),
    );
  }
}

final class LoxTwoFactorSetup {
  const LoxTwoFactorSetup({
    required this.secret,
    required this.url,
    this.backupCodes = const [],
  });

  final String secret;
  final String url;
  final List<String> backupCodes;

  @override
  String toString() => 'LoxTwoFactorSetup($loxRedacted)';
}

class LoxSecurityActions {
  const LoxSecurityActions(this._ref);

  static const _service = 'UserService';

  final Ref _ref;

  LoxSessionApi get _api => _ref.read(loxSessionApiProvider);
  LoxAuthRepository get _auth => _ref.read(loxAuthRepositoryProvider);

  Future<void> changePassword({
    required String current,
    required String next,
  }) => _api.callOnce(_service, 'UpdatePassword', {
    'oldPassword': current,
    'newPassword': next,
  });

  Future<LoxTwoFactorSetup> startTwoFactor() async {
    final body = await _api.callOnce(_service, 'Enable2FA');
    return LoxTwoFactorSetup(
      secret: protoString(body['secret']) ?? '',
      url: protoString(body['qrCode']) ?? '',
      backupCodes: [
        for (final code in protoList(body['backupCodes'])) ?protoString(code),
      ],
    );
  }

  Future<void> confirmTwoFactor(String code) async {
    await _api.call(_service, 'Verify2FA', {'code': code});
    await _auth.loadUser();
  }

  Future<void> disableTwoFactor(String code) async {
    await _api.call(_service, 'Disable2FA', {'code': code});
    await _auth.loadUser();
  }

  Future<int> signOutOthers() async {
    // The backend keeps the one refresh token it is given. Renewing first means
    // no renewal can replace that token while the call is under way.
    final session = await _auth.refresh();
    if (session == null) {
      throw const LoxRpcException(
        connectCode: LoxConnectCode.unavailable,
        message: '',
        neverSent: true,
      );
    }
    final body = await _api.callOnce(_service, 'RevokeOtherRefreshTokens', {
      'currentRefreshToken': session.refreshToken,
    });
    return protoInt64(body['revokedCount']) ?? 0;
  }
}

final loxSecurityActionsProvider = Provider<LoxSecurityActions>(
  LoxSecurityActions.new,
);

final loxRecentLoginsProvider = FutureProvider.autoDispose<List<LoxLogin>>((
  ref,
) async {
  final body = await ref.watch(loxSessionApiProvider).call(
    'UserService',
    'GetRecentLogins',
    {'limit': 10},
  );
  return [
    for (final item in protoList(body['sessions']))
      LoxLogin.fromJson(protoMessage(item)),
  ];
}, retry: (_, _) => null);
