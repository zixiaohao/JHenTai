import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether a TV remote / gamepad D-pad has been used in this session.
///
/// Flutter hides focus highlights while the app is in touch mode and the touch
/// layouts contain no focusable widgets, so remote support is enabled the first
/// time a direction / select key is observed.
final ValueNotifier<bool> remoteMode = ValueNotifier<bool>(false);

bool _installed = false;

const Set<LogicalKeyboardKey> _remoteKeys = <LogicalKeyboardKey>{
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.gameButtonA,
  LogicalKeyboardKey.gameButtonB,
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
};

/// Observes key events once and flips [remoteMode] when a remote key is seen.
void installRemoteModeDetector() {
  if (_installed) return;
  _installed = true;
  HardwareKeyboard.instance.addHandler((KeyEvent event) {
    if (event is KeyDownEvent && !remoteMode.value && _remoteKeys.contains(event.logicalKey)) {
      remoteMode.value = true;
    }
    return false;
  });
  remoteMode.addListener(() {
    if (remoteMode.value) {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    }
  });
}
