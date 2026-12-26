import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether a TV remote / gamepad D-pad has been used in this session.
///
/// Flutter hides focus highlights while the app is in touch mode and the touch
/// layouts contain no focusable widgets, so remote support is enabled the first
/// time a direction / select key is observed.
/// Set by the TV build (`--dart-define=TV_BUILD=true`): remote support is on
/// from the first frame and the UI is scaled for a 10-foot screen.
const bool kTvBuild = bool.fromEnvironment('TV_BUILD');

final ValueNotifier<bool> remoteMode = ValueNotifier<bool>(kTvBuild);

bool _installed = false;

final Set<LogicalKeyboardKey> _remoteKeys = <LogicalKeyboardKey>{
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

/// Called when the TV remote MENU key is pressed (Android KEYCODE_MENU ->
/// [LogicalKeyboardKey.contextMenu]). Set by the active layout (e.g. the mobile
/// layout opens its drawer with it).
VoidCallback? onRemoteMenuKey;

final Set<LogicalKeyboardKey> _menuKeys = <LogicalKeyboardKey>{
  LogicalKeyboardKey.contextMenu,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
};

/// Native side intercepts KEYCODE_MENU (some TV boxes swallow it before Flutter
/// sees it) and calls back here.
void installRemoteMenuChannel() {
  const MethodChannel('top.jtmonster.jhentai.remote').setMethodCallHandler((MethodCall call) async {
    if (call.method == 'onMenuKey') {
      onRemoteMenuKey?.call();
      return true;
    }
    return null;
  });
}

/// Observes key events once and flips [remoteMode] when a remote key is seen.
void installRemoteModeDetector() {
  if (_installed) return;
  _installed = true;
  if (kTvBuild) {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  }
  HardwareKeyboard.instance.addHandler((KeyEvent event) {
    if (event is KeyDownEvent && !remoteMode.value && _remoteKeys.contains(event.logicalKey)) {
      remoteMode.value = true;
    }
    if (event is KeyDownEvent && _menuKeys.contains(event.logicalKey)) {
      final VoidCallback? cb = onRemoteMenuKey;
      if (cb != null) {
        cb();
        return true;
      }
    }
    return false;
  });
  remoteMode.addListener(() {
    if (remoteMode.value) {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    }
  });
}
