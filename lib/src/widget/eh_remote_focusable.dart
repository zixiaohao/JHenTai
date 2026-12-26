import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jhentai/src/service/remote_mode.dart';

/// Makes a touch target reachable + activatable with a TV remote or gamepad and
/// draws a visible focus ring. Only active in [remoteMode]; touch behaviour is
/// left untouched otherwise.
class EHRemoteFocusable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onActivate;

  const EHRemoteFocusable({Key? key, required this.child, this.onActivate}) : super(key: key);

  @override
  State<EHRemoteFocusable> createState() => _EHRemoteFocusableState();
}

class _EHRemoteFocusableState extends State<EHRemoteFocusable> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'EHRemoteFocusable');
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (!mounted) return;
    setState(() => _focused = _focusNode.hasFocus);
    if (_focused) {
      // Lazy lists only build a few extra items: scroll the focused card into
      // view so traversal can continue to items that are not built yet.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 150));
      });
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: remoteMode,
      builder: (context, remote, _) {
        if (!remote || widget.onActivate == null) {
          return widget.child;
        }
        return Focus(
          focusNode: _focusNode,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) {
              return KeyEventResult.ignored;
            }
            final LogicalKeyboardKey key = event.logicalKey;
            if (key == LogicalKeyboardKey.select ||
                key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter ||
                key == LogicalKeyboardKey.gameButtonA) {
              widget.onActivate!.call();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            decoration: _focused
                ? BoxDecoration(
                    border: Border.all(color: Theme.of(context).colorScheme.primary, width: kTvBuild ? 5 : 3),
                    borderRadius: BorderRadius.circular(16),
                  )
                : null,
            child: widget.child,
          ),
        );
      },
    );
  }
}


extension EHTvFocusExtension on Widget {
  /// Wraps a gesture-only widget so a TV remote can focus and activate it.
  Widget tvFocusable(VoidCallback? onActivate) => EHRemoteFocusable(onActivate: onActivate, child: this);
}
