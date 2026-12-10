part of 'matrix_backend.dart';

/// Owns the Matrix client session, sync listeners, preferences, and shutdown.
///
/// Every listener and RTC resource created here has a matching logout/dispose
/// path. Room-specific asynchronous work is guarded elsewhere by the timeline
/// generation established by this lifecycle.
extension _MatrixSession on MatrixBackend {
  Future<void> _initializeSession() async {
    _pendingRoomLeaves.clear();
    _cancelReplyHydration();
    _sessionScope.invalidate();
    cancelQueuedSends();
    if (kIsWeb) BrowserPushPreviews.stop();
    try {
      await _stopActivities(clear: true);
      FavouriteReactionsStore.instance.bind(null);
      GifService.bind(null);
      await _personal?.close();
      _personal = null;
      _openingPersonal = null;
      await _indexEventSubscription?.cancel();
      _historyDownload?.dispose();
      _manualUnreadHolds.clear();
      _historyGapTimer?.cancel();
      _historyGaps?.dispose();
      _historyGaps = null;
      _openingGaps = null;
      _historyDownload = null;
      _openingDownload = null;
      await _historyIndex?.close();
      _historyIndex = null;
      _openingIndex = null;
      _indexRetryAfter = null;
      _indexError = null;
      _catalogGeneration++;
      _mediaHistory.clear();
      _mediaCursor.clear();
      _mediaEnded.clear();
      _mediaLoading.clear();
      _mediaIndexOffset.clear();
      _indexFingerprints.clear();
      _indexedEventRooms.clear();
      _preferenceWriter.reset();
      _devicePreferencesLoaded = false;
      _settingsEchoGuard.clear();
      _platformSettingsEchoGuard.clear();
      await _syncSubscription?.cancel();
      await _loginSubscription?.cancel();
      await _syncStatusSubscription?.cancel();
      _stopProfileRefreshTimer();
      _desktopActivityLeaseTimer?.cancel();
      _desktopActivityLeaseTimer = null;
      _desktopIdle = true;
      await _disposeVoice();
      _client?.dispose();
      _ownProfileHydrated = false;
      _client = await createMatrixClient();
      _bindPresenceUpdates();
      _configureClientPresence();
      _settingsHydrated = false;
      _roomHeroUsersLoaded.clear();
      _profileFieldsCapability = null;
      _profileFieldsCapabilityLoaded = false;
      var hadSync = _matrix.prevBatch != null;
      _syncSubscription = _matrix.onSync.stream.listen((update) {
        final liveSync = hadSync;
        hadSync = true;
        _pendingRoomLeaves.removeWhere(
          (id) => _matrix.getRoomById(id)?.membership != Membership.join,
        );
        acknowledgeQueuedTransactions([
          for (final room in update.rooms?.join?.values ?? <JoinedRoomUpdate>[])
            for (final event in room.timeline?.events ?? <MatrixEvent>[])
              if (event.senderId == _matrix.userID &&
                  event.unsigned?['transaction_id'] is String)
                event.unsigned!['transaction_id'] as String,
        ]);
        final syncingClient = _client;
        final indexGeneration = _historyConfigurationGeneration;
        _historySyncQueue = _historySyncQueue
            .then((_) async {
              if (identical(syncingClient, _client) &&
                  indexGeneration == _historyConfigurationGeneration) {
                await _observeHistorySync(update);
              }
            })
            .catchError((Object _) {});
        _personal?.merge({
          for (final e in _matrix.accountData.entries) e.key: e.value.content,
        });
        _settingsHydrated = true;
        // An unrelated sync may arrive before our state write. Keep the local
        // layout until the SDK has received the acknowledged event.
        _spaceChannelLayoutOverrides.removeWhere((spaceId, _) {
          final state = _matrix
              .getRoomById(spaceId)
              ?.getState(MatrixBackend._spaceChannelsEventType);
          final received = state is MatrixEvent ? state.eventId : null;
          if (received != _spaceChannelLayoutEventIds[spaceId]) return false;
          _spaceChannelLayoutEventIds.remove(spaceId);
          return true;
        });
        _spaceRoomOrderOverrides.removeWhere((spaceId, expected) {
          final actual = _matrix
              .getRoomById(spaceId)
              ?.spaceChildren
              .map((child) => child.roomId)
              .toList();
          return actual != null && listEquals(actual, expected);
        });
        final roleSignature = jsonEncode([
          for (final space in _matrix.rooms.where((room) => room.isSpace))
            [space.id, space.getState(spaceRolesEventType)?.content],
        ]);
        if (_roleProfileSignature != roleSignature) {
          _roleProfileSignature = roleSignature;
          _profileRevision++;
        }
        for (final event in update.presence ?? <Presence>[]) {
          _presenceReconciler?.observeSync(event.senderId);
        }
        _applySyncedProfilePresence();
        if (_applicationForeground) {
          final activeSenders = presenceActivitySenders(
            update,
            liveSync: liveSync,
          );
          for (final id in activeSenders.take(32)) {
            if (id != _matrix.userID) {
              unawaited(_presenceReader.observeActivity(id));
            }
          }
        }
        _activities?.visibilityChanged(refresh: false);
        _loadSettings();
        if (_stickerPackSourcesChanged()) unawaited(_refreshStickerPacks());
        unawaited(_enforceCallDeviceHandoff());
        unawaited(_restoreExpiredMemberTimeouts());
        _notifyBackendListeners();
        // Retry failed receipt writes even when this sync contains only
        // ephemeral/account updates rather than a new timeline event.
        unawaited(_markSelectedRoomRead());
        unawaited(_refreshRoomMetadata());
        unawaited(_notifyNewMessages(liveSync ? update : null));
      });
      _loginSubscription = _matrix.onLoginStateChanged.stream.listen((_) {
        if (kIsWeb && !_matrix.isLogged()) {
          unawaited(BrowserPushPreviews.clear());
        }
        if (!_matrix.isLogged()) unawaited(_stopActivities());
        // Authentication can report success before initial account data has
        // arrived. Do not expose editable defaults in that interval.
        if (_status == SessionStatus.signingIn ||
            _status == SessionStatus.starting) {
          return;
        }
        _status = _matrix.isLogged()
            ? SessionStatus.signedIn
            : SessionStatus.signedOut;
        _notifyBackendListeners();
      });
      _syncStatusSubscription = _matrix.onSyncStatus.stream.listen((update) {
        final previousStatus = _connectionStatus;
        _connectionStatus = switch (update.status) {
          SyncStatus.finished ||
          SyncStatus.waitingForResponse => ConnectionStatus.online,
          SyncStatus.processing || SyncStatus.cleaningUp =>
            _connectionStatus == ConnectionStatus.offline
                ? ConnectionStatus.reconnecting
                : ConnectionStatus.online,
          SyncStatus.error => ConnectionStatus.offline,
        };
        if (previousStatus != _connectionStatus) _notifyBackendListeners();
        if (_connectionStatus == ConnectionStatus.online &&
            previousStatus != ConnectionStatus.online) {
          _presenceReconciler?.invalidate();
          unawaited(_refreshVisiblePresence(force: true));
          _retryPendingReplies();
          unawaited(_retryOfflineSends());
          unawaited(_sendDueScheduledMessages());
          if (Platform.isAndroid) unawaited(_restoreUnifiedPushPusher());
        }
      });
      await _matrix.init();
      _settingsHydrated =
          _settingsHydrated ||
          _matrix.accountData.containsKey(
            MatrixBackend._settingsAccountDataType,
          );
      await _loadDeviceAppearance();
      await _initializeScheduledMessages();
      _initializeVoice();
      _loadSettings();
      _notificationSubscription ??= _notifications.activations.listen(
        (target) => unawaited(_openNotificationTarget(target)),
      );
      _unifiedPushSubscription ??= UnifiedPushPlatform.instance.stateChanges
          .listen((instance) {
            if (instance == _matrix.userID) {
              unawaited(
                _reconcileUnifiedPushState(instance).catchError((Object _) {}),
              );
            }
          });
      try {
        await _notifications.initialize();
      } catch (_) {
        _notificationError =
            'System notifications could not be initialized. Open Notifications settings to test and retry.';
        // A missing desktop notification service must not prevent Matrix from
        // restoring the session. Messaging remains usable without alerts.
      }
      if (kIsWeb && _matrix.isLogged()) {
        await BrowserPushPreviews.start(_matrix).catchError((Object _) {});
        unawaited(reconcileBrowserPush(_matrix).catchError((Object _) {}));
      }
      _status = _matrix.isLogged()
          ? SessionStatus.signedIn
          : SessionStatus.signedOut;
      _error = null;
      if (_matrix.isLogged()) {
        _startProfileRefreshTimer();
        unawaited(refreshEncryptionSetup());
        unawaited(_refreshProfile());
        unawaited(_refreshRoomMetadata());
        unawaited(_refreshMediaConfig());
        unawaited(_restoreUnifiedPushPusher());
      }
    } catch (exception) {
      _status = SessionStatus.failed;
      _error = _friendlyError(exception);
    }
    _notifyBackendListeners();
  }

  Future<void> _loginSession({
    required Uri homeserver,
    required String username,
    required String password,
  }) async {
    _status = SessionStatus.signingIn;
    _cancelReplyHydration();
    _sessionScope.invalidate();
    _connectionStatus = ConnectionStatus.connecting;
    _error = null;
    _notifyBackendListeners();
    try {
      await _matrix.checkHomeserver(homeserver);
      await _matrix.login(
        LoginType.mLoginPassword,
        identifier: AuthenticationUserIdentifier(user: username),
        password: password,
        initialDeviceDisplayName: Platform.isAndroid
            ? 'SeND Android'
            : 'SeND Desktop',
      );
      await _finishPasswordAuthentication();
    } catch (exception) {
      _status = SessionStatus.signedOut;
      _connectionStatus = ConnectionStatus.offline;
      _error = _friendlyError(exception);
    }
    _notifyBackendListeners();
  }

  Future<void> _finishPasswordAuthentication() async {
    await _matrix.accountDataLoading;
    await waitForAccountSettings(
      firstAttempt: _matrix.firstSyncReceived,
      isHydrated: () => _settingsHydrated,
      nextSuccessfulSync: () =>
          _matrix.onSync.stream.timeout(const Duration(seconds: 45)).first,
    );
    await _loadDeviceAppearance();
    _loadSettings();
    if (kIsWeb) {
      await BrowserPushPreviews.start(_matrix).catchError((Object _) {});
    }
    _initializeVoice();
    _status = SessionStatus.signedIn;
    _connectionStatus = ConnectionStatus.online;
    _startProfileRefreshTimer();
    // Password login and registration reuse the initialized Matrix client, so
    // neither passes through the restored-session hydration path above.
    unawaited(_refreshProfile());
    unawaited(_refreshRoomMetadata());
    unawaited(_refreshMediaConfig());
    unawaited(_restoreUnifiedPushPusher());
    await refreshEncryptionSetup();
  }

  Future<void> _logoutSession() async {
    _cancelReplyHydration();
    _sessionScope.invalidate();
    _preferenceWriter.reset();
    _settingsEchoGuard.clear();
    _platformSettingsEchoGuard.clear();
    cancelQueuedSends();
    await _indexEventSubscription?.cancel();
    _historyDownload?.dispose();
    _manualUnreadHolds.clear();
    _historyGapTimer?.cancel();
    _historyGaps?.dispose();
    _historyGaps = null;
    _openingGaps = null;
    _historyDownload = null;
    _openingDownload = null;
    await _historyIndex?.clear();
    await _historyIndex?.close();
    _historyIndex = null;
    _openingIndex = null;
    _indexRetryAfter = null;
    _indexError = null;
    _indexFingerprints.clear();
    _indexedEventRooms.clear();
    _catalogGeneration++;
    _mediaHistory.clear();
    _mediaCursor.clear();
    _mediaEnded.clear();
    _mediaLoading.clear();
    _mediaIndexOffset.clear();
    FavouriteReactionsStore.instance.bind(null);
    GifService.bind(null);
    await _personal?.close();
    _personal = null;
    _openingPersonal = null;
    if (kIsWeb) browser.configureBrowserPresence(null);
    final pushAccount = _matrix.userID;
    _error = null;
    if (kIsWeb) {
      // Still revoke the server token if browser storage itself is unavailable.
      await BrowserPushPreviews.clear().catchError((Object _) {});
    }
    try {
      await _stopActivities(clear: true);
      _preferenceWriter.reset();
      _settingsEchoGuard.clear();
      _platformSettingsEchoGuard.clear();
      _stopProfileRefreshTimer();
      await _disposeVoice();
      await _closeTimeline();
      await _matrix.logout();
      if (UnifiedPushPlatform.instance.supported && pushAccount != null) {
        await UnifiedPushPlatform.instance
            .unregister(pushAccount)
            .catchError((Object _) {});
      }
      _settingsHydrated = false;
      _selectedRoomId = null;
      _selectedSpaceId = null;
      _roomHeroUsersLoaded.clear();
      _avatarBytes.clear();
      _avatarUris.clear();
      _notificationAvatarBytes.clear();
      _senderAvatarBytes.clear();
      _spaceProfileAvatarBytes.clear();
      _spaceProfileBannerBytes.clear();
      _spaceProfileVoiceBackgroundBytes.clear();
      _senderAvatarUris.clear();
      _memberAvatarUris.clear();
      _memberAvatarGeneration++;
      _memberAvatarRetryAfter.clear();
      _avatarValidatedEventIds.clear();
      await _avatarMediaPool.clear();
      _decryptedPreviews.clear();
      _replyPreviews.clear();
      _linkPreviews.clear();
      _linkPreviewUrlCache.clear();
      _outboundSessionsReset.clear();
      _roomsMarkingRead.clear();
      _lastMarkedReadEventIds.clear();
      _firstUnreadEventIds.clear();
      _threadNavigationRequest = null;
      _lastNotificationEventIds.clear();
      _notifiedMembershipEventIds.clear();
      _roomPresentationOverrides.clear();
      _spaceChannelLayoutOverrides.clear();
      _spaceChannelLayoutEventIds.clear();
      _spaceRoomOrderOverrides.clear();
      _collapsedChannelCategories.clear();
      _roomMessageCache.clear();
      _historySearchMessages.clear();
      _historySearchRoom = null;
      _historySearchQuery = null;
      _historySearchCursor = null;
      _historySearchComplete = false;
      _historySearchOffline = false;
      _historySearchGeneration++;
      _discoveredSpaceRooms.clear();
      _spaceFollow?.dispose();
      _spaceFollow = null;
      _reviewedSpaceRoles.clear();
      _roleProfileSignature = null;
      _offlineSendRooms.clear();
      _dismissedLocalEchoIds.clear();
      _scheduledMessageTimer?.cancel();
      _scheduledMessageTimer = null;
      _temporaryRoomMuteTimer?.cancel();
      _temporaryRoomMuteTimer = null;
      for (final timer in _memberTimeoutTimers.values) {
        timer.cancel();
      }
      _memberTimeoutTimers.clear();
      await _scheduledMessageStore.clear();
      await _notifications.clearPrivateState();
      _bookmarkedEventIds.clear();
      _temporaryRoomMutes.clear();
      _temporaryRoomMuteRestoreModes.clear();
      _stickerPacks = const [];
      _stickerPackSourceSignature = null;
      _notificationsPrimed = false;
      _maximumUploadBytes = null;
      for (final source in _mediaPlaybackSources.values) {
        releaseBrowserMediaUrl(source.uri);
      }
      _mediaPlaybackSources.clear();
      _mediaPlaybackReferences.clear();
      _attachmentBytesCache.clear();
      _attachmentDownloads.clear();
      _attachmentEvents.clear();
      _attachmentBytesCacheSize = 0;
      _attachmentCacheGeneration++;
      _deviceSessions = const [];
      _profileDisplayName = null;
      _profileAvatarBytes = null;
      _profilePresence = UserPresence.offline;
      _profileStatusMessage = null;
      _ownProfileHydrated = false;
      _lastUnifiedPushRestore = null;
      _unifiedPushRestoreRunning = false;
      _profileColor = null;
      _profileCache.clear();
      _profileCheckedThisSession.clear();
      _profileLastChecked.clear();
      _profileBatchRetryAfter = null;
      _labelledEvents.clear();
      _uploadLabels = null;
      _profileRequests.clear();
      _accountPreferences = null;
      _deviceAppearance = null;
      _devicePreferences = null;
      _threadHistory?.dispose();
      _threadHistory = null;
      _devicePreferencesLoadFailed = false;
      _devicePreferencesLoaded = false;
      _profileFieldsCapability = null;
      _profileFieldsCapabilityLoaded = false;
      _mediaRangeProxy.clear();
      _encryptionSetup = const EncryptionSetupState(
        status: EncryptionSetupStatus.loading,
      );
      _status = SessionStatus.signedOut;
      _connectionStatus = ConnectionStatus.offline;
    } catch (exception) {
      _error = _friendlyError(exception);
    }
    _notifyBackendListeners();
  }

  void _initializeVoice() {
    if (!_matrix.isLogged() || _voice != null) return;
    final client = _matrix;
    final history = DmCallHistory(
      identity: '${client.userID}:${client.deviceID}',
      read: (room) => _readCallHistory(room),
      load: (room) async => (await client.database.getCustomCacheObject(
        'send.call.$room',
      ))?.content,
      save: (room, record) =>
          client.database.cacheCustomObject('send.call.$room', record),
      publish: (id, content, transaction) async {
        final room = client.getRoomById(id);
        if (room == null) return;
        await _prepareEncryptedSend(room);
        await room.sendEvent(
          Map<String, dynamic>.from(content),
          txid: transaction,
        );
      },
    );
    late final MatrixVoiceController voice;
    voice =
        MatrixVoiceController(
            _matrix,
            friendlyError: _friendlyError,
            canRingRoom: (room) =>
                !room.isSpace &&
                _presentationFor(room) != RoomPresentation.voice &&
                !_allSpaceChildIds.contains(room.id),
            onHistoryJoined: (room, starting) async {
              await voice.refreshMemberships(roomId: room.id);
              final members = voice.membersForRoom(room)
                ..sort((a, b) {
                  final time = a.createdAt.compareTo(b.createdAt);
                  return time != 0
                      ? time
                      : a.deviceIdentity.compareTo(b.deviceIdentity);
                });
              final leader = members.firstOrNull;
              final elected =
                  leader == null ||
                  (leader.userId == client.userID &&
                      leader.deviceId == client.deviceID);
              await history.joined(room.id, starting: starting && elected);
            },
            onHistoryLeft: (room, elected) async {
              await Future<void>.delayed(const Duration(milliseconds: 600));
              await voice.refreshMemberships(roomId: room.id);
              final remaining = voice
                  .membersForRoom(room)
                  .where(
                    (m) =>
                        m.userId != client.userID ||
                        m.deviceId != client.deviceID,
                  )
                  .toList();
              await history.left(
                room.id,
                empty: remaining.isEmpty,
                elected: elected,
              );
            },
          )
          ..addListener(_notifyBackendListeners)
          ..applyPreferences(_preferences)
          ..initialize();
    _voice = voice;
  }

  Future<List<Map<String, Object?>>> _readCallHistory(String roomId) async {
    final client = _matrix, room = _matrix.getRoomById(roomId);
    if (room == null) return [];
    final response = await client.getRoomEvents(
      roomId,
      Direction.b,
      limit: 100,
      filter: jsonEncode({
        'types': [EventTypes.Message, EventTypes.Encrypted],
      }),
    );
    final records = <Map<String, Object?>>[];
    for (var offset = 0; offset < response.chunk.length; offset += 4) {
      final events = await Future.wait(
        response.chunk.skip(offset).take(4).map((raw) async {
          var event = Event.fromMatrixEvent(raw, room);
          if (event.type == EventTypes.Encrypted && client.encryption != null) {
            try {
              event = await client.encryption!
                  .decryptRoomEvent(event, store: false)
                  .timeout(const Duration(seconds: 3));
            } catch (_) {
              return null;
            }
          }
          return event;
        }),
      );
      for (final event in events.whereType<Event>()) {
        if (event.redacted || event.content[callHistoryKey] is! Map) continue;
        final record = Map<String, Object?>.from(
          event.content[callHistoryKey] as Map,
        );
        if (record['phase'] == 'started') {
          record['started_at'] = event.originServerTs.millisecondsSinceEpoch;
        }
        records.add(record);
      }
    }
    return records;
  }

  Future<void> _disposeVoice() async {
    final voice = _voice;
    if (voice == null) return;
    _voice = null;
    voice.removeListener(_notifyBackendListeners);
    await voice.leave();
    voice.dispose();
  }

  Future<void> _refreshAudioInputs() async => _voice?.refreshAudioInputs();

  Future<void> _selectAudioInput(String? deviceId) async {
    await _voice?.selectAudioInput(deviceId);
    await _updatePreferences(
      _preferences.copyWith(preferredAudioInputId: deviceId ?? ''),
    );
  }

  Future<void> _selectAudioOutputAndRemember(String? deviceId) async {
    await _voice?.selectAudioOutput(deviceId);
    await _updatePreferences(
      _preferences.copyWith(preferredAudioOutputId: deviceId ?? ''),
    );
  }

  Future<void> _selectCameraAndRemember(String? deviceId) async {
    await _voice?.selectCamera(deviceId);
    await _updatePreferences(
      _preferences.copyWith(preferredCameraId: deviceId ?? ''),
    );
  }

  Future<void> _setParticipantVolumeAndRemember(
    String userId,
    double volume,
  ) async {
    final normalized = volume.clamp(0.0, 1.0).toDouble();
    await _voice?.setParticipantVolume(userId, normalized);
    await _updatePreferences(
      _preferences.copyWith(
        participantVolumes: {
          ..._preferences.participantVolumes,
          userId: normalized,
        },
      ),
    );
  }

  Future<void> _refreshDevices() async {
    if (!_matrix.isLogged() || _devicesLoading) return;
    _devicesLoading = true;
    _notifyBackendListeners();
    try {
      final devices = await _matrix.getDevices() ?? const [];
      await _matrix.userDeviceKeysLoading;
      final ownKeys = _matrix.userDeviceKeys[_matrix.userID]?.deviceKeys;
      _deviceSessions =
          devices
              .map((device) {
                final keys = ownKeys?[device.deviceId];
                return DeviceSessionSummary(
                  id: device.deviceId,
                  displayName: device.displayName?.trim().isNotEmpty == true
                      ? device.displayName!.trim()
                      : 'Unnamed Matrix device',
                  current: device.deviceId == _matrix.deviceID,
                  lastSeenAt: device.lastSeenTs == null
                      ? null
                      : DateTime.fromMillisecondsSinceEpoch(device.lastSeenTs!),
                  lastSeenIp: device.lastSeenIp,
                  verified: keys?.verified ?? false,
                  crossSigned: keys?.crossVerified ?? false,
                );
              })
              .toList(growable: false)
            ..sort((a, b) {
              if (a.current != b.current) return a.current ? -1 : 1;
              return (b.lastSeenAt ?? DateTime.fromMillisecondsSinceEpoch(0))
                  .compareTo(
                    a.lastSeenAt ?? DateTime.fromMillisecondsSinceEpoch(0),
                  );
            });
    } catch (exception) {
      _error = _friendlyError(exception);
    } finally {
      _devicesLoading = false;
      _notifyBackendListeners();
    }
  }

  Future<void> _refreshProfile() async {
    final client = _client;
    final userId = client?.userID;
    if (userId == null || _profileLoading) return;
    _profileLoading = true;
    _notifyBackendListeners();
    try {
      final profile = await _getUserProfile(userId, refresh: true);
      if (!identical(client, _client)) return;
      // Cached media may finish between the profile request and this await's
      // continuation. Do not overwrite it with the earlier metadata-only result.
      _applyOwnProfileSummary(_profileCache[userId]?.profile ?? profile);
    } catch (exception) {
      _error = _friendlyError(exception);
    } finally {
      _profileLoading = false;
      _notifyBackendListeners();
    }
  }

  Future<void> _setProfileDisplayName(String displayName) async {
    final userId = _matrix.userID;
    if (userId == null || displayName.trim().isEmpty) return;
    try {
      await _matrix.setProfileField(userId, 'displayname', {
        'displayname': displayName.trim(),
      });
      _profileDisplayName = displayName.trim();
      _profileCache.remove(userId);
      _notifyBackendListeners();
    } catch (exception) {
      _error = _friendlyError(exception);
      _notifyBackendListeners();
      rethrow;
    }
  }

  Future<void> _setProfileAvatar(
    Uint8List? bytes, {
    required String fileName,
    required String mimeType,
  }) async {
    try {
      final prepared = bytes == null
          ? null
          : await prepareProfileImage(bytes, ProfileImageRole.avatar);
      await _matrix.setAvatar(
        prepared == null
            ? null
            : MatrixFile(
                bytes: prepared.bytes,
                name: 'profile-avatar.${prepared.extension}',
                mimeType: prepared.mimeType,
              ),
      );
      _profileAvatarBytes = prepared?.bytes;
      final userId = _matrix.userID;
      if (userId != null) _profileCache.remove(userId);
      _notifyBackendListeners();
    } catch (exception) {
      _error = _friendlyError(exception);
      _notifyBackendListeners();
      rethrow;
    }
  }

  Future<void> _removeDevice(String targetDeviceId, String password) async {
    if (targetDeviceId == _matrix.deviceID) {
      throw StateError('Log out to remove the device currently in use.');
    }
    await _runPasswordUia(
      password,
      (auth) => _matrix.deleteDevice(targetDeviceId, auth: auth),
    );
    await _refreshDevices();
  }

  Future<void> _deleteAccount(String password) async {
    final pushAccount = _matrix.userID;
    await _runPasswordUia(
      password,
      (auth) => _matrix.deactivateAccount(auth: auth, erase: true),
    );
    if (UnifiedPushPlatform.instance.supported && pushAccount != null) {
      await UnifiedPushPlatform.instance
          .unregister(pushAccount)
          .catchError((Object _) {});
    }
    try {
      await _matrix.logout();
    } catch (_) {
      // Deactivation commonly invalidates the token before logout can run.
    }
    _status = SessionStatus.signedOut;
    _connectionStatus = ConnectionStatus.offline;
    _notifyBackendListeners();
  }

  Future<T> _runPasswordUia<T>(
    String password,
    Future<T> Function(AuthenticationData? auth) request,
  ) async {
    if (password.isEmpty) throw ArgumentError('Enter your account password.');
    try {
      return await request(null);
    } on MatrixException catch (exception) {
      if (!exception.requireAdditionalAuthentication) rethrow;
      return request(
        AuthenticationPassword(
          session: exception.session,
          password: password,
          identifier: AuthenticationUserIdentifier(user: _matrix.userID!),
        ),
      );
    }
  }

  Future<void> _joinVoiceRoom(String roomId) async {
    _initializeVoice();
    await _voice?.join(roomId);
    if (_voice?.activeRoomId == roomId &&
        _voice?.status == VoiceConnectionStatus.connected) {
      await _publishActiveCallDevice(roomId);
    }
  }

  Future<void> _setVoiceMuted(bool muted) async => _voice?.setMuted(muted);

  Future<void> _leaveVoiceRoom() async {
    await _voice?.leave();
    await _clearActiveCallDevice();
  }

  Future<void> _publishActiveCallDevice(String roomId) async {
    final userId = _matrix.userID;
    final deviceId = _matrix.deviceID;
    if (userId == null || deviceId == null) return;
    await _matrix.setAccountData(
      userId,
      MatrixBackend._activeCallDeviceAccountDataType,
      {
        'device_id': deviceId,
        'room_id': roomId,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
    );
  }

  Future<void> _clearActiveCallDevice() async {
    final userId = _matrix.userID;
    final deviceId = _matrix.deviceID;
    final content = _matrix
        .accountData[MatrixBackend._activeCallDeviceAccountDataType]
        ?.content;
    if (userId == null || content?['device_id'] != deviceId) return;
    await _matrix.setAccountData(
      userId,
      MatrixBackend._activeCallDeviceAccountDataType,
      const {},
    );
  }

  Future<void> _enforceCallDeviceHandoff() async {
    final voice = _voice;
    if (voice?.activeRoomId == null) return;
    final content = _matrix
        .accountData[MatrixBackend._activeCallDeviceAccountDataType]
        ?.content;
    final owner = content?.tryGet<String>('device_id');
    final updatedAt = content?.tryGet<int>('updated_at');
    if (owner == null ||
        owner == _matrix.deviceID ||
        updatedAt == null ||
        DateTime.now().millisecondsSinceEpoch - updatedAt >
            const Duration(minutes: 10).inMilliseconds) {
      return;
    }
    await voice!.leave();
  }

  Future<void> _setComposerTyping(bool typing) async {
    if (!_preferences.sendTypingNotifications) return;
    final room = _matrix.getRoomById(_selectedRoomId ?? '');
    if (room == null || room.isSpace) return;
    _typingStopTimer?.cancel();
    if (typing) {
      if (_typingRoomId != room.id) {
        final oldRoom = _matrix.getRoomById(_typingRoomId ?? '');
        if (oldRoom != null) unawaited(oldRoom.setTyping(false));
      }
      _typingRoomId = room.id;
      await room.setTyping(true, timeout: 5000);
      _typingStopTimer = Timer(const Duration(seconds: 4), () {
        unawaited(setComposerTyping(false));
      });
    } else {
      if (_typingRoomId == room.id) await room.setTyping(false);
      _typingRoomId = null;
    }
  }

  bool _visibleDiscussionFor(Event event) =>
      event.relationshipType == RelationshipTypes.thread &&
      _threadSessions.any(
        (session) =>
            session.visible &&
            session.roomId == event.room.id &&
            session.rootId == event.relationshipEventId,
      );

  Future<void> _notifyNewMessages(SyncUpdate? liveUpdate) async {
    final lease = _sessionScope.capture();
    if (!_matrix.isLogged() ||
        !_preferences.notificationsEnabled ||
        _presenceMode == PresenceMode.doNotDisturb) {
      return;
    }
    final rooms = _matrix.rooms
        .where(
          (room) =>
              room.membership == Membership.invite ||
              room.membership == Membership.join,
        )
        .toList(growable: false);
    final roomIds = rooms.map((room) => room.id).toSet();
    _lastNotificationEventIds.removeWhere((id, _) => !roomIds.contains(id));
    final activeDesktopOwnsExternalNotifications =
        Platform.isAndroid &&
        !_applicationForeground &&
        hasActiveDesktopLease(
          _matrix
              .accountData[MatrixBackend._deviceActivityAccountDataType]
              ?.content,
          currentDeviceId: _matrix.deviceID,
        );
    if (!_notificationsPrimed) {
      for (final room in rooms) {
        final eventId = room.membership == Membership.invite
            ? 'invite:${room.getState(EventTypes.RoomMember, _matrix.userID!)?.senderId}'
            : room.isSpace
            ? null
            : room.lastEvent?.eventId;
        if (eventId != null) _lastNotificationEventIds[room.id] = eventId;
      }
      _notificationsPrimed = true;
      return;
    }
    for (final room in rooms) {
      if (!lease.isCurrent) return;
      final invited = room.membership == Membership.invite;
      if (invited) {
        final senderId = room
            .getState(EventTypes.RoomMember, _matrix.userID!)
            ?.senderId;
        // Stripped invite state has no event ID. Keep a local deduplication
        // key, but never use that key as a timeline navigation target.
        final key = 'invite:$senderId';
        if (_lastNotificationEventIds[room.id] == key) continue;
        _lastNotificationEventIds[room.id] = key;
        if (activeDesktopOwnsExternalNotifications ||
            room.pushRuleState == PushRuleState.dontNotify ||
            (_spaceFollow?.roomMuted(room.id) ?? false)) {
          continue;
        }
        final title = 'Invitation to ${room.getLocalizedDisplayname()}';
        final invitationAvatar = await loadInvitationAvatar(
          _matrix,
          room,
          avatarPool: _avatarMediaPool,
        );
        if (!lease.isCurrent) return;
        final body = senderId == null
            ? 'You have a room invitation'
            : 'From $senderId';
        if (_applicationForeground && Platform.isAndroid) {
          InAppNotificationCenter.show(
            InAppChatNotification(
              roomId: room.id,
              title: title,
              body: body,
              avatar: invitationAvatar,
              onTap: () {
                InAppNotificationCenter.dismiss();
                unawaited(
                  _openNotificationTarget(NotificationTarget(roomId: room.id)),
                );
              },
            ),
          );
        } else {
          try {
            await _notifications.show(
              title: title,
              body: body,
              roomId: room.id,
              eventId: '',
              senderAvatar: invitationAvatar,
              sound: _preferences.notificationSound,
              vibrate: _preferences.notificationVibration,
              alertCadence: _preferences.notificationAlertCadence,
            );
          } catch (_) {
            if (!lease.isCurrent) return;
            _notificationError =
                'Could not show the room invitation notification.';
            _notifyBackendListeners();
          }
        }
        continue;
      }
      final membershipEvents = <Event>[];
      if (!room.isDirectChat &&
          _preferences.roomEventVisibility.membershipAlerts(room.id)) {
        final timeline = liveUpdate?.rooms?.join?[room.id]?.timeline;
        // A limited batch can contain history from before this live interval.
        if (timeline != null && timeline.limited != true) {
          for (final raw in timeline.events ?? <MatrixEvent>[]) {
            if (raw.type != EventTypes.RoomMember) continue;
            final event = Event.fromMatrixEvent(raw, room);
            if (!isMembershipNotificationEvent(event, _matrix.userID) ||
                !_isPersonallyVisibleEvent(event) ||
                !_notifiedMembershipEventIds.add(event.eventId)) {
              continue;
            }
            if (_notifiedMembershipEventIds.length > 512) {
              _notifiedMembershipEventIds.remove(
                _notifiedMembershipEventIds.first,
              );
            }
            membershipEvents.add(event);
          }
        }
      }
      final latest = room.isSpace ? null : room.lastEvent;
      final newLatest =
          latest != null &&
          _lastNotificationEventIds[room.id] != latest.eventId;
      if (newLatest) _lastNotificationEventIds[room.id] = latest.eventId;
      for (final event in [
        ...membershipEvents,
        if (newLatest && latest.type != EventTypes.RoomMember) latest,
      ]) {
        if (!lease.isCurrent) return;
        final membershipNotice = event.type == EventTypes.RoomMember;
        if (activeDesktopOwnsExternalNotifications ||
            (_applicationForeground &&
                ((room.id == _selectedRoomId && _conversationVisible) ||
                    _visibleDiscussionFor(event))) ||
            event.senderId == _matrix.userID ||
            room.pushRuleState == PushRuleState.dontNotify ||
            (_spaceFollow?.roomMuted(room.id) ?? false) ||
            (!membershipNotice &&
                room.pushRuleState == PushRuleState.mentionsOnly &&
                room.highlightCount == 0)) {
          continue;
        }
        var displayEvent = event;
        if (event.type == EventTypes.Encrypted && _matrix.encryption != null) {
          try {
            displayEvent = await _matrix.encryption!.decryptRoomEvent(event);
          } catch (_) {
            // A key arriving later will still update the room preview. The
            // notification must remain useful without delaying sync forever.
          }
        }
        final sender = event.senderFromMemoryOrFallback.calcDisplayname();
        final notificationBody = !_notificationPreviewsEnabled
            ? (membershipNotice ? 'New room activity' : 'New message')
            : membershipNotice
            ? _systemEventBody(displayEvent)
            : notificationEventBody(displayEvent);
        final notificationAvatar = await _notificationAvatarFor(room, event);
        if (!lease.isCurrent) return;
        final notificationImage = await _notificationImageFor(displayEvent);
        if (!lease.isCurrent || !_preferences.notificationsEnabled) return;
        // Avatar/media enrichment is asynchronous. The user may open this room
        // while those bytes are loading; re-check immediately before posting so
        // a stale task cannot resurrect a notification that room-open cleared.
        if (activeDesktopOwnsExternalNotifications ||
            (_applicationForeground &&
                ((room.id == _selectedRoomId && _conversationVisible) ||
                    _visibleDiscussionFor(displayEvent))) ||
            event.senderId == _matrix.userID) {
          InAppNotificationCenter.dismissRoom(room.id);
          unawaited(_notifications.clearRoom(room.id));
          continue;
        }
        if (membershipNotice &&
            (!_preferences.roomEventVisibility.membershipAlerts(room.id) ||
                !_isPersonallyVisibleEvent(event) ||
                room.pushRuleState == PushRuleState.dontNotify ||
                (_spaceFollow?.roomMuted(room.id) ?? false) ||
                _presenceMode == PresenceMode.doNotDisturb)) {
          continue;
        }
        if (notificationAvatar != null) {
          _cacheNotificationAvatar(room.id, notificationAvatar);
        }
        if (_applicationForeground && Platform.isAndroid) {
          InAppNotificationCenter.show(
            InAppChatNotification(
              roomId: room.id,
              title: membershipNotice
                  ? room.getLocalizedDisplayname()
                  : room.isDirectChat
                  ? sender
                  : '$sender in ${room.getLocalizedDisplayname()}',
              body: notificationBody,
              avatar: notificationAvatar,
              onTap: () {
                InAppNotificationCenter.dismiss();
                unawaited(
                  _openNotificationTarget(
                    NotificationTarget(roomId: room.id, eventId: event.eventId),
                  ),
                );
              },
            ),
          );
          continue;
        }
        final desktop =
            !kIsWeb &&
            (Platform.isLinux || Platform.isWindows || Platform.isMacOS);
        if (desktop) {
          final cadence = _preferences.notificationAlertCadence;
          final now = DateTime.now();
          final previous = _lastForegroundAlertAt[room.id];
          final shouldAlert =
              cadence == NotificationAlertCadence.everyMessage ||
              (cadence == NotificationAlertCadence.fiveMinuteCooldown &&
                  (previous == null ||
                      now.difference(previous) >= const Duration(minutes: 5)));
          if (shouldAlert) {
            _lastForegroundAlertAt[room.id] = now;
            if (_preferences.notificationSound) {
              unawaited(AppSounds.notification());
            }
          }
        }
        try {
          await _notifications.show(
            title: membershipNotice
                ? room.getLocalizedDisplayname()
                : '$sender in ${room.getLocalizedDisplayname()}',
            body: notificationBody,
            roomId: room.id,
            eventId: event.eventId,
            senderName: sender,
            roomName: room.getLocalizedDisplayname(),
            groupConversation: !room.isDirectChat,
            senderAvatar: notificationAvatar,
            image: notificationImage?.$1,
            imageMimeType: notificationImage?.$2,
            timestamp: event.originServerTs,
            sound: !desktop && _preferences.notificationSound,
            vibrate: _preferences.notificationVibration,
            alertCadence: _preferences.notificationAlertCadence,
            unreadCount: notificationUnreadCount(room),
          );
          if (!lease.isCurrent) return;
          _notificationError = null;
        } catch (_) {
          if (!lease.isCurrent) return;
          _notificationError =
              'System notification delivery failed. Open Notifications settings to test and retry.';
          _notifyBackendListeners();
        }
      }
    }
  }

  Future<Uint8List?> _notificationAvatarFor(Room room, Event event) async {
    final bytes = await _notificationAvatarSource(room, event);
    if (bytes == null) return null;
    try {
      return await imageGridPreview(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _notificationAvatarSource(Room room, Event event) async {
    final client = _client;
    if (client == null || !identical(room.client, client)) return null;
    final identity = await hydratedNotificationAvatarRoom(room);
    if (!identical(client, _client)) return null;
    if (identity != null) {
      final cached = _avatarBytes[identity.id];
      if (cached != null) return cached;
      final uri = identity.avatar;
      if (uri == null || !uri.isScheme('mxc')) return null;
      try {
        final bytes = await _avatarMedia(uri, AvatarMediaPool.rowDimension);
        return bytes;
      } catch (_) {
        return null;
      }
    }
    final cached = _senderAvatarBytes[event.senderId];
    if (cached != null) return cached;
    final avatar = event.senderFromMemoryOrFallback.avatarUrl;
    if (avatar == null || !avatar.isScheme('mxc')) return null;
    try {
      final bytes = await _avatarMedia(avatar, AvatarMediaPool.rowDimension);
      if (bytes == null) return null;
      _senderAvatarUris[event.senderId] = avatar;
      _senderAvatarBytes[event.senderId] = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<(Uint8List, String)?> _notificationImageFor(Event event) async {
    if (!_notificationPreviewsEnabled ||
        !event.hasAttachment ||
        !event.attachmentMimetype.startsWith('image/')) {
      return null;
    }
    final useThumbnail = event.hasThumbnail;
    final declaredSize = useThumbnail
        ? event.thumbnailInfoMap.tryGet<int>('size')
        : event.infoMap.tryGet<int>('size');
    // Background rich notifications never fetch media with unknown bounds.
    // A small compressed file can otherwise expand into an enormous bitmap.
    if (declaredSize == null ||
        declaredSize <= 0 ||
        declaredSize > 3 * 1024 * 1024) {
      return null;
    }
    final info = useThumbnail ? event.thumbnailInfoMap : event.infoMap;
    final width = info.tryGet<int>('w');
    final height = info.tryGet<int>('h');
    if (width == null ||
        height == null ||
        width <= 0 ||
        height <= 0 ||
        width > 4096 ||
        height > 4096 ||
        width * height > 8000000) {
      return null;
    }
    try {
      final file = await BoundedMatrixMedia.attachment(
        event,
        thumbnail: useThumbnail,
        maximumBytes: 3 * 1024 * 1024,
      );
      if (file.bytes.length > 3 * 1024 * 1024) return null;
      return (file.bytes, file.mimeType);
    } catch (_) {
      return null;
    }
  }

  Future<void> _openNotificationTarget(NotificationTarget target) async {
    final client = _matrix;
    if (!client.isLogged()) return;
    final room = client.getRoomById(target.roomId);
    if (room == null ||
        (room.membership != Membership.join &&
            room.membership != Membership.invite)) {
      return;
    }
    // A notification is explicit navigation, even when this room is selected
    // behind Settings/a dialog. Hide it until the UI has exposed the target.
    setConversationVisible(false);
    _notificationNavigationRevision++;
    final navigationRevision = _notificationNavigationRevision;
    _notifyBackendListeners();
    if (room.membership == Membership.invite) {
      await _notifications.clearRoom(target.roomId);
      if (!identical(client, _client) ||
          navigationRevision != _notificationNavigationRevision) {
        return;
      }
      _inboxRequestRevision++;
      _notifyBackendListeners();
      return;
    }
    try {
      setArchiveOpen(false);
      if (room.isSpace) {
        _selectSpace(room.id);
        return;
      }
      final identity = notificationAvatarRoom(room);
      final parent =
          _spaceForRoom(room) ?? (identity?.isSpace == true ? identity : null);
      final contextChanged = _selectedSpaceId != parent?.id;
      // _selectRoom owns asynchronous timeline disposal. Do not also call
      // _selectSpace here and race two close/open operations.
      _selectedSpaceId = parent?.id;
      await _selectRoom(target.roomId);
      if (_selectedRoomId != target.roomId ||
          !identical(client, _client) ||
          navigationRevision != _notificationNavigationRevision) {
        return;
      }
      try {
        await room.postLoad();
      } catch (_) {
        /* Cached parent links may still be sufficient. */
      }
      if (_selectedRoomId != target.roomId ||
          !identical(client, _client) ||
          navigationRevision != _notificationNavigationRevision) {
        return;
      }
      final loadedIdentity = notificationAvatarRoom(room);
      final loadedParent =
          _spaceForRoom(room) ??
          (loadedIdentity?.isSpace == true ? loadedIdentity : null);
      final parentHydrated = _selectedSpaceId != loadedParent?.id;
      _selectedSpaceId = loadedParent?.id;
      if (contextChanged || parentHydrated) {
        unawaited(_refreshStickerPacks());
        _notifyBackendListeners();
      }
      if (target.eventId.isEmpty) return;
      var event = await room.getEventById(target.eventId);
      if (event?.type == EventTypes.Encrypted && client.encryption != null) {
        try {
          event = await client.encryption!.decryptRoomEvent(event!);
        } catch (_) {}
      }
      if (_selectedRoomId != target.roomId ||
          !identical(client, _client) ||
          navigationRevision != _notificationNavigationRevision) {
        return;
      }
      final rootId = event?.relationshipType == RelationshipTypes.thread
          ? event?.relationshipEventId
          : _presentationFor(room) == RoomPresentation.forum &&
                ForumPost.fromJson(event?.content[forumPostKey]) != null
          ? event!.eventId
          : null;
      if (rootId != null) {
        _threadNavigationRequest = (
          roomId: room.id,
          rootId: rootId,
          revision: (_threadNavigationRequest?.revision ?? 0) + 1,
        );
        _notifyBackendListeners();
      } else {
        await _jumpToEvent(target.eventId);
      }
    } catch (exception) {
      if (!identical(client, _client) ||
          navigationRevision != _notificationNavigationRevision) {
        return;
      }
      _error = _friendlyError(exception);
      _notifyBackendListeners();
    }
  }

  void _loadSettings() {
    final previousPresence = _effectiveClientPresence;
    final accountContent =
        _matrix.accountData[MatrixBackend._settingsAccountDataType]?.content;
    final platformContent =
        _matrix.accountData[_platformPreferencesType]?.content;
    // Do not capture defaults before initial account data has arrived.
    if (_devicePreferences == null &&
        _devicePreferencesLoaded &&
        !_devicePreferencesLoadFailed &&
        _settingsHydrated) {
      final migrated = PreferenceScopes.migrateDevice(accountContent);
      _devicePreferences = migrated;
      final user = _matrix.userID;
      if (user != null) {
        unawaited(
          _devicePreferencesStore.save(user, migrated).catchError((Object _) {
            _error = 'Device settings could not be saved.';
            _notifyBackendListeners();
          }),
        );
      }
    }
    final content = PreferenceScopes.overlay(
      accountContent,
      _devicePreferences,
      _preferencesPlatform,
      platformSettings: platformContent,
    );
    _notificationPreviewsEnabled =
        content.tryGet<bool>('notification_previews') ?? true;
    if (kIsWeb) {
      BrowserPushPreviews.setAllowed(
        _notificationPreviewsEnabled &&
            (content.tryGet<bool>('notifications_enabled') ?? true),
      );
    }
    _loadAdvancedAccountData();
    _collapsedChannelCategories
      ..clear()
      ..addEntries(
        (content.tryGetMap<String, Object?>('collapsed_channel_categories') ??
                const {})
            .entries
            .map(
              (entry) => MapEntry(
                entry.key,
                (entry.value as List? ?? const []).whereType<String>().toSet(),
              ),
            ),
      );
    if (_pendingPreferences != null ||
        !_settingsEchoGuard.accepts(accountContent) ||
        !_platformSettingsEchoGuard.accepts(platformContent)) {
      _configureClientPresence();
      if (previousPresence != _effectiveClientPresence) {
        unawaited(_refreshDesktopPresence());
      }
      return;
    }
    final accountPreferences = AppPreferences(
      density: content.tryGet<String>('density') == 'cozy'
          ? InterfaceDensity.cozy
          : InterfaceDensity.compact,
      compactness:
          (content['compactness'] as num?)?.toDouble().clamp(0, 1) ??
          (content.tryGet<String>('density') == 'cozy' ? 0.15 : 0.5),
      themeMode: _readThemeMode(content),
      themeJson: content.tryGet<String>('theme_document') ?? '',
      themeSettings:
          content.tryGetMap<String, Object?>('theme_parameters') ?? const {},
      interfaceScale:
          (content['interface_scale'] as num?)?.toDouble().clamp(0.8, 1.4) ?? 1,
      fontScale: _readPlatformFontScale(content),
      use24HourTime: content.tryGet<bool>('use_24_hour_time') ?? true,
      roomPanelWidth:
          (content['room_panel_width'] as num?)?.toDouble().clamp(220, 420) ??
          280,
      sidePanelWidth:
          (content['side_panel_width'] as num?)?.toDouble().clamp(260, 460) ??
          310,
      reducedMotion: content.tryGet<bool>('reduced_motion') ?? false,
      highContrast: content.tryGet<bool>('high_contrast') ?? false,
      autoplayGifs: content.tryGet<bool>('autoplay_gifs') ?? true,
      animateTimelineAvatars:
          content.tryGet<bool>('animate_timeline_avatars') ?? false,
      notificationsEnabled:
          content.tryGet<bool>('notifications_enabled') ?? true,
      notificationSound: content.tryGet<bool>('notification_sound') ?? true,
      optimizeVideos: content.tryGet<bool>('optimize_videos') ?? true,
      shareUploadCategories:
          content.tryGet<bool>('share_upload_categories') ?? true,
      imageCompression: ImageCompressionPreset.parse(
        content['image_compression'],
      ),
      videoCompression: VideoCompressionPreset.parse(
        content['video_compression'],
      ),
      notificationVolume: readNotificationVolume(content),
      callVolume: (content['call_volume'] as num?)?.toDouble().clamp(0, 1) ?? 1,
      notificationVibration:
          content.tryGet<bool>('notification_vibration') ?? true,
      notificationAlertCadence:
          NotificationAlertCadence.values
              .where(
                (value) =>
                    value.name ==
                    content.tryGet<String>('notification_alert_cadence'),
              )
              .firstOrNull ??
          NotificationAlertCadence.fiveMinuteCooldown,
      sendReadReceipts: content.tryGet<bool>('send_read_receipts') ?? true,
      sendTypingNotifications:
          content.tryGet<bool>('send_typing_notifications') ?? true,
      sharePresence: content.tryGet<bool>('share_presence') ?? true,
      shareMobilePresence:
          content.tryGet<bool>('share_mobile_presence') ?? true,
      desktopIdleMinutes: (content.tryGet<int>('desktop_idle_minutes') ?? 5)
          .clamp(1, 120),
      directLinkPreviewMode:
          DirectLinkPreviewMode.values
              .where(
                (value) =>
                    value.name ==
                    content.tryGet<String>('direct_link_preview_mode'),
              )
              .firstOrNull ??
          ((content.tryGet<bool>('fetch_direct_link_previews') ?? false)
              ? DirectLinkPreviewMode.allPublicSites
              : DirectLinkPreviewMode.none),
      trustedPreviewDomainsAdded: _stringSet(
        content['trusted_preview_domains_added'],
      ),
      trustedPreviewDomainsRemoved: _stringSet(
        content['trusted_preview_domains_removed'],
      ),
      improveTwitterLinks:
          content.tryGet<bool>('improve_twitter_links') ?? true,
      accentColor: content.tryGet<int>('accent_color') ?? 0xff6975d9,
      fontFamily: _supportedInterfaceFont(
        content.tryGet<String>('font_family'),
      ),
      emojiFontFamily: normalizeEmojiFontFamily(
        content.tryGet<String>('emoji_font_family'),
      ),
      showNativeTitleBar: content.tryGet<bool>('show_native_title_bar') ?? true,
      rememberWindowState:
          content.tryGet<bool>('remember_window_state') ?? true,
      shortcutBindings: _shortcutBindingsFrom(content),
      sendWithCtrlEnter: content.tryGet<bool>('send_with_ctrl_enter') ?? false,
      readReceiptMemberThreshold:
          content.tryGet<int>('receipt_member_threshold') ?? 10,
      timelineChunkSize: content.tryGet<int>('timeline_chunk_size') ?? 30,
      timelineChunkCap: content.tryGet<int>('timeline_chunk_cap') ?? 3,
      preferredAudioInputId:
          content.tryGet<String>('preferred_audio_input') ?? '',
      preferredAudioOutputId:
          content.tryGet<String>('preferred_audio_output') ?? '',
      preferredCameraId: content.tryGet<String>('preferred_camera') ?? '',
      echoCancellation: content.tryGet<bool>('echo_cancellation') ?? true,
      noiseSuppression: content.tryGet<bool>('noise_suppression') ?? true,
      autoGainControl: content.tryGet<bool>('auto_gain_control') ?? true,
      microphoneVolume:
          (content['microphone_volume'] as num?)?.toDouble().clamp(0, 1) ?? 1,
      microphoneGateThreshold:
          content
              .tryGet<num>('microphone_gate_threshold')
              ?.clamp(0, .2)
              .toDouble() ??
          0,
      outputVolume:
          (content['output_volume'] as num?)?.toDouble().clamp(0, 1) ?? 1,
      callSound: content.tryGet<bool>('call_sound') ?? true,
      shareDesktopAudio: content.tryGet<bool>('share_desktop_audio') ?? false,
      enableChannelDragAndDrop:
          content.tryGet<bool>('enable_channel_drag_and_drop') ?? false,
      roomEventVisibility: RoomEventVisibility.fromJson(
        content['room_event_visibility'],
      ),
      followedThreads: content['followed_threads'] is List
          ? (content['followed_threads'] as List).whereType<String>().toSet()
          : const {},
      participantVolumes:
          content
              .tryGetMap<String, Object?>('participant_volumes')
              ?.map(
                (userId, volume) => MapEntry(
                  userId,
                  volume is num ? volume.toDouble().clamp(0, 1) : 1,
                ),
              ) ??
          const {},
    );
    _accountPreferences = accountPreferences;
    _preferences = PreferenceScopes.keepDeviceLayout(
      _deviceAppearance?.applyTo(accountPreferences) ?? accountPreferences,
      accountPreferences,
    );
    _configureClientPresence();
    _matrix.receiptsPublicByDefault = _preferences.sendReadReceipts;
    if (previousPresence != _effectiveClientPresence) {
      unawaited(_refreshDesktopPresence());
    }
    _voice?.applyPreferences(_preferences);
  }

  Future<void> _loadDeviceAppearance() async {
    final lease = _sessionScope.capture();
    final client = _client;
    final userId = client?.userID;
    final appearance = userId == null
        ? null
        : await _deviceAppearanceStore.load(userId);
    Map<String, Object?>? device;
    bool failed = false;
    try {
      device = userId == null
          ? null
          : await _devicePreferencesStore.load(userId);
    } catch (_) {
      failed = true;
    }
    if (!lease.isCurrent || !identical(client, _client)) return;
    _deviceAppearance = appearance;
    _devicePreferences = device;
    _devicePreferencesLoaded = true;
    unawaited(_mobilePresence?.refresh());
    _devicePreferencesLoadFailed = failed;
    if (failed) {
      _error =
          'Device settings could not be read. Existing settings were kept.';
    }
  }

  String _supportedInterfaceFont(String? stored) =>
      const {'System', 'Noto Sans', 'DejaVu Sans', 'monospace'}.contains(stored)
      ? stored!
      : 'System';

  Map<AppShortcutAction, String> _shortcutBindingsFrom(
    Map<String, Object?>? content,
  ) {
    final result = <AppShortcutAction, String>{...defaultShortcutBindings};
    final stored = content?['shortcut_bindings'];
    if (stored is! Map) return result;
    for (final entry in stored.entries) {
      final action = AppShortcutAction.values
          .where((candidate) => candidate.name == entry.key)
          .firstOrNull;
      if (action != null) result[action] = entry.value.toString();
    }
    return result;
  }

  Future<void> _updatePreferences(AppPreferences preferences) async {
    final lease = _sessionScope.capture();
    final syncedChanged = !SettingsEchoGuard.equivalent(
      PreferenceScopes.syncedValues(_serializePreferences(_preferences)),
      PreferenceScopes.syncedValues(_serializePreferences(preferences)),
    );
    final categoryChoiceChanged =
        preferences.shareUploadCategories != _preferences.shareUploadCategories;
    final activityPrivacyChanged =
        preferences.sharePresence != _preferences.sharePresence;
    if (_matrix.userID == null) return;
    if (!_settingsHydrated || !_devicePreferencesLoaded) {
      throw StateError(
        'Settings are still synchronizing. Please try again shortly.',
      );
    }
    if (kIsWeb &&
        _preferences.notificationsEnabled &&
        !preferences.notificationsEnabled) {
      await disableRegisteredBrowserPush(_matrix);
    }
    final userId = _matrix.userID!;
    final client = _client;
    final revision = ++_devicePreferencesRevision;
    final local = PreferenceScopes.captureDevice(preferences);
    final deviceChanged =
        jsonEncode(local) !=
        jsonEncode(PreferenceScopes.captureDevice(_preferences));
    if (_devicePreferencesLoadFailed && deviceChanged) {
      throw StateError(
        'Device settings could not be read. Restart SeND before changing them.',
      );
    }
    if (!_devicePreferencesLoadFailed && deviceChanged) {
      await _devicePreferencesStore.save(userId, local);
    }
    // A logout/account switch while the keyring is writing must not apply
    // hardware or alert choices to the replacement session.
    if (!lease.isCurrent ||
        !identical(_client, client) ||
        _devicePreferencesRevision != revision) {
      return;
    }
    if (!_devicePreferencesLoadFailed) _devicePreferences = local;
    final previewPolicyChanged =
        preferences.directLinkPreviewMode !=
            _preferences.directLinkPreviewMode ||
        !_sameStringSet(
          preferences.trustedPreviewDomainsAdded,
          _preferences.trustedPreviewDomainsAdded,
        ) ||
        !_sameStringSet(
          preferences.trustedPreviewDomainsRemoved,
          _preferences.trustedPreviewDomainsRemoved,
        ) ||
        preferences.improveTwitterLinks != _preferences.improveTwitterLinks;
    if (previewPolicyChanged) {
      // A previous homeserver-only miss must not suppress a newly opted-in
      // direct fallback (and vice versa). Event previews hydrate again lazily.
      _linkPreviews.clear();
      _linkPreviewUrlCache.clear();
    }
    final presencePrivacyChanged =
        preferences.sharePresence != _preferences.sharePresence;
    final receiptPrivacyChanged =
        preferences.sendReadReceipts != _preferences.sendReadReceipts;
    _preferences = preferences;
    unawaited(_mobilePresence?.refresh());
    if (categoryChoiceChanged && preferences.shareUploadCategories) {
      _labelledEvents.clear();
      if (_timeline case final timeline?) {
        unawaited(_indexEvents(timeline.events));
      }
    }
    _configureClientPresence();
    _matrix.receiptsPublicByDefault = preferences.sendReadReceipts;
    if (receiptPrivacyChanged) _lastMarkedReadEventIds.clear();
    if (_mayAdvanceReadMarker) unawaited(_markSelectedRoomRead());
    if (presencePrivacyChanged) unawaited(_refreshDesktopPresence());
    if (activityPrivacyChanged) _activities?.refresh();
    if (preferences.syncAppearance) {
      if (_deviceAppearance != null) {
        _deviceAppearance = null;
        unawaited(_deviceAppearanceStore.clear(userId));
      }
    } else {
      _deviceAppearance = DeviceAppearanceSnapshot.capture(preferences);
      unawaited(_deviceAppearanceStore.save(userId, preferences));
    }
    _voice?.applyPreferences(preferences);
    if (syncedChanged || _pendingPreferences != null) {
      _preferenceWriter.request(preferences);
    }
    _notifyBackendListeners();
    final timeline = _timeline;
    if (previewPolicyChanged && timeline != null) {
      // Rehydrate the current room immediately. Waiting for another Matrix
      // timeline event made this privacy toggle appear broken until the user
      // switched rooms or received a message.
      unawaited(_hydrateCurrentTimeline(timeline, _timelineGeneration));
    }
  }

  Future<void> _setAppearanceSync(
    bool enabled, {
    required bool useDeviceAppearance,
  }) async {
    final userId = _matrix.userID;
    if (userId == null || enabled == _preferences.syncAppearance) return;
    if (!enabled) {
      await _updatePreferences(_preferences.copyWith(syncAppearance: false));
      return;
    }

    final appearance = useDeviceAppearance
        ? _preferences.copyWith(syncAppearance: true)
        : DeviceAppearanceSnapshot.capture(
            _accountPreferences ?? _preferences,
          ).applyTo(_preferences).copyWith(syncAppearance: true);
    final next = PreferenceScopes.keepDeviceLayout(appearance, _preferences);
    _deviceAppearance = null;
    await _deviceAppearanceStore.clear(userId);
    await _updatePreferences(next);
  }

  Map<String, Object?> _serializePreferences(AppPreferences preferences) => {
    if (preferences.syncAppearance) ...{
      'density': preferences.density.name,
      'compactness': preferences.compactness,
      'theme_mode': preferences.themeMode.name,
      'theme_document': preferences.themeJson,
      'theme_parameters': preferences.themeSettings,
      // Version 1 had only light/dark/oled. Keeping an explicit schema
      // marker lets legacy `dark` retain its old Regular appearance
      // while version 2 can use `dark` for the deeper charcoal palette.
      'theme_schema_version': 2,
      'interface_scale': preferences.interfaceScale,
      _platformFontScaleKey: preferences.fontScale,
      'room_panel_width': preferences.roomPanelWidth,
      'side_panel_width': preferences.sidePanelWidth,
      'reduced_motion': preferences.reducedMotion,
      'high_contrast': preferences.highContrast,
      'autoplay_gifs': preferences.autoplayGifs,
      'animate_timeline_avatars': preferences.animateTimelineAvatars,
      'accent_color': preferences.accentColor,
      'font_family': preferences.fontFamily,
      'emoji_font_family': preferences.emojiFontFamily,
      'show_native_title_bar': preferences.showNativeTitleBar,
    },
    'use_24_hour_time': preferences.use24HourTime,
    'notifications_enabled': preferences.notificationsEnabled,
    'notification_sound': preferences.notificationSound,
    'optimize_videos': preferences.optimizeVideos,
    'share_upload_categories': preferences.shareUploadCategories,
    'video_compression': preferences.videoCompression.name,
    'image_compression': preferences.imageCompression.name,
    notificationVolumeSettingKey: preferences.notificationVolume,
    'call_volume': preferences.callVolume,
    'notification_vibration': preferences.notificationVibration,
    'notification_alert_cadence': preferences.notificationAlertCadence.name,
    'send_read_receipts': preferences.sendReadReceipts,
    'send_typing_notifications': preferences.sendTypingNotifications,
    'share_presence': preferences.sharePresence,
    'share_mobile_presence': preferences.shareMobilePresence,
    'desktop_idle_minutes': preferences.desktopIdleMinutes,
    'fetch_direct_link_previews': preferences.fetchDirectLinkPreviews,
    'direct_link_preview_mode': preferences.directLinkPreviewMode.name,
    'trusted_preview_domains_added':
        preferences.trustedPreviewDomainsAdded.toList()..sort(),
    'trusted_preview_domains_removed':
        preferences.trustedPreviewDomainsRemoved.toList()..sort(),
    'improve_twitter_links': preferences.improveTwitterLinks,
    'remember_window_state': preferences.rememberWindowState,
    'shortcut_bindings': {
      for (final entry in preferences.shortcutBindings.entries)
        entry.key.name: entry.value,
    },
    'send_with_ctrl_enter': preferences.sendWithCtrlEnter,
    'receipt_member_threshold': preferences.readReceiptMemberThreshold,
    'timeline_chunk_size': preferences.timelineChunkSize,
    'timeline_chunk_cap': preferences.timelineChunkCap,
    'preferred_audio_input': preferences.preferredAudioInputId,
    'preferred_audio_output': preferences.preferredAudioOutputId,
    'preferred_camera': preferences.preferredCameraId,
    'echo_cancellation': preferences.echoCancellation,
    'noise_suppression': preferences.noiseSuppression,
    'auto_gain_control': preferences.autoGainControl,
    'microphone_volume': preferences.microphoneVolume,
    'microphone_gate_threshold': preferences.microphoneGateThreshold,
    'output_volume': preferences.outputVolume,
    'call_sound': preferences.callSound,
    'share_desktop_audio': preferences.shareDesktopAudio,
    'enable_channel_drag_and_drop': preferences.enableChannelDragAndDrop,
    'participant_volumes': preferences.participantVolumes,
    'room_event_visibility': preferences.roomEventVisibility.toJson(),
    'followed_threads': preferences.followedThreads.toList(),
  };

  Future<void> _writePreferences(AppPreferences preferences) async {
    final lease = _sessionScope.capture();
    final client = _client;
    final user = client?.userID;
    if (client == null || user == null || !_settingsHydrated) return;
    final existing =
        client.accountData[MatrixBackend._settingsAccountDataType]?.content;
    try {
      final values = _serializePreferences(preferences);
      final fullPayload = <String, Object?>{...?existing, ...values};
      final payload = PreferenceScopes.accountPayload(fullPayload, existing);
      if (!SettingsEchoGuard.equivalent(existing, payload)) {
        _settingsEchoGuard.expect(existing, payload);
        await client.setAccountData(
          user,
          MatrixBackend._settingsAccountDataType,
          payload,
        );
      }
      if (!lease.isCurrent || !identical(client, _client)) return;
      final previousPlatform =
          client.accountData[_platformPreferencesType]?.content;
      final platformPayload = PreferenceScopes.platformPayload(
        values,
        previousPlatform,
      );
      if (!SettingsEchoGuard.equivalent(previousPlatform, platformPayload)) {
        _platformSettingsEchoGuard.expect(previousPlatform, platformPayload);
        await client.setAccountData(
          user,
          _platformPreferencesType,
          platformPayload,
        );
      }
      if (!lease.isCurrent || !identical(client, _client)) return;
      if (preferences.syncAppearance) _accountPreferences = preferences;
      _notifyBackendListeners();
    } catch (exception) {
      if (!lease.isCurrent || !identical(client, _client)) return;
      _error = _friendlyError(exception);
      _notifyBackendListeners();
      rethrow;
    }
  }

  void _setDesktopIdle(bool idle) {
    if (Platform.isAndroid || _desktopIdle == idle) return;
    _desktopIdle = idle;
    _configureClientPresence();
    unawaited(_mobilePresence?.refresh());
    if (_ownProfileHydrated) {
      _profilePresence =
          !_preferences.sharePresence || _presenceMode == PresenceMode.invisible
          ? UserPresence.offline
          : _presenceMode == PresenceMode.idle ||
                (_presenceMode == PresenceMode.online && idle)
          ? UserPresence.away
          : UserPresence.online;
      _notifyBackendListeners();
    }
    _desktopActivityLeaseTimer?.cancel();
    unawaited(_publishDesktopActivityLease(idle));
    unawaited(_refreshDesktopPresence());
    if (!idle) {
      _desktopActivityLeaseTimer = Timer.periodic(const Duration(minutes: 1), (
        _,
      ) {
        unawaited(_publishDesktopActivityLease(false));
        // Renew real user activity, not just our notification-suppression
        // lease. Otherwise Synapse can mark a reading user unavailable.
        unawaited(_refreshDesktopPresence());
      });
    }
  }

  Future<void> _refreshDesktopPresence() async {
    if (_desktopPresenceWrite != null ||
        _ownStatusEdit != null ||
        _client == null) {
      return;
    }
    final lease = _sessionScope.capture();
    final client = _matrix;
    final userId = _matrix.userID;
    // The activity watcher can fire before the own profile has restored the
    // existing status. Publishing presence before then would erase it.
    if (userId != null && _ownProfileHydrated) {
      _configureClientPresence();
      final presence = _effectiveClientPresence;
      final write = _desktopPresenceWrite = Completer<void>();
      try {
        if (kIsWeb) {
          if (!await browser.publishBrowserPresence()) return;
        } else {
          await client
              .setPresence(userId, presence, statusMsg: _profileStatusMessage)
              .timeout(const Duration(seconds: 10));
        }
        if (lease.isCurrent &&
            identical(client, _client) &&
            presence == _effectiveClientPresence) {
          // Our successful publication is newer than any in-flight fallback
          // read. Do not leave the local island Offline until the sync echo.
          final published = CachedPresence(
            presence,
            0,
            _profileStatusMessage,
            presence == PresenceType.online,
            userId,
          );
          _presenceReconciler?.observeSync(userId);
          _publishPresenceValue(userId, published, source: 'published');
        }
      } catch (_) {
        // The next transition/heartbeat retries without interrupting input.
      } finally {
        _desktopPresenceWrite = null;
        write.complete();
        if (lease.isCurrent &&
            identical(client, _client) &&
            presence != _effectiveClientPresence) {
          unawaited(_refreshDesktopPresence());
        }
      }
    }
  }

  PresenceType get _effectiveClientPresence => clientPresence(
    share: _preferences.sharePresence,
    mode: _presenceMode,
    idle: !_isMobilePlatform && _desktopIdle,
    foreground: _presenceForeground,
    offlineInBackground: kIsWeb || _isMobilePlatform,
  );

  void _configureClientPresence() {
    final client = _client;
    if (client == null) return;
    final presence = _ownProfileHydrated
        ? _effectiveClientPresence
        : PresenceType.offline;
    client.syncPresence = presence;
    if (kIsWeb) {
      browser.configureBrowserPresence(
        client.isLogged() && _ownProfileHydrated
            ? jsonEncode({
                'homeserver': client.homeserver.toString(),
                'token': client.accessToken,
                'userId': client.userID,
                'presence': presence.name,
                'status': _profileStatusMessage,
              })
            : null,
      );
    }
  }

  Future<void> _publishDesktopActivityLease(bool idle) async {
    final userId = _matrix.userID;
    final deviceId = _matrix.deviceID;
    if (userId == null || deviceId == null) return;
    final existing = _matrix
        .accountData[MatrixBackend._deviceActivityAccountDataType]
        ?.content;
    final devices = <String, Object?>{
      ...?existing?.tryGetMap<String, Object?>('devices'),
    };
    final cutoff = DateTime.now()
        .subtract(const Duration(minutes: 10))
        .millisecondsSinceEpoch;
    devices.removeWhere((_, value) {
      if (value is! Map) return true;
      final updatedAt = value['updated_at'] as int?;
      return updatedAt == null || updatedAt < cutoff;
    });
    devices[deviceId] = {
      'platform': Platform.operatingSystem,
      'idle': idle,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    };
    try {
      await _matrix.setAccountData(
        userId,
        MatrixBackend._deviceActivityAccountDataType,
        {'devices': devices},
      );
    } catch (_) {
      // Device activity is advisory. Failure must not interrupt the session.
    }
  }

  Future<void> _setNotificationPreviewsEnabled(bool enabled) async {
    if (_matrix.userID == null) return;
    final existing =
        _matrix.accountData[MatrixBackend._settingsAccountDataType]?.content;
    try {
      await _matrix.setAccountData(
        _matrix.userID!,
        MatrixBackend._settingsAccountDataType,
        {...?existing, 'notification_previews': enabled},
      );
      _notificationPreviewsEnabled = enabled;
      if (kIsWeb) {
        BrowserPushPreviews.setAllowed(
          enabled && _preferences.notificationsEnabled,
        );
      }
      _notifyBackendListeners();
    } catch (exception) {
      _error = _friendlyError(exception);
      _notifyBackendListeners();
    }
  }

  Future<void> _setUnifiedPushEndpoint(String endpoint) async {
    try {
      final result = await _reconcileUnifiedPushEndpoint(endpoint);
      await UnifiedPushPlatform.instance.recordPusherVerification(result);
    } catch (_) {
      await UnifiedPushPlatform.instance.recordPusherVerification(
        'verification_failed',
      );
      rethrow;
    }
  }

  Future<String> _reconcileUnifiedPushEndpoint(String endpoint) async =>
      (await reconcileMatrixUnifiedPushPusher(_matrix, endpoint)).name;

  Future<void> _reconcileUnifiedPushState(String instance) async {
    if (_matrix.userID != instance || !_matrix.isLogged()) return;
    final state = await UnifiedPushPlatform.instance.state(instance);
    if (_matrix.userID != instance || !_matrix.isLogged()) return;
    if (state.endpoint case final endpoint?) {
      await _setUnifiedPushEndpoint(endpoint);
    }
  }

  Future<void> _restoreUnifiedPushPusher() async {
    final userId = _matrix.userID;
    final platform = UnifiedPushPlatform.instance;
    if (userId == null || !platform.supported) return;
    final lastRestore = _lastUnifiedPushRestore;
    if (_unifiedPushRestoreRunning ||
        (lastRestore != null &&
            DateTime.now().difference(lastRestore) <
                const Duration(minutes: 10))) {
      return;
    }
    _unifiedPushRestoreRunning = true;
    try {
      await platform.ensureDefaultDistributor(userId);
      var state = await platform.state(userId);
      if (!state.disabled &&
          state.distributor != null &&
          (!state.registered || state.error != null)) {
        state = await platform.register(userId);
      }
      for (var attempt = 0; attempt < 20 && state.endpoint == null; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        state = await platform.state(userId);
        if (state.error != null) break;
      }
      await _reconcileUnifiedPushState(userId);
      _lastUnifiedPushRestore = DateTime.now();
    } catch (_) {
      // Push is an optional background optimization. Distributor absence or a
      // stale endpoint must never prevent an otherwise healthy Matrix login.
    } finally {
      _unifiedPushRestoreRunning = false;
    }
  }

  Future<void> _removeUnifiedPushEndpoint(String endpoint) async {
    if (_matrix.userID == null || endpoint.isEmpty) return;
    await _matrix.deletePusher(
      PusherId(appId: 'net.deltie.deltiecord', pushkey: endpoint),
    );
  }

  void _clearSessionError() {
    _error = null;
    _notifyBackendListeners();
  }
}

DeltiecordThemeMode _readThemeMode(Map<String, Object?>? content) {
  final stored = content?.tryGet<String>('theme_mode');
  final schema = content?.tryGet<int>('theme_schema_version') ?? 1;
  if (schema < 2) {
    return switch (stored) {
      'light' => DeltiecordThemeMode.light,
      'oled' => DeltiecordThemeMode.night,
      _ => DeltiecordThemeMode.regular,
    };
  }
  return DeltiecordThemeMode.values
          .where((mode) => mode.name == stored)
          .firstOrNull ??
      DeltiecordThemeMode.regular;
}

Set<String> _stringSet(Object? value) {
  if (value is! Iterable) return const {};
  return value
      .whereType<String>()
      .map((item) => item.trim().toLowerCase())
      .where((item) => item.isNotEmpty)
      .toSet();
}

bool _sameStringSet(Set<String> left, Set<String> right) =>
    left.length == right.length && left.containsAll(right);
