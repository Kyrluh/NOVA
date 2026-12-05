import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

class NovaScrollBehavior extends MaterialScrollBehavior {
  const NovaScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    final scrollbar = super.buildScrollbar(context, child, details);
    final controller = details.controller;
    if (getPlatform(context) != TargetPlatform.windows || controller == null) {
      return scrollbar;
    }
    return _RightDragScrollable(
      controller: controller,
      axis: axisDirectionToAxis(details.direction),
      child: scrollbar,
    );
  }
}

class _RightDragScrollable extends StatefulWidget {
  const _RightDragScrollable({
    required this.controller,
    required this.axis,
    required this.child,
  });
  final ScrollController controller;
  final Axis axis;
  final Widget child;

  @override
  State<_RightDragScrollable> createState() => _RightDragScrollableState();
}

class _RightDragScrollableState extends State<_RightDragScrollable> {
  Drag? _drag;

  void _start(DragStartDetails details) {
    final positions = widget.controller.positions;
    if (positions.length != 1) return;
    _drag = positions.single.drag(details, () => _drag = null);
  }

  void _setup(DragGestureRecognizer recognizer) {
    recognizer.onStart = _start;
    recognizer.onUpdate = (details) => _drag?.update(details);
    recognizer.onEnd = (details) => _drag?.end(details);
    recognizer.onCancel = () => _drag?.cancel();
  }

  @override
  void dispose() {
    _drag?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: widget.axis == Axis.vertical
        ? {
            VerticalDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  VerticalDragGestureRecognizer
                >(
                  () => VerticalDragGestureRecognizer(
                    supportedDevices: {PointerDeviceKind.mouse},
                    allowedButtonsFilter: (buttons) =>
                        buttons == kSecondaryMouseButton,
                  ),
                  _setup,
                ),
          }
        : {
            HorizontalDragGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  HorizontalDragGestureRecognizer
                >(
                  () => HorizontalDragGestureRecognizer(
                    supportedDevices: {PointerDeviceKind.mouse},
                    allowedButtonsFilter: (buttons) =>
                        buttons == kSecondaryMouseButton,
                  ),
                  _setup,
                ),
          },
    child: widget.child,
  );
}
