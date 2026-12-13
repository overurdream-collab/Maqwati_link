import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qat_link/widgets/merchant_space/studio_media_preview.dart';

void main() {
  const video = 'https://example.invalid/media/movie.mp4';
  const image = 'https://example.invalid/media/cover.jpg';

  Future<void> render(WidgetTester tester, StudioMediaPreview preview) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 3),
          child: Center(
            child: SizedBox(width: 390, height: 150, child: preview),
          ),
        ),
      ),
    );
  }

  testWidgets('video without a separate thumbnail has no network image', (
    tester,
  ) async {
    await render(
      tester,
      const StudioMediaPreview(mediaUrl: video, isVideo: true),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.play_circle_outline_rounded), findsOneWidget);
  });

  testWidgets('same asset with changed query and video urls are not previews', (
    tester,
  ) async {
    for (final candidate in [
      video,
      '$video?size=thumb',
      'https://example.invalid/media/other.webm',
      'file:///private/preview.jpg',
    ]) {
      await render(
        tester,
        StudioMediaPreview(
          mediaUrl: video,
          isVideo: true,
          videoThumbnailUrl: candidate,
        ),
      );
      expect(find.byType(Image), findsNothing);
    }
  });

  for (final isVideo in [false, true]) {
    testWidgets(
      'only the image is loaded, capped at 720x300 (video=$isVideo)',
      (tester) async {
        await render(
          tester,
          StudioMediaPreview(
            mediaUrl: isVideo ? video : image,
            isVideo: isVideo,
            videoThumbnailUrl: isVideo ? image : null,
          ),
        );
        final provider =
            tester.widget<Image>(find.byType(Image)).image as ResizeImage;
        expect(provider.policy, ResizeImagePolicy.fit);
        expect(provider.width, 720);
        expect(provider.height, 300);
        expect((provider.imageProvider as NetworkImage).url, image);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
