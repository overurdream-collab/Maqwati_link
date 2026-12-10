import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/widgets/home/hero_carousel.dart';

void main() {
  testWidgets('published content and empty state update without restart',
      (tester) async {
    int nextVersion = 1;
    final requested = <int?>[];
    Future<Map<String, dynamic>> loader(int? version) async {
      requested.add(version);
      return {
        'version': nextVersion,
        'use_builtins': false,
        'items': [
          if (nextVersion == 1)
            {
              'id': 'published',
              'asset_id': 'welcome-blue',
              'label': 'من لوحة الإدارة',
            },
        ],
      };
    }

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: HeroCarousel(load: loader)),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_campaign_published')), findsOneWidget);
    expect(
        find.bySemanticsLabel('إعلان 1 من 1: من لوحة الإدارة'), findsOneWidget);
    expect(find.byKey(const Key('home_campaign_welcome-blue')), findsNothing);

    nextVersion = 2;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(requested, [null, 1]);
    expect(find.byKey(const Key('home_campaign_carousel')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a previous account cannot repopulate the new carousel',
      (tester) async {
    final prior = Completer<Map<String, dynamic>>();
    final latest = Completer<Map<String, dynamic>>();
    Future<Map<String, dynamic>> merchant(int? version) => prior.future;
    Future<Map<String, dynamic>> customer(int? version) {
      expect(version, isNull);
      return latest.future;
    }

    Map<String, dynamic> feed(String id) => {
          'version': 7,
          'use_builtins': false,
          'items': [
            {'id': id, 'label': id, 'asset_id': 'welcome-blue'},
          ],
        };

    Widget screen(Future<Map<String, dynamic>> Function(int?) load) =>
        MaterialApp(home: Scaffold(body: HeroCarousel(load: load)));
    await tester.pumpWidget(screen(merchant));
    await tester.pumpWidget(screen(customer));
    latest.complete(feed('customer'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_campaign_customer')), findsOneWidget);
    prior.complete(feed('merchant'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_campaign_customer')), findsOneWidget);
    expect(find.byKey(const Key('home_campaign_merchant')), findsNothing);
  });

  testWidgets('offline start preserves approved built-in images',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HeroCarousel(
          load: (_) async => throw const FormatException('offline'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home_campaign_welcome-blue')), findsOneWidget);
  });
}
