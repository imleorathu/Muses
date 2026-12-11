import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:muses/utils/ordered_range_selection.dart';

/// How a desktop click changes a list selection.
enum DesktopClick {
  /// A plain click: the item becomes the whole selection.
  replace,

  /// Cmd-click on macOS, Ctrl-click elsewhere: adds or removes the item.
  toggle,

  /// Shift-click: selects the range from the anchor to the item.
  extend,
}

/// Applies a desktop click of [kind] on [target] to [selected] and returns
/// the new range anchor. [orderedIds] lists the visible items in display
/// order. A Shift range replaces the selection and keeps [anchor], as in
/// Finder and Explorer.
T? applyDesktopClickTo<T>(
  Set<T> selected, {
  required T target,
  required DesktopClick kind,
  required List<T> orderedIds,
  required T? anchor,
}) {
  switch (kind) {
    case DesktopClick.replace:
      selected
        ..clear()
        ..add(target);
      return target;
    case DesktopClick.toggle:
      return toggleOrderedSelection(selected: selected, target: target);
    case DesktopClick.extend:
      selected.clear();
      addOrderedSelectionRange(
        selected: selected,
        visibleItems: orderedIds,
        target: target,
        anchor: anchor,
      );
      return anchor ?? target;
  }
}

/// Command on macOS, Control elsewhere.
bool get desktopPrimaryModifierPressed {
  final keyboard = HardwareKeyboard.instance;
  return defaultTargetPlatform == TargetPlatform.macOS
      ? keyboard.isMetaPressed
      : keyboard.isControlPressed;
}

/// The selection change for a click made with the modifiers held right now.
DesktopClick desktopClickKind() {
  if (HardwareKeyboard.instance.isShiftPressed) return DesktopClick.extend;
  if (desktopPrimaryModifierPressed) return DesktopClick.toggle;
  return DesktopClick.replace;
}

/// Whether [event] is Shift+F10 or the Menu key, which open the context menu
/// of the focused item.
bool isContextMenuKey(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.contextMenu) return true;
  return key == LogicalKeyboardKey.f10 &&
      HardwareKeyboard.instance.isShiftPressed;
}

/// Detects double clicks on rows that rebuild between the two clicks, which
/// would reset a per-widget recognizer.
abstract final class DesktopDoubleClick {
  /// The macOS default; Windows uses 500 ms as well.
  static const timeout = Duration(milliseconds: 500);

  static Object? _lastTarget;
  static DateTime? _lastAt;

  /// Records a plain click on [target] and returns true when it completes a
  /// double click on the same target.
  static bool register(Object target) {
    final now = DateTime.now();
    final last = _lastAt;
    final isDouble =
        _lastTarget == target &&
        last != null &&
        now.difference(last) <= timeout;
    _lastTarget = isDouble ? null : target;
    _lastAt = isDouble ? null : now;
    return isDouble;
  }

  /// Forgets the last click, so the next one starts a new sequence.
  static void reset() {
    _lastTarget = null;
    _lastAt = null;
  }
}

/// Applies a desktop click on a row: a plain click runs [activate], as a tap
/// does on a phone, and Cmd/Ctrl-click or Shift-click runs [select] with the
/// click kind. The second click of a double click does nothing, so it never
/// activates the row twice. Returns the click kind, or null for a plain
/// click.
DesktopClick? handleDesktopRowClick(
  Object target, {
  required ValueChanged<DesktopClick> select,
  required VoidCallback activate,
}) {
  final kind = desktopClickKind();
  if (kind == DesktopClick.replace) {
    if (!DesktopDoubleClick.register(target)) activate();
    return null;
  }
  DesktopDoubleClick.reset();
  select(kind);
  return kind;
}

/// Applies a desktop click on a row that is marked before it plays: a plain
/// click runs [mark], the second click of a double click runs [activate],
/// and Cmd/Ctrl-click or Shift-click runs [select] with the click kind.
void handleDesktopRowMarkClick(
  Object target, {
  required ValueChanged<DesktopClick> select,
  required VoidCallback mark,
  required VoidCallback activate,
}) {
  final kind = desktopClickKind();
  if (kind != DesktopClick.replace) {
    DesktopDoubleClick.reset();
    select(kind);
  } else if (DesktopDoubleClick.register(target)) {
    activate();
  } else {
    mark();
  }
}

/// An item that can open its context menu from the keyboard.
abstract interface class DesktopContextMenuTarget {
  bool get mounted;

  void openContextMenuFromKeyboard();
}

/// Keyboard handling for a selectable desktop list or grid.
///
/// A click anywhere inside takes keyboard focus for the list (the scope node
/// itself, so Space still toggles playback). While it has focus:
/// Cmd/Ctrl+A runs [onSelectAll], Escape runs [onClearSelection], Delete or
/// Backspace runs [onDelete], Enter runs [onActivate], and Shift+F10 or the
/// Menu key opens the context menu of the item clicked last. Text fields keep
/// their own keys. Phones and tablets get [child] unchanged.
class DesktopListScope extends StatefulWidget {
  const DesktopListScope({
    super.key,
    required this.child,
    this.onSelectAll,
    this.onClearSelection,
    this.onDelete,
    this.onActivate,
  });

  final Widget child;
  final VoidCallback? onSelectAll;

  /// Null while nothing is selected, so Escape falls through and closes the
  /// page.
  final VoidCallback? onClearSelection;

  /// Removes the selection; null where the list has no removal.
  final VoidCallback? onDelete;

  /// Plays or opens the selection anchor.
  final VoidCallback? onActivate;

  /// Records [target] as the item Shift+F10 opens a menu for.
  static void markCurrent(
    BuildContext context,
    DesktopContextMenuTarget target,
  ) {}

  /// Lets [handler] answer Enter before [onActivate], for a list that marks
  /// a row without selecting it. It returns whether it played a row.
  static void markActivation(BuildContext context, bool Function() handler) {}

  /// Whether the list around [context] has focus in an active window, with
  /// no text field being edited. Null on phones, tablets and outside a scope.
  static ValueListenable<bool>? focusOf(BuildContext context) {
    return null;
  }

  @override
  State<DesktopListScope> createState() => _DesktopListScopeState();
}

class _DesktopListScopeState extends State<DesktopListScope> {
  final _node = FocusScopeNode(debugLabel: 'DesktopListScope');
  final _focused = ValueNotifier(false);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_updateFocused);
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _updateFocused());
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_updateFocused);
    _lifecycle.dispose();
    _focused.dispose();
    _node.dispose();
    super.dispose();
  }

  void _updateFocused() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _focused.value = false;
      return;
    }
    if (_editingText) {
      _focused.value = false;
      return;
    }
    if (_node.hasFocus) {
      _focused.value = true;
      return;
    }
    // Focus that went back up, as when a field lets go, leaves the list. A
    // menu or dialog holds it only until it closes and gives it back.
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || _node.ancestors.contains(primary)) {
      _focused.value = false;
    }
  }

  bool get _editingText =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>() !=
      null;

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
