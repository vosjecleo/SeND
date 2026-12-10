import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import '../../backend/chat_backend.dart';
import '../../models/chat_models.dart';
import '../deltiecord_theme.dart';
import '../json_theme.dart';
import '../activity_widgets.dart';
import '../advanced_chat_views.dart';
import '../presence_controls.dart';
import '../relative_activity_time.dart';
import '../space_settings_screen.dart';
import '../create_server_dialog.dart';
import '../channel_join_indicator.dart';
import '../personal_organisation.dart';
import '../home_room_menu.dart';
import '../archive_navigation.dart';
import '../chat_activity_stamp.dart';
import '../channel_category_menu.dart';
import '../member_management.dart';
import '../voice_control_island.dart' show VoiceChannelRoster;
import '../chat_shell.dart' show showChannelActions, showCreateChannelCategory;
import 'mobile_widgets.dart';
import 'mobile_channel_manager.dart';

class MobileNavigationPanel extends StatefulWidget {
  const MobileNavigationPanel({
    required this.backend,
    required this.onOpenRoom,
    required this.onOpenSettings,
    required this.onOpenProfile,
    super.key,
  });

  final ChatBackend backend;
  final ValueChanged<RoomSummary> onOpenRoom;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenProfile;

  @override
  State<MobileNavigationPanel> createState() => _MobileNavigationPanelState();
}

class _MobileNavigationPanelState extends State<MobileNavigationPanel> {
  String _query = '';
  final _queryController = TextEditingController();
  bool _wasArchive = false;
  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  ChatBackend get backend => widget.backend;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: backend,
    builder: (context, _) => _buildPanel(context),
  );

  Widget _buildPanel(BuildContext context) {
    if (_wasArchive != backend.archiveOpen) {
      _wasArchive = backend.archiveOpen;
      _query = '';
      _queryController.clear();
    }
    final selectedSpace = backend.selectedSpaceId;
    final rooms = (backend.archiveOpen ? backend.archivedRooms : backend.rooms)
        .where((room) {
          final query = _query.trim().toLowerCase();
          return query.isEmpty ||
              room.name.toLowerCase().contains(query) ||
              room.lastMessage.toLowerCase().contains(query);
        })
        .toList(growable: false);
    final darkSystemIcons = Theme.of(context).brightness == Brightness.light;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      key: const ValueKey('mobile-system-bars'),
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: darkSystemIcons
            ? Brightness.dark
            : Brightness.light,
        statusBarBrightness: darkSystemIcons
            ? Brightness.light
            : Brightness.dark,
      ),
      child: ColoredBox(
        key: const ValueKey('mobile-navigation-background'),
        color: context.deltiecord.rail,
        child: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Positioned.fill(
                child: Row(
                  children: [
                    _SpaceRail(backend: backend),
                    const SizedBox(width: 1),
                    Expanded(
                      child: CustomPaint(
                        key: const ValueKey('mobile-rail-separator'),
                        foregroundPainter: _NavigationCardEdgePainter(
                          context.deltiecord.divider.withValues(alpha: 0.65),
                        ),
                        child: ClipRRect(
                          key: const ValueKey('mobile-navigation-card'),
                          borderRadius: const BorderRadius.only(
                            topLeft: DeltiecordCorners.corner,
                          ),
                          child: Material(
                            color: context.deltiecord.panel,
                            child: Column(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    8,
                                    10,
                                    6,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: InkWell(
                                      borderRadius:
                                          DeltiecordCorners.borderRadius,
                                      onTap: selectedSpace == null
                                          ? null
                                          : () => showSpacePages(
                                              context,
                                              backend,
                                              selectedSpace,
                                            ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 2,
                                          vertical: 3,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                selectedSpace == null
                                                    ? (backend.archiveOpen
                                                          ? 'Archive'
                                                          : 'Home')
                                                    : backend.spaces
                                                              .where(
                                                                (space) =>
                                                                    space.id ==
                                                                    selectedSpace,
                                                              )
                                                              .firstOrNull
                                                              ?.name ??
                                                          'Space',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .titleLarge
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    6,
                                    6,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: _queryController,
                                          key: const ValueKey(
                                            'mobile-room-search',
                                          ),
                                          onChanged: (value) =>
                                              setState(() => _query = value),
                                          decoration: InputDecoration(
                                            isDense: true,
                                            hintText: selectedSpace == null
                                                ? 'Search direct messages'
                                                : 'Search rooms',
                                            prefixIcon: const Icon(
                                              Icons.search,
                                              size: 20,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      IconButton(
                                        key: const ValueKey('mobile-inbox'),
                                        tooltip: 'Inbox',
                                        onPressed: () => _openInbox(context),
                                        icon: InboxIcon(backend: backend),
                                      ),
                                      if (selectedSpace == null ||
                                          backend.canCreateSpaceRoom(
                                            selectedSpace,
                                          ))
                                        IconButton(
                                          key: const ValueKey(
                                            'mobile-start-chat',
                                          ),
                                          tooltip: selectedSpace == null
                                              ? 'Start a chat'
                                              : 'Create a room',
                                          onPressed: () => selectedSpace == null
                                              ? _startChat(context)
                                              : _showCreateActions(context),
                                          icon: const Icon(Icons.add),
                                        ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: selectedSpace == null
                                      ? _RoomList(
                                          backend: backend,
                                          rooms: rooms,
                                          onOpenRoom: widget.onOpenRoom,
                                        )
                                      : _SpaceRoomList(
                                          backend: backend,
                                          rooms: rooms,
                                          onOpenRoom: widget.onOpenRoom,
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
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Container(
                    key: const ValueKey('mobile-navigation-bottom-scrim'),
                    height: 128,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          context.deltiecord.panel.withValues(alpha: 0),
                          context.deltiecord.rail.withValues(alpha: 0.82),
                          context.deltiecord.rail,
                        ],
                        stops: const [0, 0.48, 1],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _MobileUserIsland(
                  backend: backend,
                  onOpenSettings: widget.onOpenSettings,
                  onOpenProfile: widget.onOpenProfile,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showCreateActions(BuildContext context) async {
    final spaceId = backend.selectedSpaceId;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_comment_outlined),
              title: const Text('Create room'),
              onTap: () => Navigator.pop(context, 'room'),
            ),
            if (spaceId != null && backend.canManageSpaceChannelLayout(spaceId))
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('Create category'),
                onTap: () => Navigator.pop(context, 'category'),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'room') await _createRoom(context);
    if (action == 'category' && context.mounted) {
      await showCreateChannelCategory(context, backend);
    }
  }

  Future<void> _startChat(BuildContext context) async {
    final controller = TextEditingController();
    var encrypted = true;
    final userId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) => AlertDialog(
          title: const Text('Start a direct chat'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '@user:homeserver.tld',
                ),
              ),
              SwitchListTile(
                title: const Text('End-to-end encryption'),
                value: encrypted,
                onChanged: (value) => update(() => encrypted = value),
              ),
              if (!encrypted)
                const Text(
                  'People with access to this room’s server history can read its messages.',
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Start'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (userId != null && userId.isNotEmpty) {
      await backend.startDirectChatWithEncryption(userId, encrypted: encrypted);
    }
  }

  Future<void> _openInbox(BuildContext context) => showUnifiedInbox(
    context,
    backend,
    onOpen: (item) async {
      await backend.selectRoom(item.roomId);
      final room = backend.selectedRoom;
      if (room != null) widget.onOpenRoom(room);
      if (item.eventId != null) await backend.jumpToEvent(item.eventId!);
    },
  );

  Future<void> _createRoom(BuildContext context) async {
    final controller = TextEditingController();
    var presentation = RoomPresentation.text;
    var encrypted = backend.defaultChannelEncryption;
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Create room'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Room name'),
                ),
                SwitchListTile(
                  title: const Text('End-to-end encryption'),
                  subtitle: const Text(
                    'When off, homeserver operators can read messages.',
                  ),
                  value: encrypted,
                  onChanged: (value) => setDialogState(() => encrypted = value),
                ),
                DropdownButton<RoomPresentation>(
                  isExpanded: true,
                  value: presentation,
                  items: const [
                    DropdownMenuItem(
                      value: RoomPresentation.text,
                      child: Text('Text'),
                    ),
                    DropdownMenuItem(
                      value: RoomPresentation.voice,
                      child: Text('Voice'),
                    ),
                    DropdownMenuItem(
                      value: RoomPresentation.forum,
                      child: Text('Forum'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => presentation = value);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (name != null && name.isNotEmpty) {
      await backend.createRoom(
        name: name,
        presentation: presentation,
        encrypted: encrypted,
      );
    }
  }
}

class _SpaceRail extends StatelessWidget {
  const _SpaceRail({required this.backend});
  final ChatBackend backend;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('mobile-space-rail'),
    width: 70,
    color: context.deltiecord.rail,
    child: Column(
      children: [
        const SizedBox(height: 8),
        _RailButton(
          selected: backend.selectedSpaceId == null,
          tooltip: 'Home',
          onTap: () {
            backend.setArchiveOpen(false);
            backend.selectSpace(null);
          },
          attentionCount: backend.directUnreadCount,
          unread: backend.directUnreadCount > 0,
          child: const Icon(Icons.home_rounded),
        ),
        const Divider(indent: 14, endIndent: 14),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 84),
            children: [
              SpaceFolderRail(
                backend: backend,
                onSpaceMenu: (space, position) =>
                    _showSpaceActions(context, space),
                itemBuilder: (space) => _RailButton(
                  holdDraggable: true,
                  selected: backend.selectedSpaceId == space.id,
                  tooltip: space.name,
                  onTap: () => backend.selectSpace(space.id),
                  attentionCount: backend.pingCountForSpace(space.id),
                  unread: backend.hasUnreadForSpace(space.id),
                  child: MobileAvatar(
                    bytes: space.avatarBytes,
                    autoplay: backend.selectedSpaceId == space.id,
                    fallback: space.name,
                    size: 54,
                    square: true,
                  ),
                ),
              ),
              _RailButton(
                key: const ValueKey('mobile-create-space'),
                tooltip: 'Create Space',
                onTap: () => _createSpace(context),
                child: const Icon(Icons.add),
              ),
              _RailButton(
                key: const ValueKey('mobile-discover-spaces'),
                tooltip: 'Discover Spaces',
                onTap: () => _discoverSpaces(context),
                child: const Icon(Icons.travel_explore),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Future<void> _createSpace(BuildContext context) =>
      showCreateServerDialog(context, backend);

  Future<void> _showSpaceActions(
    BuildContext context,
    SpaceSummary space,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.done_all),
              title: const Text('Mark as read'),
              onTap: () => Navigator.pop(sheetContext, 'read'),
            ),
            if (backend.canInviteToRoom(space.id))
              ListTile(
                leading: const Icon(Icons.person_add_alt_1_outlined),
                title: const Text('Invite to server'),
                onTap: () => Navigator.pop(sheetContext, 'invite'),
              ),
            ListTile(
              leading: Icon(
                space.muted
                    ? Icons.notifications_outlined
                    : Icons.notifications_off_outlined,
              ),
              title: Text(space.muted ? 'Unmute Space' : 'Mute Space'),
              onTap: () => Navigator.pop(sheetContext, 'mute'),
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Space settings'),
              onTap: () => Navigator.pop(sheetContext, 'settings'),
            ),
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('Server profile'),
              onTap: () => Navigator.pop(sheetContext, 'server-profile'),
            ),
            ListTile(
              leading: Icon(
                Icons.logout,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                'Leave Space',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              onTap: () => Navigator.pop(sheetContext, 'leave'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'invite':
        await showInviteMember(
          context,
          backend,
          roomId: space.id,
          server: true,
        );
      case 'mute':
        await backend.setRoomMuted(space.id, !space.muted);
      case 'read':
        await backend.markRoomUnread(space.id, false);
      case 'settings':
        await showSpaceSettings(context, backend, space, mobile: true);
      case 'server-profile':
        await showSpaceSettings(
          context,
          backend,
          space,
          mobile: true,
          openServerProfile: true,
        );
      case 'leave':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('Leave ${space.name}?'),
            content: const Text(
              'You will also leave the rooms in this server. You may need another invitation to rejoin.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Leave'),
              ),
            ],
          ),
        );
        if (confirmed == true) await backend.leaveRoom(space.id);
    }
  }

  // Retained temporarily for compatibility with older widget tests while the
  // multi-page settings surface replaces this dialog.
  // ignore: unused_element
  Future<void> _editSpace(BuildContext context, SpaceSummary space) async {
    final name = TextEditingController(text: space.name);
    final topic = TextEditingController(text: space.topic);
    var muted = space.muted;
    Uint8List? avatar;
    var removeAvatar = false;
    var openChannelManager = false;
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Space settings'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Space name'),
                ),
                TextField(
                  controller: topic,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Description / topic',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final result = await FilePicker.pickFiles(
                          type: FileType.image,
                          withData: true,
                        );
                        final bytes = result?.files.single.bytes;
                        if (bytes != null) {
                          setDialogState(() {
                            avatar = bytes;
                            removeAvatar = false;
                          });
                        }
                      },
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('Choose picture'),
                    ),
                    if (space.avatarBytes != null || avatar != null)
                      TextButton(
                        onPressed: () => setDialogState(() {
                          avatar = null;
                          removeAvatar = true;
                        }),
                        child: const Text('Remove picture'),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mute Space'),
                  value: muted,
                  onChanged: (value) => setDialogState(() => muted = value),
                ),
                if (backend.canManageSpaceChannelLayout(space.id))
                  ListTile(
                    key: const ValueKey('mobile-channel-management'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.reorder),
                    title: const Text('Manage channels and categories'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      openChannelManager = true;
                      Navigator.pop(dialogContext, false);
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final newName = name.text.trim();
    final newTopic = topic.text.trim();
    name.dispose();
    topic.dispose();
    if (openChannelManager) {
      if (context.mounted) await showMobileChannelManager(context, backend);
      return;
    }
    if (save != true) return;
    if (newName.isNotEmpty && newName != space.name) {
      await backend.renameRoom(space.id, newName);
    }
    if (newTopic != space.topic) {
      await backend.setRoomTopic(space.id, newTopic);
    }
    if (avatar != null || removeAvatar) {
      await backend.setRoomAvatar(space.id, avatar);
    }
    if (muted != space.muted) await backend.setRoomMuted(space.id, muted);
  }

  Future<void> _discoverSpaces(BuildContext context) async {
    final controller = TextEditingController();
    var results = const <SpaceDirectoryEntry>[];
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Discover Spaces'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  onSubmitted: (query) async {
                    final found = await backend.searchPublicSpaces(query);
                    setState(() => results = found);
                  },
                ),
                for (final result in results)
                  ListTile(
                    title: Text(result.name),
                    subtitle: Text('${result.memberCount} members'),
                    onTap: () async {
                      await backend.joinPublicSpace(result.roomId);
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.selected = false,
    this.holdDraggable = false,
    this.attentionCount = 0,
    this.unread = false,
    super.key,
  });
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final bool selected;
  final bool holdDraggable;
  final int attentionCount;
  final bool unread;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
    child: Tooltip(
      message: tooltip,
      triggerMode: holdDraggable
          ? TooltipTriggerMode.manual
          : TooltipTriggerMode.longPress,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedPositioned(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            left: -7,
            top: selected ? 15 : 24,
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              width: 4,
              height: selected
                  ? 24
                  : unread
                  ? 6
                  : 0,
              decoration: BoxDecoration(
                color: Theme.of(context).brightness == Brightness.dark
                    ? Colors.white
                    : const Color(0xff324452),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          Badge.count(
            key: ValueKey('mobile-rail-badge-$tooltip'),
            count: attentionCount.clamp(0, 999),
            isLabelVisible: attentionCount > 0,
            alignment: Alignment.topRight,
            offset: const Offset(-2, 2),
            backgroundColor: Theme.of(context).colorScheme.primary,
            textColor: Theme.of(context).colorScheme.onPrimary,
            child: Material(
              key: ValueKey('mobile-rail-button-$tooltip'),
              color: selected
                  ? Theme.of(context).colorScheme.primaryContainer
                  : context.deltiecord.elevated,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: SizedBox.square(
                  dimension: 54,
                  child: Center(child: child),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _RoomRowKey extends ValueKey<String> {
  const _RoomRowKey(super.value);
}

class _RoomList extends StatelessWidget {
  const _RoomList({
    required this.backend,
    required this.rooms,
    required this.onOpenRoom,
  });
  final ChatBackend backend;
  final List<RoomSummary> rooms;
  final ValueChanged<RoomSummary> onOpenRoom;

  @override
  Widget build(BuildContext context) => ArchivePullList(
    backend: backend,
    enabled: !backend.archiveOpen,
    emptyLabel: backend.archiveOpen ? 'No archived chats' : 'No joined rooms',
    onOpenRoom: (room) async => onOpenRoom(room),
    key: const ValueKey('mobile-room-list'),
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 84),
    itemCount: rooms.length,
    findChildIndexCallback: (key) {
      if (key is! _RoomRowKey) return null;
      final index = rooms.indexWhere((room) => room.id == key.value);
      return index < 0 ? null : index;
    },
    itemBuilder: (context, index) {
      final room = rooms[index];
      final age = compactActivityAge(room.lastActivityAt);
      final pinned = backend.personalData?.pinned(room.id) ?? false;
      return ActivityWatch(
        key: _RoomRowKey(room.id),
        backend: backend,
        roomId: room.id,
        userId: room.isDirect && !room.usesChannelIcon
            ? room.directUserId
            : null,
        presence: room.presence,
        child: _SelectedRoomSurface(
          selected: backend.selectedRoom?.id == room.id,
          child: Builder(
            builder: (context) => ListTile(
              key: ValueKey(room.id),
              minTileHeight: 56,
              minVerticalPadding: 6,
              visualDensity: VisualDensity.standard,
              contentPadding: const EdgeInsets.only(left: 4, right: 8),
              horizontalTitleGap: 12,
              selected: backend.selectedRoom?.id == room.id,
              selectedColor: Theme.of(context).colorScheme.onSurface,
              leading: MutedAvatar(
                muted: roomIsMuted(room),
                child: MobileRoomAvatar(
                  room: room,
                  size: 44,
                  presenceScale: .85,
                  autoplay: backend.selectedRoom?.id == room.id,
                ),
              ),
              title: Text(
                room.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: roomIsMuted(room)
                    ? TextStyle(
                        color: context.deltiecord.muted.withValues(alpha: .6),
                      )
                    : null,
              ),
              subtitle:
                  room.isDirect &&
                      !room.usesChannelIcon &&
                      ActivityStatus.hasContent(backend, room)
                  ? ActivityStatus(
                      backend: backend,
                      userId: room.directUserId,
                      presence: room.presence,
                      status: room.statusMessage,
                    )
                  : null,
              trailing:
                  room.unreadCount == 0 &&
                      age.isEmpty &&
                      !pinned &&
                      !roomIsMuted(room)
                  ? null
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (room.unreadCount > 0)
                          Badge(
                            largeSize: 16,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            label: Text(
                              '${room.unreadCount}',
                              style: const TextStyle(fontSize: 9),
                            ),
                          ),
                        if (room.unreadCount > 0 && age.isNotEmpty)
                          const SizedBox(height: 2),
                        if (age.isNotEmpty || pinned || roomIsMuted(room))
                          ChatActivityStamp(
                            age: age,
                            pinned: pinned,
                            muted: roomIsMuted(room),
                          ),
                      ],
                    ),
              onTap: () => onOpenRoom(room),
              onLongPress: () {
                showHomeRoomMenu(context, backend, room);
              },
            ),
          ),
        ),
      );
    },
  );
}

class _SpaceRoomList extends StatelessWidget {
  const _SpaceRoomList({
    required this.backend,
    required this.rooms,
    required this.onOpenRoom,
  });
  final ChatBackend backend;
  final List<RoomSummary> rooms;
  final ValueChanged<RoomSummary> onOpenRoom;

  @override
  Widget build(BuildContext context) {
    final byId = {for (final room in rooms) room.id: room};
    final categorized = backend.selectedSpaceCategories
        .expand((category) => category.roomIds)
        .toSet();
    final children = <Widget>[];
    if (backend.selectedSpaceCategories.isEmpty) {
      for (final voice in [false, true]) {
        final section = rooms.where((room) => room.isVoice == voice).toList();
        if (section.isEmpty) continue;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 10, 3),
            child: Text(
              voice ? 'VOICE ROOMS' : 'TEXT ROOMS',
              style: TextStyle(
                color: context.deltiecord.muted,
                fontSize: DeltiecordTypeScale.normal,
                fontWeight: FontWeight.w700,
                letterSpacing: .5,
              ),
            ),
          ),
        );
        for (final room in section) {
          children.add(
            _SpaceRoomTile(
              backend: backend,
              room: room,
              onTap: () => onOpenRoom(room),
            ),
          );
        }
      }
      return ListView(
        key: const ValueKey('mobile-space-room-list'),
        padding: const EdgeInsets.only(bottom: 84),
        children: children,
      );
    }
    for (final category in backend.selectedSpaceCategories) {
      children.add(
        ListTile(
          onLongPress: () =>
              showChannelCategoryMenu(context, backend, category),
          dense: true,
          visualDensity: const VisualDensity(vertical: -4),
          minTileHeight: 24,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          minVerticalPadding: 0,
          title: Row(
            children: [
              Flexible(
                child: Text(
                  category.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.deltiecord.muted,
                    fontSize: DeltiecordTypeScale.normal - 1,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                category.collapsed ? Icons.chevron_right : Icons.expand_more,
                size: 14,
                color: context.deltiecord.muted,
              ),
            ],
          ),
          onTap: () => backend.setChannelCategoryCollapsed(
            category.id,
            !category.collapsed,
          ),
        ),
      );
      if (!category.collapsed) {
        for (final id in category.roomIds) {
          final room = byId[id];
          if (room != null) {
            children.add(
              _SpaceRoomTile(
                backend: backend,
                room: room,
                onTap: () => onOpenRoom(room),
              ),
            );
          }
        }
      }
    }
    for (final room in rooms.where((room) => !categorized.contains(room.id))) {
      children.add(
        _SpaceRoomTile(
          backend: backend,
          room: room,
          onTap: () => onOpenRoom(room),
        ),
      );
    }
    return ListView(
      key: const ValueKey('mobile-space-room-list'),
      padding: const EdgeInsets.only(bottom: 84),
      children: children,
    );
  }
}

class _NavigationCardEdgePainter extends CustomPainter {
  const _NavigationCardEdgePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = DeltiecordCorners.radius;
    final path = Path()
      ..moveTo(radius, 0)
      ..quadraticBezierTo(0, 0, 0, radius)
      ..lineTo(0, size.height + 1);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.square
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _NavigationCardEdgePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SelectedRoomSurface extends StatelessWidget {
  const _SelectedRoomSurface({required this.selected, required this.child});
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final chrome = Theme.of(context).extension<ThemeChrome>();
    return Material(
      color: selected
          ? chrome?.selection ??
                Theme.of(context).colorScheme.primary.withValues(alpha: .13)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: selected
              ? chrome?.selectionBorder ?? Colors.transparent
              : Colors.transparent,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _SpaceRoomTile extends StatelessWidget {
  const _SpaceRoomTile({
    required this.backend,
    required this.room,
    required this.onTap,
  });
  final ChatBackend backend;
  final RoomSummary room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _SelectedRoomSurface(
    selected: backend.selectedRoom?.id == room.id,
    child: ChannelJoinIndicator(
      joined: room.joined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            selected: backend.selectedRoom?.id == room.id,
            selectedColor: Theme.of(context).colorScheme.onSurface,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minLeadingWidth: 20,
            horizontalTitleGap: 8,
            dense: true,
            visualDensity: const VisualDensity(vertical: -4),
            minTileHeight: 32,
            minVerticalPadding: 0,
            leading: Icon(
              room.isVoice
                  ? Icons.volume_up_outlined
                  : room.presentation == RoomPresentation.forum
                  ? Icons.forum_outlined
                  : Icons.tag,
              size: 20,
            ),
            title: Text(
              room.name,
              style: TextStyle(
                fontWeight:
                    room.unreadCount > 0 ||
                        room.markedUnread ||
                        room.hasUnreadMessages
                    ? FontWeight.w700
                    : FontWeight.w400,
              ),
            ),
            trailing: room.unreadCount == 0
                ? null
                : Badge(label: Text('${room.unreadCount}')),
            onTap: onTap,
            onLongPress: () {
              final box = context.findRenderObject() as RenderBox?;
              final position = box?.localToGlobal(Offset.zero) ?? Offset.zero;
              showChannelActions(context, backend, room, position);
            },
          ),
          if (room.isVoice && room.voiceParticipants.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 40, end: 12),
              child: VoiceChannelRoster(participants: room.voiceParticipants),
            ),
        ],
      ),
    ),
  );
}

class _MobileUserIsland extends StatelessWidget {
  const _MobileUserIsland({
    required this.backend,
    required this.onOpenSettings,
    required this.onOpenProfile,
  });
  final ChatBackend backend;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenProfile;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Container(
      key: const ValueKey('mobile-user-island'),
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: context.deltiecord.island,
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        onTap: onOpenProfile,
        onLongPress: () => showPresenceControls(context, backend),
        child: Row(
          children: [
            MobileAvatar(
              bytes: backend.profileAvatarBytes,
              fallback: backend.profileDisplayName ?? backend.userId ?? '?',
              presence: backend.profilePresence,
              userId: backend.userId,
              size: 46,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    backend.profileDisplayName ?? backend.userId ?? 'Account',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  ActivityStatus(
                    backend: backend,
                    userId: backend.userId,
                    presence: backend.profilePresence,
                    status: backend.profileStatusMessage,
                    fallback: mobilePresenceLabel(backend.profilePresence),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Mute',
              color: backend.voiceMuted ? Colors.redAccent : null,
              onPressed: () => backend.setVoiceMuted(!backend.voiceMuted),
              icon: Icon(backend.voiceMuted ? Icons.mic_off : Icons.mic),
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: onOpenSettings,
              icon: const Icon(Icons.settings),
            ),
          ],
        ),
      ),
    ),
  );
}
