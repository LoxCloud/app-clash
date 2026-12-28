import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum LoxTicketStatus {
  open('TICKET_STATUS_OPEN'),
  closed('TICKET_STATUS_CLOSED'),
  inProgress('TICKET_STATUS_IN_PROGRESS'),
  replied('TICKET_STATUS_REPLIED'),
  unknown('TICKET_STATUS_UNSPECIFIED');

  const LoxTicketStatus(this.wireName);

  final String wireName;

  static LoxTicketStatus fromJson(Object? value) =>
      values.where((status) => status.wireName == value).firstOrNull ?? unknown;

  String get label {
    final l10n = currentAppLocalizations;
    return switch (this) {
      open => l10n.loxTicketOpen,
      closed => l10n.loxTicketClosed,
      inProgress => l10n.loxTicketInProgress,
      replied => l10n.loxTicketReplied,
      unknown => l10n.loxStatusUnknown,
    };
  }
}

final class LoxTicketPost {
  const LoxTicketPost({
    required this.content,
    required this.fromUser,
    this.createdAt,
    this.files = const [],
  });

  final String content;
  final bool fromUser;
  final DateTime? createdAt;
  final List<Uri> files;
}

final class LoxTicket {
  const LoxTicket({
    required this.id,
    required this.posts,
    this.subject = '',
    this.status = LoxTicketStatus.unknown,
  });

  final String id;
  final String subject;
  final LoxTicketStatus status;

  /// Oldest first, starting with the question.
  final List<LoxTicketPost> posts;

  bool get isClosed => status == LoxTicketStatus.closed;

  DateTime? get lastActivity => posts.last.createdAt;

  static LoxTicket? fromJson(Map<String, Object?> json) {
    final id = protoString(json['id']) ?? '';
    if (id.isEmpty) return null;
    final owner = protoInt64(json['userId']);
    LoxTicketPost post(Map<String, Object?> item, String field) =>
        LoxTicketPost(
          content: (protoString(item[field]) ?? '').trim(),
          fromUser: protoInt64(item['userId']) == owner,
          createdAt: protoUnixTime(item['createdAt']),
          files: [
            for (final file in protoList(item['files']))
              if (Uri.tryParse(protoString(protoMessage(file)['url']) ?? '')
                  case final uri? when uri.scheme == 'https')
                uri,
          ],
        );
    return LoxTicket(
      id: id,
      subject: (protoString(json['subject']) ?? '').trim(),
      status: LoxTicketStatus.fromJson(json['status']),
      posts: [
        post(json, 'description'),
        for (final reply in protoList(json['replies']))
          post(protoMessage(reply), 'content'),
      ],
    );
  }
}

class LoxTicketActions {
  const LoxTicketActions(this._ref);

  static const _service = 'TicketService';

  final Ref _ref;

  LoxSessionApi get _api => _ref.read(loxSessionApiProvider);

  Future<void> create({
    required String subject,
    required String description,
  }) async {
    try {
      await _api.callOnce(_service, 'CreateTicket', {
        'subject': subject,
        'description': description,
      });
    } finally {
      _ref.invalidate(loxTicketsProvider);
    }
  }

  Future<void> reply(String id, String content) => _update(
    id,
    () => _api.callOnce(_service, 'ReplyTicket', {
      'ticketId': id,
      'content': content,
    }),
  );

  Future<void> setClosed(String id, {required bool closed}) => _update(
    id,
    () => _api.call(_service, 'UpdateTicketStatus', {
      'ticketId': id,
      'status':
          (closed ? LoxTicketStatus.closed : LoxTicketStatus.open).wireName,
    }),
  );

  Future<void> _update(String id, Future<void> Function() change) async {
    try {
      await change();
    } finally {
      _ref
        ..invalidate(loxTicketProvider(id))
        ..invalidate(loxTicketsProvider);
    }
  }
}

final loxTicketActionsProvider = Provider<LoxTicketActions>(
  LoxTicketActions.new,
);

final loxTicketsProvider = FutureProvider.autoDispose<List<LoxTicket>>((
  ref,
) async {
  ref.watch(loxAuthRepositoryProvider);
  final body = await ref
      .watch(loxSessionApiProvider)
      .call('TicketService', 'ListTickets');
  final epoch = DateTime.utc(1970);
  return [
    for (final item in protoList(body['tickets']))
      ?LoxTicket.fromJson(protoMessage(item)),
  ]..sort(
    (a, b) => (b.lastActivity ?? epoch).compareTo(a.lastActivity ?? epoch),
  );
}, retry: (_, _) => null);

final loxTicketProvider = FutureProvider.autoDispose.family<LoxTicket, String>((
  ref,
  id,
) async {
  final body = await ref.watch(loxSessionApiProvider).call(
    'TicketService',
    'GetTicket',
    {'ticketId': id},
  );
  final ticket = LoxTicket.fromJson(protoMessage(body['ticket']));
  if (ticket == null) {
    throw const LoxRpcException(
      connectCode: LoxConnectCode.notFound,
      message: 'the ticket is no longer available',
    );
  }
  return ticket;
}, retry: (_, _) => null);
