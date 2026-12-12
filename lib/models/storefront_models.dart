class StorefrontBanner {
  const StorefrontBanner({required this.mime, required this.base64});
  final String mime;
  final String base64;

  factory StorefrontBanner.fromJson(Map<String, dynamic> json) {
    final mime = json['mime'];
    final data = json['base64'];
    if (mime is! String || data is! String || data.isEmpty) {
      throw const FormatException('Invalid storefront banner');
    }
    return StorefrontBanner(mime: mime, base64: data);
  }
}

class StorefrontAd {
  const StorefrontAd({
    required this.title,
    this.body = '',
    this.imageMime,
    this.imageBase64,
    this.expiresAt,
  });
  final String title;
  final String body;
  final String? imageMime;
  final String? imageBase64;
  final DateTime? expiresAt;

  factory StorefrontAd.fromJson(Map<String, dynamic> json) {
    final title = json['title'];
    if (title is! String || title.trim().isEmpty) {
      throw const FormatException('Invalid storefront ad');
    }
    final expires = json['expires_at'];
    return StorefrontAd(
      title: title,
      body: json['body'] is String ? json['body'] as String : '',
      imageMime:
          json['image_mime'] is String ? json['image_mime'] as String : null,
      imageBase64: json['image_base64'] is String
          ? json['image_base64'] as String
          : null,
      expiresAt: expires is String ? DateTime.tryParse(expires) : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'body': body,
        if (imageMime != null) 'image_mime': imageMime,
        if (imageBase64 != null) 'image_base64': imageBase64,
        if (expiresAt != null)
          'expires_at': expiresAt!.toUtc().toIso8601String(),
      };
}

class StorefrontMedia {
  const StorefrontMedia({
    required this.id,
    required this.kind,
    required this.mime,
    required this.dataBase64,
    this.caption = '',
  });
  final String id;
  final String kind;
  final String mime;
  final String dataBase64;
  final String caption;

  bool get isVideo => kind == 'video';

  factory StorefrontMedia.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final kind = json['kind'];
    final mime = json['mime'];
    final rawData = json['data_base64'];
    final isDeferredVideo = kind == 'video' &&
        json['download_deferred'] == true && rawData == null;
    final data = isDeferredVideo ? '' : rawData;
    if (id is! String ||
        kind is! String ||
        mime is! String ||
        data is! String ||
        (data.isEmpty && !isDeferredVideo)) {
      throw const FormatException('Invalid storefront media');
    }
    return StorefrontMedia(
      id: id,
      kind: kind,
      mime: mime,
      dataBase64: data,
      caption: json['caption'] is String ? json['caption'] as String : '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'mime': mime,
        'caption': caption,
        'data_base64': dataBase64,
      };
}

class StorefrontRecord {
  const StorefrontRecord({
    required this.merchantId,
    required this.storeName,
    required this.governorate,
    required this.market,
    required this.locationUrl,
    required this.isOpen,
    required this.ads,
    required this.media,
    this.banner,
    this.updatedAt,
  });
  final String merchantId;
  final String storeName;
  final String governorate;
  final String market;
  final String locationUrl;
  final bool isOpen;
  final StorefrontBanner? banner;
  final List<StorefrontAd> ads;
  final List<StorefrontMedia> media;
  final DateTime? updatedAt;

  factory StorefrontRecord.fromJson(Map<String, dynamic> json) {
    final merchantId = json['merchant_id'];
    if (merchantId is! String || merchantId.isEmpty) {
      throw const FormatException('Invalid storefront merchant');
    }
    final banner = json['banner'];
    final ads = json['ads'];
    final media = json['media'];
    final updated = json['updated_at'];
    return StorefrontRecord(
      merchantId: merchantId,
      storeName:
          json['store_name'] is String ? json['store_name'] as String : '',
      governorate:
          json['governorate'] is String ? json['governorate'] as String : '',
      market: json['market'] is String ? json['market'] as String : '',
      locationUrl:
          json['location_url'] is String ? json['location_url'] as String : '',
      isOpen: json['is_open'] == true,
      banner: banner is Map
          ? StorefrontBanner.fromJson(Map<String, dynamic>.from(banner))
          : null,
      ads: ads is List
          ? ads
              .map((item) =>
                  StorefrontAd.fromJson(Map<String, dynamic>.from(item as Map)))
              .toList(growable: false)
          : const [],
      media: media is List
          ? media
              .map((item) => StorefrontMedia.fromJson(
                  Map<String, dynamic>.from(item as Map)))
              .toList(growable: false)
          : const [],
      updatedAt: updated is String ? DateTime.tryParse(updated) : null,
    );
  }
}

class StorefrontSummary {
  const StorefrontSummary({
    required this.merchantId,
    required this.storeName,
    required this.governorate,
    required this.market,
    required this.isOpen,
    required this.acceptsBookings,
    this.updatedAt,
  });
  final String merchantId;
  final String storeName;
  final String governorate;
  final String market;
  final bool isOpen;
  final bool acceptsBookings;
  final DateTime? updatedAt;

  factory StorefrontSummary.fromJson(Map<String, dynamic> json) {
    final merchantId = json['merchant_id'];
    if (merchantId is! String || merchantId.isEmpty) {
      throw const FormatException('Invalid storefront summary merchant');
    }
    final updated = json['updated_at'];
    return StorefrontSummary(
      merchantId: merchantId,
      storeName:
          json['store_name'] is String ? json['store_name'] as String : '',
      governorate:
          json['governorate'] is String ? json['governorate'] as String : '',
      market: json['market'] is String ? json['market'] as String : '',
      isOpen: json['is_open'] == true,
      acceptsBookings: json['accepts_bookings'] == true,
      updatedAt: updated is String ? DateTime.tryParse(updated) : null,
    );
  }
}

class StorefrontDraft {
  const StorefrontDraft({
    this.storeName = '',
    this.governorate = '',
    this.market = '',
    this.locationUrl = '',
    this.isOpen = false,
    this.banner,
    this.ads = const [],
    this.media = const [],
  });
  final String storeName;
  final String governorate;
  final String market;
  final String locationUrl;
  final bool isOpen;
  final StorefrontBanner? banner;
  final List<StorefrontAd> ads;
  final List<StorefrontMedia> media;

  Map<String, dynamic> toJson() => {
        'store_name': storeName,
        'governorate': governorate,
        'market': market,
        'location_url': locationUrl,
        'is_open': isOpen,
        if (banner != null) 'banner_mime': banner!.mime,
        if (banner != null) 'banner_base64': banner!.base64,
        'ads': ads.map((ad) => ad.toJson()).toList(growable: false),
        'media': media.map((item) => item.toJson()).toList(growable: false),
      };
}
