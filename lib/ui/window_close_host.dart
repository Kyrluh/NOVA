import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../state/app_controller.dart';
import '../updates/app_updates.dart';
import 'pages/app_updates_page.dart';
import 'widgets/exit_choice.dart';

/// Stays mounted while the profile picker replaces the application shell.
class WindowCloseHost extends StatefulWidget {
  const WindowCloseHost({
    super.key,
    required this.controller,
    required this.enabled,
    this.checkUpdates = false,
    this.television = false,
    this.child,
    this.builder,
  });
  final AppController controller;
  final bool enabled;
  final bool checkUpdates;
  final bool television;
  final Widget? child;
  final Widget Function(GlobalKey<NavigatorState>)? builder;
  @override
  State<WindowCloseHost> createState() => _WindowCloseHostState();
}

class _WindowCloseHostState extends State<WindowCloseHost>
    with WindowListener, WidgetsBindingObserver {
  bool _closing = false;
  final _navigatorKey = GlobalKey<NavigatorState>();
  @override
  void initState() {
    super.initState();
    if (widget.checkUpdates) {
      WidgetsBinding.instance.addObserver(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_checkForUpdate());
      });
    }
    if (widget.enabled) {
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.paused) {
      unawaited(widget.controller.syncDriveResume(force: true));
    }
  }

  Future<void> _checkForUpdate() async {
    final service = AppUpdateService();
    final InstalledApp app;
    final AppRelease? release;
    try {
      app = await service.installed();
      release = await service.latest(app);
    } catch (_) {
      return;
    } finally {
      service.close();
    }
    final dialogContext = _navigatorKey.currentState?.overlay?.context;
    final available = release;
    if (!mounted ||
        _closing ||
        dialogContext == null ||
        available == null ||
        compareAppVersions(available.version, app.version) <= 0) {
      return;
    }
    final update = await showDialog<bool>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        title: const Text('Mise à jour disponible'),
        content: Text('NOVA IPTV ${available.version} est disponible.'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Continuer'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Mettre à jour'),
          ),
        ],
      ),
    );
    if (update != true || !mounted || !dialogContext.mounted) return;
    await showDialog<void>(
      context: dialogContext,
      builder: (context) => AlertDialog(
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: 540,
          height: 430,
          child: AppUpdatesPanel(
            television: widget.television,
            installedApp: app,
            availableRelease: available,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Continuer'),
          ),
        ],
      ),
    );
  }

  @override
  void onWindowClose() async {
    if (_closing) return;
    _closing = true;
    final dialogContext = _navigatorKey.currentState?.overlay?.context;
    if (dialogContext != null) {
      await showExitChoice(dialogContext, widget.controller);
    } else {
      await widget.controller.shutdown();
      await windowManager.setPreventClose(false);
      await windowManager.close();
    }
    _closing = false;
  }

  @override
  void dispose() {
    if (widget.checkUpdates) WidgetsBinding.instance.removeObserver(this);
    if (widget.enabled) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder?.call(_navigatorKey) ?? widget.child!;
}
