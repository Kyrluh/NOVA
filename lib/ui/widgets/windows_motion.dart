import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

bool get isWindowsDesktop => defaultTargetPlatform == TargetPlatform.windows;

bool windowsMotionEnabled(BuildContext context, bool animations) =>
    isWindowsDesktop && animations && !MediaQuery.disableAnimationsOf(context);

class WindowsPosterOrigin {
  static Rect? current;

  static void open(Rect? origin, VoidCallback action) {
    final previous = current;
    current = origin;
    try {
      action();
    } finally {
      current = previous;
    }
  }
}

class WindowsSectionMotion extends StatefulWidget {
  const WindowsSectionMotion({
    super.key,
    required this.section,
    required this.enabled,
    required this.child,
  });

  final Object section;
  final bool enabled;
  final Widget child;

  @override
  State<WindowsSectionMotion> createState() => _WindowsSectionMotionState();
}

class _WindowsSectionMotionState extends State<WindowsSectionMotion>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 185),
    value: 1,
  );
  late final _opacity = _animation.drive(
    Tween(begin: .72, end: 1.0).chain(CurveTween(curve: Curves.easeOutCubic)),
  );
  late final _position = _animation.drive(
    Tween(
      begin: const Offset(0, .012),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutCubic)),
  );

  @override
  void didUpdateWidget(WindowsSectionMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _animation.value = 1;
    } else if (oldWidget.section != widget.section) {
      _animation.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _position,
        transformHitTests: false,
        child: widget.child,
      ),
    ),
  );
}

class WindowsHoverMotion extends StatefulWidget {
  const WindowsHoverMotion({
    super.key,
    required this.animations,
    required this.builder,
  });

  final bool animations;
  final Widget Function(bool hovering) builder;

  @override
  State<WindowsHoverMotion> createState() => _WindowsHoverMotionState();
}

class _WindowsHoverMotionState extends State<WindowsHoverMotion> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    if (!windowsMotionEnabled(context, widget.animations)) {
      return widget.builder(false);
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: widget.builder(_hovering),
    );
  }
}
