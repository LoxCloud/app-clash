import 'package:fl_clash/lox/lox.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

final class _NoNews extends LoxNewsController {
  @override
  LoxNewsState build() => const LoxNewsState(loaded: true);
}

/// The operator config and the update check, answered without a request.
final quietLoxClient = <Override>[
  loxClientConfigProvider.overrideWith((ref) => const LoxClientConfig()),
  loxClientUpdateProvider.overrideWith((ref) => null),
];

/// A signed-out account that makes no request and reads no keystore.
final signedOutLox = <Override>[
  loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
  loxNewsStateProvider.overrideWith(_NoNews.new),
  ...quietLoxClient,
];
