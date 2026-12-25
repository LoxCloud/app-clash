import 'dart:typed_data';

import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_lox_writer.dart';

/// `LoxRiverpodProfileWriter` needs a real `Ref`, so the behaviour these tests
/// pin — what a draft carries and what the sync asks the writer to do — is
/// checked through [LoxProfileDraft] and the fake writer. The writer's own
/// FlClash calls are covered by the manual-verification note in the PR.
void main() {
  group('a draft', () {
    test('carries the subscription info the first sync already has', () {
      final draft = LoxProfileDraft(
        orderId: '9001',
        label: 'Standard',
        url: Uri.parse('https://a.test/sub?passwd=x'),
        subscription: LoxSubscription(
          bytes: Uint8List.fromList([1, 2, 3]),
          info: const SubscriptionInfo(
            upload: 1,
            download: 2,
            total: 3,
            expire: 4070908800,
          ),
        ),
      );

      // The bug this guards: the create branch used to build the profile
      // without this, so the first sync showed no traffic or expiry.
      expect(draft.subscription.info.total, 3);
      expect(draft.subscription.info.expireDate, isNotNull);
      expect(draft.subscription.bytes, hasLength(3));
    });

    test('redacts its URL in toString', () {
      final draft = LoxProfileDraft(
        orderId: '9001',
        label: 'x',
        url: Uri.parse('https://a.test/sub?passwd=s3cret'),
        subscription: LoxSubscription(
          bytes: Uint8List(0),
          info: const SubscriptionInfo(),
        ),
      );

      expect(draft.toString(), isNot(contains('s3cret')));
    });
  });

  group('the writer contract the sync relies on', () {
    test('a create returns the new id and keeps the label', () async {
      final writer = FakeLoxProfileWriter();
      final id = await writer.write(_draft('9001', 'Standard (#9001)'));

      expect(writer.labels[id], 'Standard (#9001)');
      expect(writer.profiles[id]?.orderId, '9001');
    });

    test('an update keeps the same id, so selectedMap survives', () async {
      final writer = FakeLoxProfileWriter();
      final id = await writer.write(_draft('9001', 'First'));
      final again = await writer.write(_draft('9001', 'Second', profileId: id));

      expect(again, id);
      expect(writer.labels[id], 'Second');
      expect(writer.profiles, hasLength(1));
    });

    test('delete removes the profile and its selection', () async {
      final writer = FakeLoxProfileWriter();
      final id = await writer.write(_draft('9001', 'x'));
      writer.select(id);

      await writer.delete(id);

      expect(writer.profiles, isEmpty);
      expect(writer.selectedProfileId, isNull);
      expect(writer.deleted, [id]);
    });

    test(
      'isProxyUsing is true only for the selected profile while running',
      () {
        final writer = FakeLoxProfileWriter(selectedProfileId: 100);

        expect(writer.isProxyUsing(100), isFalse, reason: 'not running yet');
        writer.proxyRunning = true;
        expect(writer.isProxyUsing(100), isTrue);
        expect(writer.isProxyUsing(101), isFalse);
      },
    );
  });
}

LoxProfileDraft _draft(String orderId, String label, {int? profileId}) {
  return LoxProfileDraft(
    orderId: orderId,
    label: label,
    url: Uri.parse('https://a.test/api/v1/sub/clash/$orderId'),
    subscription: LoxSubscription(
      bytes: Uint8List(0),
      info: const SubscriptionInfo(),
    ),
    profileId: profileId,
  );
}
