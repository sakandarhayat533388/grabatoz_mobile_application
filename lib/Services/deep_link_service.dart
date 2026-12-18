import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../Utils/product_link_opener.dart';

/// App Links / Universal Links: a shared GrabAtoZ product link opens the
/// product inside the app when the app is installed.
///
/// Warm links (app already running) open immediately. The cold-start link
/// is kept pending until the splash screen has navigated home, because
/// the splash replaces its route after a few seconds and would otherwise
/// wipe the product screen.
class DeepLinkService {
  DeepLinkService._();

  static String? _pendingLink;
  static String? _lastOpenedLink;
  static DateTime? _lastOpenedAt;

  static Future<void> init() async {
    try {
      final appLinks = AppLinks();
      final initial = await appLinks.getInitialLink();
      if (initial != null) _pendingLink = initial.toString();
      appLinks.uriLinkStream.listen((uri) {
        final link = uri.toString();
        // The initial link can also arrive on the stream; the splash
        // screen opens it via openPendingIfAny, so skip it here.
        if (link == _pendingLink) return;
        _open(link);
      });
    } catch (e) {
      debugPrint('Deep links unavailable: $e');
    }
  }

  /// Called by the splash screen after it navigates home.
  static void openPendingIfAny() {
    final link = _pendingLink;
    _pendingLink = null;
    if (link != null) _open(link);
  }

  static Future<void> _open(String link) async {
    // Guard against the same link being delivered twice in a row.
    final now = DateTime.now();
    if (link == _lastOpenedLink &&
        _lastOpenedAt != null &&
        now.difference(_lastOpenedAt!) < const Duration(seconds: 5)) {
      return;
    }
    _lastOpenedLink = link;
    _lastOpenedAt = now;
    await openProductLinkInApp(link);
  }
}
