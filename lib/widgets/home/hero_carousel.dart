import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/premium_tokens.dart';

/// Ordered campaign assets from the owner's seven original banners.
/// The assets are deliberately separate from the finance/accounting layer.
/// Images remain unchanged; compact 174px height with a center cover crop.
@immutable
class HomeCampaignBanner {
  const HomeCampaignBanner(this.id, this.assetPath, this.label) : bytes = null;
  const HomeCampaignBanner.upload(this.id, this.bytes, this.label)
      : assetPath = null;

  final String id;
  final String? assetPath;
  final Uint8List? bytes;
  final String label;

  factory HomeCampaignBanner.fromFeed(Map<String, dynamic> item) {
    final id = item['id'] as String;
    final label = item['label'] as String;
    final assetId = item['asset_id'];
    if (assetId != null) {
      final original =
          HomeCampaigns.general.firstWhere((it) => it.id == assetId);
      return HomeCampaignBanner(id, original.assetPath, label);
    }
    final raw = item['data_base64'] as String;
    if (!['image/jpeg', 'image/png'].contains(item['mime']) ||
        raw.length > 400000) {
      throw const FormatException('Unexpected homepage banner image');
    }
    return HomeCampaignBanner.upload(id, base64Decode(raw), label);
  }
}

abstract final class HomeCampaigns {
  static const List<HomeCampaignBanner> general = [
    HomeCampaignBanner('welcome-blue', 'assets/banners/01-welcome-blue.jpeg',
        'أرحبووووا — الأزرق'),
    HomeCampaignBanner('close-yellow', 'assets/banners/02-close-yellow.jpeg',
        'مقوتي قرب المسافة — الأصفر'),
    HomeCampaignBanner(
        'eyes-blue', 'assets/banners/03-eyes-blue.jpeg', 'مش عتقدر تغمض عينيك'),
    HomeCampaignBanner('welcome-purple',
        'assets/banners/04-welcome-purple.jpeg', 'أرحبووووا — البنفسجي'),
    HomeCampaignBanner('close-pink', 'assets/banners/05-close-pink.jpeg',
        'مقوتي قرب المسافة — الوردي'),
    HomeCampaignBanner('welcome-red', 'assets/banners/06-welcome-red.jpeg',
        'أرحبووووا — الأحمر'),
    HomeCampaignBanner('happiness-pink',
        'assets/banners/07-happiness-pink.jpeg', 'ولعتي سر سعادتي'),
  ];

  /// Female profiles still use a pink theme. Pink banners lead the rotation,
  /// but all campaigns remain available, with no duplicate asset entries.
  static List<HomeCampaignBanner> ordered({required bool femaleTheme}) {
    if (!femaleTheme) return general;
    const first = ['close-pink', 'happiness-pink'];
    return [
      for (final id in first) general.firstWhere((banner) => banner.id == id),
      for (final banner in general)
        if (!first.contains(banner.id)) banner,
    ];
  }
}

/// 16:9 accessible, swipable, six-second auto-rotating banner carousel.
/// Pauses while finger is pressed and while the page is not visible.
class HeroCarousel extends StatefulWidget {
  const HeroCarousel({super.key, this.load});

  final Future<Map<String, dynamic>> Function(int? version)? load;

  @override
  State<HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<HeroCarousel>
    with WidgetsBindingObserver {
  static const _duration = Duration(seconds: 6);
  final PageController _controller = PageController();
  Timer? _timer;
  Timer? _refresh;
  List<HomeCampaignBanner>? _published;
  int? _version;
  int _loaderEpoch = 0;
  bool _loading = false;
  bool _hasResolved = false;
  List<HomeCampaignBanner> get _pages =>
      _published ?? HomeCampaigns.ordered(femaleTheme: _female);
  int _active = 0;
  bool _pressed = false;
  bool _female = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh = Timer.periodic(const Duration(minutes: 1), (_) {
      if (TickerMode.of(context)) unawaited(_loadPublished());
    });
    unawaited(_loadPublished());
    _timer = Timer.periodic(_duration, (_) {
      if (!mounted || _pressed || !_controller.hasClients) return;
      if (TickerMode.of(context) == false) return;
      final pages = _pages;
      if (pages.length < 2) return;
      _controller.animateToPage(
        (_active + 1) % pages.length,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  Future<void> _loadPublished() async {
    final fetch = widget.load;
    if (fetch == null || _loading) return;
    final epoch = _loaderEpoch;
    _loading = true;
    try {
      final payload = await fetch(_version);
      if (!mounted || epoch != _loaderEpoch || payload['unchanged'] == true)
        return;
      final version = payload['version'] as int;
      if (version == _version) return;
      final useBuiltins = payload['use_builtins'] as bool;
      final list = payload['items'] as List<dynamic>;
      if (list.length > 7) throw const FormatException('Too many banners');
      final published = useBuiltins
          ? null
          : [
              for (final item in list)
                HomeCampaignBanner.fromFeed(item as Map<String, dynamic>),
            ];
      if (_controller.hasClients) _controller.jumpToPage(0);
      setState(() {
        _version = version;
        _published = published;
        _active = 0;
      });
    } on Exception {
      // Banner connectivity never affects financial home content. A refresh
      // failure retains the last publication, or the original offline assets.
    } on TypeError {
      // Ignore malformed or incompatible older servers.
    } on StateError {
      // An unknown built-in asset requires a compatible app update.
    } finally {
      if (epoch == _loaderEpoch) {
        _loading = false;
        if (mounted && !_hasResolved) setState(() => _hasResolved = true);
      }
    }
  }

  @override
  void didUpdateWidget(covariant HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.load != widget.load) {
      _loaderEpoch++;
      _loading = false;
      _hasResolved = false;
      _version = null;
      _published = null;
      _active = 0;
      if (_controller.hasClients) _controller.jumpToPage(0);
      unawaited(_loadPublished());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_loadPublished());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextFemale = Theme.of(context).scaffoldBackgroundColor ==
            AppColors.pinkBackground ||
        Theme.of(context).scaffoldBackgroundColor == const Color(0xFF251B30);
    if (nextFemale != _female) {
      _female = nextFemale;
      _active = 0;
      if (_controller.hasClients) _controller.jumpToPage(0);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _refresh?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final banners = _pages;
    if (banners.isEmpty || (widget.load != null && !_hasResolved)) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Listener(
          onPointerDown: (_) => _pressed = true,
          onPointerUp: (_) => _pressed = false,
          onPointerCancel: (_) => _pressed = false,
          child: SizedBox(
            height: 174,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: PageView.builder(
                key: const Key('home_campaign_carousel'),
                controller: _controller,
                itemCount: banners.length,
                onPageChanged: (index) => setState(() => _active = index),
                itemBuilder: (context, index) {
                  final banner = banners[index];
                  return Semantics(
                    label:
                        'إعلان ${index + 1} من ${banners.length}: ${banner.label}',
                    image: true,
                    child: banner.bytes != null
                        ? Image.memory(
                            banner.bytes!,
                            key: Key('home_campaign_${banner.id}'),
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, __, ___) =>
                                _fallback(context, banner.label),
                          )
                        : Image.asset(
                            banner.assetPath!,
                            key: Key('home_campaign_${banner.id}'),
                            fit: BoxFit.cover,
                            alignment: Alignment.center,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, __, ___) =>
                                _fallback(context, banner.label),
                          ),
                  );
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 9),
        Row(
          key: const Key('home_campaign_indicators'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < banners.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: _active == i ? 19 : 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: _active == i ? colors.petrol : colors.cardBorder,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _fallback(BuildContext context, String label) => DecoratedBox(
        decoration: BoxDecoration(gradient: context.premium.hero),
        child: Center(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      );
}
