import 'package:fl_clash/lox/proto_json.dart';

/// A post from `api.v1.NewsService`, as Proto3 JSON writes it.
///
/// [content] is plain text: the panel stores what its editor wrote and the web
/// renders it without HTML, so a newline is the only formatting a post carries.
final class LoxNewsPost {
  const LoxNewsPost({
    required this.id,
    this.title = '',
    this.content = '',
    this.author = '',
    this.createdAt,
    this.updatedAt,
    this.publishedAt,
    this.status = LoxNewsStatus.unspecified,
  });

  final String id;
  final String title;
  final String content;
  final String author;

  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Unset on a record written before the field existed.
  final DateTime? publishedAt;

  final LoxNewsStatus status;

  /// The date a post is shown and ordered by: [publishedAt] is the moment the
  /// announcement went live, and a post from before that field only has
  /// [createdAt].
  DateTime? get displayTime => publishedAt ?? createdAt;

  static LoxNewsPost? fromJson(Map<String, Object?> json) {
    final id = _id(json['id']);
    if (id == null) return null;
    return LoxNewsPost(
      id: id,
      title: (protoString(json['title']) ?? '').trim(),
      content: protoString(json['content']) ?? '',
      author: (protoString(json['author']) ?? '').trim(),
      createdAt: protoTimestamp(json['createdAt']),
      updatedAt: protoTimestamp(json['updatedAt']),
      publishedAt: protoTimestamp(json['publishedAt']),
      status: LoxNewsStatus.fromJson(json['status']),
    );
  }

  /// `id` is an `int64`, which Proto3 JSON writes as a string.
  static String? _id(Object? value) {
    return switch (value) {
      final String text when text.isNotEmpty => text,
      final int number => '$number',
      _ => null,
    };
  }

  /// Newest first, and the higher id first within one timestamp.
  static int compareNewestFirst(LoxNewsPost a, LoxNewsPost b) {
    final left = a.displayTime;
    final right = b.displayTime;
    if (left != null && right != null) {
      final byTime = right.compareTo(left);
      if (byTime != 0) return byTime;
    } else if (left != null) {
      return -1;
    } else if (right != null) {
      return 1;
    }
    final leftId = protoInt64(a.id);
    final rightId = protoInt64(b.id);
    if (leftId != null && rightId != null && leftId != rightId) {
      return rightId.compareTo(leftId);
    }
    return b.id.compareTo(a.id);
  }

  @override
  String toString() => 'LoxNewsPost($id)';
}

/// `NewsStatus`, which the backend may send as a number or as the enum name.
enum LoxNewsStatus {
  published('NEWS_STATUS_PUBLISHED', 1),
  draft('NEWS_STATUS_DRAFT', 2),
  archived('NEWS_STATUS_ARCHIVED', 3),

  /// No stored status, which the backend serves as published.
  unspecified('NEWS_STATUS_UNSPECIFIED', 0),

  /// A status from a newer backend, kept apart from [unspecified] because it
  /// may be a draft state rather than an old record.
  unknown('NEWS_STATUS_UNKNOWN', -1);

  const LoxNewsStatus(this.wireName, this.code);

  final String wireName;
  final int code;

  static LoxNewsStatus fromJson(Object? value) {
    final code = protoInt64(value);
    if (code != null) {
      for (final status in values) {
        if (status.code == code) return status;
      }
      return unknown;
    }
    final name = protoString(value);
    if (name == null) return unspecified;
    for (final status in values) {
      if (status.wireName == name) return status;
    }
    return unknown;
  }
}
