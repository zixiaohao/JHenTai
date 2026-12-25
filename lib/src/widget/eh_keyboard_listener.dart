import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Listen to keydown events and dispatch them via a handler map.
/// Each entry in [keyHandlers] maps a [LogicalKeyboardKey] to a [VoidCallback].
class EHKeyboardListener extends StatelessWidget {
  /// Remote centre button (KEYCODE_DPAD_CENTER) arrives as [LogicalKeyboardKey.select],
  /// gamepads use gameButtonA and some keyboards send numpadEnter.
  static final Set<LogicalKeyboardKey> enterAliases = <LogicalKeyboardKey>{
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.numpadEnter,
  };

  final Widget child;
  final FocusNode? focusNode;

  /// Maps each logical key to its handler. Keys not present in the map are ignored.
  final Map<LogicalKeyboardKey, VoidCallback> keyHandlers;

  const EHKeyboardListener({
    Key? key,
    required this.child,
    required this.keyHandlers,
    this.focusNode,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      focusNode: focusNode,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }

        VoidCallback? handler = keyHandlers[event.logicalKey];
        handler ??= enterAliases.contains(event.logicalKey) ? keyHandlers[LogicalKeyboardKey.enter] : null;
        if (handler != null) {
          handler();
          return KeyEventResult.handled;
        }

        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}
