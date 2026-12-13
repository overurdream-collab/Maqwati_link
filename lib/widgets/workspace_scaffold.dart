import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Keeps authenticated navigation outside the page route stack. Dialogs and
/// external system views remain modal; no unauthenticated route is added here.
class WorkspaceScaffold extends StatefulWidget {
  const WorkspaceScaffold({
    super.key,
    required this.navigatorKey,
    required this.page,
    required this.bottomBar,
    this.navigationToken,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget page;
  final Widget bottomBar;
  final Object? navigationToken;

  @override
  State<WorkspaceScaffold> createState() => _WorkspaceScaffoldState();
}

class _WorkspaceScaffoldState extends State<WorkspaceScaffold>
    with SingleTickerProviderStateMixin {
  late final AnimationController _visibility = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  late final NavigatorObserver _observer =
      _WorkspaceObserver(_revealAfterRoute);
  bool _visible = true, _keyboard = false;
  ScrollDirection _direction = ScrollDirection.idle;
  ScrollDirection _lastDirection = ScrollDirection.idle;
  double _distance = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (keyboard != _keyboard) {
      _keyboard = keyboard;
      _visible = !keyboard;
      _visibility.value = keyboard ? 0 : 1;
      _resetScroll();
    }
  }

  @override
  void didUpdateWidget(WorkspaceScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigationToken != widget.navigationToken) {
      _resetScroll();
      _setVisible(true);
    }
  }

  void _resetScroll() {
    _direction = ScrollDirection.idle;
    _lastDirection = ScrollDirection.idle;
    _distance = 0;
  }

  void _setVisible(bool value) {
    if (!mounted || _keyboard || value == _visible) return;
    setState(() => _visible = value);
    _visibility.animateTo(value ? 1 : 0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic);
  }

  void _revealAfterRoute() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _resetScroll();
      _setVisible(true);
    });
  }

  bool _scroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical ||
        ModalRoute.of(notification.context!)?.isCurrent == false) return false;
    if (notification is UserScrollNotification) {
      _direction = notification.direction;
      if (_direction != ScrollDirection.idle && _direction != _lastDirection) {
        _distance = 0;
        _lastDirection = _direction;
      }
    }
    if (notification.metrics.pixels <=
            notification.metrics.minScrollExtent + .5 ||
        notification.metrics.maxScrollExtent <=
            notification.metrics.minScrollExtent) {
      _setVisible(true);
      return false;
    }
    if (notification is! ScrollUpdateNotification ||
        _direction == ScrollDirection.idle) return false;
    final delta = notification.scrollDelta ?? 0;
    // Ignore layout corrections while the bar changes height. They must not
    // be mistaken for a user reversing direction at the end of a long page.
    if ((delta > 0 && _direction != ScrollDirection.reverse) ||
        (delta < 0 && _direction != ScrollDirection.forward)) return false;
    _distance += delta.abs();
    if (_distance >= 16) {
      final reversed = notification.metrics.axisDirection == AxisDirection.up;
      _setVisible(reversed
          ? _direction == ScrollDirection.reverse
          : _direction == ScrollDirection.forward);
    }
    return false;
  }

  @override
  void dispose() {
    _visibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: MediaQuery.removeViewInsets(
            context: context,
            removeBottom: true,
            child: Column(children: [
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _scroll,
                  child: NavigatorPopHandler<Object?>(
                    onPopWithResult: (result) =>
                        widget.navigatorKey.currentState?.maybePop(result),
                    child: Navigator(
                      key: widget.navigatorKey,
                      observers: [_observer],
                      pages: [
                        MaterialPage<void>(
                            key: const ValueKey('workspace_root'),
                            child: widget.page),
                      ],
                      onDidRemovePage: (_) {},
                    ),
                  ),
                ),
              ),
              SizeTransition(
                key: const Key('workspace_bottom_visibility'),
                sizeFactor: _visibility,
                axisAlignment: -1,
                child: IgnorePointer(
                  ignoring: !_visible || _keyboard,
                  child: ExcludeSemantics(
                    excluding: !_visible || _keyboard,
                    child: widget.bottomBar,
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
}

class _WorkspaceObserver extends NavigatorObserver {
  _WorkspaceObserver(this.changed);
  final VoidCallback changed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changed();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => changed();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changed();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      changed();
}
