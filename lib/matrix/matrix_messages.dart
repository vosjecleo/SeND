part of 'matrix_backend.dart';

extension _MatrixMessages on MatrixBackend {
  Future<void> _forwardMessages({
    required String sourceRoomId,
    required List<String> eventIds,
    required String destinationRoomId,
    required bool allowUnencrypted,
    bool mediaOnly = false,
    String? replyToMessageId,
  }) async {
    final client = _matrix;
    final source = client.getRoomById(sourceRoomId);
    final destination = client.getRoomById(destinationRoomId);
    final ids = eventIds.toSet().toList(growable: false);
    var sent = 0;
    try {
      if (source == null ||
          destination == null ||
          ids.isEmpty ||
          source.membership != Membership.join ||
          !canSendMessagesToRoom(destinationRoomId)) {
        throw StateError('This conversation is unavailable.');
      }
      if (!destination.encrypted && !allowUnencrypted) {
        throw StateError('Confirm forwarding to an unencrypted room first.');
      }
      final payloads = <Map<String, dynamic>>[];
      // Validate every collage member before sending any of them.
      for (final id in ids) {
        var event = _currentAttachmentEvent(id);
        if (event?.room.id != sourceRoomId) event = null;
        event ??= await source.getEventById(id);
        if (event?.type == EventTypes.Encrypted && client.encryption != null) {
          event = await client.encryption!.decryptRoomEvent(
            event!,
            store: false,
          );
        }
        if (event == null ||
            event.redacted ||
            event.type != EventTypes.Message) {
          throw StateError('This message is no longer available.');
        }
        event = await _applyIndexedRevision(source, event);
        final content = forwardedMessageContent(event.content);
        if (event.messageType == MessageTypes.Image &&
            (_isAnimatedImageMime(event.attachmentMimetype) ||
                event.content['net.send.animated'] == true)) {
          content[gifIdentityContentKey] =
              validGifIdentity(event.content[gifIdentityContentKey]) ??
              gifIdentityFor(sourceRoomId, event.eventId);
        }
        if (mediaOnly) {
          if (event.messageType != MessageTypes.Image ||
              (!_isAnimatedImageMime(event.attachmentMimetype) &&
                  event.content['net.send.animated'] != true)) {
            throw StateError('This message is not an animated image.');
          }
          final name = event.attachmentMimetype == 'image/webp'
              ? 'animation.webp'
              : 'animation.gif';
          content['body'] = name;
          content['filename'] = name;
          content.remove('format');
          content.remove('formatted_body');
        }
        payloads.add(content);
      }
      if (!identical(client, _client)) throw StateError('Account changed.');
      final visual = payloads
          .where(
            (content) =>
                {
                  MessageTypes.Image,
                  MessageTypes.Video,
                }.contains(content['msgtype']) &&
                content['net.send.animated'] != true &&
                content['net.deltiecord.gif_source'] == null,
          )
          .toList();
      // Legacy heuristic galleries can exceed today's composer batch limit.
      // Preserve every file, using bounded fresh batches rather than rejecting
      // the whole forward or silently truncating it.
      for (
        var start = 0;
        start < visual.length;
        start += MediaGalleryMembership.maximumItems
      ) {
        final proposedEnd = start + MediaGalleryMembership.maximumItems;
        final end = proposedEnd < visual.length ? proposedEnd : visual.length;
        final group = visual.sublist(start, end);
        final galleryId = newMediaGalleryId();
        for (final (index, content) in group.indexed) {
          content[MediaGalleryMembership.contentKey] = MediaGalleryMembership(
            id: galleryId,
            index: index,
            count: group.length,
          ).toJson();
        }
      }
      await _prepareEncryptedSend(destination);
      for (final content in payloads) {
        if (!identical(client, _client) ||
            !canSendMessagesToRoom(destinationRoomId) ||
            (!destination.encrypted && !allowUnencrypted)) {
          throw StateError('This conversation is unavailable.');
        }
        // sendEvent encrypts the fresh event with the destination's session.
        // EncryptedFile metadata refers to unchanged, already-uploaded bytes.
        Event? reply;
        if (replyToMessageId != null && sent == 0) {
          reply = _eventById(replyToMessageId);
          if (reply?.room.id != destination.id) reply = null;
          reply ??= await destination.getEventById(replyToMessageId);
          if (reply != null) {
            content.addAll(_mentionsFor('', reply, destination));
          }
        }
        final eventId = await destination.sendEvent(content, inReplyTo: reply);
        if (eventId == null) throw StateError('Message not sent.');
        sent++;
      }
    } catch (_) {
      throw ForwardingFailure(sent, ids.length);
    }
  }

  Future<List<ChatMessage>> _loadPinnedMessages() async {
    final room = _matrix.getRoomById(_selectedRoomId ?? '');
    if (room == null || room.pinnedEventIds.isEmpty) return const [];
    final roomId = room.id;
    final results = <ChatMessage>[];
    for (final eventId in room.pinnedEventIds) {
      try {
        var event = await room.getEventById(eventId);
        if (_selectedRoomId != roomId) return const [];
        if (event == null) continue;
        if (event.type == EventTypes.Encrypted && _matrix.encryption != null) {
          event = await _matrix.encryption!.decryptRoomEvent(event);
        }
        if (event.type == EventTypes.Message) {
          results.add(_searchResultFromEvent(event));
        }
      } catch (_) {
        // A redacted or inaccessible pin must not prevent other pins loading.
      }
    }
    results.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return results;
  }

  Future<List<ChatMessage>> _searchRoomHistory(String query) async {
    final normalized = query.trim();
    final room = _matrix.getRoomById(_selectedRoomId ?? '');
    if (normalized.isEmpty || room == null) return const [];
    final roomId = room.id;
    final generation = ++_historySearchGeneration;
    if (_historySearchRoom != roomId || _historySearchQuery != normalized) {
      _historySearchRoom = roomId;
      _historySearchQuery = normalized;
      _historySearchCursor = null;
      _historySearchComplete = false;
      _historySearchMessages.clear();
      _indexSearchOffset = 0;
      _indexSearchDone = false;
    }
    final previousCursor = _historySearchCursor;
    if (_historySearchOffline && connectionStatus != ConnectionStatus.offline) {
      _historySearchComplete = false;
    }
    _historySearchOffline = connectionStatus == ConnectionStatus.offline;
    if (_historySearchOffline) _historySearchComplete = true;
    try {
      final parsed = MessageSearchQuery.parse(normalized);
      final index = await openHistoryIndex();
      List<Event> page = const [];
      var indexedPage = <ChatMessage>[];
      String? nextCursor = previousCursor;
      var networkPage = false;
      if (!_indexSearchDone &&
          index != null &&
          (index.enabled || parsed.terms.isEmpty)) {
        final ids = await index
            .query(
              roomId,
              terms: parsed.terms,
              kind: parsed.has,
              sender: parsed.from,
              before: parsed.before?.millisecondsSinceEpoch,
              after: parsed.after?.millisecondsSinceEpoch,
              offset: _indexSearchOffset,
            )
            .catchError((Object _) => <String>[]);
        _indexSearchOffset += ids.length;
        _indexSearchDone = ids.length < 50;
        final rows = await index.readRows(ids);
        if (_selectedRoomId != roomId ||
            generation != _historySearchGeneration) {
          return const [];
        }
        indexedPage = rows.where((row) => row['room'] == roomId).map((row) {
          final id = row['id'] as String;
          final sender = row['sender'] as String? ?? '';
          final display = room
              .getState(EventTypes.RoomMember, sender)
              ?.content
              .tryGet<String>('displayname');
          _indexedEventRooms[id] = roomId;
          final body = row['body'] as String? ?? '';
          final fallback = switch (row['kind']) {
            'image' => 'Image message',
            'video' => 'Video message',
            'audio' => 'Audio message',
            'file' => 'File message',
            _ => '',
          };
          return ChatMessage(
            id: id,
            sender: display?.trim().isNotEmpty == true ? display! : sender,
            senderId: sender,
            body: body.isEmpty ? fallback : body,
            timestamp: DateTime.fromMillisecondsSinceEpoch(
              (row['time'] as num).toInt(),
            ),
            pending: false,
            own: sender == room.client.userID,
            edited: row['revision'] != null,
          );
        }).toList();
      } else {
        _indexSearchDone = true;
      }
      if (page.isEmpty && indexedPage.isEmpty && !_historySearchComplete) {
        final result = await _historyPage(room, previousCursor);
        page = result.$1;
        nextCursor = result.$2;
        networkPage = true;
      }
      if (_selectedRoomId != roomId || generation != _historySearchGeneration) {
        return const [];
      }
      if (networkPage) {
        _historySearchCursor = nextCursor;
        _historySearchComplete =
            nextCursor == null || nextCursor == previousCursor;
      }
      final matches = <String, ChatMessage>{
        for (final message in indexedPage) message.id: message,
        ..._historySearchMessages,
        for (final message in searchMessages(normalized)) message.id: message,
      };
      for (var event in page) {
        if (event.type == EventTypes.Encrypted && _matrix.encryption != null) {
          try {
            event = await _matrix.encryption!.decryptRoomEvent(event);
          } catch (_) {
            continue;
          }
        }
        if (event.type != EventTypes.Message) continue;
        final message = _searchResultFromEvent(event);
        if (!matchesMessageSearch(
          body: message.body,
          formattedBody: message.formattedBody,
          sender: message.sender,
          query: normalized,
          senderId: message.senderId,
          roomName: room.getLocalizedDisplayname(),
          timestamp: message.timestamp,
          attachment: message.attachment,
        )) {
          continue;
        }
        matches[message.id] = message;
      }
      if (_selectedRoomId != roomId || generation != _historySearchGeneration) {
        return const [];
      }
      final sorted = matches.values.toList(growable: false)
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      _historySearchMessages
        ..clear()
        ..addAll(matches);
      return sorted;
    } catch (exception) {
      if (_selectedRoomId == roomId) {
        _error = _friendlyError(exception);
        _notifyBackendListeners();
      }
      rethrow;
    }
  }

  Future<Event?> _historyEvent(Room room, String id) async {
    try {
      var event = _attachmentEvents[id] ?? await room.getEventById(id);
      if (event?.type == EventTypes.Encrypted && _matrix.encryption != null) {
        event = await _matrix.encryption!.decryptRoomEvent(
          event!,
          store: false,
        );
      }
      return event?.type == EventTypes.Message && event?.redacted != true
          ? await _applyIndexedRevision(room, event!)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<Event>> _historyEvents(Room room, List<String> ids) async {
    final events = <Event>[];
    for (var i = 0; i < ids.length; i += 6) {
      if (!identical(room.client, _client)) return const [];
      events.addAll(
        (await Future.wait(
          ids
              .skip(i)
              .take(6)
              .map(
                (id) => _historyEvent(
                  room,
                  id,
                ).timeout(const Duration(seconds: 8), onTimeout: () => null),
              ),
        )).whereType<Event>(),
      );
    }
    return events;
  }

  Future<Event> _applyIndexedRevision(Room room, Event event) async {
    final revision = await _historyIndex
        ?.revision(event.eventId)
        .catchError((Object _) => null);
    if (!event.redacted && revision != null) {
      final edit = await room.getEventById(revision);
      if (edit != null &&
          !edit.redacted &&
          edit.senderId == event.senderId &&
          edit.relationshipEventId == event.eventId &&
          edit.content['m.new_content'] is Map) {
        return Event.fromJson({
          ...event.toJson(),
          'content': edit.content['m.new_content'],
        }, room);
      }
    }
    return event;
  }

  Future<(List<Event>, String?)> _historyPage(Room room, String? cursor) async {
    final client = room.client;
    final response = await client.getRoomEvents(
      room.id,
      Direction.b,
      from: cursor,
      limit: 100,
      filter: jsonEncode({
        'types': [EventTypes.Message, EventTypes.Encrypted, 'm.room.redaction'],
      }),
    );
    if (!identical(client, _client)) return (<Event>[], null);
    final events = <Event>[];
    // Bound decryption concurrency; a missing session must not stall every
    // following event in the page or monopolize the UI isolate.
    for (var i = 0; i < response.chunk.length; i += 4) {
      final batch = await Future.wait(
        response.chunk.skip(i).take(4).map((raw) async {
          var event = Event.fromMatrixEvent(raw, room);
          if (event.type == EventTypes.Encrypted && client.encryption != null) {
            try {
              event = await client.encryption!
                  .decryptRoomEvent(event, store: false)
                  .timeout(const Duration(seconds: 5));
            } catch (_) {
              return null;
            }
          }
          return event;
        }),
      );
      events.addAll(batch.whereType<Event>());
      await Future<void>.delayed(Duration.zero);
    }
    await _indexEvents(events).catchError((Object _) {});
    return (
      events
          .where(
            (e) =>
                e.type == EventTypes.Message &&
                !e.redacted &&
                e.relationshipType != RelationshipTypes.edit,
          )
          .toList(),
      response.end,
    );
  }

  Future<void> _indexEvents(Iterable<Event> events) async {
    final list = events.toList();
    if (list.isEmpty || !identical(list.first.room.client, _client)) return;
    for (final event in list.where((event) => event.status.isSent)) {
      unawaited(_recordUploadLabel(event));
    }
    final index = await openHistoryIndex();
    if (index == null || !identical(list.first.room.client, _client)) return;
    final rows = <Map<String, Object?>>[];
    for (var event in list) {
      if (!event.status.isSent) continue;
      if (event.type != 'm.room.redaction' &&
          !index.scope.includes(_historyRoomKind(event.room))) {
        continue;
      }
      final fingerprint = jsonEncode([
        event.content,
        event.redacted,
        index.enabled,
      ]).hashCode;
      if (_indexFingerprints[event.eventId] == fingerprint) continue;
      _indexFingerprints[event.eventId] = fingerprint;
      while (_indexFingerprints.length > 4000) {
        _indexFingerprints.remove(_indexFingerprints.keys.first);
      }
      if (event.type == 'm.room.redaction') {
        final id = event.toJson()['redacts'] ?? event.content['redacts'];
        if (id is String) {
          rows.add({
            'id': id,
            'room': event.room.id,
            'time': 0,
            'kind': '',
            'deleted': true,
          });
          _removeCatalogEvent(event.room.id, id);
          _attachmentEvents.remove(id);
        }
        continue;
      }
      if (event.type != EventTypes.Message) continue;
      if (!index.enabled &&
          !event.hasAttachment &&
          event.relationshipType != RelationshipTypes.edit &&
          !event.redacted &&
          !hasMessageWebLink(
            event.body,
            event.isRichMessage ? event.formattedText : null,
          )) {
        continue;
      }
      String? revision;
      var editedAt = 0;
      if (event.relationshipType == RelationshipTypes.edit) {
        revision = event.eventId;
        editedAt = event.originServerTs.millisecondsSinceEpoch;
        final original = await event.room.getEventById(
          event.relationshipEventId!,
        );
        if (original == null ||
            original.senderId != event.senderId ||
            event.content['m.new_content'] is! Map) {
          continue;
        }
        event = Event.fromJson({
          ...original.toJson(),
          'content': event.content['m.new_content'],
        }, event.room);
      }
      final message = _searchResultFromEvent(event);
      rows.add({
        'id': event.eventId,
        'room': event.room.id,
        'room_kind': _historyRoomKind(event.room).name,
        'time': event.originServerTs.millisecondsSinceEpoch,
        'sender': event.senderId,
        'kind':
            message.attachment?.kind.name ??
            (hasMessageWebLink(message.body, message.formattedBody)
                ? 'link'
                : ''),
        'body': index.enabled ? message.body : '',
        'revision': revision,
        'edited_at': editedAt,
        'deleted': event.redacted,
      });
      if (event.redacted) _removeCatalogEvent(event.room.id, event.eventId);
    }
    if (rows.isNotEmpty) {
      try {
        await index.ingest(rows);
      } catch (_) {
        for (final row in rows) {
          _indexFingerprints.remove(row['id']);
        }
        rethrow;
      }
    }
  }

  Future<List<ChatMessage>> _loadMediaPage(
    String roomId, {
    String kind = 'media',
  }) async {
    final key = kind == 'media' ? roomId : '$roomId|$kind';
    final generation = _catalogGeneration;
    final room = _client?.getRoomById(roomId);
    if (room == null || _mediaEnded.contains(key)) {
      return catalogMessagesForRoom(roomId, kind);
    }
    final index = await openHistoryIndex();
    if (generation != _catalogGeneration || !identical(room.client, _client)) {
      return const [];
    }
    final records = _mediaHistory.putIfAbsent(key, () => {});
    final offset = _mediaIndexOffset[key] ?? 0;
    if (index != null && offset >= 0) {
      final ids = await index
          .query(roomId, kind: kind, offset: offset)
          .catchError((Object _) => <String>[]);
      final indexed = await _historyEvents(room, ids);
      if (generation != _catalogGeneration ||
          !identical(room.client, _client)) {
        return const [];
      }
      _mediaIndexOffset[key] = ids.length < 50 ? -1 : offset + ids.length;
      for (final event in indexed) {
        records[event.eventId] = _searchResultFromEvent(event);
      }
      if (ids.isNotEmpty) {
        _notifyBackendListeners();
        return catalogMessagesForRoom(roomId, kind);
      }
    }
    for (var attempt = 0; attempt < 5; attempt++) {
      final previous = _mediaCursor[key];
      final page = await _historyPage(room, previous);
      if (!identical(room.client, _client) ||
          generation != _catalogGeneration) {
        return const [];
      }
      final before = records.length;
      for (final event in page.$1) {
        if (kind == 'media' &&
            event.messageType != MessageTypes.Image &&
            event.messageType != MessageTypes.Video) {
          continue;
        }
        final message = _searchResultFromEvent(event);
        if (catalogMatches(message, kind)) {
          records[event.eventId] = message;
        }
      }
      _mediaCursor[key] = page.$2;
      if (page.$2 == null || page.$2 == previous) _mediaEnded.add(key);
      if (records.length > before || _mediaEnded.contains(key)) break;
    }
    // Keep room metadata caches separate from image/video byte caches.
    while (_mediaHistory.length > 12) {
      final old = _mediaHistory.keys.firstWhere((id) => id != key);
      _mediaHistory.remove(old);
      _mediaCursor.remove(old);
      _mediaEnded.remove(old);
      _mediaIndexOffset.remove(old);
    }
    _notifyBackendListeners();
    return catalogMessagesForRoom(roomId, kind);
  }

  ChatMessage _searchResultFromEvent(Event event) {
    _indexedEventRooms[event.eventId] = event.room.id;
    while (_indexedEventRooms.length > 12000) {
      _indexedEventRooms.remove(_indexedEventRooms.keys.first);
    }
    final attachment = _attachmentFor(event);
    return ChatMessage(
      id: event.eventId,
      sender: event.senderFromMemoryOrFallback.calcDisplayname(),
      senderId: event.senderId,
      body:
          attachment?.caption ??
          (attachment == null
              ? event.calcUnlocalizedBody(
                  hideReply: true,
                  hideEdit: true,
                  plaintextBody: true,
                )
              : ''),
      timestamp: event.originServerTs,
      pending: false,
      own: event.senderId == _matrix.userID,
      avatarBytes: _senderAvatarBytes[event.senderId],
      attachment: attachment,
    );
  }

  Future<void> _loadMoreHistory({String? anchorEventId}) async {
    final timeline = _timeline;
    if (timeline == null || _historyLoading || !canLoadMoreHistory) {
      return;
    }
    final segment = _timelineSegments.forTimeline(timeline);
    if (segment == null) return;
    final epoch = segment.epoch;
    bool current() =>
        identical(_timeline, timeline) &&
        _timelineSegments.current(segment, timeline, epoch);
    segment.loading = true;
    _notifyBackendListeners();
    try {
      final pageSize = _preferences.timelineChunkSize;
      var loaded = 0;
      var visibleLoaded = 0;
      // Relations, edits, and malformed events do not become visible rows. A
      // single raw 30-event page can therefore yield far fewer than 30 chat
      // rows. Continue through a bounded number of raw pages so opening a room
      // does not immediately strand the user behind another pagination click.
      for (
        var pass = 0;
        pass < 8 && visibleLoaded < pageSize && canLoadMoreHistory;
        pass++
      ) {
        final beforeIds = timeline.events.map((event) => event.eventId).toSet();
        var pageLoaded = 0;
        if (!_timelineDatabaseExhausted) {
          pageLoaded = await _appendStoredHistory(timeline, pageSize);
        }
        if (!current()) return;
        if (pageLoaded == 0 && _timelineDatabaseExhausted) {
          pageLoaded = await _appendServerHistory(timeline, pageSize);
        }
        loaded += pageLoaded;
        if (!current()) return;
        visibleLoaded += timeline.events.where((event) {
          return !beforeIds.contains(event.eventId) &&
              _isVisibleTimelineEvent(event) &&
              _isPersonallyVisibleEvent(event) &&
              event.relationshipType != RelationshipTypes.edit;
        }).length;
        if (pageLoaded == 0 && !canLoadMoreHistory) break;
      }
      if (!current()) return;
      if (loaded == 0) return;
      await _decryptTimelineEvents(timeline);
      if (!current()) return;
      _timelineSegments.reconcile(segment);
      unawaited(_hydrateCurrentTimeline(segment.timeline, _timelineGeneration));
    } catch (exception) {
      if (current()) _error = _friendlyError(exception);
    } finally {
      if (segment.epoch == epoch) segment.loading = false;
      _notifyBackendListeners();
    }
  }

  Future<int> _appendStoredHistory(Timeline timeline, int pageSize) async {
    final segment = _timelineSegments.forTimeline(timeline);
    if (segment == null) return 0;
    final epoch = segment.epoch;
    var added = 0;
    final knownEventIds = timeline.events.map((event) => event.eventId).toSet();
    while (added < pageSize && !segment.databaseExhausted) {
      final requested = pageSize - added;
      final start = segment.databaseOffset;
      final stored = await _matrix.database.getEventList(
        timeline.room,
        start: start,
        limit: requested,
      );
      if (!_timelineSegments.current(segment, timeline, epoch) ||
          !identical(_timeline, timeline)) {
        return 0;
      }
      final page = await _decodeTimelinePage(
        stored.where((e) => !knownEventIds.contains(e.eventId)).toList(),
      );
      if (!_timelineSegments.current(segment, timeline, epoch) ||
          !identical(_timeline, timeline)) {
        return 0;
      }
      segment.databaseOffset = TimelineWindowPolicy.advanceDatabaseOffset(
        start,
        stored.length,
      );
      if (stored.length < requested) {
        segment.databaseExhausted = true;
        if (!segment.olderCursorAnchored && timeline.chunk.prevBatch.isEmpty) {
          timeline.chunk.prevBatch = timeline.room.prev_batch ?? '';
        }
        segment.olderCursorAnchored = true;
      }
      if (stored.isEmpty) break;
      for (final event in page) {
        if (!knownEventIds.add(event.eventId)) continue;
        added++;
      }
      _timelineSegments.appendRows(segment, page, Direction.b);
    }
    return added;
  }

  Future<int> _appendServerHistory(Timeline timeline, int pageSize) async {
    final segment = _timelineSegments.forTimeline(timeline);
    if (segment == null) return 0;
    final epoch = segment.epoch;
    if (!segment.olderCursorAnchored) {
      final connected = await _timelineSegments.loadBoundary(
        segment,
        Direction.b,
      );
      if (!connected &&
          identical(_timelineSegments.active, segment) &&
          segment.epoch == epoch) {
        throw StateError('Could not connect this history range. Try again.');
      }
      return 0;
    }
    if (timeline.chunk.prevBatch.isEmpty) {
      _timelineServerExhausted = true;
      return 0;
    }
    final beforeIds = timeline.events.map((event) => event.eventId).toSet();
    final previousToken = timeline.chunk.prevBatch;
    final result = await _requestTimelinePage(segment, Direction.b, pageSize);
    if (!_timelineSegments.current(segment, timeline, epoch) ||
        !identical(_timeline, timeline)) {
      return 0;
    }
    if (!result) return 0;
    final loaded = timeline.events
        .where((event) => !beforeIds.contains(event.eventId))
        .length;
    if (timeline.chunk.prevBatch.isEmpty ||
        timeline.chunk.prevBatch == previousToken) {
      _timelineServerExhausted = true;
    }
    return loaded;
  }

  Future<List<Event>> _decodeTimelinePage(List<Event> page) async {
    final encryption = _matrix.encryption;
    if (encryption == null) return page;
    return [
      for (final event in page)
        if (event.type == EventTypes.Encrypted)
          await encryption.decryptRoomEvent(event)
        else
          event,
    ];
  }

  /// Fetch into a request-local list. SDK pagination mutates Timeline.events
  /// before returning, which can splice a stale response into a new sync range.
  Future<bool> _requestTimelinePage(
    MatrixTimelineSegment segment,
    Direction direction,
    int count,
  ) async {
    final timeline = segment.timeline;
    final epoch = segment.epoch;
    final from = direction == Direction.b
        ? timeline.chunk.prevBatch
        : timeline.chunk.nextBatch;
    final response = await timeline.room.client.getRoomEvents(
      timeline.room.id,
      direction,
      from: from,
      limit: count,
      filter: jsonEncode(StateFilter(lazyLoadMembers: true).toJson()),
    );
    if (!_timelineSegments.current(segment, timeline, epoch) ||
        !identical(_timeline, timeline)) {
      return false;
    }
    var page = await _decodeTimelinePage(
      response.chunk
          .map((e) => Event.fromMatrixEvent(e, timeline.room))
          .toList(),
    );
    if (!_timelineSegments.current(segment, timeline, epoch) ||
        !identical(_timeline, timeline)) {
      return false;
    }
    if (direction == Direction.f) page = page.reversed.toList();
    _timelineSegments.appendRows(segment, page, direction);
    if (direction == Direction.b) {
      timeline.chunk.prevBatch = response.end ?? '';
      segment.olderCursorAnchored = true;
    } else {
      timeline.chunk.nextBatch = response.end ?? '';
      if (response.end == null || response.end == from) {
        _timelineSegments.reachedLiveEnd(segment);
      }
    }
    return true;
  }

  Future<void> _loadMoreFuture({String? anchorEventId}) async {
    var timeline = _timeline;
    if (timeline == null || _historyLoading || !canLoadMoreFuture) {
      return;
    }
    final segment = _timelineSegments.forTimeline(timeline);
    if (segment == null) return;
    var epoch = segment.epoch;
    bool current() =>
        identical(_timelineSegments.active, segment) &&
        _timelineSegments.current(segment, timeline!, epoch);
    segment.loading = true;
    _notifyBackendListeners();
    try {
      if (segment.newer != null && timeline.chunk.nextBatch.isEmpty) {
        if (!await _timelineSegments.loadBoundary(segment, Direction.f)) {
          if (current()) {
            throw StateError(
              'Could not connect this history range. Try again.',
            );
          }
          return;
        }
        timeline = segment.timeline;
        epoch = segment.epoch;
        segment.loading = true;
      }
      if (timeline.canRequestFuture) {
        await _requestTimelinePage(
          segment,
          Direction.f,
          _preferences.timelineChunkSize,
        );
      }
      if (!current()) return;
      TimelineWindowPolicy.deduplicateBy(
        timeline.events,
        (event) => event.eventId,
      );
      await _decryptTimelineEvents(timeline);
      if (!current()) return;
      _timelineSegments.reconcile(segment);
      unawaited(_hydrateCurrentTimeline(segment.timeline, _timelineGeneration));
    } catch (exception) {
      if (current()) _error = _friendlyError(exception);
    } finally {
      if (segment.epoch == epoch) segment.loading = false;
      _notifyBackendListeners();
    }
  }

  Future<void> _sendMessage(
    String text, {
    String? roomId,
    String? formattedBody,
    String? replyToMessageId,
    String? editMessageId,
    String? threadRootEventId,
  }) async {
    // Compatibility services may supply previews, never rewrite authored text
    // or HTML in the Matrix event (including edits and thread replies).
    final value = text.trim();
    final targetRoomId = roomId ?? _selectedRoomId;
    if (value.isEmpty || targetRoomId == null) return;
    try {
      final room = _matrix.getRoomById(targetRoomId);
      if (room == null) throw StateError('The selected room is unavailable.');
      await _prepareEncryptedSend(room);
      final transactionId =
          queuedTransactionId ?? _matrix.generateUniqueTransactionId();
      final original = editMessageId == null
          ? null
          : _eventById(editMessageId) ?? await room.getEventById(editMessageId);
      if (editMessageId != null &&
          (original == null ||
              original.room.id != room.id ||
              original.redacted ||
              original.type != EventTypes.Message)) {
        throw StateError('The original message is unavailable for editing.');
      }
      final replyId =
          replyToMessageId ??
          (original == null ? null : messageReplyTarget(original.content));
      final replyEvent = replyId == null ? null : _eventById(replyId);
      late Future<String?> operation;
      final outgoingFormattedBody = formattedBody;
      final mentions = _mentionsFor(value, replyEvent, room);
      final displayed = original?.hasAttachment == true && editMessageId != null
          ? _currentAttachmentEvent(editMessageId)
          : null;
      final attachment = displayed?.hasAttachment == true
          ? displayed
          : original?.hasAttachment == true
          ? original
          : null;
      if (attachment != null) {
        operation = room.sendEvent(
          attachmentCaptionReplacement(
            attachment,
            value,
            formattedBody: outgoingFormattedBody,
            mentions: mentions,
          ),
          inReplyTo: replyEvent,
          threadRootEventId: threadRootEventId,
          threadLastEventId: threadRootEventId,
          editEventId: editMessageId,
          txid: transactionId,
        );
      } else if ((outgoingFormattedBody == null ||
              outgoingFormattedBody.isEmpty) &&
          mentions.isEmpty) {
        operation = room.sendTextEvent(
          value,
          threadRootEventId: threadRootEventId,
          threadLastEventId: threadRootEventId,
          txid: transactionId,
          inReplyTo: replyEvent,
          editEventId: editMessageId,
          // SeND does not expose the SDK's slash-command interface.
          // Treat Unix paths and other leading-slash text literally.
          parseCommands: false,
          // Rich markup is serialized by the composer and uses the branch
          // below; avoid a second, behaviorally different Markdown pass.
          parseMarkdown: false,
        );
      } else {
        operation = room.sendEvent(
          {
            'msgtype': MessageTypes.Text,
            'body': value,
            'format': 'org.matrix.custom.html',
            if (outgoingFormattedBody?.isNotEmpty == true) ...{
              'format': 'org.matrix.custom.html',
              'formatted_body': outgoingFormattedBody,
            },
            ...mentions,
          },
          inReplyTo: replyEvent,
          threadRootEventId: threadRootEventId,
          threadLastEventId: threadRootEventId,
          editEventId: editMessageId,
          txid: transactionId,
        );
      }
      operation = operation.then((id) {
        // Track acknowledged sends, never draft taps, local echoes or edits.
        if (id != null && editMessageId == null) {
          unawaited(
            FavouriteReactionsStore.instance
                .recordSentMessage(value, outgoingFormattedBody)
                .catchError((Object _) {}),
          );
        }
        return id;
      });
      if (_connectionStatus != ConnectionStatus.online) {
        _offlineSendRooms[transactionId] = room.id;
        _notifyBackendListeners();
        unawaited(_completeOfflineSend(transactionId, room.id, operation));
        return;
      }
      final eventId = await operation;
      if (eventId == null && _connectionStatus != ConnectionStatus.online) {
        _offlineSendRooms[transactionId] = room.id;
        _notifyBackendListeners();
      }
    } catch (exception) {
      _error = _friendlyError(exception);
      _notifyBackendListeners();
      rethrow;
    }
  }

  Future<void> _completeOfflineSend(
    String transactionId,
    String roomId,
    Future<String?> operation,
  ) async {
    if (_offlineSendRooms[transactionId] != roomId) return;
    try {
      final eventId = await operation;
      if (eventId != null) _offlineSendRooms.remove(transactionId);
    } catch (exception) {
      if (_connectionStatus == ConnectionStatus.online) {
        _offlineSendRooms.remove(transactionId);
        _error = _friendlyError(exception);
      }
    } finally {
      _notifyBackendListeners();
    }
  }

  Future<void> _retryOfflineSends() async {
    if (_retryingOfflineSends || _offlineSendRooms.isEmpty) return;
    _retryingOfflineSends = true;
    try {
      for (final entry in Map.of(_offlineSendRooms).entries) {
        if (_connectionStatus != ConnectionStatus.online) break;
        final room = _matrix.getRoomById(entry.value);
        if (room == null) {
          _offlineSendRooms.remove(entry.key);
          continue;
        }
        Event? event;
        try {
          event = await _matrix.database.getEventById(entry.key, room);
        } catch (_) {
          event = null;
        }
        if (event == null || event.status.isSent) {
          _offlineSendRooms.remove(entry.key);
          continue;
        }
        if (!event.status.isError) continue;
        try {
          final eventId = await event.sendAgain(txid: entry.key);
          if (eventId != null) _offlineSendRooms.remove(entry.key);
        } catch (_) {
          if (_connectionStatus == ConnectionStatus.online) {
            // A connected failure is authoritative (for example forbidden).
            _offlineSendRooms.remove(entry.key);
          }
        }
      }
    } finally {
      _retryingOfflineSends = false;
      _notifyBackendListeners();
    }
  }

  Map<String, Object> _mentionsFor(String text, Event? replyEvent, Room room) {
    final userIds = RegExp(r'@[A-Za-z0-9._=\-/]+:[^\s<>()]+')
        .allMatches(text)
        .map((match) => match.group(0)!)
        .where((userId) => userId != _matrix.userID)
        .toSet();
    final roles = _rolesForRoom(room);
    final joined = room
        .getParticipants()
        .where((member) => member.membership == Membership.join)
        .map((member) => member.id)
        .toSet();
    userIds.addAll(
      roles.mentionedMembers(text, joined, exclude: _matrix.userID),
    );
    if (replyEvent != null) {
      userIds.add(replyEvent.senderId);
    }
    final everyone = containsRoomMention(text);
    if (RegExp(r'(^|\s)@all(?=\s|$)').hasMatch(text)) {
      for (final member in room.getParticipants()) {
        // ignore: deprecated_member_use
        if (_matrix.presences[member.id]?.presence == PresenceType.online &&
            member.id != _matrix.userID) {
          userIds.add(member.id);
        }
      }
    }
    if (userIds.isEmpty && !everyone) return const {};
    return {
      'm.mentions': {
        if (userIds.isNotEmpty) 'user_ids': userIds.toList(growable: false),
        if (everyone) 'room': true,
      },
    };
  }

  Event? _eventById(String eventId) {
    if (_forumRoots.containsKey(eventId)) return _forumRoots[eventId];
    for (final session in _threadSessions) {
      for (final event in session._timeline?.events ?? <Event>[]) {
        if (event.eventId == eventId) return event;
      }
    }
    final timeline = _timeline;
    if (timeline == null) return null;
    for (final event in timeline.events) {
      if (event.eventId == eventId) return event;
    }
    return null;
  }

  Future<void> _redactMessage(String messageId) async {
    final event = _eventById(messageId);
    if (event == null) throw StateError('That message is no longer available.');
    if (!event.canRedact) throw StateError('You cannot delete that message.');
    try {
      await event.redactEvent(redactAllEdits: true);
      // Indexed roots outside the live timeline do not receive its in-place
      // redaction updates. Drop the cached copy once the server accepts it.
      if (_forumRoots.remove(messageId) != null) _notifyBackendListeners();
    } catch (exception) {
      _error = _friendlyError(exception);
      _notifyBackendListeners();
      rethrow;
    }
  }

  Future<void> _retryMessage(String messageId) async {
    final event = _eventById(messageId);
    if (event == null || !event.status.isError) {
      throw StateError('That failed message is no longer available.');
    }
    try {
      _dismissedLocalEchoIds.remove(messageId);
      await _prepareEncryptedSend(event.room);
      await event.sendAgain();
    } catch (exception) {
      _error = _friendlyError(exception);
      _notifyBackendListeners();
      rethrow;
    }
  }

  Future<void> _cancelPendingMessage(String messageId) async {
    if (cancelLocalQueuedMessage(messageId)) return;
    final event = _eventById(messageId);
    if (event == null || event.status.isSent) return;
    // `cancelSend` removes the SDK's database row, but some failure paths keep
    // the in-memory local echo in the current Timeline. Hide it immediately
    // and forget its offline-send ownership so a permanently failed echo can
    // never reappear or be retried after the user explicitly discards it.
    _dismissedLocalEchoIds.add(messageId);
    _offlineSendRooms.remove(messageId);
    _notifyBackendListeners();
    try {
      await event.cancelSend();
    } catch (_) {
      // A missing SDK row is already the desired durable result. The local
      // suppression remains authoritative for the lifetime of this timeline.
    }
    _cacheCurrentRoomMessages();
    _notifyBackendListeners();
  }

  Future<void> _toggleReaction(
    String messageId,
    String key, {
    CustomEmojiReference? customEmoji,
  }) async {
    final value = (customEmoji?.id.toString() ?? key).trim();
    if (value.isEmpty) return;
    final timeline = _timeline;
    final event = _eventById(messageId);
    if (timeline == null || event == null) {
      throw StateError('That message is no longer available.');
    }
    try {
      final ownReaction = event
          .aggregatedEvents(timeline, RelationshipTypes.reaction)
          .where(
            (reaction) =>
                reaction.senderId == _matrix.userID &&
                !reaction.redacted &&
                reaction.content
                        .tryGetMap<String, Object?>('m.relates_to')
                        ?.tryGet<String>('key') ==
                    value,
          )
          .firstOrNull;
      if (ownReaction != null) {
        await ownReaction.redactEvent();
      } else {
        await _prepareEncryptedSend(event.room);
        if (customEmoji == null) {
          await event.room.sendReaction(event.eventId, value);
        } else {
          await event.room.sendEvent({
            'm.relates_to': {
              'rel_type': RelationshipTypes.reaction,
              'event_id': event.eventId,
              'key': value,
            },
            // Matrix's annotation key remains the immutable MXC ID. This
            // namespaced fallback keeps deleted/renamed emoji intelligible.
            'net.deltiecord.emoji': {
              'id': customEmoji.id.toString(),
              'name': customEmoji.name,
              if (customEmoji.packId != null) 'pack': customEmoji.packId,
            },
          }, type: EventTypes.Reaction);
        }
      }
    } catch (exception) {
      _error = _friendlyError(exception);
      _notifyBackendListeners();
      rethrow;
    }
  }
}
