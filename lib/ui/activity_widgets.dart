import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:url_launcher/url_launcher.dart';
import '../backend/chat_backend.dart';
import '../models/chat_models.dart';
import '../models/user_activity.dart';
import 'deltiecord_theme.dart';
import 'profile_watch.dart';
import 'profile_status_editor.dart';

List<Widget> _statusEmojiPrefix(
  String? emoji,
  ChatBackend backend, {
  required bool withActivity,
}) => [
  if (emoji != null) ...[
    ProfileStatusEmojiGlyph(prefix: emoji, backend: backend, size: 16),
    if (withActivity)
      const Text(' • ', style: TextStyle(fontSize: 13))
    else
      const SizedBox(width: 4),
  ],
];

class ActivityScope extends InheritedWidget {
  const ActivityScope({required this.backend, required super.child, super.key});
  final ChatBackend backend;
  static ChatBackend? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ActivityScope>()?.backend;
  @override
  bool updateShouldNotify(ActivityScope oldWidget) =>
      oldWidget.backend != backend;
}

IconData activityIcon(ActivityKind kind) => switch (kind) {
  ActivityKind.game => Icons.sports_esports_outlined,
  ActivityKind.music => Icons.music_note,
  ActivityKind.application => Icons.apps,
};

/// Keep visible DM rows subscribed even when their status is currently empty.
class ActivityWatch extends StatefulWidget {
  const ActivityWatch({
    required this.backend,
    required this.userId,
    required this.presence,
    required this.child,
    this.roomId,
    super.key,
  });
  final ChatBackend backend;
  final String? userId;
  final UserPresence presence;
  final Widget child;
  final String? roomId;

  @override
  State<ActivityWatch> createState() => _ActivityWatchState();
}

class _ActivityWatchState extends State<ActivityWatch> {
  VoidCallback? _stopWatching;
  bool _enabled = false;
  bool _wasVisible = false, _checkingVisibility = false;
  ScrollPosition? _scroll;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = TickerMode.valuesOf(context).enabled;
    final scroll = Scrollable.maybeOf(context)?.position;
    if (!identical(scroll, _scroll)) {
      _scroll?.removeListener(_checkExposure);
      _scroll = scroll;
      scroll?.addListener(_checkExposure);
    }
    _checkExposure();
  }

  @override
  void didUpdateWidget(ActivityWatch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.backend != widget.backend ||
        oldWidget.userId != widget.userId ||
        oldWidget.presence != widget.presence) {
      _stopWatching?.call();
      _wasVisible = false;
      _subscribe();
    }
    _checkExposure();
  }

  void _subscribe() {
    _stopWatching =
        widget.userId != null && widget.presence != UserPresence.offline
        ? widget.backend.watchActivity(widget.userId!, isVisible: _isVisible)
        : null;
  }

  void _checkExposure() {
    if (_checkingVisibility || !mounted) return;
    _checkingVisibility = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkingVisibility = false;
      if (!mounted) return;
      final visible = _isVisible();
      final id = widget.userId;
      if (visible && !_wasVisible && id != null) {
        widget.backend.refreshVisibleActivity(id);
      }
      _wasVisible = visible;
    });
  }

  bool _isVisible() {
    if (!mounted || !_enabled) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final bounds = box.localToGlobal(Offset.zero) & box.size;
    if (!bounds.overlaps(Offset.zero & MediaQuery.sizeOf(context))) {
      return false;
    }
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport is RenderBox && (viewport as RenderBox).hasSize) {
      final viewportBox = viewport as RenderBox;
      return bounds.overlaps(
        viewportBox.localToGlobal(Offset.zero) & viewportBox.size,
      );
    }
    return true;
  }

  @override
  void dispose() {
    _scroll?.removeListener(_checkExposure);
    _stopWatching?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => (widget.userId ?? widget.roomId) == null
      ? widget.child
      : ProfileWatch(
          backend: widget.backend,
          id: (widget.userId ?? widget.roomId)!,
          child: widget.child,
        );
}

/// Compact activity in the timeline header only; other presence surfaces and
/// full profile activity cards retain their own presentation.
class TimelineActivityStatus extends StatelessWidget {
  const TimelineActivityStatus({
    required this.backend,
    required this.userId,
    required this.presence,
    required this.fallback,
    this.status,
    super.key,
  });
  final ChatBackend backend;
  final String? userId;
  final UserPresence presence;
  final Widget fallback;
  final String? status;
  @override
  Widget build(BuildContext context) => ActivityWatch(
    backend: backend,
    userId: userId,
    presence: presence,
    child: ListenableBuilder(
      listenable: backend,
      builder: (context, _) {
        final activity = userId == null || presence == UserPresence.offline
            ? null
            : backend.activityFor(userId!);
        final custom = splitProfileStatus(
          presence == UserPresence.offline ? null : status,
        );
        if (activity == null && custom.text.isEmpty && custom.emoji == null) {
          return fallback;
        }
        final color = context.deltiecord.muted;
        return Row(
          key: const ValueKey('timeline-activity-status'),
          children: [
            ..._statusEmojiPrefix(
              custom.emoji,
              backend,
              withActivity: activity != null,
            ),
            if (activity != null) ...[
              Icon(activityIcon(activity.kind), size: 14, color: color),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                activity?.name ?? custom.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: DeltiecordTypeScale.small,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class HeaderPresenceDot extends StatelessWidget {
  const HeaderPresenceDot({required this.presence, super.key});
  final UserPresence presence;
  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey('header-presence-${presence.name}'),
    width: 7,
    height: 7,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: switch (presence) {
        UserPresence.online => const Color(0xff43b581),
        UserPresence.away => const Color(0xffffc857),
        UserPresence.doNotDisturb => const Color(0xffe5484d),
        UserPresence.offline => const Color(0xff747680),
      },
    ),
  );
}

class ActivityStatus extends StatelessWidget {
  static bool hasContent(ChatBackend backend, RoomSummary room) =>
      room.isDirect &&
      !room.usesChannelIcon &&
      room.presence != UserPresence.offline &&
      (room.directUserId != null
              ? backend.activityFor(room.directUserId!)?.name ??
                    room.statusMessage?.trim() ??
                    ''
              : room.statusMessage?.trim() ?? '')
          .isNotEmpty;

  const ActivityStatus({
    required this.backend,
    required this.userId,
    required this.presence,
    this.status,
    this.fallback = '',
    super.key,
  });
  final ChatBackend backend;
  final String? userId, status;
  final String fallback;
  final UserPresence presence;
  @override
  Widget build(BuildContext context) {
    final visible = presence != UserPresence.offline;
    final custom = splitProfileStatus(visible ? status : null);
    final activity = !visible || userId == null
        ? null
        : backend.activityFor(userId!);
    final text =
        activity?.name ??
        (custom.text.isNotEmpty || custom.emoji != null
            ? custom.text
            : fallback);
    if (text.isEmpty && custom.emoji == null) {
      return const SizedBox.shrink();
    }
    final color = context.deltiecord.muted;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          ..._statusEmojiPrefix(
            custom.emoji,
            backend,
            withActivity: activity != null,
          ),
          if (activity != null) ...[
            Icon(activityIcon(activity.kind), size: 14, color: color),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              text.isEmpty ? '\u00a0' : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  static bool hasVisibleStatus(
    ChatBackend backend,
    String userId,
    UserPresence presence,
    String? status,
  ) {
    if (presence == UserPresence.offline) return false;
    final custom = splitProfileStatus(status);
    return custom.text.isNotEmpty ||
        custom.emoji != null ||
        (backend.activityFor(userId)?.name.isNotEmpty ?? false);
  }
}

class _ActivityHeading extends StatefulWidget {
  const _ActivityHeading({required this.activity});
  final UserActivity activity;
  @override
  State<_ActivityHeading> createState() => _ActivityHeadingState();
}

class _ActivityHeadingState extends State<_ActivityHeading> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activity = widget.activity;
    final elapsed = activity.startedAt == null
        ? null
        : DateTime.now().difference(activity.startedAt!);
    return DefaultTextStyle(
      style: TextStyle(fontSize: 12, color: context.deltiecord.muted),
      child: Row(
        children: [
          Expanded(
            child: Text(switch (activity.kind) {
              ActivityKind.game => 'Currently playing:',
              ActivityKind.music => 'Currently listening to:',
              ActivityKind.application => 'Currently using:',
            }),
          ),
          if (elapsed != null &&
              !elapsed.isNegative &&
              activity.kind != ActivityKind.music)
            Text(
              '${elapsed.inHours.toString().padLeft(2, '0')}:${(elapsed.inMinutes % 60).toString().padLeft(2, '0')}',
            ),
        ],
      ),
    );
  }
}

class ActivityBlock extends StatelessWidget {
  const ActivityBlock({required this.userId, this.compact = false, super.key});
  final String? userId;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final backend = ActivityScope.of(context);
    if (backend == null || userId == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: backend,
      builder: (context, _) {
        final activities = backend.activitiesFor(userId!);
        if (activities.isEmpty) return const SizedBox.shrink();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final activity in activities)
              Container(
                margin: EdgeInsets.symmetric(vertical: compact ? 0 : 10),
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 18 : 12,
                  vertical: compact ? 8 : 12,
                ),
                decoration: BoxDecoration(
                  color: context.deltiecord.elevated.withValues(alpha: .6),
                  borderRadius: BorderRadius.circular(compact ? 0 : 8),
                ),
                child: Row(
                  children: [
                    if (activity.lastFmArtwork case final artwork?)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.network(
                          artwork.toString(),
                          width: compact ? 32 : 64,
                          height: compact ? 32 : 64,
                          fit: BoxFit.cover,
                          // CORS fetch works with the PWA's COEP headers;
                          // the no-CORS HTML image path does not.
                          webHtmlElementStrategy: WebHtmlElementStrategy.never,
                          errorBuilder: (_, _, _) => SizedBox.square(
                            dimension: compact ? 32 : 64,
                            child: Icon(activityIcon(activity.kind)),
                          ),
                        ),
                      )
                    else if (activity.icon != null)
                      _ActivityArtwork(
                        backend: backend,
                        activity: activity,
                        size: compact
                            ? 32
                            : activity.kind == ActivityKind.music
                            ? 64
                            : 40,
                      )
                    else
                      Icon(
                        activityIcon(activity.kind),
                        size: compact ? 18 : 26,
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _ActivityHeading(activity: activity),
                          const SizedBox(height: 4),
                          Text(
                            activity.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (activity.details.isNotEmpty)
                            Text(
                              activity.details,
                              maxLines: compact ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (activity.playback != null)
                            ActivityProgress(activity: activity),
                          if (activity.lastFmUrl != null)
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(0, 28),
                              ),
                              onPressed: () => launchUrl(
                                activity.lastFmUrl!,
                                mode: LaunchMode.externalApplication,
                              ),
                              child: Text(
                                activity.lastFmUrl?.host == 'libre.fm'
                                    ? 'Libre.fm'
                                    : 'Powered by Last.fm / AudioScrobbler',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

String activityClock(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  return '${(seconds ~/ 3600).toString().padLeft(2, '0')}:${((seconds ~/ 60) % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Separate footer: a completed scrobble must never masquerade as live music
/// or replace a game/activity above. Opted-in history remains visible offline.
class LastFmRecentBar extends StatefulWidget {
  const LastFmRecentBar({required this.userId, super.key});
  final String userId;
  @override
  State<LastFmRecentBar> createState() => _LastFmRecentBarState();
}

class _LastFmRecentBarState extends State<LastFmRecentBar> {
  ChatBackend? _backend;
  VoidCallback? _unwatch;
  void _bind() {
    _unwatch?.call();
    _backend = ActivityScope.of(context);
    _unwatch = _backend?.watchListeningHistory(widget.userId);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bind();
  }

  @override
  void didUpdateWidget(LastFmRecentBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) _bind();
  }

  @override
  void dispose() {
    _unwatch?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final backend = ActivityScope.of(context);
    if (backend == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: backend,
      builder: (context, _) {
        final track = backend.lastFmRecentFor(widget.userId);
        if (track == null) return const SizedBox.shrink();
        final palette = context.deltiecord;
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: SizedBox(
            width: double.infinity,
            child: Material(
              color: palette.elevated.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(6),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () =>
                    launchUrl(track.url, mode: LaunchMode.externalApplication),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Tooltip(
                    message: '${track.name}\n${track.artist}\n${track.album}',
                    child: Row(
                      children: [
                        if (track.artwork case final artwork?) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: Image.network(
                              artwork.toString(),
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              webHtmlElementStrategy:
                                  WebHtmlElementStrategy.never,
                              errorBuilder: (_, _, _) => const SizedBox.square(
                                dimension: 48,
                                child: Icon(Icons.album_outlined),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${listeningProvider(track.url)} · Last listened to',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: palette.muted,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                track.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                [
                                  track.artist,
                                  track.album,
                                ].where((s) => s.isNotEmpty).join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.muted,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                track.url.host == 'libre.fm'
                                    ? 'Libre.fm'
                                    : 'Powered by AudioScrobbler',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class ActivityProgress extends StatefulWidget {
  const ActivityProgress({required this.activity, super.key});
  final UserActivity activity;
  @override
  State<ActivityProgress> createState() => _ActivityProgressState();
}

class _ActivityProgressState extends State<ActivityProgress>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _visible = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant ActivityProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_visible ||
        !TickerMode.valuesOf(context).enabled ||
        widget.activity.playback?.playing != true ||
        widget.activity.expired) {
      return;
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (widget.activity.expired ||
          widget.activity.playback!.positionAt(DateTime.now()) >=
              widget.activity.playback!.durationMs) {
        _timer?.cancel();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playback = widget.activity.playback;
    if (playback == null || widget.activity.expired) {
      return const SizedBox.shrink();
    }
    final position = playback.positionAt(DateTime.now());
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          LinearProgressIndicator(
            value: position / playback.durationMs,
            minHeight: 3,
            semanticsLabel:
                '${playback.playing ? 'Song progress' : 'Song paused'}: ${activityClock(position)} of ${activityClock(playback.durationMs)}',
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                activityClock(position),
                style: TextStyle(fontSize: 11, color: context.deltiecord.muted),
              ),
              Text(
                activityClock(playback.durationMs),
                style: TextStyle(fontSize: 11, color: context.deltiecord.muted),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActivityArtwork extends StatefulWidget {
  const _ActivityArtwork({
    required this.backend,
    required this.activity,
    required this.size,
  });
  final ChatBackend backend;
  final UserActivity activity;
  final double size;
  @override
  State<_ActivityArtwork> createState() => _ActivityArtworkState();
}

class _ActivityArtworkState extends State<_ActivityArtwork> {
  late var _image = widget.backend.loadActivityIcon(widget.activity.icon!);
  @override
  void didUpdateWidget(covariant _ActivityArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activity.icon != widget.activity.icon ||
        oldWidget.backend != widget.backend) {
      _image = widget.backend.loadActivityIcon(widget.activity.icon!);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _image,
    builder: (context, snapshot) => SizedBox.square(
      dimension: widget.size,
      child: snapshot.data == null
          ? Icon(activityIcon(widget.activity.kind))
          : ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.memory(
                snapshot.data!,
                width: widget.size,
                height: widget.size,
                fit: widget.activity.kind == ActivityKind.music
                    ? BoxFit.cover
                    : BoxFit.contain,
                errorBuilder: (_, _, _) =>
                    Icon(activityIcon(widget.activity.kind)),
              ),
            ),
    ),
  );
}
