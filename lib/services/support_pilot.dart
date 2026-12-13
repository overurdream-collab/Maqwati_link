import 'package:flutter/foundation.dart';

/// This pilot never ships in release builds. Do not append account information.
Uri? supportPilotUri(String configured, {bool release = kReleaseMode}) {
  if (release) return null;
  final uri = Uri.tryParse(configured);
  if (uri == null ||
      uri.scheme != 'http' ||
      uri.host != '127.0.0.1' ||
      !uri.hasPort ||
      uri.port < 1024 ||
      uri.port > 65535 ||
      uri.authority != '127.0.0.1:${uri.port}' ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path != '/support') {
    return null;
  }
  return uri;
}
