import 'audio_attachment_player.dart';
import 'reply_quote_text.dart';
import 'avatar_presence.dart';
import '../services/socks_proxy.dart';
import '../services/native_link_video_proxy.dart';
import 'dart:async';
import 'video_playback_status.dart';
import 'video_playback_overlay.dart';
import 'large_upload_warning.dart';
import 'activity_widgets.dart';
import 'home_room_menu.dart';
import 'archive_navigation.dart';
import 'chat_activity_stamp.dart';
import 'measured_avatar_stack.dart';
import 'emoji_typography.dart';
import 'channel_category_menu.dart';
import 'message_action_menu.dart';
import 'forward_message_dialog.dart';
import 'delete_message_group.dart';
import 'message_highlight.dart';
import 'read_only_conversation.dart';
import '../services/raw_image.dart';
import 'threshold_feedback.dart';
import 'queued_attachment_preview.dart';
import 'timeline_media_geometry.dart';
import '../services/queued_message.dart';
import 'attachment_image_editor.dart';
import 'navigation_polish.dart';
import 'gif_favourite_button.dart';
import 'voice_message_composer.dart';
import '../services/platform_io.dart';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/native_video_player_options.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:mime/mime.dart';
import 'package:super_clipboard/super_clipboard.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/chat_backend.dart';
import '../backend/thread_session.dart';
import '../backend/conversation_send_target.dart';
import '../models/forum_post.dart';
import '../services/browser_file_picker.dart';
import '../services/browser_image_paste.dart';
import '../models/chat_models.dart';
import '../services/gif_service.dart';
import '../services/clipboard_image.dart';
import '../services/encoded_image_dimensions.dart';
import '../services/media_aspect_ratio.dart';
import '../services/secret_redaction.dart';
import '../services/temporary_attachment_store.dart';
import '../services/emoji_repository.dart';
import '../services/emoji_completion.dart';
import '../services/room_send_queue.dart';
import '../services/attachment_admission.dart';
import '../services/favourite_reactions_store.dart';
import '../services/custom_emoji.dart';
import '../services/draft_store.dart';
import 'giphy_dialog.dart';
import 'emoji_picker_dialog.dart';
import 'expression_picker.dart';
import 'plain_message_editor.dart';
import 'settings_screen.dart';
import 'profile_dialog.dart';
import 'profile_card.dart';
import 'app_shortcuts.dart';
import 'rich_message.dart';
import 'message_metadata.dart';
import '../services/receipt_frontiers.dart';
import 'matrix_html_text.dart';
import 'voice_room_view.dart';
import 'call_and_chat_layout.dart';
import 'incoming_call_banner.dart';
import 'mobile/mobile_timeline.dart';
import 'voice_control_island.dart';
import 'deltiecord_theme.dart';
import 'json_theme.dart';
import '../services/spoiler_reveals.dart';
import 'advanced_chat_dialogs.dart';
import 'advanced_chat_views.dart';
import 'poll_card.dart';
import 'member_management.dart';
import 'presence_controls.dart';
import 'space_settings_screen.dart';
import 'create_server_dialog.dart';
import 'channel_join_indicator.dart';
import 'personal_organisation.dart';
import 'typing_indicator.dart';
import 'timeline_columns.dart';
import 'message_spacing.dart';
import 'timeline_scroll_anchor.dart';
import 'relative_activity_time.dart';
import 'room_search_panel.dart';
import 'room_details_panel.dart';
import 'room_event_visibility_dialog.dart';
import 'room_access_dialog.dart';
import 'media_album.dart';
import 'encryption_attention_banner.dart';
import 'lifecycle_memory_image.dart';

part 'chat_navigation.dart';
part 'conversation_view.dart';
part 'message_composer.dart';
part 'message_row.dart';
part 'message_media.dart';
part 'recipient_profile_panel.dart';
part 'member_sidebar.dart';
part 'thread_view.dart';
part 'forum_view.dart';

// The two bottom panels meet across separate widget trees. Keeping their
// geometry shared prevents one-pixel seams when either side is refactored.
const double _bottomPanelHeight = 56;
const double _composerControlHeight = 38;
const double _composerEditorHeight = 36;
const double _bottomPanelVerticalInset = 8;
const double _composerIslandVerticalInset = 6;

// Flutter Quill represents a clipboard image embed with U+FFFC. SeND
// sends that image as a Matrix attachment, so the document marker must never
// leak into the accompanying body as a visible "OBJ" replacement glyph.
String _withoutAttachmentPlaceholders(String value) =>
    value.replaceAll('\uFFFC', '');

enum _SidePanelView { profile, members }

double _composerEditorHeightFor(BuildContext context) => max(
  _composerEditorHeight,
  MediaQuery.textScalerOf(context).scale(15) * 1.2 + 14,
);

double _composerControlHeightFor(BuildContext context) => max(
  _composerControlHeight,
  // The editor's one-pixel border sits outside constrained content.
  _composerEditorHeightFor(context) + 2,
);

double _bottomPanelHeightFor(BuildContext context) => max(
  _bottomPanelHeight,
  _composerControlHeightFor(context) +
      ((_bottomPanelVerticalInset + _composerIslandVerticalInset) * 2),
);

double _densityBetween(
  double value, {
  required double roomy,
  required double compact,
}) {
  return ui.lerpDouble(roomy, compact, value)!;
}

class _DesktopNavigation extends InheritedWidget {
  const _DesktopNavigation({
    required this.openSpaces,
    required this.openRooms,
    required this.close,
    required super.child,
  });
  final VoidCallback? openSpaces, openRooms;
  final VoidCallback close;
  static _DesktopNavigation? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DesktopNavigation>();
  @override
  bool updateShouldNotify(_DesktopNavigation oldWidget) => true;
}

class ChatShell extends StatefulWidget {
  const ChatShell({required this.backend, super.key});

  final ChatBackend backend;

  @override
  State<ChatShell> createState() => _ChatShellState();
}

class _ChatShellState extends State<ChatShell> {
  late final QuillController _message;
  void Function()? _removeBrowserPaste;
  final _composerFocus = FocusNode(debugLabel: 'message composer');
  int _pendingSends = 0;
  bool get _sending => _pendingSends > 0;
  final List<AttachmentDraft> _pendingAttachments = [];
  ChatMessage? _replyingTo;
  ChatMessage? _editingMessage;
  String? _mentionQuery;
  int? _mentionStart;
  int _mentionSelectionIndex = 0;
  bool _wasTyping = false;
  final GifService _giphy = GifService();
  final _composerKey = GlobalKey<_MessageComposerState>();
  final _conversationKey = GlobalKey<_ConversationState>();
  final _draftStore = DraftStore();
  final Map<String, _RoomDraft> _memoryDrafts = {};
  String? _draftRoomId;
  bool _restoringDraft = false;
  bool _sidePanelVisible = true;
  // 0: closed, 1: spaces, 2: chats/channels.
  int _navigationDrawer = 0;
  void _closeNavigation() {
    if (_navigationDrawer != 0) setState(() => _navigationDrawer = 0);
  }

  String? _threadRootId;
  bool _voiceChatVisible = false;
  final Map<String, ({String text, List<CustomEmojiTextSpan> emojis})>
  _voiceChatDrafts = {};

  void _openDiscussion(String rootId) => setState(() {
    _threadRootId = rootId;
    _sidePanelVisible = true;
  });
  bool _sidePanelAvailable = false;
  _SidePanelView _sidePanelView = _SidePanelView.profile;
  RoomMemberSummary? _sidePanelMember;
  bool? _reportedConversationVisible;
  late SessionStatus _lastBackendStatus;

  @override
  void initState() {
    super.initState();
    _removeBrowserPaste = listenBrowserImagePaste(
      enabled: () => mounted && _composerFocus.hasFocus,
      contextKey: () => widget.backend.selectedRoom?.id,
      onImages: _queueAttachments,
      onError: (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(error)));
        }
      },
    );
    _message = QuillController.basic();
    _message.addListener(_updateMentionQuery);
    _message.addListener(_saveActiveDraft);
    _lastBackendStatus = widget.backend.status;
    _draftRoomId = widget.backend.selectedRoom?.id;
    widget.backend.addListener(_handleBackendRoomChange);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handleBackendRoomChange();
    });
    unawaited(_initializeDrafts());
  }

  void _invokeShortcut(AppShortcutAction action) {
    switch (action) {
      case AppShortcutAction.openSettings:
        showDeltiecordSettings(context, widget.backend);
      case AppShortcutAction.toggleMicrophone:
        widget.backend.setVoiceMuted(!widget.backend.voiceMuted);
      case AppShortcutAction.toggleDeafen:
        widget.backend.setVoiceDeafened(!widget.backend.voiceDeafened);
      case AppShortcutAction.disconnectVoice:
        widget.backend.leaveVoiceRoom();
      case AppShortcutAction.openGifPicker:
        _showGifPicker();
      case AppShortcutAction.openEmojiPicker:
        _composerKey.currentState?.showEmojiPicker();
      case AppShortcutAction.openFilePicker:
        _attachFile();
      case AppShortcutAction.focusComposer:
        _composerFocus.requestFocus();
      case AppShortcutAction.searchRoom:
        _conversationKey.currentState?.showSearch();
      case AppShortcutAction.toggleMembers:
        _showMembersPanel();
    }
  }

  Future<void> _initializeDrafts() async {
    await _draftStore.initialize();
    if (!mounted) return;
    _restoreDraft(widget.backend.selectedRoom?.id);
    if (_draftStore.warning case final warning?) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(warning)));
    }
  }

  int _inboxRevision = 0;
  int _threadRevision = 0;
  int _notificationRevision = 0;

  void _handleBackendRoomChange() {
    if (_notificationRevision !=
        widget.backend.notificationNavigationRevision) {
      _notificationRevision = widget.backend.notificationNavigationRevision;
      setState(() {
        _threadRootId = null;
        _voiceChatVisible = false;
      });
    }
    final request = widget.backend.threadNavigationRequest;
    if (request != null && request.revision != _threadRevision) {
      _threadRevision = request.revision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.backend.selectedRoom?.id == request.roomId) {
          if (MediaQuery.sizeOf(context).width >= 1100) {
            _openDiscussion(request.rootId);
          } else {
            openDiscussionById(
              context,
              widget.backend,
              request.roomId,
              request.rootId,
            );
          }
        }
      });
    }
    if (_inboxRevision != widget.backend.inboxRequestRevision) {
      _inboxRevision = widget.backend.inboxRequestRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showUnifiedInbox(
          context,
          widget.backend,
          onOpen: (item) async {
            await widget.backend.selectRoom(item.roomId);
          },
        );
      });
    }
    final status = widget.backend.status;
    if (status == SessionStatus.signedOut &&
        _lastBackendStatus != SessionStatus.signedOut) {
      _lastBackendStatus = status;
      _draftRoomId = null;
      _memoryDrafts.clear();
      _restoringDraft = true;
      try {
        _message.document = Document();
      } finally {
        _restoringDraft = false;
      }
      _pendingAttachments.clear();
      _replyingTo = null;
      _editingMessage = null;
      unawaited(_draftStore.clear());
      return;
    }
    _lastBackendStatus = status;
    final roomId = widget.backend.selectedRoom?.id;
    if (roomId == _draftRoomId) return;
    _storeCurrentDraft();
    _restoreDraft(roomId);
    _threadRootId = null;
    _voiceChatVisible = false;
    _sidePanelMember = null;
    _sidePanelView = widget.backend.selectedRoom?.isDirect == true
        ? _SidePanelView.profile
        : _SidePanelView.members;
  }

  void _showMembersPanel() {
    setState(() {
      _voiceChatVisible = false;
      _sidePanelMember = null;
      _sidePanelView = _SidePanelView.members;
      _sidePanelVisible = true;
    });
  }

  void _showRoomDetails() {
    final room = widget.backend.selectedRoom;
    if (room == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: SizedBox(
          width: 760,
          height: 720,
          child: RoomDetailsPanel(
            backend: widget.backend,
            room: room,
            onDismiss: () => Navigator.pop(context),
          ),
        ),
      ),
    );
  }

  void _showProfilePanel(RoomMemberSummary member, [Offset? anchor]) {
    if (!_sidePanelAvailable) {
      showMemberProfile(context, widget.backend, member, anchor: anchor);
      return;
    }
    setState(() {
      _sidePanelMember = member;
      _sidePanelView = _SidePanelView.profile;
      _sidePanelVisible = true;
    });
  }

  void _showProfilePopover(RoomMemberSummary member, [Offset? anchor]) {
    showMemberProfile(context, widget.backend, member, anchor: anchor);
  }

  void _saveActiveDraft() {
    if (_restoringDraft) return;
    final roomId = _draftRoomId;
    if (roomId == null) return;
    _draftStore.write(roomId, _message.document.toDelta().toJson());
  }

  void _storeCurrentDraft() {
    final roomId = _draftRoomId;
    if (roomId == null) return;
    _memoryDrafts[roomId] = _RoomDraft(
      delta: _message.document.toDelta().toJson(),
      attachments: List.of(_pendingAttachments),
      replyingTo: _replyingTo,
      editingMessage: _editingMessage,
    );
    _saveActiveDraft();
  }

  void _restoreDraft(String? roomId) {
    _draftRoomId = roomId;
    final memory = roomId == null ? null : _memoryDrafts[roomId];
    final stored = roomId == null ? null : _draftStore.read(roomId);
    final delta = memory?.delta ?? stored?.delta;
    _restoringDraft = true;
    try {
      _message.document = delta == null || delta.isEmpty
          ? Document()
          : Document.fromJson(delta);
      final end = max(0, _message.document.length - 1);
      _message.updateSelection(
        TextSelection.collapsed(offset: end),
        ChangeSource.local,
      );
      if (mounted) {
        setState(() {
          _pendingAttachments
            ..clear()
            ..addAll(memory?.attachments ?? const []);
          _replyingTo = memory?.replyingTo;
          _editingMessage = memory?.editingMessage;
        });
      }
    } finally {
      _restoringDraft = false;
    }
  }

  void _updateMentionQuery() {
    final text = _message.document.toPlainText();
    final typing = text.trim().isNotEmpty;
    if (typing != _wasTyping) {
      _wasTyping = typing;
      unawaited(widget.backend.setComposerTyping(typing));
    }
    final match = composerMentionQuery(text, _message.selection.extentOffset);
    final query = match?.query;
    final start = match?.start;
    if (query == _mentionQuery && start == _mentionStart) return;
    setState(() {
      _mentionQuery = query;
      _mentionStart = start;
      _mentionSelectionIndex = 0;
    });
  }

  void _insertMention(String targetId) {
    final start = _mentionStart;
    if (start == null) return;
    MentionSuggestion? suggestion;
    for (final candidate in _mentionSuggestions) {
      if (candidate.matrixId == targetId) {
        suggestion = candidate;
        break;
      }
    }
    if (suggestion == null) return;
    insertComposerMention(_message, start, suggestion);
    setState(() {
      _mentionQuery = null;
      _mentionStart = null;
    });
    _composerFocus.requestFocus();
  }

  Future<void> _send() async {
    final sendingRoomId = widget.backend.selectedRoom?.id;
    if (sendingRoomId == null ||
        !widget.backend.canSendMessagesToRoom(sendingRoomId)) {
      return;
    }
    final serialized = serializePlainComposer(_message.document);
    final text = _withoutAttachmentPlaceholders(
      unescapeLiteralEmojiAliases(serialized.plainText),
    ).trim();
    final formatted = serialized.html == null
        ? null
        : _withoutAttachmentPlaceholders(
            unescapeLiteralEmojiAliases(serialized.html!),
          );
    if (text.isEmpty && _pendingAttachments.isEmpty) {
      return;
    }
    var submittedDelta = _message.document.toDelta().toJson();
    var attachments = List<AttachmentDraft>.from(_pendingAttachments);
    final submittedReply = _replyingTo;
    final submittedEdit = _editingMessage;

    // Detach the submitted draft before awaiting the homeserver. Text entered
    // while this send is in flight now belongs to the next message and must
    // never be cleared by completion of the previous request.
    _restoringDraft = true;
    try {
      resetRichComposer(_message);
    } finally {
      _restoringDraft = false;
    }
    setState(() {
      _pendingSends++;
      _pendingAttachments.clear();
      _replyingTo = null;
      _editingMessage = null;
    });
    _memoryDrafts.remove(sendingRoomId);
    _draftStore.remove(sendingRoomId);
    try {
      await widget.backend.submitComposerMessage(
        roomId: sendingRoomId,
        confirmLargeUpload: (files) async =>
            mounted && await confirmLargeUpload(context, files),
        text: text,
        formattedBody: formatted,
        attachments: attachments,
        reply: submittedReply,
        editMessageId: submittedEdit?.id,
      );
    } catch (error) {
      if (error is QueuedSendCancelled) return;
      if (error is PartialComposerSendFailure) {
        attachments = error.attachments;
        submittedDelta = [
          {'insert': '\n'},
        ];
      }
      if (error is AttachmentBudgetExceeded) attachments = error.attachments;
      if (error is LargeUploadCancelled) attachments = error.attachments;
      if (mounted && error is! LargeUploadCancelled) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Message not sent: ${error.toString().replaceFirst('Bad state: ', '')}',
            ),
          ),
        );
      }
      final failedDraft = _RoomDraft(
        delta: submittedDelta,
        attachments: attachments,
        replyingTo: submittedReply,
        editingMessage: submittedEdit,
      );
      if (mounted && widget.backend.selectedRoom?.id == sendingRoomId) {
        final nextDelta = _message.document.toDelta();
        _restoringDraft = true;
        try {
          _message.document = restoreFailedComposer(
            Document.fromJson(submittedDelta),
            Document.fromDelta(nextDelta),
          );
          _message.updateSelection(
            TextSelection.collapsed(
              offset: max(0, _message.document.length - 1),
            ),
            ChangeSource.local,
          );
        } finally {
          _restoringDraft = false;
        }
        setState(() {
          _pendingAttachments.insertAll(0, attachments);
          _replyingTo ??= submittedReply;
          _editingMessage ??= submittedEdit;
        });
        _storeCurrentDraft();
      } else {
        _memoryDrafts[sendingRoomId] = failedDraft;
      }
      _draftStore.write(sendingRoomId, submittedDelta);
    } finally {
      if (mounted) setState(() => _pendingSends--);
    }
  }

  Future<void> _createPoll() async {
    final poll = await showPollComposer(context);
    if (poll == null || !mounted) return;
    final room = widget.backend.selectedRoom?.id;
    if (room == null) return;
    await widget.backend.enqueueRoomSend(
      room,
      () => widget.backend.sendPoll(poll, roomId: room),
    );
    _composerFocus.requestFocus();
  }

  Future<void> _sendSticker() async {
    final sticker = await showStickerPicker(context, widget.backend);
    if (sticker == null || !mounted) return;
    final room = widget.backend.selectedRoom?.id;
    if (room == null) return;
    await widget.backend.enqueueRoomSend(
      room,
      () => widget.backend.sendSticker(sticker, roomId: room),
    );
    _composerFocus.requestFocus();
  }

  Future<void> _scheduleCurrentMessage() async {
    if (_sending) return;
    final text = serializePlainComposer(_message.document).plainText.trim();
    if (text.isEmpty) return;
    if (_pendingAttachments.isNotEmpty || _editingMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Scheduled sending currently supports new text messages.',
          ),
        ),
      );
      return;
    }
    final sendAt = await showSchedulePicker(context);
    if (sendAt == null || !mounted) return;
    await widget.backend.scheduleMessage(
      text,
      sendAt,
      roomId: widget.backend.selectedRoom?.id,
      replyToMessageId: _replyingTo?.id,
    );
    _restoringDraft = true;
    try {
      resetRichComposer(_message);
    } finally {
      _restoringDraft = false;
    }
    setState(() => _replyingTo = null);
    final roomId = widget.backend.selectedRoom?.id;
    if (roomId != null) {
      _memoryDrafts.remove(roomId);
      _draftStore.remove(roomId);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Message scheduled for ${sendAt.toLocal()}')),
      );
      _composerFocus.requestFocus();
    }
  }

  void _replyTo(ChatMessage message) {
    setState(() {
      _replyingTo = message;
      _editingMessage = null;
    });
    _composerFocus.requestFocus();
  }

  void _edit(ChatMessage message) {
    _message.document = plainMessageDocument(
      message.body,
      message.formattedBody,
    );
    _message.updateSelection(
      TextSelection.collapsed(offset: _message.document.length - 1),
      ChangeSource.local,
    );
    setState(() {
      _editingMessage = message;
      _replyingTo = null;
    });
    _composerFocus.requestFocus();
  }

  void _cancelComposerAction() {
    // Reply cancellation preserves the draft; edit cancellation must not leave
    // the old message (including its custom-emoji link attributes) ready to send.
    if (_editingMessage != null) {
      _message.document = Document();
      _message.updateSelection(
        const TextSelection.collapsed(offset: 0),
        ChangeSource.local,
      );
    }
    setState(() {
      _replyingTo = null;
      _editingMessage = null;
    });
    _composerFocus.requestFocus();
  }

  Future<void> _attachFile() async {
    final result = await FilePicker.pickFiles(
      withData: kIsWeb,
      allowMultiple: true,
    );
    if (!mounted || result == null || result.files.isEmpty) return;
    try {
      validateAttachmentSelection(result.files.map((file) => file.size));
    } catch (error) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$error')));
      return;
    }
    final drafts = <AttachmentDraft>[];
    for (var index = 0; index < result.files.length; index++) {
      final picked = result.files[index];
      final bytes = picked.bytes ?? await result.xFiles[index].readAsBytes();
      if (!mounted) return;
      drafts.add(
        AttachmentDraft(
          bytes: bytes,
          name: picked.name,
          mimeType:
              lookupMimeType(picked.name, headerBytes: bytes) ??
              'application/octet-stream',
          spoiler: false,
        ),
      );
    }
    _queueAttachments(drafts);
  }

  Future<void> _showGifPicker() async {
    final gif = await showDialog<GifSearchResult>(
      context: context,
      builder: (context) => GiphyDialog(service: _giphy),
    );
    if (gif == null || !mounted) {
      _composerFocus.requestFocus();
      return;
    }
    final sendingRoomId = widget.backend.selectedRoom?.id;
    final submittedReply = _replyingTo;
    setState(() => _pendingSends++);
    try {
      if (sendingRoomId == null) return;
      final reuse =
          gif.message ?? widget.backend.uploadedGifForSource(gif.shareUrl);
      if (reuse != null) {
        try {
          final sent = await sendSavedGifToRoom(
            context,
            widget.backend,
            GifSearchResult.saved(reuse, width: gif.width, height: gif.height),
            roomId: sendingRoomId,
            replyToMessageId: submittedReply?.id,
          );
          if (sent &&
              mounted &&
              widget.backend.selectedRoom?.id == sendingRoomId &&
              _replyingTo?.id == submittedReply?.id) {
            setState(() => _replyingTo = null);
            unawaited(_giphy.recordSent(gif).catchError((Object _) {}));
          }
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Could not send this GIF. The original message may be unavailable.',
                ),
              ),
            );
          }
        }
        return;
      }
      await widget.backend.enqueueRoomSend(sendingRoomId, () async {
        final service = GifService();
        late Uint8List bytes;
        try {
          bytes = await service.download(gif);
        } finally {
          service.dispose();
        }
        await widget.backend.sendAttachment(
          AttachmentDraft(
            bytes: bytes,
            name: 'klipy-${DateTime.now().millisecondsSinceEpoch}.gif',
            gifSource: gif.shareUrl,
            mimeType: 'image/gif',
            spoiler: false,
          ),
          roomId: sendingRoomId,
          replyToMessageId: submittedReply?.id,
        );
      });
      if (mounted && _replyingTo?.id == submittedReply?.id) {
        setState(() => _replyingTo = null);
      }
      if (mounted) unawaited(_giphy.recordSent(gif).catchError((Object _) {}));
    } finally {
      if (mounted) setState(() => _pendingSends--);
    }
    _composerFocus.requestFocus();
  }

  void _queueClipboardImage(Uint8List bytes) {
    final mimeType = lookupMimeType('', headerBytes: bytes) ?? 'image/png';
    final extension = switch (mimeType) {
      'image/gif' => 'gif',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      _ => 'png',
    };
    _queueAttachment(
      bytes: bytes,
      name: 'clipboard-${DateTime.now().millisecondsSinceEpoch}.$extension',
      mimeType: mimeType,
    );
  }

  void _queueAttachment({
    required Uint8List bytes,
    required String name,
    required String mimeType,
  }) async {
    if (!mounted) return;
    _queueAttachments([
      AttachmentDraft(
        bytes: bytes,
        name: name,
        mimeType: mimeType,
        spoiler: false,
      ),
    ]);
  }

  void _queueAttachments(List<AttachmentDraft> attachments) {
    if (!mounted || attachments.isEmpty) return;
    try {
      validateAttachmentSelection(
        [
          ..._pendingAttachments,
          ...attachments,
        ].map((item) => item.bytes.length),
      );
    } catch (error) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$error')));
      return;
    }
    setState(() => _pendingAttachments.addAll(attachments));
    _composerFocus.requestFocus();
  }

  Future<bool> _pasteClipboardImage() async {
    final roomId = widget.backend.selectedRoom?.id;
    try {
      final bytes = await readClipboardImage();
      if (!mounted || bytes == null) return false;
      if (widget.backend.selectedRoom?.id == roomId) {
        _queueClipboardImage(bytes);
      }
      return true;
    } catch (_) {
      // Clipboard permission/format failure must not consume ordinary text.
      return false;
    }
  }

  void _removePendingAttachment(int index) {
    setState(() => _pendingAttachments.removeAt(index));
  }

  void _togglePendingSpoiler(int index) {
    final attachment = _pendingAttachments[index];
    setState(() {
      _pendingAttachments[index] = attachment.copyWith(
        spoiler: !attachment.spoiler,
      );
    });
  }

  @override
  void dispose() {
    _removeBrowserPaste?.call();
    hideLinuxVoiceOverlay(widget.backend);
    widget.backend.setConversationVisible(false);
    _storeCurrentDraft();
    widget.backend.removeListener(_handleBackendRoomChange);
    _message.removeListener(_updateMentionQuery);
    _message.removeListener(_saveActiveDraft);
    _message.dispose();
    _composerFocus.dispose();
    _giphy.dispose();
    unawaited(_draftStore.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final callbacks = <AppShortcutAction, VoidCallback>{
      for (final action in AppShortcutAction.values)
        action: () => _invokeShortcut(action),
    };
    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final entry in widget.backend.preferences.shortcutBindings.entries) {
      final activator = decodeShortcut(entry.value);
      final callback = callbacks[entry.key];
      if (activator != null && callback != null) bindings[activator] = callback;
    }
    bindings[const SingleActivator(LogicalKeyboardKey.escape)] = () {
      if (_navigationDrawer != 0) {
        _closeNavigation();
      } else if (Navigator.of(context).canPop()) {
        Navigator.of(context).maybePop();
      } else if (_editingMessage != null) {
        _conversationKey.currentState?.dismissTemporaryUi();
        _cancelComposerAction();
      } else if (_conversationKey.currentState?.dismissTemporaryUi() == true) {
        _composerFocus.requestFocus();
      } else if (_replyingTo != null || _editingMessage != null) {
        _cancelComposerAction();
      } else {
        _composerFocus.requestFocus();
      }
    };
    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Column(
            children: [
              if (widget.backend.connectionStatus != ConnectionStatus.online)
                _ConnectionBanner(status: widget.backend.connectionStatus),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final showSpaceRail = constraints.maxWidth >= 760;
                    final showRoomPanel = constraints.maxWidth >= 600;
                    if (constraints.maxWidth < 400 ||
                        constraints.maxHeight < 300) {
                      _navigationDrawer = 0;
                      _reportConversationVisibility(false);
                      return ColoredBox(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        child: const Center(child: Text('Too small! >.<')),
                      );
                    }
                    final selectedRoom = widget.backend.selectedRoom;
                    _reportConversationVisibility(
                      selectedRoom != null &&
                          (!selectedRoom.isVoice ||
                              (_voiceChatVisible && _sidePanelVisible)),
                    );
                    final roomMembers = widget.backend.selectedRoomMembers;
                    final otherRoomMembers = roomMembers
                        .where(
                          (member) => member.userId != widget.backend.userId,
                        )
                        .toList(growable: false);
                    RoomMemberSummary? directRecipient;
                    if (selectedRoom?.isDirect == true &&
                        otherRoomMembers.length == 1) {
                      directRecipient = otherRoomMembers.single;
                    }
                    final showMemberSidebar =
                        selectedRoom != null &&
                        (widget.backend.selectedSpaceId != null ||
                            otherRoomMembers.length > 1);
                    final hasSidePanel =
                        (constraints.maxWidth >= 1100 ||
                            (_voiceChatVisible &&
                                constraints.maxWidth >= 900)) &&
                        (directRecipient != null ||
                            showMemberSidebar ||
                            _threadRootId != null ||
                            _voiceChatVisible);
                    _sidePanelAvailable = hasSidePanel;
                    const panelWidth = 280.0;
                    final railWidth = showSpaceRail ? 69.0 : 0.0;
                    final navigationWidth =
                        (showRoomPanel ? panelWidth : 0) + railWidth;
                    final drawer = _navigationDrawer == 1 && !showSpaceRail
                        ? 1
                        : _navigationDrawer == 2 && !showRoomPanel
                        ? 2
                        : 0;
                    // A drawer that becomes a permanent sidebar must not
                    // reopen by itself when the window shrinks again.
                    _navigationDrawer = drawer;
                    return _DesktopNavigation(
                      openSpaces: showSpaceRail
                          ? null
                          : () => setState(() => _navigationDrawer = 1),
                      openRooms: showRoomPanel
                          ? null
                          : () => setState(() => _navigationDrawer = 2),
                      close: _closeNavigation,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Row(
                              children: [
                                if (showSpaceRail) ...[
                                  SizedBox(
                                    width: 68,
                                    child: _SpaceBar(backend: widget.backend),
                                  ),
                                  const VerticalDivider(
                                    width: 1,
                                    color: Colors.transparent,
                                  ),
                                ],
                                if (showRoomPanel)
                                  SizedBox(
                                    width: panelWidth,
                                    child: ClipRRect(
                                      borderRadius: const BorderRadius.only(
                                        topLeft: DeltiecordCorners.corner,
                                      ),
                                      child: _RoomPanel(
                                        backend: widget.backend,
                                      ),
                                    ),
                                  ),
                                Expanded(
                                  child: Column(
                                    children: [
                                      if (!showRoomPanel &&
                                          (selectedRoom == null ||
                                              selectedRoom.isVoice ||
                                              selectedRoom.presentation ==
                                                  RoomPresentation.forum))
                                        Align(
                                          alignment: Alignment.centerLeft,
                                          child: IconButton(
                                            tooltip: 'Show chats',
                                            icon: const Icon(Icons.menu),
                                            onPressed: () => setState(
                                              () => _navigationDrawer = 2,
                                            ),
                                          ),
                                        ),
                                      Expanded(
                                        child: selectedRoom == null
                                            ? const _EmptyConversation()
                                            : selectedRoom.isVoice
                                            ? VoiceRoomView(
                                                backend: widget.backend,
                                                room: selectedRoom,
                                                onOpenChat: () => setState(() {
                                                  _voiceChatVisible = true;
                                                  _sidePanelVisible = true;
                                                }),
                                              )
                                            : selectedRoom.presentation ==
                                                  RoomPresentation.forum
                                            ? ForumView(
                                                backend: widget.backend,
                                                room: selectedRoom,
                                              )
                                            : CallAndChatLayout(
                                                call:
                                                    widget
                                                            .backend
                                                            .activeVoiceRoomId ==
                                                        selectedRoom.id
                                                    ? VoiceRoomView(
                                                        compact: true,
                                                        backend: widget.backend,
                                                        room: selectedRoom,
                                                      )
                                                    : null,
                                                chat: _Conversation(
                                                  key: _conversationKey,
                                                  composerKey: _composerKey,
                                                  backend: widget.backend,
                                                  controller: _message,
                                                  composerFocus: _composerFocus,
                                                  sending: _sending,
                                                  replyingTo: _replyingTo,
                                                  editingMessage:
                                                      _editingMessage,
                                                  onSend: _send,
                                                  onSchedule:
                                                      _scheduleCurrentMessage,
                                                  onPoll: _createPoll,
                                                  onSticker: _sendSticker,
                                                  onReply: _replyTo,
                                                  onEdit: _edit,
                                                  onCancelComposerAction:
                                                      _cancelComposerAction,
                                                  onAttach: _attachFile,
                                                  onGif: _showGifPicker,
                                                  onPasteImage:
                                                      _pasteClipboardImage,
                                                  onDropAttachments:
                                                      _queueAttachments,
                                                  pendingAttachments:
                                                      _pendingAttachments,
                                                  onRemoveAttachment:
                                                      _removePendingAttachment,
                                                  onEditAttachment: (index) async {
                                                    final old =
                                                        _pendingAttachments[index];
                                                    final edited =
                                                        await showAttachmentImageEditor(
                                                          context,
                                                          old,
                                                          preferences: widget
                                                              .backend
                                                              .preferences,
                                                        );
                                                    if (!mounted ||
                                                        edited == null) {
                                                      return;
                                                    }
                                                    final current =
                                                        _pendingAttachments
                                                            .indexOf(old);
                                                    if (current >= 0) {
                                                      setState(
                                                        () =>
                                                            _pendingAttachments[current] =
                                                                edited.copyWith(
                                                                  uploadTooLarge:
                                                                      false,
                                                                ),
                                                      );
                                                    }
                                                  },
                                                  onToggleAttachmentSpoiler:
                                                      _togglePendingSpoiler,
                                                  mentionSuggestions:
                                                      _mentionSuggestions,
                                                  mentionSelectionIndex:
                                                      _mentionSelectionIndex,
                                                  onMentionSelected:
                                                      _insertMention,
                                                  onMentionSelectionChanged:
                                                      (index) => setState(
                                                        () =>
                                                            _mentionSelectionIndex =
                                                                index,
                                                      ),
                                                  onShowMembers:
                                                      _showMembersPanel,
                                                  onOpenDetails:
                                                      _showRoomDetails,
                                                  onShowProfile: (request) =>
                                                      _showProfilePopover(
                                                        request.$1,
                                                        request.$2,
                                                      ),
                                                ),
                                              ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (hasSidePanel)
                                  _SidePanelRegion(
                                    visible: _sidePanelVisible,
                                    width: widget
                                        .backend
                                        .preferences
                                        .sidePanelWidth
                                        .clamp(
                                          260,
                                          min(460, constraints.maxWidth * 0.4),
                                        ),
                                    onToggle: () => setState(
                                      () => _sidePanelVisible =
                                          !_sidePanelVisible,
                                    ),
                                    onResize: (delta) {
                                      final width =
                                          (widget
                                                      .backend
                                                      .preferences
                                                      .sidePanelWidth -
                                                  delta)
                                              .clamp(260.0, 460.0);
                                      widget.backend.updatePreferences(
                                        widget.backend.preferences.copyWith(
                                          sidePanelWidth: width,
                                        ),
                                      );
                                    },
                                    child:
                                        _voiceChatVisible &&
                                            selectedRoom != null
                                        ? MobileTimelineView(
                                            desktopKeyboard: true,
                                            key: ValueKey(
                                              'voice-chat-${selectedRoom.id}',
                                            ),
                                            backend: widget.backend,
                                            room: selectedRoom,
                                            onOpenNavigation: _showMembersPanel,
                                            onOpenDetails: _showRoomDetails,
                                            onOpenSettings: () =>
                                                showDeltiecordSettings(
                                                  context,
                                                  widget.backend,
                                                ),
                                            navigationGestureActive: false,
                                            initialDraft:
                                                _voiceChatDrafts[selectedRoom
                                                        .id]
                                                    ?.text ??
                                                '',
                                            initialCustomEmojis:
                                                _voiceChatDrafts[selectedRoom
                                                        .id]
                                                    ?.emojis ??
                                                const [],
                                            onDraftChanged: (draft) =>
                                                _voiceChatDrafts[selectedRoom
                                                        .id] =
                                                    draft,
                                          )
                                        : _threadRootId != null
                                        ? ThreadView(
                                            key: ValueKey(_threadRootId),
                                            backend: widget.backend,
                                            roomId: selectedRoom!.id,
                                            rootId: _threadRootId!,
                                            onClose: () => setState(
                                              () => _threadRootId = null,
                                            ),
                                          )
                                        : _sidePanelView ==
                                                  _SidePanelView.profile &&
                                              (_sidePanelMember ??
                                                      directRecipient) !=
                                                  null
                                        ? _RecipientProfilePanel(
                                            backend: widget.backend,
                                            onClose: _showMembersPanel,
                                            member:
                                                _sidePanelMember ??
                                                directRecipient!,
                                          )
                                        : _MemberSidebar(
                                            backend: widget.backend,
                                            members: roomMembers,
                                            onMemberSelected: (member) =>
                                                _showProfilePanel(member),
                                          ),
                                  ),
                              ],
                            ),
                          ),
                          if (showRoomPanel)
                            Positioned(
                              left: 0,
                              bottom: 0,
                              width: navigationWidth,
                              child: _CurrentUserPanel(backend: widget.backend),
                            ),
                          if ((widget.backend.activeVoiceRoomId != null &&
                                  widget.backend.activeVoiceRoomId !=
                                      selectedRoom?.id) ||
                              widget.backend.voiceConnectionStatus ==
                                  VoiceConnectionStatus.error)
                            Positioned(
                              left: 12,
                              bottom: _bottomPanelHeightFor(context) + 4,
                              width: showRoomPanel
                                  ? navigationWidth - 24
                                  : min(340, constraints.maxWidth - 24),
                              child: VoiceControlIsland(
                                backend: widget.backend,
                              ),
                            ),
                          Positioned.fill(
                            child: AnimatedSwitcher(
                              duration: Duration(
                                milliseconds:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? 0
                                    : 160,
                              ),
                              child: drawer == 0
                                  ? const SizedBox.shrink()
                                  : BlockSemantics(
                                      key: ValueKey(
                                        'desktop-navigation-drawer-$drawer',
                                      ),
                                      child: FocusScope(
                                        autofocus: true,
                                        child: Stack(
                                          children: [
                                            Positioned.fill(
                                              child: GestureDetector(
                                                key: const ValueKey(
                                                  'desktop-navigation-scrim',
                                                ),
                                                onTap: _closeNavigation,
                                                child: ColoredBox(
                                                  color: Colors.black
                                                      .withValues(alpha: .45),
                                                ),
                                              ),
                                            ),
                                            Align(
                                              alignment: Alignment.centerLeft,
                                              child: TweenAnimationBuilder<Offset>(
                                                tween: Tween(
                                                  begin: const Offset(-1, 0),
                                                  end: Offset.zero,
                                                ),
                                                duration: Duration(
                                                  milliseconds:
                                                      MediaQuery.disableAnimationsOf(
                                                        context,
                                                      )
                                                      ? 0
                                                      : 160,
                                                ),
                                                builder:
                                                    (context, offset, child) =>
                                                        FractionalTranslation(
                                                          translation: offset,
                                                          child: child,
                                                        ),
                                                child: SizedBox(
                                                  width: drawer == 1
                                                      ? 68
                                                      : panelWidth,
                                                  height: double.infinity,
                                                  child: Material(
                                                    color: context
                                                        .deltiecord
                                                        .panel,
                                                    child: drawer == 1
                                                        ? _SpaceBar(
                                                            backend:
                                                                widget.backend,
                                                          )
                                                        : Stack(
                                                            children: [
                                                              _RoomPanel(
                                                                backend: widget
                                                                    .backend,
                                                              ),
                                                              Positioned(
                                                                left: 0,
                                                                right: 0,
                                                                bottom: 0,
                                                                child: _CurrentUserPanel(
                                                                  backend: widget
                                                                      .backend,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                          if (widget.backend.incomingCall != null)
                            Positioned.fill(
                              child: IncomingCallBanner(
                                backend: widget.backend,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _reportConversationVisibility(bool visible) {
    visible = visible && ModalRoute.of(context)?.isCurrent != false;
    if (_reportedConversationVisible == visible) return;
    _reportedConversationVisible = visible;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _reportedConversationVisible != visible) return;
      widget.backend.setConversationVisible(visible);
    });
  }

  List<MentionSuggestion> get _mentionSuggestions => matchingComposerMentions(
    widget.backend.mentionSuggestions,
    _mentionQuery,
  );
}

class _RoomDraft {
  const _RoomDraft({
    required this.delta,
    required this.attachments,
    this.replyingTo,
    this.editingMessage,
  });

  final List<dynamic> delta;
  final List<AttachmentDraft> attachments;
  final ChatMessage? replyingTo;
  final ChatMessage? editingMessage;
}

class _ConnectionBanner extends StatelessWidget {
  const _ConnectionBanner({required this.status});

  final ConnectionStatus status;

  @override
  Widget build(BuildContext context) {
    final (icon, message) = switch (status) {
      ConnectionStatus.connecting => (
        Icons.sync,
        'Connecting to the homeserver…',
      ),
      ConnectionStatus.reconnecting => (
        Icons.sync_problem,
        'Connection interrupted — reconnecting…',
      ),
      ConnectionStatus.offline => (
        Icons.cloud_off_outlined,
        'Offline — messages will send after reconnecting.',
      ),
      ConnectionStatus.online => (Icons.cloud_done_outlined, ''),
    };
    return Material(
      color: const Color(0xff493a1f),
      child: SizedBox(
        height: 34,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 8),
            Text(
              message,
              style: const TextStyle(fontSize: DeltiecordTypeScale.normal),
            ),
          ],
        ),
      ),
    );
  }
}
