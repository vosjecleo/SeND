import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../backend/chat_backend.dart';
import '../models/chat_models.dart';
import '../services/first_run_tour_store.dart';
import '../services/update_notes_store.dart';
import '../version.dart';
import 'update_notes_dialog.dart';
import 'deltiecord_theme.dart';
import 'android_notification_setup.dart';
import 'history_index_settings.dart';
import 'hosted_identity_settings.dart';
import 'settings_screen.dart';

class FirstRunTourGate extends StatefulWidget {
  const FirstRunTourGate({
    required this.backend,
    required this.child,
    super.key,
  });

  final ChatBackend backend;
  final Widget child;

  @override
  State<FirstRunTourGate> createState() => _FirstRunTourGateState();
}

class _FirstRunTourGateState extends State<FirstRunTourGate> {
  final _store = FirstRunTourStore();
  bool _checking = false;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    widget.backend.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(covariant FirstRunTourGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.backend != widget.backend) {
      oldWidget.backend.removeListener(_schedule);
      widget.backend.addListener(_schedule);
      _shown = false;
    }
    _schedule();
  }

  void _schedule() {
    if (!widget.backend.shouldShowFirstRunTour) return;
    final userId = widget.backend.userId;
    if (!mounted || _checking || _shown || userId == null) return;
    // Avoid stacking the tour over the mandatory recovery-key prompt.
    if (widget.backend.encryptionSetup.status ==
            EncryptionSetupStatus.needsRecovery ||
        widget.backend.encryptionSetup.status ==
            EncryptionSetupStatus.needsRepair) {
      return;
    }
    _checking = true;
    _store.isComplete(userId).then((complete) {
      _checking = false;
      if (!mounted || _shown) return;
      _shown = true;
      if (complete) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          await showHistoryIndexPrompt(context, widget.backend);
          if (!mounted) return;
          try {
            final store = UpdateNotesStore();
            final build = int.parse(deltiecordBuildNumber);
            final previous = await store.lastAcknowledgedBuild();
            if (previous == null || previous < build) {
              if (!mounted) return;
              await showUpdateNotes(
                context,
                previousBuild: previous,
                currentBuild: build,
              );
              await store.acknowledge(build);
            }
          } catch (_) {
            // An unavailable keyring must not prevent opening the app.
          }
          if (mounted) await _showIdentity();
        });
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _show(userId));
    });
  }

  Future<void> _show(String userId) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => FirstRunTourDialog(backend: widget.backend),
    );
    await _store.markComplete(userId);
    try {
      await UpdateNotesStore().acknowledge(int.parse(deltiecordBuildNumber));
    } catch (_) {}
    final index = await widget.backend.openHistoryIndex();
    if (index != null && !index.prompted) {
      await widget.backend.configureHistoryIndex(index.enabled);
    }
    if (mounted) await _showIdentity();
  }

  Future<void> _showIdentity() => maybeShowIdentityReminder(
    context,
    widget.backend,
    () => showDeltiecordIdentitySettings(context, widget.backend),
  );

  @override
  void dispose() {
    widget.backend.removeListener(_schedule);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      HistoryIndexWarningGate(backend: widget.backend, child: widget.child);
}

class FirstRunTourDialog extends StatefulWidget {
  const FirstRunTourDialog({required this.backend, super.key});

  final ChatBackend backend;

  @override
  State<FirstRunTourDialog> createState() => _FirstRunTourDialogState();
}

class _FirstRunTourDialogState extends State<FirstRunTourDialog> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const _TourPage(
        icon: Icons.waving_hand_outlined,
        title: 'Welcome to SeND!',
        body: '',
      ),
      _TourPage(
        icon: Icons.link_outlined,
        title: 'Choose how previews connect',
        body:
            'Direct previews let websites see your IP address and request details.',
        child: DropdownButtonFormField<DirectLinkPreviewMode>(
          key: const ValueKey('tour-link-preview-mode'),
          isExpanded: true,
          initialValue: widget.backend.preferences.directLinkPreviewMode,
          decoration: const InputDecoration(labelText: 'Direct link previews'),
          items: const [
            DropdownMenuItem(
              value: DirectLinkPreviewMode.none,
              child: Text('Never contact linked sites directly'),
            ),
            DropdownMenuItem(
              value: DirectLinkPreviewMode.trustedProviders,
              child: Text('Known providers only'),
            ),
            DropdownMenuItem(
              value: DirectLinkPreviewMode.allPublicSites,
              child: Text(
                'All public websites',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          onChanged: (mode) {
            if (mode == null) return;
            widget.backend.updatePreferences(
              widget.backend.preferences.copyWith(directLinkPreviewMode: mode),
            );
          },
        ),
      ),
      if (kIsWeb)
        _TourPage(
          icon: Icons.install_mobile,
          title: 'Install SeND on your Home Screen',
          body:
              'Browser storage can be cleared, taking your session and encryption keys with it. Keep your recovery key safe.',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'On iPhone and iPad, open SeND from your Home Screen to enable notifications.',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () async {
                  try {
                    await widget.backend.enableWebNotifications();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Browser notifications enabled.'),
                        ),
                      );
                    }
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Could not enable notifications. Check browser permissions and try again.',
                          ),
                        ),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.notifications_active_outlined),
                label: const Text('Enable browser notifications'),
              ),
            ],
          ),
        ),
      _TourPage(
        icon: Icons.search,
        title: 'Choose local search storage',
        body: '',
        child: HistoryIndexSettings(backend: widget.backend, compact: true),
      ),
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        _TourPage(
          icon: Icons.notifications_active_outlined,
          title: 'Set up background notifications',
          body:
              'Built-in notifications use push.deltie.net, which receives room and event IDs, not messages or encryption keys.',
          child: AndroidNotificationSetup(backend: widget.backend),
        ),
    ];
    return AlertDialog(
      title: Text('Getting started · ${_page + 1}/${pages.length}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          key: ValueKey('tour-scroll-$_page'),
          clipBehavior: Clip.hardEdge,
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            child: KeyedSubtree(key: ValueKey(_page), child: pages[_page]),
          ),
        ),
      ),
      actions: [
        if (_page > 0)
          TextButton(
            onPressed: () => setState(() => _page--),
            child: const Text('Back'),
          ),
        if (_page < pages.length - 1)
          FilledButton(
            onPressed: () => setState(() => _page++),
            child: const Text('Next'),
          )
        else
          FilledButton.icon(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.check),
            label: const Text('Close'),
          ),
      ],
    );
  }
}

class _TourPage extends StatelessWidget {
  const _TourPage({
    required this.icon,
    required this.title,
    required this.body,
    this.child,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 42, color: Theme.of(context).colorScheme.primary),
      const SizedBox(height: 14),
      Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
      if (body.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text(body, style: TextStyle(color: context.deltiecord.muted)),
      ],
      if (child != null) ...[const SizedBox(height: 18), child!],
    ],
  );
}
