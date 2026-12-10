part of 'matrix_backend.dart';

extension _MatrixRoomMetadata on MatrixBackend {
  Future<void> _hydrateMemberAvatars(Room room) async {
    if (!_memberAvatarLoads.add(room.id)) return;
    final client = _client;
    final generation = _memberAvatarGeneration;
    // Getters may run during build. Publish only after leaving that frame's
    // synchronous work, and never restore media after logout/client replacement.
    await Future<void>.delayed(Duration.zero);
    try {
      final members = room.getParticipants();
      for (var start = 0; start < members.length; start += 4) {
        if (generation != _memberAvatarGeneration ||
            !identical(client, _client) ||
            _selectedRoomId != room.id) {
          return;
        }
        await Future.wait(
          members.skip(start).take(4).map((user) async {
            final key = '${room.id}|${user.id}';
            final uri = user.avatarUrl ?? _profileCache[user.id]?.avatarUri;
            if (uri == null || !uri.isScheme('mxc')) return;
            if (_memberAvatarUris[key] == uri &&
                _senderAvatarBytes[key] != null) {
              return;
            }
            if (_memberAvatarUris[key] == uri &&
                (_memberAvatarRetryAfter[key]?.isAfter(DateTime.now()) ??
                    false)) {
              return;
            }
            _memberAvatarUris[key] = uri;
            _memberAvatarRetryAfter[key] = DateTime.now().add(
              const Duration(seconds: 30),
            );
            try {
              final profile = _profileCache[user.id];
              final bytes =
                  profile?.avatarUri == uri &&
                      profile?.profile.avatarBytes != null
                  ? profile!.profile.avatarBytes
                  : await _avatarMedia(uri, AvatarMediaPool.rowDimension);
              if (generation != _memberAvatarGeneration ||
                  !identical(client, _client) ||
                  _memberAvatarUris[key] != uri) {
                return;
              }
              if (bytes != null && bytes.isNotEmpty) {
                _senderAvatarBytes[key] = bytes;
                _memberAvatarRetryAfter.remove(key);
                _notifyBackendListeners();
              }
            } catch (_) {
              // Retry transient media failures on a later member-list refresh.
            }
          }),
        );
      }
    } finally {
      _memberAvatarLoads.remove(room.id);
    }
  }

  RoomSummary _roomSummary(Room room) {
    final isChannel = !room.isSpace && _spaceForRoom(room) != null;
    final isDirect = !room.isSpace && !isChannel && room.isDirectChat;
    final peer = isDirect ? room.directChatMatrixID : null;
    return RoomSummary(
      id: room.id,
      name: room.getLocalizedDisplayname(),
      lastMessage: _eventPreview(room.lastEvent),
      lastActivityAt: room.lastEvent?.originServerTs,
      unreadCount: room.notificationCount,
      highlightCount: room.highlightCount,
      usesChannelIcon: isChannel,
      presentation: _presentationFor(room),
      voiceParticipants: _voiceParticipants(room),
      avatarBytes: _avatarBytes[room.id],
      topic: room.topic,
      isDirect: isDirect,
      directUserId: peer,
      // ignore: deprecated_member_use
      statusMessage: peer == null ? null : _matrix.presences[peer]?.statusMsg,
      encrypted: room.encrypted,
      joined: room.membership == Membership.join,
      presence: isChannel ? UserPresence.offline : _roomPresence(room),
      notificationMode: _notificationModeFor(room),
      mutedUntil: _temporaryRoomMutes[room.id],
      markedUnread: room.markedUnread,
      hasUnreadMessages: room.hasNewMessages,
    );
  }

  UserPresence _roomPresence(Room room) {
    var result = UserPresence.offline;
    for (final user in room.getParticipants()) {
      if (user.id == _matrix.userID) continue;
      // Room summaries are synchronous; sync refreshes this SDK cache and
      // notifies the backend whenever presence changes.
      switch (_matrixPresenceFor(user.id, UserPresence.offline)) {
        case UserPresence.online:
          return UserPresence.online;
        case UserPresence.away:
          result = UserPresence.away;
        default:
          break;
      }
    }
    return result;
  }

  RoomPresentation _presentationFor(Room room) {
    final overridden = _roomPresentationOverrides[room.id];
    if (overridden != null) return overridden;
    final kind = room
        .getState(MatrixBackend._roomPresentationEventType)
        ?.content
        .tryGet<String>('kind');
    return RoomPresentation.values
            .where((value) => value.name == kind)
            .firstOrNull ??
        RoomPresentation.text;
  }

  List<VoiceParticipantSummary> _voiceParticipants(Room room) {
    final memberStates = room.states[EventTypes.GroupCallMember];
    final now = DateTime.now().millisecondsSinceEpoch;
    final participants = <String, VoiceParticipantSummary>{};
    final activeUsers = <String>{
      for (final member in _voice?.membersForRoom(room) ?? const [])
        member.userId,
    };
    for (final state in memberStates?.values ?? <Event>[]) {
      final memberships = state.content.tryGetList('memberships') ?? const [];
      final active = memberships.whereType<Map>().any((membership) {
        final expires = membership['expires_ts'];
        return expires is int && expires > now;
      });
      if (!active) continue;
      activeUsers.add(state.senderId);
    }
    for (final userId in activeUsers) {
      final user = room.unsafeGetUserFromMemoryOrFallback(userId);
      participants[userId] = VoiceParticipantSummary(
        userId: userId,
        displayName: user.calcDisplayname(),
        avatarBytes:
            _senderAvatarBytes['${room.id}|$userId'] ??
            _senderAvatarBytes[userId],
        speaking: rtcParticipantSpeaking(
          local: userId == _matrix.userID,
          muted: _voice?.muted ?? true,
          inputLevel: _voice?.inputLevel ?? 0,
          activeSpeaker: false,
          measuredAudio: _voice?.participantSpeaking(userId) ?? false,
        ),
        localVolume: _voice?.participantVolume(userId) ?? 1,
        locallyMuted: _voice?.participantLocallyMuted(userId) ?? false,
        microphoneMuted: _voice?.participantMicrophoneMuted(userId) ?? false,
      );
    }
    final result = participants.values.toList(growable: false);
    result.sort((a, b) => a.displayName.compareTo(b.displayName));
    return result;
  }

  String _eventPreview(Event? event) {
    if (event == null) return 'No messages yet';
    final decrypted = _decryptedPreviews[event.eventId];
    if (decrypted != null) return decrypted;
    if (event.type == EventTypes.Encrypted) return 'Encrypted message';
    if (event.type == PollEventContent.startType) return 'Poll';
    if (event.type == EventTypes.Sticker) return 'Sticker';
    if (event.type != EventTypes.Message) return 'Room activity';
    return _messagePreview(event);
  }

  String _messagePreview(Event event) => event.calcUnlocalizedBody(
    hideReply: true,
    hideEdit: true,
    plaintextBody: true,
  );

  Future<void> _refreshRoomMetadata() async {
    if (_client?.isLogged() == true) _spaceFollowing.start();
    _roomMetadataRefreshRequested = true;
    if (_refreshingRoomMetadata || !_matrix.isLogged()) return;
    _refreshingRoomMetadata = true;
    var changed = false;
    try {
      if (kIsWeb) await Future<void>.delayed(const Duration(milliseconds: 16));
      do {
        _roomMetadataRefreshRequested = false;
        await _voice?.refreshMemberships();
        final joinedRooms = _joinedRooms;
        final joinedRoomIds = joinedRooms.map((room) => room.id).toSet();
        _roomHeroUsersLoaded.removeWhere(
          (roomId) => !joinedRoomIds.contains(roomId),
        );
        // Prioritise the visible room so metadata work for a large account
        // cannot hold its timeline/avatar behind dozens of inactive rooms.
        final selectedRoomId = _selectedRoomId;
        final orderedRooms = selectedRoomId == null
            ? joinedRooms
            : [
                ...joinedRooms.where((room) => room.id == selectedRoomId),
                ...joinedRooms.where((room) => room.id != selectedRoomId),
              ];
        var processed = 0;
        final avatars = <Future<void>>[];
        for (final room in orderedRooms) {
          try {
            await room.postLoad();
            // Matrix keeps room member state current through /sync. Loading
            // the same hero profiles from SQLite on every sync made metadata
            // refresh cost grow linearly with every room the user had opened.
            if (!room.isSpace && !_roomHeroUsersLoaded.contains(room.id)) {
              await room.loadHeroUsers();
              _roomHeroUsersLoaded.add(room.id);
            }
            final visible =
                room.id == _selectedRoomId ||
                room.id == _selectedSpaceId ||
                (_profileWatchers[room.id]?.values.any(
                      (watch) => watch.visible(),
                    ) ??
                    false) ||
                (_profileWatchers[room.directChatMatrixID]?.values.any(
                      (watch) => watch.visible(),
                    ) ??
                    false);
            if (visible) {
              avatars.add(() async {
                try {
                  if (await _refreshAvatar(room)) {
                    changed = true;
                    _notifyBackendListeners();
                  }
                } catch (_) {
                  /* Other rows can still finish their thumbnails. */
                }
              }());
            }
            if (!room.isSpace) {
              changed = await _refreshPreview(room) || changed;
            }
          } catch (_) {
            // One unavailable avatar or key must not block the other rooms.
          }
          if (kIsWeb && ++processed % 8 == 0) {
            // Awaiting already-resolved SDK futures only drains microtasks;
            // a browser task boundary lets input/painting run during recovery.
            await Future<void>.delayed(Duration.zero);
          }
        }
        await Future.wait(avatars);
        if (kIsWeb && _roomMetadataRefreshRequested) {
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
      } while (_roomMetadataRefreshRequested && _matrix.isLogged());
      // Native UnifiedPush notifications may arrive while Flutter is stopped.
      // Warm their private room-keyed avatar cache while Matrix media is
      // already available here; Space children deliberately inherit the
      // parent Space avatar for server-style notification grouping.
      final joinedRooms = _joinedRooms;
      final spaceAvatarByChildRoom = <String, Uint8List>{};
      for (final space in joinedRooms.where((room) => room.isSpace)) {
        final avatar = _avatarBytes[space.id];
        if (avatar == null) continue;
        for (final child in space.spaceChildren) {
          final roomId = child.roomId;
          if (roomId != null) {
            spaceAvatarByChildRoom.putIfAbsent(roomId, () => avatar);
          }
        }
      }
      for (final room in joinedRooms.where((room) => !room.isSpace)) {
        final notificationAvatar =
            spaceAvatarByChildRoom[room.id] ?? _avatarBytes[room.id];
        if (notificationAvatar != null) {
          _cacheNotificationAvatar(room.id, notificationAvatar);
        }
      }
    } finally {
      _refreshingRoomMetadata = false;
      if (changed) _notifyBackendListeners();
    }
  }

  void _cacheNotificationAvatar(String roomId, Uint8List avatar) {
    if (identical(_notificationAvatarBytes[roomId], avatar)) return;
    _notificationAvatarBytes[roomId] = avatar;
    unawaited(_notifications.cacheRoomAvatar(roomId, avatar));
  }

  Future<bool> _refreshAvatar(Room room) async {
    final client = room.client;
    if (!identical(client, _client)) return false;
    final avatar = room.avatar;
    if (_avatarUris.containsKey(room.id) &&
        _avatarUris[room.id] == avatar &&
        (avatar == null ||
            !avatar.isScheme('mxc') ||
            _avatarBytes[room.id] != null)) {
      return false;
    }
    _avatarUris[room.id] = avatar;
    _avatarBytes.remove(room.id);
    if (avatar == null || !avatar.isScheme('mxc')) return true;
    final pooled =
        _avatarMediaPool.peek(avatar, AvatarMediaPool.profileDimension) ??
        _avatarMediaPool.peek(avatar, AvatarMediaPool.rowDimension);
    final bytes =
        pooled ??
        await _avatarMedia(avatar, AvatarMediaPool.rowDimension) ??
        Uint8List(0);
    if (!identical(client, _client) || _avatarUris[room.id] != avatar) {
      return false;
    }
    if (bytes.isNotEmpty) {
      _avatarBytes[room.id] = bytes;
      final directUserId = room.directChatMatrixID;
      if (directUserId != null) {
        final directAvatar = room
            .unsafeGetUserFromMemoryOrFallback(directUserId)
            .avatarUrl;
        if (directAvatar == avatar) {
          // The DM row and timeline use the same Matrix avatar. Seed the
          // sender cache immediately instead of decoding/downloading it again
          // when the conversation is opened.
          _senderAvatarUris[directUserId] = avatar;
          _senderAvatarBytes[directUserId] = bytes;
          _senderAvatarBytes['${room.id}|$directUserId'] = bytes;
        }
      }
    }
    return true;
  }

  Future<bool> _refreshPreview(Room room) async {
    final event = room.lastEvent;
    if (event == null) return false;
    if (event.type == EventTypes.Message) {
      final body = _messagePreview(event);
      if (_decryptedPreviews[event.eventId] == body) return false;
      _decryptedPreviews[event.eventId] = body;
      return true;
    }
    if (event.type != EventTypes.Encrypted || _matrix.encryption == null) {
      return false;
    }
    // Decryption is the expensive path and can touch the crypto database.
    // Event IDs are immutable, so a cached preview is authoritative even if
    // another sync caused a room-wide metadata pass.
    if (_decryptedPreviews.containsKey(event.eventId)) return false;
    final encrypted = event.parsedRoomEncryptedContent;
    final sessionId = encrypted.sessionId;
    final keyManager = _matrix.encryption!.keyManager;
    if (sessionId != null &&
        keyManager.enabled &&
        await keyManager.isCached()) {
      try {
        if (await keyManager.loadInboundGroupSession(room.id, sessionId) ==
            null) {
          await keyManager.loadSingleKey(room.id, sessionId);
        }
      } on MatrixException catch (exception) {
        if (exception.error != MatrixError.M_NOT_FOUND) rethrow;
      }
    }
    final decrypted = await _matrix.encryption!.decryptRoomEvent(event);
    if (decrypted.type != EventTypes.Message) return false;
    final body = _messagePreview(decrypted);
    if (_decryptedPreviews[event.eventId] == body) return false;
    _decryptedPreviews[event.eventId] = body;
    return true;
  }
}
