import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Feed preview only. Never treat a video stream as an image or start playback.
class StudioMediaPreview extends StatelessWidget {
  const StudioMediaPreview({
    super.key,
    required this.mediaUrl,
    required this.isVideo,
    this.videoThumbnailUrl,
  });

  final String? mediaUrl;
  final bool isVideo;
  final String? videoThumbnailUrl;

  Uri? get _previewUri {
    final value = isVideo ? videoThumbnailUrl : mediaUrl;
    final preview = value == null ? null : Uri.tryParse(value);
    if (preview == null ||
        (preview.scheme != 'https' && preview.scheme != 'http') ||
        preview.host.isEmpty ||
        preview.userInfo.isNotEmpty) {
      return null;
    }
    if (!isVideo) return preview;
    final video = mediaUrl == null ? null : Uri.tryParse(mediaUrl!);
    if ((video != null &&
            video.host == preview.host &&
            video.path == preview.path) ||
        RegExp(
          r'\.(?:mp4|m4v|mov|webm|m3u8|mpd|avi|mkv)$',
          caseSensitive: false,
        ).hasMatch(preview.path)) {
      return null;
    }
    return preview;
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final fallback = Icon(
      isVideo ? Icons.play_circle_outline_rounded : Icons.image_outlined,
      size: 42,
      color: color,
    );
    final uri = _previewUri;
    if (uri == null) return fallback;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = math.min(MediaQuery.devicePixelRatioOf(context), 2.0);
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 360.0;
        final height = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : 150.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            Image(
              image: ResizeImage(
                NetworkImage(uri.toString()),
                width: (width * scale).ceil().clamp(1, 720).toInt(),
                height: (height * scale).ceil().clamp(1, 300).toInt(),
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.cover,
              gaplessPlayback: false,
              errorBuilder: (_, __, ___) => fallback,
            ),
            if (isVideo)
              const Center(
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  size: 46,
                  color: Colors.white,
                ),
              ),
          ],
        );
      },
    );
  }
}
