import 'package:flutter/foundation.dart';

import '../models/chat_models.dart';
import '../models/rtc_connectivity.dart';
import '../models/space_administration.dart';
import 'thread_session.dart';
import '../models/forum_post.dart';
import '../models/login_methods.dart';
import '../models/user_activity.dart';
import '../services/activity_candidate.dart';
import '../services/personal_data.dart';
import '../services/history_index.dart';
import '../services/history_download.dart';
import '../services/history_scope.dart';
import '../services/message_links.dart';
import '../services/room_send_queue.dart';
import '../services/attachment_admission.dart' as admission;
import '../services/queued_message.dart';
import '../services/media_gallery.dart';
import '../models/saved_gif_reference.dart';
import '../services/hosted_identity.dart';

/// Matrix-independent application boundary consumed by Flutter widgets.
///
/// Keeping SDK objects behind this contract lets desktop and future Android
/// interfaces share the same session, room, timeline, and crypto behavior.
abstract class ChatBackend extends ChangeNotifier {
  bool _archiveOpen = false;
  bool get archiveOpen => _archiveOpen && selectedSpaceId == null;
  void setArchiveOpen(bool value) {
    _archiveOpen = value;
    if (value && selectedSpaceId != null) selectSpace(null);
    notifyListeners();
  }

  final _outgoing = <String, QueuedMessage>{};
  // Sync can acknowledge a send before timeline decryption/mapping finishes.
  // Keep a bounded presentation bridge, separate from the pending-send limit.
  final _deliveredOutgoing = <String, QueuedMessage>{};
  final _acknowledgedOutgoing = <String>{};
  bool _outgoingDisposed = false;
  void _notifyOutgoing() {
    if (!_outgoingDisposed) notifyListeners();
  }

  int _outgoingSequence = 0;
  AttachmentDraft? queuedAttachment(String id) =>
      (_outgoing[id] ?? _deliveredOutgoing[id])?.draft;
  List<ChatMessage> get activeAttachmentUploads => _outgoing.values
      .where(
        (item) =>
            item.draft != null &&
            item.status == 'Uploading' &&
            !item.completed &&
            !item.cancelled &&
            !item.acknowledged,
      )
      .map((item) => item.message)
      .toList(growable: false);
  void cacheOutgoingAttachment(String eventId, AttachmentDraft draft) {}
  Uint8List? cachedAttachmentPreview(
    String eventId, {
    bool thumbnail = false,
  }) => null;

  /// Bounded grid preview. Missing image thumbnails may be made on demand.
  Future<Uint8List?> loadAttachmentPreview(
    String messageId, {
    bool Function()? isCurrent,
  }) async => isCurrent?.call() == false
      ? null
      : cachedAttachmentPreview(messageId, thumbnail: true) ??
            cachedAttachmentPreview(messageId);

  Future<ChatMessage?> serverStorageAttachment(
    Map<String, dynamic> file,
  ) async => null;

  Future<Map<String, ChatMessage>> serverStorageAttachments(
    List<Map<String, dynamic>> files, {
    required bool Function() isCurrent,
  }) async {
    final result = <String, ChatMessage>{};
    for (final file in files) {
      if (!isCurrent()) return {};
      final message = await serverStorageAttachment(file);
      if (message != null) result[file['media_id'] as String] = message;
    }
    return isCurrent() ? result : {};
  }

  void _retainDelivered(QueuedMessage item) {
    _outgoing.remove(item.id);
    if (item.cancelled || _outgoingDisposed) return;
    item.acknowledge();
    item.releaseUploadedFile();
    _deliveredOutgoing.removeWhere(
      (_, entry) => entry.handoffExpired(DateTime.now()),
    );
    _deliveredOutgoing[item.id] = item;
    var bytes = _deliveredOutgoing.values.fold<int>(
      0,
      (sum, entry) => sum + entry.retainedMediaBytes,
    );
    while (_deliveredOutgoing.length > 50 || bytes > 64 * 1024 * 1024) {
      final oldest = _deliveredOutgoing.remove(_deliveredOutgoing.keys.first)!;
      bytes -= oldest.retainedMediaBytes;
    }
  }

  bool get reconcilesOutgoingTransactions => false;

  /// Sync acknowledgements are independent of which conversation is visible.
  /// An acknowledgement can arrive before the send future completes.
  void acknowledgeQueuedTransactions(Iterable<String> ids) {
    var removed = false;
    for (final id in ids) {
      final item = _outgoing[id];
      if (item == null) continue;
      item.acknowledge();
      if (item.completed) {
        _retainDelivered(item);
        _acknowledgedOutgoing.remove(id);
        removed = true;
      } else {
        _acknowledgedOutgoing.add(id);
        removed = true;
      }
    }
    if (removed) _notifyOutgoing();
  }

  bool cancelLocalQueuedMessage(String id) {
    if (_deliveredOutgoing.containsKey(id) ||
        _outgoing[id]?.acknowledged == true) {
      return true;
    }
    if (messages.any((m) => m.id == id || m.transactionId == id)) return false;
    final item = _outgoing.remove(id);
    _acknowledgedOutgoing.remove(id);
    if (item == null) return false;
    item.cancelled = true;
    _notifyOutgoing();
    return true;
  }

  List<ChatMessage> get timelineMessages =>
      conversationMessages(roomId: selectedRoom?.id, sent: messages);

  List<ChatMessage> conversationMessages({
    required String? roomId,
    required List<ChatMessage> sent,
    String? threadRootId,
  }) {
    final visible = <String>{};
    // A ready SDK error must also replace its placeholder so Retry remains
    // available. Undecrypted events are not ready to replace local content.
    for (final message in sent.where(
      (m) => m.own && !m.pending && !m.decryptionPending,
    )) {
      for (final id in [message.id, ?message.transactionId]) {
        visible.add(id);
        final local = _outgoing[id] ?? _deliveredOutgoing[id];
        if (local?.draft case final draft?) {
          cacheOutgoingAttachment(message.id, draft);
        }
      }
    }
    _outgoing.removeWhere((id, item) => item.completed && visible.contains(id));
    final now = DateTime.now();
    _deliveredOutgoing.removeWhere(
      (id, item) => visible.contains(id) || item.handoffExpired(now),
    );
    _acknowledgedOutgoing.removeWhere((id) => !_outgoing.containsKey(id));
    final local =
        [..._deliveredOutgoing.values, ..._outgoing.values]
            .where(
              (item) =>
                  item.room == roomId &&
                  item.threadRootId == threadRootId &&
                  !visible.contains(item.id),
            )
            .toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final covered = local.map((item) => item.id).toSet();
    return [
      ...local.map((item) => item.message),
      ...sent.where(
        (m) =>
            !m.own ||
            (!covered.contains(m.id) && !covered.contains(m.transactionId)),
      ),
    ];
  }

  Future<void> submitComposerMessage({
    required String roomId,
    required String text,
    String? formattedBody,
    List<AttachmentDraft> attachments = const [],
    ChatMessage? reply,
    String? editMessageId,
    ThreadSession? thread,
    Future<bool> Function(List<AttachmentDraft>)? confirmLargeUpload,
  }) async {
    final target = thread?.sendTarget;
    if (thread != null && thread.roomId != roomId) {
      throw StateError('The discussion belongs to another room.');
    }
    if (editMessageId != null) {
      if (thread != null &&
          !thread.messages.any(
            (m) =>
                m.id == editMessageId &&
                m.own &&
                !m.pending &&
                !m.failed &&
                !m.redacted,
          )) {
        throw StateError(
          'Only your own messages in this discussion can be edited.',
        );
      }
      return enqueueRoomSend(
        roomId,
        () => target != null
            ? target.send(
                text,
                formattedBody: formattedBody,
                replyToMessageId: reply?.id,
                editMessageId: editMessageId,
              )
            : sendMessage(
                text,
                roomId: roomId,
                formattedBody: formattedBody,
                replyToMessageId: reply?.id,
                editMessageId: editMessageId,
              ),
      );
    }
    if (_outgoing.length + (attachments.isEmpty ? 1 : attachments.length) >
        50) {
      throw StateError('Wait for the current messages to finish sending.');
    }
    final waitingBytes = _outgoing.values.fold<int>(
      0,
      (sum, item) => sum + (item.draft?.bytes.length ?? 0),
    );
    if (waitingBytes +
            attachments.fold<int>(0, (sum, item) => sum + item.bytes.length) >
        512 * 1024 * 1024) {
      throw StateError(
        'Wait for some attachments to finish sending before adding more.',
      );
    }
    attachments = assignMediaGallery(attachments);
    final items = List.generate(attachments.isEmpty ? 1 : attachments.length, (
      index,
    ) {
      final item = QueuedMessage(
        id: 'send-local-${DateTime.now().microsecondsSinceEpoch}-${_outgoingSequence++}',
        room: roomId,
        threadRootId: target?.threadRootId,
        body: index == 0 ? text : attachments[index].caption ?? '',
        sender: profileDisplayName ?? userId ?? 'You',
        senderId: userId,
        avatar: profileAvatarBytes,
        formattedBody: attachments.isEmpty ? formattedBody : null,
        reply: index == 0 && reply != null
            ? ReplyPreview(
                eventId: reply.id,
                sender: reply.sender,
                body: reply.body,
                senderId: reply.senderId,
                senderColor: reply.senderColor,
                avatarBytes: reply.avatarBytes,
              )
            : null,
        draft: attachments.isEmpty ? null : attachments[index],
      );
      _outgoing[item.id] = item;
      return item;
    });
    _notifyOutgoing();
    try {
      await enqueueRoomSend(roomId, () async {
        if (items.every((item) => item.cancelled)) return;
        if (attachments.isNotEmpty) {
          final prepared = await prepareAttachmentsForSend(
            attachments,
            onProgress: (index, status, progress) {
              if (items[index].cancelled) return;
              items[index].status = status;
              items[index].progress = progress;
              _notifyOutgoing();
            },
          );
          final large = admission.largeUploads(prepared);
          if (large.isNotEmpty &&
              confirmLargeUpload != null &&
              !await confirmLargeUpload(large)) {
            throw admission.LargeUploadCancelled(prepared);
          }
          for (var index = 0; index < prepared.length; index++) {
            items[index].draft = prepared[index].copyWith(
              gallery: attachments[index].gallery,
            );
          }
        }
        for (final item in items) {
          if (item.cancelled) continue;
          item.status = item.draft == null ? 'Sending' : 'Uploading';
          item.progress = null;
          _notifyOutgoing();
          await withQueuedTransaction(
            item.id,
            () => target != null
                ? item.draft == null
                      ? target.send(
                          text,
                          formattedBody: formattedBody,
                          replyToMessageId: reply?.id,
                        )
                      : target.attach(
                          item.draft!.copyWith(
                            caption: item.body.isEmpty ? null : item.body,
                          ),
                          replyToMessageId: identical(item, items.first)
                              ? reply?.id
                              : null,
                        )
                : item.draft == null
                ? sendMessage(
                    text,
                    roomId: roomId,
                    formattedBody: formattedBody,
                    replyToMessageId: reply?.id,
                  )
                : sendAttachment(
                    item.draft!.copyWith(
                      caption: item.body.isEmpty ? null : item.body,
                    ),
                    roomId: roomId,
                    replyToMessageId: identical(item, items.first)
                        ? reply?.id
                        : null,
                  ),
          );
          item.completed = true;
          if (!reconcilesOutgoingTransactions) {
            _outgoing.remove(item.id);
          } else if (_acknowledgedOutgoing.remove(item.id)) {
            _retainDelivered(item);
          }
        }
      });
    } catch (error) {
      for (final item in items) {
        if (item.acknowledged) {
          item.completed = true;
          _retainDelivered(item);
        } else if (!item.completed) {
          _outgoing.remove(item.id);
        }
        _acknowledgedOutgoing.remove(item.id);
      }
      if (items.every((item) => item.completed || item.cancelled)) return;
      if (items.any((item) => item.completed) &&
          items.any((item) => !item.completed && !item.cancelled)) {
        throw PartialComposerSendFailure(
          items
              .where((item) => !item.completed && !item.cancelled)
              .map((item) => item.draft)
              .whereType<AttachmentDraft>()
              .toList(),
          error,
        );
      }
      rethrow;
    } finally {
      _notifyOutgoing();
    }
  }

  final _roomSends = RoomSendQueue();
  Future<void> enqueueRoomSend(String roomId, Future<void> Function() send) =>
      _roomSends.run(roomId, send);
  void cancelQueuedSends() {
    _archiveOpen = false;
    _roomSends.cancelPending();
    for (final item in _outgoing.values) {
      item.cancelled = true;
    }
    _outgoing.clear();
    _deliveredOutgoing.clear();
    _acknowledgedOutgoing.clear();
  }

  Future<List<AttachmentDraft>> prepareAttachmentsForSend(
    List<AttachmentDraft> drafts, {
    void Function(int index, String status, double? progress)? onProgress,
  }) => admission.prepareAttachmentBatch(
    drafts,
    preferences,
    onProgress: onProgress,
  );
  @override
  void dispose() {
    _outgoingDisposed = true;
    cancelQueuedSends();
    super.dispose();
  }

  PersonalData? get personalData => null;
  String? get localStorageWarning => null;
  String? get serverStorageWarning => null;
  Future<Map<String, dynamic>> serverStorage(
    String action, [
    Map<String, Object?>? body,
  ]) async => throw UnsupportedError(
    'Your homeserver does not support SeND storage controls.',
  );
  HistoryIndex? get historyIndex => null;
  List<HistoryDownloadRoom> get historyDownloadRooms => const [];
  Future<HistoryDownload?> openHistoryDownload() async => null;
  String? get historyIndexError => null;
  Future<HistoryIndex?> retryHistoryIndex() => openHistoryIndex();
  Future<HistoryIndex?> openHistoryIndex() async => historyIndex;
  Future<void> configureHistoryIndex(bool enabled, {int? limitMiB}) async {
    await (await openHistoryIndex())?.configure(text: enabled, limit: limitMiB);
  }

  Future<void> clearHistoryIndex() async => historyIndex?.clear();
  Future<void> configureHistoryScope(HistoryScope scope) async {
    final allowed = historyDownloadRooms
        .where((r) => scope.includes(r.kind))
        .map((r) => r.id)
        .toSet();
    await (await openHistoryIndex())?.setScope(scope, allowed);
  }

  List<ChatMessage> mediaMessagesForRoom(String roomId) => messages
      .where(
        (m) =>
            m.attachment?.kind == AttachmentKind.image ||
            m.attachment?.kind == AttachmentKind.video,
      )
      .toList();
  bool canLoadMoreMedia(String roomId) => canLoadMoreHistory;
  Future<List<ChatMessage>> loadMoreMedia(String roomId) async {
    await loadMoreHistory();
    return mediaMessagesForRoom(roomId);
  }

  List<ChatMessage> catalogMessagesForRoom(String roomId, String kind) =>
      kind == 'media'
      ? mediaMessagesForRoom(roomId)
      : messages.where((m) => catalogMatches(m, kind)).toList();
  bool canLoadMoreCatalog(String roomId, String kind) =>
      kind == 'media' ? canLoadMoreMedia(roomId) : canLoadMoreHistory;
  Future<List<ChatMessage>> loadMoreCatalog(String roomId, String kind) async {
    if (kind == 'media') return loadMoreMedia(roomId);
    await loadMoreHistory();
    return catalogMessagesForRoom(roomId, kind);
  }

  List<RoomSummary> get archivedRooms => const [];
  Future<void> archiveRoom(String id, bool archive) async =>
      personalData?.set('archive:$id', archive);
  Future<void> pinDirectRoom(String id, bool pin) async =>
      personalData?.set('pin:$id', pin);
  ActivitySettings get activitySettings => const ActivitySettings();
  List<ActivityCandidate> get detectedApplications => const [];
  String? get activityWarning => null;
  bool get supportsActivityDetection => false;
  UserActivity? activityFor(String userId) => null;
  VoidCallback watchActivity(
    String userId, {
    required bool Function() isVisible,
  }) => () {};
  List<UserActivity> activitiesFor(String userId) => [?activityFor(userId)];
  bool mobileOnlineFor(String userId) => false;
  LastFmTrack? lastFmRecentFor(String userId) => null;
  VoidCallback watchListeningHistory(String userId) => () {};
  Future<Uint8List?> loadActivityIcon(Uri uri) async => null;
  Future<void> updateActivitySettings(ActivitySettings value) async {}
  Future<void> enableWebNotifications() async {}
  Future<void> testSystemNotification() async {}
  String? get notificationError => null;
  SessionStatus get status;
  ConnectionStatus get connectionStatus;
  String? get error;
  String? get userId;
  String? get deviceId;
  Uri? get homeserver;
  String? get profileDisplayName;
  Uint8List? get profileAvatarBytes;
  UserPresence get profilePresence;
  String? get profileStatusMessage;
  int? get profileColor;
  bool get profileLoading;

  /// Changes whenever shared cached profile data is refreshed.
  ///
  /// Profile surfaces use this to replace their resolved Future without
  /// coupling widgets to Matrix streams or polling independently.
  int get profileRevision => 0;
  VoidCallback watchProfile(
    String id, {
    required bool Function() isVisible,
    bool expanded = false,
  }) => () {};
  Future<void> refreshVisibleAvatar(String id) async {}
  bool get shouldShowFirstRunTour => false;
  AppPreferences get preferences;
  EncryptionSetupState get encryptionSetup;
  List<SpaceSummary> get spaces;
  List<ChannelCategorySummary> get selectedSpaceCategories;
  String? get selectedSpaceId;
  List<RoomSummary> get rooms;
  int get directUnreadCount => rooms
      .where((room) => room.isDirect)
      .fold(0, (sum, room) => sum + room.unreadCount);
  int get serverPingCount => rooms
      .where((room) => !room.isDirect)
      .fold(0, (sum, room) => sum + room.highlightCount);
  int get totalAttentionCount => directUnreadCount + serverPingCount;
  int pingCountForSpace(String spaceId) => 0;
  bool hasUnreadForSpace(String spaceId) => pingCountForSpace(spaceId) > 0;
  RoomSummary? get selectedRoom;
  bool get selectedRoomMuted;
  RoomNotificationMode get selectedRoomNotificationMode => selectedRoomMuted
      ? RoomNotificationMode.muted
      : RoomNotificationMode.allMessages;
  DateTime? get selectedRoomMutedUntil => null;
  bool get notificationPreviewsEnabled;
  List<ChatMessage> get messages;
  bool get canLoadMoreForumThreads => false;
  Future<void> loadForumThreads({bool refresh = false}) async {}
  Future<ThreadSession> openThread(String roomId, String rootId) =>
      throw UnsupportedError('Threads are unavailable');
  Future<void> createForumPost(
    String roomId,
    ForumPost post,
    String body, {
    AttachmentDraft? cover,
  }) => throw UnsupportedError('Forums are unavailable');
  Future<void> editForumPost(
    String roomId,
    String messageId,
    ForumPost post,
    String body, {
    AttachmentDraft? cover,
    bool removeCover = false,
  }) => throw UnsupportedError('Forum editing is unavailable');
  List<MentionSuggestion> get mentionSuggestions;
  List<String> get typingUserNames;
  List<RoomMemberSummary> get selectedRoomMembers;
  List<ChatMessage> get pinnedMessages;
  List<ChatMessage> get bookmarkedMessages => const [];
  String? roomIdForMessage(String eventId) => selectedRoom?.id;
  List<ScheduledMessageSummary> get scheduledMessages => const [];
  List<InboxItemSummary> get unifiedInbox => const [];
  int get pendingInviteCount =>
      unifiedInbox.where((item) => item.kind == InboxItemKind.invite).length;

  /// Incremented when a notification requests the invitation inbox.
  int get inboxRequestRevision => 0;
  int get notificationNavigationRevision => 0;
  ({String roomId, String rootId, int revision})? get threadNavigationRequest =>
      null;
  List<StickerPackSummary> get stickerPacks => const [];
  List<StickerSummary> get customEmojis => stickerPacks
      .expand((pack) => pack.stickers)
      .where((sticker) => sticker.assetType == StickerAssetType.emoji)
      .toList(growable: false);
  Future<Uint8List?> loadStickerPreview(StickerSummary sticker) async =>
      sticker.previewBytes;
  Future<Uri> resolveLinkPreviewVideo(Uri pageUrl, Uri cachedVideoUrl) async =>
      cachedVideoUrl;
  PresenceMode get presenceMode => PresenceMode.online;
  bool get timelineLoading;
  bool get historyLoading;
  bool get canLoadMoreHistory;
  bool get canLoadMoreSearchResults => false;
  bool get canLoadMoreFuture;
  bool get atTimelinePresent;
  String? get timelineSegmentId => selectedRoom?.id;
  bool get timelineHasGap => false;
  String? get firstUnreadMessageId;
  VoiceConnectionStatus get voiceConnectionStatus;
  RtcConnectivity get rtcConnectivity => const RtcConnectivity();
  String? get activeVoiceRoomId;
  ({String roomId, String callerName, String callerId})? get incomingCall =>
      null;
  void dismissIncomingCall() {}
  bool canChangeRoomState(String roomId, String eventType) => false;
  bool get voiceMuted;
  bool get voiceDeafened;
  bool get voiceCameraEnabled;
  bool get voiceScreenSharing;
  double get voiceInputLevel;
  String? get voiceError;
  List<AudioInputSummary> get audioInputs;
  String? get selectedAudioInputId;
  List<RtcDeviceSummary> get audioOutputs;
  String? get selectedAudioOutputId;
  List<RtcDeviceSummary> get cameras;
  String? get selectedCameraId;
  List<RtcMediaStreamSummary> get rtcMediaStreams;
  List<DeviceSessionSummary> get deviceSessions;
  bool get devicesLoading;
  int get storageUsageBytes;
  bool get storageLoading;
  List<String> get blockedUserIds;

  /// Reports whether the process is foregrounded and able to display chat.
  ///
  /// Matrix read markers must not advance merely because a background sync
  /// updated the selected room.
  void setApplicationForeground(bool foreground) {}

  /// Activity can refresh on a visible but unfocused surface. This must not
  /// affect read receipts or notification suppression.
  void setActivitySurfaceVisible(bool visible) {}

  /// A contact's activity row has become visible after layout.
  void refreshVisibleActivity(String userId) {}

  /// Reconciles authoritative settings and lightweight transient state after
  /// an application resume without rebuilding the Matrix session/timelines.
  void refreshApplicationState() {}

  /// Publishes this desktop device's best-effort active/idle lease.
  ///
  /// Mobile push uses the expiring lease to avoid alerting while another
  /// SeND desktop is actively being used.
  void setDesktopIdle(bool idle) {}

  /// Reports whether the selected conversation is actually visible.
  ///
  /// Mobile navigation/details layers keep the timeline mounted, so room
  /// selection alone is not sufficient evidence that a message was read.
  void setConversationVisible(bool visible) {}

  /// Reports whether the selected timeline is displaying its newest edge.
  ///
  /// A mounted room that is browsing old history must not acknowledge a new
  /// event that arrived outside the viewport.
  void setConversationAtPresent(bool atPresent) {}

  Future<void> initialize();
  Future<LoginMethods> discoverLoginMethods(Uri homeserver) async =>
      LoginMethods(homeserver: homeserver, password: true);
  Future<void> loginWithBrowser(Uri homeserver, {required bool oidc}) =>
      throw UnsupportedError('Browser sign-in is unavailable');
  Future<void> cancelBrowserLogin() async {}
  Future<void> login({
    required Uri homeserver,
    required String username,
    required String password,
  });
  HostedIdentityClient? get hostedIdentity => null;
  bool get dismissedIdentityReminder => false;
  Future<void> dismissIdentityReminder() async {}
  Future<void> logout();
  void clearError();
  Future<void> refreshEncryptionSetup();
  Future<void> recoverEncryption(String recoveryKeyOrPassphrase);
  String? get encryptionRecoveryStage => null;
  Future<String> createEncryptionSetup();

  /// Rotates Matrix Secure Secret Storage while retaining the connected
  /// cross-signing identity and online key backup.
  ///
  /// Implementations must reject this unless the current device already has
  /// the identity secrets locally: rotation from an unverified device could
  /// otherwise destroy the only recoverable copy.
  Future<String> regenerateEncryptionRecoveryKey() =>
      throw UnsupportedError('Recovery-key rotation is unavailable');
  void selectSpace(String? spaceId);
  Future<void> selectRoom(String roomId);
  Future<void> setRoomPresentation(
    String roomId,
    RoomPresentation presentation,
  );
  Future<void> createRoom({
    required String name,
    required RoomPresentation presentation,
    String topic,
    bool encrypted,
  });
  Future<void> createSpace({
    required String name,
    String topic,
    bool encrypted = true,
    String channelAccess = 'invite',
  });
  List<RoomSummary> roomsInSpace(String spaceId) =>
      selectedSpaceId == spaceId ? rooms : const [];
  bool canCreateSpaceRoom(String spaceId) =>
      canManageSpaceChannelLayout(spaceId);
  List<ChannelCategorySummary> categoriesInSpace(String spaceId) =>
      selectedSpaceId == spaceId ? selectedSpaceCategories : const [];
  Future<void> refreshSpaceRooms(String spaceId) async {}
  Future<void> removeRoomFromSpace(String spaceId, String roomId) async =>
      throw UnsupportedError('Channel removal is unavailable');
  bool autoJoinSpaceChannels(String spaceId) => true;
  Future<void> setAutoJoinSpaceChannels(String spaceId, bool enabled) async {}
  Future<SpaceJoinResult> joinAvailableSpaceChannels(String spaceId) async =>
      const SpaceJoinResult();
  bool channelEncryptionForSpace(String spaceId) => defaultChannelEncryption;
  Future<Map<String, String>> getSpaceMembers(String spaceId) async => {
    for (final member in selectedRoomMembers) member.userId: member.displayName,
  };
  Future<void> editSpaceCategory(
    String spaceId,
    SpaceCategoryAction action, {
    String? categoryId,
    String? name,
    int? index,
  }) async {
    if (selectedSpaceId != spaceId) {
      throw StateError('Category settings are unavailable');
    }
    switch (action) {
      case SpaceCategoryAction.create:
        await createChannelCategory(name!);
      case SpaceCategoryAction.rename:
        await renameChannelCategory(categoryId!, name!);
      case SpaceCategoryAction.delete:
        await deleteChannelCategory(categoryId!);
      case SpaceCategoryAction.move:
        await reorderChannelCategory(categoryId!, index!);
    }
  }

  Future<void> moveRoomWithinSpace(
    String spaceId,
    String roomId, {
    String? categoryId,
    String? beforeRoomId,
  }) async {
    if (selectedSpaceId != spaceId) {
      throw StateError('Channel settings are unavailable');
    }
    await moveRoomInSpace(
      roomId,
      categoryId: categoryId,
      beforeRoomId: beforeRoomId,
    );
  }

  Future<void> setChannelEncryptionForSpace(
    String spaceId,
    bool enabled,
  ) async => throw UnsupportedError('Channel defaults are unavailable');
  Future<void> createRoomInSpace(
    String spaceId, {
    required String name,
    required RoomPresentation presentation,
    String topic = '',
    bool encrypted = true,
  }) async => throw UnsupportedError('Channel creation is unavailable');
  bool get defaultChannelEncryption => true;
  Future<void> createChannelCategory(String name);
  Future<void> renameChannelCategory(String categoryId, String name);
  Future<void> deleteChannelCategory(String categoryId);
  Future<void> reorderChannelCategory(String categoryId, int newIndex);
  Future<void> setChannelCategoryCollapsed(String categoryId, bool collapsed);
  Future<void> moveRoomInSpace(
    String roomId, {
    String? categoryId,
    String? beforeRoomId,
  });
  int spaceChannelLayoutPowerLevel(String spaceId) => 100;
  bool canMarkRoomDirect(String roomId) => true;
  bool isRoomDirect(String roomId) => false;
  Future<void> setRoomDirect(String roomId, bool direct) =>
      throw UnsupportedError('Room classification unavailable');
  Future<RoomAccessSettings> getRoomAccessSettings(String roomId) =>
      throw UnsupportedError('Access settings unavailable');
  Future<void> setRoomAccess(
    String roomId,
    String joinRule, {
    String? spaceId,
  }) => throw UnsupportedError('Access settings unavailable');
  Future<void> setRoomHistoryVisibility(String roomId, String value) =>
      throw UnsupportedError('History settings unavailable');
  Future<void> setRoomDiscoverable(String roomId, bool value) =>
      throw UnsupportedError('Directory settings unavailable');
  Future<void> setSpacePolicy(
    String spaceId, {
    required String defaultChannelAccess,
    required Map<String, bool> eventVisibility,
  }) => throw UnsupportedError('Space policy unavailable');
  Future<SpaceAdministration> getSpaceAdministration(String spaceId) =>
      throw UnsupportedError('Administration is unavailable');
  Object? spaceAdministrationRevision(String spaceId) => null;
  String? get selectedRoomSpaceId => selectedSpaceId;
  Future<Map<String, String>> getBannedMembers(String roomId) async => const {};
  Future<void> unbanRoomMember(String roomId, String userId) =>
      throw UnsupportedError('Unban unavailable');
  Future<void> saveSpaceRoles(
    String spaceId,
    SpaceRoles roles, {
    SpaceRoles? expected,
  }) => throw UnsupportedError('Role editing is unavailable');
  Future<void> applySpaceRolePower(
    String spaceId,
    String roomId,
    SpaceRoles reviewedRoles,
  ) => throw UnsupportedError('Role power is unavailable');
  Future<void> setAdministrationRule(
    String roomId,
    AdministrationRule rule,
    int level,
  ) => throw UnsupportedError('Permission editing is unavailable');
  bool canManageSpaceChannelLayout(String spaceId) => false;
  bool canSetSpaceChannelLayoutPowerLevel(String spaceId) => false;
  Future<void> setSpaceChannelLayoutPowerLevel(
    String spaceId,
    int powerLevel,
  ) async {}
  Future<void> renameRoom(String roomId, String name);
  Future<void> setRoomTopic(String roomId, String topic);
  Future<void> setRoomAvatar(String roomId, Uint8List? bytes);
  Future<void> leaveRoom(String roomId);
  Future<void> setMemberPowerLevel(String userId, int powerLevel);
  Future<void> kickMember(String userId, {String? reason}) async =>
      throw UnsupportedError('Kicking members is unavailable');
  Future<void> banMember(String userId, {String? reason}) async =>
      throw UnsupportedError('Banning members is unavailable');
  Future<void> timeoutMember(String userId, DateTime until) async =>
      throw UnsupportedError('Member timeouts are unavailable');
  Future<void> unbanMember(String userId) async =>
      throw UnsupportedError('Unbanning members is unavailable');
  bool canInviteToRoom(String roomId) => false;
  Future<void> inviteMember(
    String userId, {
    String? reason,
    String? roomId,
  }) async => throw UnsupportedError('Inviting members is unavailable');
  Future<void> acceptRoomInvite(String roomId) async =>
      throw UnsupportedError('Joining invited rooms is unavailable');
  Future<void> rejectRoomInvite(String roomId) async =>
      throw UnsupportedError('Rejecting room invitations is unavailable');
  Future<void> approveKnock(String userId) async => inviteMember(userId);
  Future<void> rejectKnock(String userId) async =>
      kickMember(userId, reason: 'Join request declined');
  Future<List<String>> getRoomAliases(String roomId) async => const [];
  Future<void> addRoomAlias(String roomId, String alias) async =>
      throw UnsupportedError('Room aliases are unavailable');
  Future<void> deleteRoomAlias(String alias) async =>
      throw UnsupportedError('Room aliases are unavailable');
  Future<void> setRoomCanonicalAlias(String roomId, String? alias) async =>
      throw UnsupportedError('Room aliases are unavailable');

  /// Returns a field-aware cached profile.
  ///
  /// Presence follows Matrix sync continuously, status and textual profile
  /// fields refresh periodically, and large profile media remains pooled.
  /// Setting [refresh] explicitly refreshes every field and re-downloads the
  /// avatar, profile banner, and voice background.
  Future<UserProfileSummary> getUserProfile(
    String userId, {
    bool refresh = false,
  });
  Future<Uint8List?> getProfileImage(
    String userId, {
    required bool banner,
  }) async {
    final profile = await getUserProfile(userId);
    return banner ? profile.bannerBytes : profile.avatarBytes;
  }

  Future<void> updateOwnProfileFields({
    String? bio,
    String? pronouns,
    String? timezone,
    String? statusMessage,
    int? profileColor,
    int? profileColorSecondary,
    Uint8List? bannerBytes,
    bool removeBanner,
  });

  /// Updates SeND's optional RTC tile presentation fields.
  Future<void> updateOwnVoicePresentation({
    int? color,
    Uint8List? backgroundBytes,
    bool removeColor = false,
    bool removeBackground = false,
  }) async {}
  Future<void> startDirectChat(String userId);
  Future<void> startDirectChatWithEncryption(
    String userId, {
    required bool encrypted,
  }) {
    if (!encrypted) {
      throw UnsupportedError('Unencrypted chat creation is unavailable');
    }
    return startDirectChat(userId);
  }

  SavedGifReference? uploadedGifForSource(Uri source) => null;
  Future<Uint8List?> loadForwardingAvatar(String roomId) async =>
      forwardingRooms
          .where((room) => room.id == roomId)
          .firstOrNull
          ?.avatarBytes;
  Future<List<SpaceDirectoryEntry>> searchPublicSpaces(String query);
  Future<void> joinPublicSpace(String roomId);
  Future<void> setUserBlocked(String userId, bool blocked);
  Future<void> refreshAudioInputs();
  Future<void> selectAudioInput(String? deviceId);
  Future<void> selectAudioOutput(String? deviceId);
  Future<void> selectCamera(String? deviceId);
  Future<void> refreshDevices();
  Future<void> refreshProfile();
  Future<void> setProfileDisplayName(String displayName);
  Future<void> setProfileAvatar(
    Uint8List? bytes, {
    String fileName = 'avatar.png',
    String mimeType = 'image/png',
  });
  Future<void> removeDevice(String deviceId, String password);
  Future<void> requestDeviceVerification(String deviceId) async =>
      throw UnsupportedError('Device verification is unavailable');
  Future<void> deleteAccount(String password);
  Future<void> changeAccountPassword(
    String currentPassword,
    String newPassword,
  ) => Future.error(UnsupportedError('Password changes are unavailable.'));
  Future<void> refreshStorageUsage();
  Future<void> clearMediaCache();
  Future<void> joinVoiceRoom(String roomId);
  Future<void> leaveVoiceRoom();
  Future<void> setVoiceMuted(bool muted);
  Future<void> setVoiceDeafened(bool deafened);
  Future<void> setVoiceCameraEnabled(bool enabled);
  Future<void> setVoiceScreenSharing(bool enabled);
  Future<void> startVoiceScreenSharing({
    required bool withAudio,
    int height = 1080,
    int fps = 30,
    String? sourceId,
  }) => setVoiceScreenSharing(true);
  ({int height, int fps}) get screenShareQuality => (height: 1080, fps: 30);
  Future<bool> updateVoiceScreenShareQuality(int height, int fps) async =>
      false;
  double participantStreamVolume(String userId) => 1;
  Future<void> setParticipantStreamVolume(String userId, double volume) async {}
  Future<void> setParticipantVolume(String userId, double volume);
  Future<void> setParticipantLocallyMuted(String userId, bool muted);
  Future<void> setComposerTyping(bool typing);
  List<ChatMessage> searchMessages(String query);
  Future<List<ChatMessage>> searchRoomHistory(String query);
  Future<void> setSelectedRoomMuted(bool muted);
  Future<void> setRoomMuted(String roomId, bool muted);
  Future<void> setRoomNotificationMode(
    String roomId,
    RoomNotificationMode mode,
  ) async => setRoomMuted(roomId, mode == RoomNotificationMode.muted);
  Future<void> muteRoomUntil(String roomId, DateTime? until) async =>
      setRoomMuted(roomId, until != null);
  Future<void> markRoomUnread(String roomId, bool unread) async {}
  Future<void> markMessageUnread(String eventId) async {
    final room = roomIdForMessage(eventId) ?? selectedRoom?.id;
    if (room != null) await markRoomUnread(room, true);
  }

  Future<void> setNotificationPreviewsEnabled(bool enabled);

  /// Registers the private UnifiedPush capability endpoint with Matrix.
  /// Implementations must never log or display the full endpoint.
  Future<void> setUnifiedPushEndpoint(String endpoint) async {}

  /// Checks and repairs the current Android device's Matrix pusher.
  Future<String> reconcileUnifiedPushEndpoint(String endpoint) async =>
      'unsupported';

  Future<void> removeUnifiedPushEndpoint(String endpoint) async {}
  Future<void> updatePreferences(AppPreferences preferences);
  Future<void> setAppearanceSync(
    bool enabled, {
    bool useDeviceAppearance = true,
  }) => updatePreferences(preferences.copyWith(syncAppearance: enabled));
  Future<void> loadMoreHistory({String? anchorEventId});
  Future<void> loadMoreFuture({String? anchorEventId});
  Future<List<ChatMessage>> loadPinnedMessages();
  Future<void> toggleMessagePinned(String messageId) async {}
  Future<void> toggleMessageBookmarked(String messageId) async {}
  Future<void> jumpToPresent();
  Future<void> jumpToEvent(String eventId);
  bool canSendMessagesToRoom(String roomId) => true;

  List<RoomSummary> get forwardingRooms => [...rooms, ...archivedRooms];

  Future<void> forwardMessages({
    required String sourceRoomId,
    required List<String> eventIds,
    required String destinationRoomId,
    bool allowUnencrypted = false,
  }) async => throw UnsupportedError('Forwarding is unavailable');

  Future<Uint8List> loadSavedGifPreview(SavedGifReference reference) async =>
      throw UnsupportedError('This GIF is unavailable.');
  Future<void> sendSavedGif(
    SavedGifReference reference, {
    required String roomId,
    String? replyToMessageId,
    bool allowUnencrypted = false,
  }) async => throw UnsupportedError('This GIF is unavailable.');

  Future<void> sendMessage(
    String text, {
    String? roomId,
    String? formattedBody,
    String? replyToMessageId,
    String? editMessageId,
  });
  Future<void> scheduleMessage(
    String text,
    DateTime sendAt, {
    String? roomId,
    String? replyToMessageId,
  }) async => throw UnsupportedError('Scheduled sending is unavailable');
  Future<void> cancelScheduledMessage(String scheduledMessageId) async {}
  Future<void> sendPoll(PollDraft poll, {String? roomId}) async =>
      throw UnsupportedError('Polls are unavailable');
  Future<void> answerPoll(String messageId, List<String> answerIds) async =>
      throw UnsupportedError('Polls are unavailable');
  Future<void> endPoll(String messageId) async =>
      throw UnsupportedError('Polls are unavailable');
  Future<void> sendSticker(StickerSummary sticker, {String? roomId}) async =>
      throw UnsupportedError('Stickers are unavailable');
  Future<void> refreshStickerPacks() async {}
  Future<StickerPackSummary?> resolveStickerPack({
    String? packId,
    Uri? mediaUri,
  }) async {
    await refreshStickerPacks();
    for (final pack in stickerPacks) {
      if (pack.id == packId ||
          pack.stickers.any((item) => item.mxcUri == mediaUri)) {
        return pack;
      }
    }
    return null;
  }

  Future<void> savePersonalStickerPack(StickerPackDraft pack) async =>
      throw UnsupportedError('Sticker-pack editing is unavailable');
  bool canManageStickerPacksInRoom(String roomId) => false;
  Future<void> saveRoomStickerPack(
    String roomId,
    StickerPackDraft pack,
  ) async => throw UnsupportedError('Room sticker packs are unavailable');
  Future<void> publishPersonalStickerPack(
    StickerPackSummary pack,
    String roomId,
  ) async => throw UnsupportedError('Publishing sticker packs is unavailable');
  Future<void> deleteStickerPack(StickerPackSummary pack) async =>
      throw UnsupportedError('Sticker-pack deletion is unavailable');
  Future<void> replaceStickerPack(
    StickerPackSummary existing,
    StickerPackDraft replacement,
  ) async => throw UnsupportedError('Sticker-pack editing is unavailable');
  Future<void> setStickerPackGloballyEnabled(
    StickerPackSummary pack,
    bool enabled,
  ) async => throw UnsupportedError('Sticker-pack activation is unavailable');
  Future<void> setPresenceMode(PresenceMode mode) async {}
  Future<SpacePagesSummary> getSpacePages(String spaceId) async =>
      const SpacePagesSummary();
  Future<void> setSpacePages(String spaceId, SpacePagesSummary pages) async {}
  Future<SpaceProfileOverride?> getSpaceProfileOverride(String spaceId) async =>
      null;
  Future<void> setSpaceProfileOverride(SpaceProfileOverride profile) async {}
  Future<void> redactMessage(String messageId);
  Future<void> retryMessage(String messageId);
  Future<void> cancelPendingMessage(String messageId);
  Future<void> toggleReaction(
    String messageId,
    String key, {
    CustomEmojiReference? customEmoji,
  });
  Future<void> sendAttachment(
    AttachmentDraft attachment, {
    String? roomId,
    String? replyToMessageId,
  });
  Future<Uint8List> downloadAttachment(
    String messageId, {
    bool thumbnail = false,
  });
  Future<MediaPlaybackSource?> getMediaPlaybackSource(String messageId);

  /// Releases credentials and local proxy capability state held for playback.
  ///
  /// Backends without retained playback resources may keep the default no-op.
  Future<void> releaseMediaPlaybackSource(String messageId) async {}
  Future<String?> getAttachmentReference(String messageId);
}

bool catalogMatches(ChatMessage message, String kind) =>
    !message.redacted &&
    switch (kind) {
      'media' =>
        message.attachment?.kind == AttachmentKind.image ||
            message.attachment?.kind == AttachmentKind.video,
      'document' =>
        message.attachment?.kind == AttachmentKind.audio ||
            message.attachment?.kind == AttachmentKind.file,
      'link' =>
        hasMessageWebLink(message.body, message.formattedBody) ||
            message.linkPreviews.isNotEmpty,
      _ => false,
    };
