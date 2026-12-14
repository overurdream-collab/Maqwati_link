import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/screens/customer_app_shell.dart';
import 'package:qat_link/services/app_state.dart';
import 'package:qat_link/theme/app_theme.dart';

/// Count feed accesses rather than just mounted widgets: the previous eager
/// ListView still mounted lazily, after building every card configuration.
class _MeasuredPosts extends ListBase<CustomerStudioPost> {
  _MeasuredPosts(this.length);
  @override
  int length;
  final reads = <int>[];

  @override
  CustomerStudioPost operator [](int index) {
    RangeError.checkValidIndex(index, this);
    reads.add(index);
    return CustomerStudioPost(
      id: '$index',
      merchantId: 'synthetic-merchant',
      merchantName: 'متجر اصطناعي',
      caption: 'فيديو تجربة $index',
      isVideo: true,
      mediaUrl: 'https://example.invalid/fixture/$index.mp4',
      createdAt: DateTime.utc(2026, 12, 12),
    );
  }

  @override
  void operator []=(int index, CustomerStudioPost value) =>
      throw UnsupportedError('Read-only test feed');
}

void main() {
  testWidgets('Studio reads only visible post rows, and only after opening',
      (tester) async {
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState();
    addTearDown(state.dispose);
    final posts = _MeasuredPosts(10000);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CustomerAppShell(
        isDark: false,
        onToggleTheme: () {},
        state: state,
        studioPosts: posts,
      ),
    ));
    await tester.pumpAndSettle();
    final homeReads = posts.reads.length;
    posts.reads.clear();

    await tester.tap(find.byKey(const Key('customer_nav_2')));
    await tester.pumpAndSettle();
    final firstViewport = posts.reads.toSet();
    final first = find.byKey(const Key('customer_studio_post_0'));
    expect(first.hitTestable(), findsOneWidget);
    final feed = find.descendant(
      of: find.byType(CustomerStudioScreen),
      matching: find.byType(Scrollable),
    ).first;
    await tester.drag(feed, const Offset(0, -620));
    await tester.pumpAndSettle();
    final afterScroll = posts.reads.toSet();
    debugPrint('STUDIO_FEED total=${posts.length} home_reads=$homeReads '
        'first_unique=${firstViewport.length} '
        'after_scroll_unique=${afterScroll.length}');
    expect(homeReads, 0, reason: 'Home must not build inactive media cards.');
    expect(firstViewport, contains(0));
    expect(firstViewport.length, lessThanOrEqualTo(5));
    expect(afterScroll.difference(firstViewport), isNotEmpty);
    expect(afterScroll.length, lessThanOrEqualTo(12));
    expect(afterScroll, isNot(contains(9999)));
    expect(tester.takeException(), isNull);

    tester.state<ScrollableState>(feed).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('حجوزاتي'));
    await tester.pumpAndSettle();
    expect(find.text('حجوزاتك خاصة'), findsOneWidget);
    expect(first, findsNothing);
    await tester.tap(find.byKey(const Key('customer_nav_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('customer_nav_2')));
    await tester.pumpAndSettle();
    expect(find.text('حجوزاتك خاصة'), findsOneWidget);
  });
}
