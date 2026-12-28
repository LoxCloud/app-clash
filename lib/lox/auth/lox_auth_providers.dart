import 'package:fl_clash/lox/lox_providers.dart';
import 'package:fl_clash/lox/auth/lox_auth_repository.dart';
import 'package:fl_clash/lox/auth/token_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the session is kept. Tests override this with
/// [InMemoryLoxTokenStore]; the app uses the platform keystore.
final loxTokenStoreProvider = Provider<LoxTokenStore>(
  (ref) => SecureLoxTokenStore(),
);

/// The auth repository, wired to the shared API client.
///
/// It owns the single-flight refresh, so it must be one instance for the whole
/// app: two would each keep their own lock and could redeem the same one-shot
/// refresh token twice. [LoxApiClient]'s refresh hook is this repository's
/// [LoxAuthRepository.refresh], which is how a protected call that sees 401 gets
/// renewed.
final Provider<LoxAuthRepository> loxAuthRepositoryProvider =
    Provider<LoxAuthRepository>((ref) {
      final client = ref.watch(loxApiClientProvider);
      final repository = LoxAuthRepository(
        client: client,
        store: ref.watch(loxTokenStoreProvider),
      );
      ref.onDispose(repository.dispose);
      return repository;
    });

/// The session and user the UI renders, pushed from the repository's stream.
final loxAuthStateProvider = StreamProvider<LoxAuthState>((ref) {
  final repository = ref.watch(loxAuthRepositoryProvider);
  return repository.changes;
});

typedef LoxAccount = ({bool loggedIn, LoxUser? user});

final loxAccountProvider = Provider<LoxAccount>((ref) {
  final auth = ref.watch(loxAuthStateProvider).value;
  final repository = ref.watch(loxAuthRepositoryProvider);
  return (
    loggedIn: auth?.isLoggedIn ?? repository.isLoggedIn,
    user: auth?.user ?? repository.user,
  );
});
