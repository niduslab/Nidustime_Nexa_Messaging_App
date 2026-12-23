import 'dart:typed_data';

import '../../core/api/json.dart';

/// Content the server needs for an attachment-only message (it requires
/// text); bubbles and the inbox hide it.
const kAttachmentPlaceholder = '📎 Attachment(s)';

enum ConvKind { dm, channel }

/// Address of a conversation: "dm:12" / "channel:5".
class ConvRef {
  const ConvRef(this.kind, this.id);
  final ConvKind kind;
  final int id;

  String get key => '${kind.name}:$id';

  @override
  bool operator ==(Object other) => other is ConvRef && other.kind == kind && other.id == id;
  @override
  int get hashCode => Object.hash(kind, id);
}

class ChatUser {
  const ChatUser({required this.id, required this.name, this.email = '', this.image, this.isBot = false});
  final int id;
  final String name;
  final String email;

  /// Path or URL from employee.profile.image_name.
  final String? image;
  final bool isBot;

  factory ChatUser.fromJson(Map<String, dynamic> j) => ChatUser(
        id: asInt(j['id']),
        name: asStr(j['name']).isEmpty ? 'Unknown' : asStr(j['name']),
        email: asStr(j['email']),
        image: asStr(asMap(j['profile'])['image_name']).isEmpty ? null : asStr(asMap(j['profile'])['image_name']),
        isBot: j['is_bot'] == true,
      );

  String imageUrl(String baseUrl) {
    final i = image;
    if (i == null) return '';
    return i.startsWith('http') ? i : '$baseUrl${i.startsWith('/') ? '' : '/'}$i';
  }
}

class Attachment {
  const Attachment({
    required this.id,
    required this.name,
    required this.type,
    required this.mime,
    required this.size,
    required this.url,
    this.durationSeconds,
    this.width,
    this.height,
  });

  final int id;
  final String name;

  /// image | video | audio | file
  final String type;
  final String mime;
  final int size;
  final String url;
  final int? durationSeconds;
  final int? width;
  final int? height;

  factory Attachment.fromJson(Map<String, dynamic> j) => Attachment(
        id: asInt(j['id']),
        name: asStr(j['file_name']),
        type: asStr(j['file_type']),
        mime: asStr(j['mime_type']),
        size: asInt(j['file_size']),
        url: asStr(j['download_url'] ?? j['url']),
        durationSeconds: j['duration_seconds'] == null ? null : asInt(j['duration_seconds']),
        width: j['width'] == null ? null : asInt(j['width']),
        height: j['height'] == null ? null : asInt(j['height']),
      );
}

class Reaction {
  const Reaction({required this.emoji, required this.count, required this.userIds, this.names = const {}});
  final String emoji;
  final int count;
  final List<int> userIds;

  /// user id -> name, when the server sent them (for "who reacted").
  final Map<int, String> names;

  /// Server groups: [{emoji, count, users: [{id, name}], reactor_ids?}].
  static List<Reaction> listFromJson(dynamic rows) => asList(rows).map((r) {
        final m = asMap(r);
        final ids = m['reactor_ids'] != null
            ? asList(m['reactor_ids']).map(asInt).toList()
            : asList(m['users']).map((u) => asInt(asMap(u)['id'])).toList();
        final names = {for (final u in asList(m['users']).map(asMap)) if (asStr(u['name']).isNotEmpty) asInt(u['id']): asStr(u['name'])};
        return Reaction(emoji: asStr(m['emoji']), count: ids.isEmpty ? asInt(m['count']) : ids.length, userIds: ids, names: names);
      }).toList();

  /// One reaction per person (server rule): [userId] reacts with [emoji]
  /// ([add] false = removes it). Any other emoji of theirs is dropped.
  static List<Reaction> apply(List<Reaction> list, {required String emoji, required int userId, String? name, required bool add}) {
    final out = <Reaction>[];
    var placed = false;
    for (final r in list) {
      final ids = r.userIds.where((id) => id != userId).toList();
      final names = Map<int, String>.of(r.names)..remove(userId);
      if (r.emoji == emoji && add) {
        ids.add(userId);
        if (name != null) names[userId] = name;
        placed = true;
      }
      if (ids.isNotEmpty) out.add(Reaction(emoji: r.emoji, count: ids.length, userIds: ids, names: names));
    }
    if (add && !placed) out.add(Reaction(emoji: emoji, count: 1, userIds: [userId], names: {userId: ?name}));
    return out;
  }
}

/// A file picked or recorded on this device, held in memory until sent.
class PickedMedia {
  PickedMedia({required this.bytes, required this.name, required this.mime, this.durationSeconds, this.width, this.height});
  final Uint8List bytes;
  final String name;
  final String mime;
  final int? durationSeconds;
  final int? width;
  final int? height;

  /// image | video | audio | file, as the server classifies it.
  String get type => mediaType(mime);
}

String mediaType(String mime) => mime.startsWith('image/')
    ? 'image'
    : mime.startsWith('video/')
        ? 'video'
        : mime.startsWith('audio/')
            ? 'audio'
            : 'file';

/// Mime from the file extension; pickers often report none.
String mimeFromName(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return const {
        'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp',
        'bmp': 'image/bmp', 'heic': 'image/heic', 'heif': 'image/heif',
        'mp4': 'video/mp4', 'mov': 'video/quicktime', 'mkv': 'video/x-matroska', 'avi': 'video/x-msvideo', 'webm': 'video/webm',
        'm4a': 'audio/mp4', 'aac': 'audio/aac', 'mp3': 'audio/mpeg', 'wav': 'audio/wav', 'ogg': 'audio/ogg', 'opus': 'audio/ogg',
        'weba': 'audio/webm',
        'pdf': 'application/pdf', 'doc': 'application/msword',
        'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'xls': 'application/vnd.ms-excel', 'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'ppt': 'application/vnd.ms-powerpoint', 'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'txt': 'text/plain', 'csv': 'text/csv', 'json': 'application/json', 'zip': 'application/zip',
      }[ext] ??
      'application/octet-stream';
}

/// An attachment of an optimistic message, uploading after the message
/// itself is created.
class PendingUpload {
  PendingUpload(this.media);
  final PickedMedia media;
  double progress = 0;
  Attachment? result;
}

class PollOption {
  PollOption({required this.id, required this.text, required this.votes, required this.mine});
  final int id;
  final String text;
  int votes;
  bool mine;
}

class Poll {
  Poll({
    required this.id,
    required this.question,
    required this.options,
    this.multiple = false,
    this.anonymous = false,
    this.closed = false,
    this.closesAt,
    this.creatorId,
  });

  final int id;
  final String question;
  final List<PollOption> options;
  final bool multiple;
  final bool anonymous;
  bool closed;
  final DateTime? closesAt;
  final int? creatorId;

  bool get isClosed => closed || (closesAt != null && closesAt!.isBefore(DateTime.now()));
  int get totalVotes => options.fold(0, (a, o) => a + o.votes);
  bool get hasVoted => options.any((o) => o.mine);

  factory Poll.fromJson(Map<String, dynamic> j) => Poll(
        id: asInt(j['id'] ?? j['poll_id']),
        question: asStr(j['question']),
        multiple: j['allow_multiple_answers'] == true || j['allow_multiple_answers'] == 1,
        anonymous: j['is_anonymous'] == true || j['is_anonymous'] == 1,
        closed: j['is_closed'] == true || j['is_closed'] == 1,
        closesAt: DateTime.tryParse(asStr(j['closes_at']))?.toLocal(),
        creatorId: asMap(j['created_by'])['id'] == null ? null : asInt(asMap(j['created_by'])['id']),
        options: asList(j['options'])
            .map((o) => asMap(o))
            .map((o) => PollOption(id: asInt(o['id']), text: asStr(o['option_text']), votes: asInt(o['vote_count']), mine: o['has_voted'] == true))
            .toList(),
      );

  /// Counts from a realtime event. Its has_voted flags describe whoever
  /// voted, so ours are kept unless [voterId] is us.
  void applyCounts(Map<String, dynamic> d, {required int myId}) {
    final counts = {for (final o in asList(d['options']).map(asMap)) asInt(o['id']): asInt(o['vote_count'])};
    final mineNow = asInt(d['voter_id']) == myId ? asList(d['voter_option_ids']).map(asInt).toSet() : null;
    for (final o in options) {
      o.votes = counts[o.id] ?? o.votes;
      if (mineNow != null) o.mine = mineNow.contains(o.id);
    }
    if (d['is_closed'] == true) closed = true;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'question': question,
        'allow_multiple_answers': multiple,
        'is_anonymous': anonymous,
        'is_closed': closed,
        'closes_at': closesAt?.toUtc().toIso8601String(),
        'created_by': {'id': creatorId},
        'options': options.map((o) => {'id': o.id, 'option_text': o.text, 'vote_count': o.votes, 'has_voted': o.mine}).toList(),
      };
}

enum SendState { sent, sending, failed }

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.conv,
    required this.user,
    required this.content,
    required this.type,
    required this.createdAt,
    this.clientId,
    this.parentId,
    this.parentPreview,
    this.parentAuthor,
    this.parentAuthorId,
    this.quoteHidden = false,
    this.isEdited = false,
    this.isDeleted = false,
    this.isPinned = false,
    this.isForwarded = false,
    this.isStarred = false,
    this.attachments = const [],
    this.reactions = const [],
    this.repliesCount = 0,
    this.deliveryStatus,
    this.sendState = SendState.sent,
    this.updatedAt,
    this.poll,
    this.noticeCode,
    this.expiresAt,
    this.uploads = const [],
  });

  /// Server id; negative while only local (optimistic send).
  final int id;
  final ConvRef conv;
  final ChatUser user;
  String content;
  final String type;
  final DateTime createdAt;
  final String? clientId;
  final int? parentId;
  final String? parentPreview;
  final String? parentAuthor;
  final int? parentAuthorId;

  /// The quoted message is from someone blocked on this device: screens show a
  /// placeholder, the stored text stays as the server sent it.
  final bool quoteHidden;
  bool isEdited;
  bool isDeleted;
  bool isPinned;
  final bool isForwarded;
  bool isStarred;
  List<Attachment> attachments;
  List<Reaction> reactions;
  int repliesCount;

  /// sent | delivered | read (own DM messages only).
  String? deliveryStatus;
  SendState sendState;
  final DateTime? updatedAt;
  Poll? poll;

  /// Set on Nexa replies that are not answers (limit reached, assistant
  /// off, provider error); value is the HTTP-like code.
  int? noticeCode;

  /// Disappearing message: when it goes away.
  final DateTime? expiresAt;

  /// Files of a local message still going up.
  final List<PendingUpload> uploads;

  /// Server copy of a local message whose files are still uploading, so a
  /// retry does not create the message twice.
  ChatMessage? posted;

  /// Same message with its quote hidden (the original is left untouched).
  ChatMessage withQuoteHidden() => ChatMessage(
        id: id,
        conv: conv,
        user: user,
        content: content,
        type: type,
        createdAt: createdAt,
        clientId: clientId,
        parentId: parentId,
        parentPreview: parentPreview,
        parentAuthor: parentAuthor,
        parentAuthorId: parentAuthorId,
        quoteHidden: true,
        isEdited: isEdited,
        isDeleted: isDeleted,
        isPinned: isPinned,
        isForwarded: isForwarded,
        isStarred: isStarred,
        attachments: attachments,
        reactions: reactions,
        repliesCount: repliesCount,
        deliveryStatus: deliveryStatus,
        sendState: sendState,
        updatedAt: updatedAt,
        poll: poll,
        noticeCode: noticeCode,
        expiresAt: expiresAt,
        uploads: uploads,
      )..posted = posted;

  bool get uploading => uploads.any((u) => u.result == null);

  bool get isBot => user.isBot || type == 'bot';
  bool get isLocal => id < 0;

  /// The server prefixes forwarded text with "📨 Forwarded from X:"; the bubble
  /// already shows a Forwarded label, so drop the duplicate line.
  static String _stripForwardPrefix(String s) => s.replaceFirst(RegExp(r'^📨 Forwarded from [^\n]*:\n\n?'), '');

  static int? _idOrNull(dynamic v) => v == null ? null : asInt(v);

  factory ChatMessage.fromJson(Map<String, dynamic> j, ConvRef conv) {
    final parent = asMap(j['parent_message'] ?? j['parentMessage']);
    final reactions = Reaction.listFromJson(j['reactions']);

    return ChatMessage(
      id: asInt(j['id']),
      conv: conv,
      user: ChatUser.fromJson(asMap(j['user'])..putIfAbsent('id', () => j['user_id'])),
      content: j['is_forwarded'] == true ? _stripForwardPrefix(asStr(j['content'])) : asStr(j['content']),
      type: asStr(j['message_type']).isEmpty ? 'text' : asStr(j['message_type']),
      createdAt: DateTime.tryParse(asStr(j['created_at']))?.toLocal() ?? DateTime.now(),
      updatedAt: DateTime.tryParse(asStr(j['updated_at']))?.toLocal(),
      clientId: asStr(j['client_message_id']).isEmpty ? null : asStr(j['client_message_id']),
      parentId: j['parent_message_id'] == null ? null : asInt(j['parent_message_id']),
      parentPreview: parent.isEmpty ? null : (parent['is_deleted'] == true ? 'Deleted message' : asStr(parent['content'])),
      parentAuthor: parent.isEmpty ? null : asStr(asMap(parent['user'])['name']),
      parentAuthorId: parent.isEmpty ? null : _idOrNull(asMap(parent['user'])['id'] ?? parent['user_id']),
      isEdited: j['is_edited'] == true,
      isDeleted: j['is_deleted'] == true,
      isPinned: j['is_pinned'] == true,
      isForwarded: j['is_forwarded'] == true,
      isStarred: j['is_starred'] == true,
      attachments: asList(j['attachments']).map((a) => Attachment.fromJson(asMap(a))).toList(),
      reactions: reactions,
      repliesCount: asInt(j['replies_count']),
      deliveryStatus: j['delivery_status'] == null ? null : asStr(j['delivery_status']),
      poll: j['poll'] is Map ? Poll.fromJson(asMap(j['poll'])) : null,
      noticeCode: j['notice_code'] == null ? null : asInt(j['notice_code']),
      expiresAt: DateTime.tryParse(asStr(j['expires_at']))?.toLocal(),
    );
  }

  /// For the offline cache.
  Map<String, dynamic> toJson() => {
        'id': id,
        'user': {'id': user.id, 'name': user.name, 'email': user.email, 'is_bot': user.isBot, 'profile': {'image_name': user.image}},
        'content': content,
        'message_type': type,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt?.toUtc().toIso8601String(),
        'client_message_id': clientId,
        'parent_message_id': parentId,
        if (parentPreview != null) 'parent_message': {'content': parentPreview, 'user_id': parentAuthorId, 'user': {'id': parentAuthorId, 'name': parentAuthor}},
        'is_edited': isEdited,
        'is_deleted': isDeleted,
        'is_pinned': isPinned,
        'is_forwarded': isForwarded,
        'is_starred': isStarred,
        'attachments': attachments
            .map((a) => {
                  'id': a.id,
                  'file_name': a.name,
                  'file_type': a.type,
                  'mime_type': a.mime,
                  'file_size': a.size,
                  'download_url': a.url,
                  'duration_seconds': a.durationSeconds,
                  'width': a.width,
                  'height': a.height,
                })
            .toList(),
        'reactions': reactions.map((r) => {'emoji': r.emoji, 'count': r.count, 'reactor_ids': r.userIds, 'users': [for (final e in r.names.entries) {'id': e.key, 'name': e.value}]}).toList(),
        'replies_count': repliesCount,
        'delivery_status': deliveryStatus,
        if (poll != null) 'poll': poll!.toJson(),
        'notice_code': noticeCode,
        'expires_at': expiresAt?.toUtc().toIso8601String(),
      };
}

/// One row of the chat list.
class InboxItem {
  InboxItem({
    required this.ref,
    required this.title,
    required this.activityAt,
    this.avatarUser,
    this.channelType,
    this.category,
    this.isGroup = false,
    this.isNexa = false,
    this.lastMessage,
    this.unread = 0,
    this.muted = false,
    this.pinned = false,
    this.archived = false,
    this.markedUnread = false,
    this.membersCount = 0,
    this.otherUserId,
    this.raw = const {},
  });

  final ConvRef ref;
  final String title;
  DateTime activityAt;
  final ChatUser? avatarUser;
  final String? channelType;
  final String? category;
  final bool isGroup;
  final bool isNexa;
  ChatMessage? lastMessage;
  int unread;
  bool muted;
  bool pinned;
  bool archived;
  bool markedUnread;
  final int membersCount;

  /// The other person in a 1:1 DM (presence, typing).
  final int? otherUserId;
  final Map<String, dynamic> raw;

  /// Uploaded channel / group picture (signed URL), if any.
  String? get iconUrl => asStr(raw['icon_url']).isEmpty ? null : asStr(raw['icon_url']);

  static InboxItem? fromJson(Map<String, dynamic> j, int myId) {
    final kind = asStr(j['kind']);
    final activity = DateTime.tryParse(asStr(j['activity_at']))?.toLocal() ?? DateTime.now();

    if (kind == 'channel') {
      final c = asMap(j['channel']);
      final ref = ConvRef(ConvKind.channel, asInt(c['id']));
      final s = asMap(c['my_settings']);
      return InboxItem(
        ref: ref,
        title: asStr(c['name']),
        activityAt: activity,
        channelType: asStr(c['type']),
        category: asStr(c['channel_category']),
        lastMessage: c['last_message'] is Map ? ChatMessage.fromJson(asMap(c['last_message']), ref) : null,
        unread: asInt(c['unread_count']),
        muted: _muted(s),
        pinned: s['pinned_at'] != null,
        archived: s['is_archived'] == true,
        markedUnread: s['marked_unread'] == true,
        membersCount: asInt(c['members_count']),
        raw: c,
      );
    }

    if (kind == 'dm') {
      final d = asMap(j['conversation']);
      final ref = ConvRef(ConvKind.dm, asInt(d['id']));
      final s = asMap(d['my_settings']);
      final participants = asList(d['participants']).map((p) => ChatUser.fromJson(asMap(p))).toList();
      final others = participants.where((p) => p.id != myId).toList();
      final isGroup = asStr(d['conversation_type']) == 'group';
      final isNexa = !isGroup && others.length == 1 && others.first.isBot;
      final title = asStr(d['name']).isNotEmpty
          ? asStr(d['name'])
          : (others.isEmpty ? 'You' : others.map((o) => o.name).take(3).join(', '));

      return InboxItem(
        ref: ref,
        title: isNexa ? 'Timo' : title,
        activityAt: activity,
        avatarUser: isGroup ? null : (others.isEmpty ? null : others.first),
        isGroup: isGroup,
        isNexa: isNexa,
        lastMessage: d['last_message'] is Map ? ChatMessage.fromJson(asMap(d['last_message']), ref) : null,
        unread: asInt(d['unread_count']),
        muted: _muted(s),
        pinned: s['pinned_at'] != null,
        archived: s['is_archived'] == true,
        markedUnread: s['marked_unread'] == true,
        membersCount: participants.length,
        otherUserId: isGroup || others.isEmpty ? null : others.first.id,
        raw: d,
      );
    }
    return null;
  }

  static bool _muted(Map<String, dynamic> s) {
    final until = DateTime.tryParse(asStr(s['muted_until']));
    if (until != null) return until.isAfter(DateTime.now());
    return s['is_muted'] == true;
  }
}

/// Something Nexa prepared on my behalf (e.g. a leave request) that only
/// happens once I confirm it. From `ai/actions/pending`.
class NexaDraft {
  const NexaDraft({
    required this.id,
    required this.actionKey,
    required this.title,
    required this.status,
    this.lines = const [],
    this.warnings = const [],
    this.note,
    this.expiresAt,
  });
  final int id;
  final String actionKey;

  /// Server `summary` is {title, lines: [{label, value}], warnings, warning}.
  final String title;
  final List<(String, String)> lines;
  final List<String> warnings;
  final String? note;

  /// pending | confirmed | cancelled | expired | failed
  final String status;
  final DateTime? expiresAt;

  bool get expired => expiresAt != null && expiresAt!.isBefore(DateTime.now());

  factory NexaDraft.fromJson(Map<String, dynamic> j) {
    final raw = j['summary'];
    final s = raw is Map ? asMap(raw) : <String, dynamic>{};
    final title = raw is Map ? asStr(s['title']) : asStr(raw);
    return NexaDraft(
      id: asInt(j['id']),
      actionKey: asStr(j['action_key']),
      title: title.isEmpty ? 'Confirm this request' : title,
      lines: asList(s['lines']).map(asMap).map((l) => (asStr(l['label']), asStr(l['value']))).toList(),
      warnings: asList(s['warnings']).map(asStr).where((w) => w.isNotEmpty).toList(),
      note: asStr(s['warning']).isEmpty ? null : asStr(s['warning']),
      status: asStr(j['status']).isEmpty ? 'pending' : asStr(j['status']),
      expiresAt: DateTime.tryParse(asStr(j['expires_at']))?.toLocal(),
    );
  }
}
