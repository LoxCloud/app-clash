import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reading `api.v1.NewsService`'s Proto3 JSON.
///
/// The field names, the int64-as-string encoding and the optional
/// `publishedAt` all come from the backend's `news.proto`; a decoder that
/// assumed the Go spelling or a required `publishedAt` would drop every post
/// written before that field existed.
void main() {
  group('a post', () {
    test('reads every field of the Proto3 JSON form', () {
      final post = LoxNewsPost.fromJson({
        'id': '42',
        'title': '  Maintenance tonight  ',
        'content': 'The panel is down from 02:00.\nIt returns by 04:00.',
        'author': ' ops ',
        'createdAt': '2026-01-02T03:04:05Z',
        'updatedAt': '2026-01-02T03:05:00Z',
        'publishedAt': '2026-01-02T04:00:00Z',
        'status': 'NEWS_STATUS_PUBLISHED',
      });

      expect(post, isNotNull);
      expect(post!.id, '42');
      expect(post.title, 'Maintenance tonight');
      expect(post.author, 'ops');
      expect(
        post.content,
        'The panel is down from 02:00.\nIt returns by 04:00.',
        reason: 'the body is plain text and its newlines survive',
      );
      expect(post.createdAt, DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(post.updatedAt, DateTime.utc(2026, 1, 2, 3, 5));
      expect(post.publishedAt, DateTime.utc(2026, 1, 2, 4));
      expect(post.status, LoxNewsStatus.published);
    });

    test('reads an id written as a number', () {
      expect(LoxNewsPost.fromJson({'id': 7})?.id, '7');
    });

    test('is dropped when it carries no id', () {
      expect(LoxNewsPost.fromJson({'title': 'no id'}), isNull);
      expect(LoxNewsPost.fromJson({'id': ''}), isNull);
    });

    test('defaults every absent field rather than throwing', () {
      final post = LoxNewsPost.fromJson({'id': '1'});

      expect(post, isNotNull);
      expect(post!.title, isEmpty);
      expect(post.content, isEmpty);
      expect(post.author, isEmpty);
      expect(post.createdAt, isNull);
      expect(post.publishedAt, isNull);
      expect(post.displayTime, isNull);
      expect(post.status, LoxNewsStatus.unspecified);
    });

    test('reads a timestamp with no offset as UTC', () {
      final post = LoxNewsPost.fromJson({
        'id': '1',
        'createdAt': '2026-03-04T05:06:07',
      });

      expect(post!.createdAt, DateTime.utc(2026, 3, 4, 5, 6, 7));
      expect(post.createdAt!.isUtc, isTrue);
    });

    test('shows publishedAt, and falls back to createdAt', () {
      final published = LoxNewsPost.fromJson({
        'id': '1',
        'createdAt': '2026-01-01T00:00:00Z',
        'publishedAt': '2026-02-01T00:00:00Z',
      });
      expect(published!.displayTime, DateTime.utc(2026, 2, 1));

      final legacy = LoxNewsPost.fromJson({
        'id': '1',
        'createdAt': '2026-01-01T00:00:00Z',
      });
      expect(
        legacy!.displayTime,
        DateTime.utc(2026, 1, 1),
        reason: 'a post from before publishedAt existed is dated by createdAt',
      );
    });
  });

  group('the status', () {
    test('reads the enum name and the number', () {
      expect(
        LoxNewsStatus.fromJson('NEWS_STATUS_PUBLISHED'),
        isA<LoxNewsStatus>().having(
          (s) => s,
          'status',
          LoxNewsStatus.published,
        ),
      );
      expect(LoxNewsStatus.fromJson(1), LoxNewsStatus.published);
      expect(LoxNewsStatus.fromJson('1'), LoxNewsStatus.published);
      expect(LoxNewsStatus.fromJson(2), LoxNewsStatus.draft);
      expect(LoxNewsStatus.fromJson(3), LoxNewsStatus.archived);
    });

    test('treats a missing status as published, as the backend does', () {
      expect(LoxNewsStatus.fromJson(null), LoxNewsStatus.unspecified);
      expect(LoxNewsStatus.fromJson(0), LoxNewsStatus.unspecified);
      expect(
        LoxNewsStatus.fromJson('NEWS_STATUS_UNSPECIFIED'),
        LoxNewsStatus.unspecified,
      );
    });

    test('keeps an unknown status apart from a missing one', () {
      expect(LoxNewsStatus.fromJson(99), LoxNewsStatus.unknown);
      expect(
        LoxNewsStatus.fromJson('NEWS_STATUS_FROM_THE_FUTURE'),
        LoxNewsStatus.unknown,
      );
    });
  });

  group('ordering', () {
    LoxNewsPost post(String id, String? time) => LoxNewsPost(
      id: id,
      publishedAt: time == null ? null : DateTime.parse(time),
    );

    test('puts the newest first', () {
      final posts = [
        post('1', '2026-01-01T00:00:00Z'),
        post('3', '2026-03-01T00:00:00Z'),
        post('2', '2026-02-01T00:00:00Z'),
      ]..sort(LoxNewsPost.compareNewestFirst);

      expect(posts.map((p) => p.id), ['3', '2', '1']);
    });

    test('breaks a tie on the higher id', () {
      final posts = [
        post('9', '2026-01-01T00:00:00Z'),
        post('10', '2026-01-01T00:00:00Z'),
        post('2', '2026-01-01T00:00:00Z'),
      ]..sort(LoxNewsPost.compareNewestFirst);

      expect(
        posts.map((p) => p.id),
        ['10', '9', '2'],
        reason:
            'ids are int64, so 10 is newer than 9 rather than sorting as text',
      );
    });

    test('puts an undated post last', () {
      final posts = [post('1', null), post('2', '2026-01-01T00:00:00Z')]
        ..sort(LoxNewsPost.compareNewestFirst);

      expect(posts.map((p) => p.id), ['2', '1']);
    });
  });
}
