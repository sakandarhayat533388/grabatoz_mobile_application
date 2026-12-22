import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../Configs/config.dart';
import '../Controllers/bottomController.dart';
import '../Controllers/language_controller.dart';
import '../Controllers/theme_controller.dart';
import '../Models/event_effects.dart';
import '../Utils/product_link_opener.dart';
import '../Views/Home/Screens/Deals Screen/dealsview.dart';
import '../Views/Home/Screens/Shop Screen/Shop.dart';

/// Seasonal event overlay (particles + decoration + offer card) driven by
/// the `eventEffects` object in the public theme payload.
///
/// Performance contract: when there is no active event, the schedule has
/// ended, or the screen is out of scope, this builds nothing and runs no
/// animation or timer. Particles are capped at 24 across all layers and
/// drawn by a single painter; animation pauses in the background.
class EventOverlay extends StatefulWidget {
  const EventOverlay({super.key});

  /// Current route name, fed from GetMaterialApp's routingCallback.
  /// Unnamed routes (the home shell, pushed via Navigator) report ''.
  static final ValueNotifier<String?> currentRoute =
      ValueNotifier<String?>(null);

  /// True once the splash screen has navigated to the home shell, so the
  /// event does not render over the splash itself.
  static final ValueNotifier<bool> shellReady = ValueNotifier<bool>(false);

  @override
  State<EventOverlay> createState() => _EventOverlayState();
}

class _EventOverlayState extends State<EventOverlay>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final AnimationController _ticker;
  Timer? _boundaryTimer;
  bool _appResumed = true;

  /// The decoration (gift/lantern) shows on its own; tapping it expands
  /// the offer card beside it, and the card's close collapses it back.
  bool _cardExpanded = false;
  final Map<String, ui.Image> _particleImages = {};
  final Set<String> _particleImagesLoading = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // One minute cycle; particle progress derives from elapsed seconds.
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 60),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _boundaryTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (_appResumed) {
      // A newly published event should appear without an app restart.
      if (Get.isRegistered<AppThemeController>()) {
        Get.find<AppThemeController>().refreshIfStale();
      }
      if (mounted) setState(() {});
    } else {
      _ticker.stop();
    }
  }

  bool _screenEligible(EventEffects event, String? route, int tabIndex) {
    final isShell =
        route == null || route == '' || route == '/' || route == '/Home';
    if (isShell) {
      if (!EventOverlay.shellReady.value) return false;
      if (tabIndex == 0) return true; // Home tab: both scopes.
      if (tabIndex == 2) return event.scope == 'all'; // Shop tab.
      return false; // Wishlist, profile, chat stay clear.
    }
    if (route == '/OnboardingScreen') return true; // Country selector.
    if (event.scope != 'all') return false;
    return route == '/NewProductDetails' ||
        route == '/Shop' ||
        route == '/offerDeals';
  }

  void _armBoundaryTimer(EventEffects? event) {
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    if (event == null) return;
    final boundary = event.nextBoundary(DateTime.now());
    if (boundary == null) return;
    final wait = boundary.difference(DateTime.now());
    if (wait.isNegative) return;
    _boundaryTimer = Timer(wait + const Duration(milliseconds: 250), () {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<AppThemeController>()) {
      return const SizedBox.shrink();
    }
    final controller = Get.find<AppThemeController>();
    return Obx(() {
      // Rebuild when the theme or the dismissal state changes.
      controller.theme.value;
      controller.dismissedEventIdentity.value;
      final event = controller.event;
      _armBoundaryTimer(event);
      if (event == null || !event.withinSchedule(DateTime.now())) {
        _ticker.stop();
        return const SizedBox.shrink();
      }
      return ValueListenableBuilder<bool>(
        valueListenable: EventOverlay.shellReady,
        builder: (context, _, __) {
          return ValueListenableBuilder<String?>(
            valueListenable: EventOverlay.currentRoute,
            builder: (context, route, _) {
              return GetBuilder<BottomNavigationController>(
                builder: (nav) {
                  if (!_screenEligible(event, route, nav.tabIndex)) {
                    _ticker.stop();
                    return const SizedBox.shrink();
                  }
                  return _buildOverlay(context, controller, event);
                },
              );
            },
          );
        },
      );
    });
  }

  Widget _buildOverlay(
    BuildContext context,
    AppThemeController controller,
    EventEffects event,
  ) {
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    final showParticles =
        event.hasParticles && !reducedMotion && _appResumed;
    if (showParticles) {
      if (!_ticker.isAnimating) _ticker.repeat();
    } else {
      _ticker.stop();
    }
    final showCard = event.hasCard && !controller.eventCardDismissed;
    if (!showParticles && !showCard) return const SizedBox.shrink();

    return Stack(
      children: [
        if (showParticles)
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _ParticlePainter(
                      layers: event.layers,
                      progress: _ticker,
                      images: _particleImages,
                      onNeedImage: _loadParticleImage,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (showCard)
          PositionedDirectional(
            start: 12,
            bottom: MediaQuery.of(context).padding.bottom + 84,
            child: _EventCard(
              event: event,
              ticker: _ticker,
              reducedMotion: reducedMotion,
              expanded: _cardExpanded,
              onToggle: () =>
                  setState(() => _cardExpanded = !_cardExpanded),
              onClose: () {
                if (event.showDecoration) {
                  setState(() => _cardExpanded = false);
                } else {
                  controller.dismissEventCard();
                }
              },
              onTapLink: () => _openLink(event.link),
            ),
          ),
      ],
    );
  }

  void _loadParticleImage(String url) {
    final resolved = resolveEventImageUrl(url);
    if (resolved.isEmpty ||
        _particleImages.containsKey(resolved) ||
        _particleImagesLoading.contains(resolved)) {
      return;
    }
    _particleImagesLoading.add(resolved);
    final stream = NetworkImage(resolved).resolve(const ImageConfiguration());
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        _particleImages[resolved] = info.image;
        _particleImagesLoading.remove(resolved);
        stream.removeListener(listener);
        if (mounted) setState(() {});
      },
      onError: (_, __) {
        _particleImagesLoading.remove(resolved);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
  }

  Future<void> _openLink(String rawLink) async {
    final link = _validLink(rawLink) ?? '/offers/special-offers';
    final uri = Uri.parse(link);
    var segments = uri.pathSegments;
    if (segments.isNotEmpty &&
        (segments.first == 'ae-en' || segments.first == 'ae-ar')) {
      segments = segments.sublist(1);
    }
    // Product links open inside the app.
    if (segments.length >= 2 && segments.first == 'product') {
      if (await openProductLinkInApp('${Configss.websiteUrl}$link')) return;
    }
    if (segments.isNotEmpty && segments.first == 'offers') {
      Get.to(
        () => offerDeals(
          slug: segments.length >= 2 ? segments[1] : null,
        ),
        preventDuplicates: false,
      );
      return;
    }
    if (segments.isNotEmpty && segments.first == 'shop') {
      Get.to(
        () => Shop(id: '2', parentType: '', displayTitle: 'shop_all_products'.tr),
        preventDuplicates: false,
      );
      return;
    }
    // Website fallback, keeping or adding the storefront locale prefix.
    final hasLocale = uri.pathSegments.isNotEmpty &&
        (uri.pathSegments.first == 'ae-en' ||
            uri.pathSegments.first == 'ae-ar');
    var isArabic = false;
    if (Get.isRegistered<LanguageController>()) {
      isArabic = Get.find<LanguageController>().isArabic;
    }
    final path = hasLocale
        ? uri.path
        : '/${isArabic ? 'ae-ar' : 'ae-en'}${uri.path}';
    final url = Uri.parse('${Configss.websiteUrl}$path')
        .replace(query: uri.query.isEmpty ? null : uri.query,
            fragment: uri.fragment.isEmpty ? null : uri.fragment);
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  /// Accepts a single-leading-slash internal path; rejects
  /// protocol-relative URLs, backslashes, whitespace and controls.
  String? _validLink(String raw) {
    final link = raw.trim();
    if (link.isEmpty || !link.startsWith('/') || link.startsWith('//')) {
      return null;
    }
    if (link.contains('\\') ||
        link.contains(RegExp(r'[\s\x00-\x1F\x7F]'))) {
      return null;
    }
    return link;
  }
}

/// Resolves event image URLs: `/uploads/…` against the API host, other
/// root-relative paths against the website, absolute URLs as supplied.
String resolveEventImageUrl(String raw) {
  final url = raw.trim();
  if (url.isEmpty) return '';
  if (url.startsWith('/uploads/')) return '${Configss.baseUrl}$url';
  if (url.startsWith('/')) return '${Configss.websiteUrl}$url';
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  return '';
}

class _EventCard extends StatelessWidget {
  final EventEffects event;
  final Animation<double> ticker;
  final bool reducedMotion;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onClose;
  final VoidCallback onTapLink;

  const _EventCard({
    required this.event,
    required this.ticker,
    required this.reducedMotion,
    required this.expanded,
    required this.onToggle,
    required this.onClose,
    required this.onTapLink,
  });

  String _pick(bool arabic, String ar, String en) =>
      arabic && ar.trim().isNotEmpty ? ar : en;

  Widget _artwork(double size) {
    switch (event.resolvedArtwork) {
      case 'lantern':
        return SvgPicture.asset(
          'assets/images/event-lantern.svg',
          width: size,
          height: size,
        );
      case 'custom':
        final url = resolveEventImageUrl(event.artworkUrl);
        if (url.isNotEmpty) {
          return Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _gifts(size),
          );
        }
        return _gifts(size);
      default:
        return _gifts(size);
    }
  }

  // The gift artwork is stored base64-encoded in the repo (the push
  // tooling is text-only), so it is decoded once and cached.
  static Uint8List? _giftsBytes;

  Widget _gifts(double size) {
    final cached = _giftsBytes;
    if (cached != null) {
      return Image.memory(cached,
          width: size, height: size, fit: BoxFit.contain);
    }
    return FutureBuilder<String>(
      future: rootBundle.loadString('assets/images/event-gifts.png'),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return SizedBox(width: size, height: size);
        try {
          _giftsBytes = base64Decode(snapshot.data!.trim());
        } catch (_) {
          return SizedBox(width: size, height: size);
        }
        return Image.memory(_giftsBytes!,
            width: size, height: size, fit: BoxFit.contain);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    var isArabic = false;
    if (Get.isRegistered<LanguageController>()) {
      isArabic = Get.find<LanguageController>().isArabic;
    }
    final scale = (event.decorationSize / 160).clamp(0.5, 1.625);
    final artworkSize = 72.0 * scale;
    final title = _pick(isArabic, event.titleAr, event.title);
    final message = _pick(isArabic, event.messageAr, event.message);
    final button = _pick(isArabic, event.buttonTextAr, event.buttonText);
    final compact = MediaQuery.of(context).size.width < 380;

    Widget card = Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (event.showDecoration)
            GestureDetector(
              onTap: event.showOffer ? onToggle : null,
              child: _artwork(artworkSize),
            ),
          if (event.showOffer && (expanded || !event.showDecoration))
            Container(
              constraints: BoxConstraints(maxWidth: 230 * scale),
              margin: const EdgeInsetsDirectional.only(start: 8),
              padding: EdgeInsets.all(12 * scale),
              decoration: BoxDecoration(
                color: event.color,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15 * scale,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: onClose,
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(Icons.close,
                              size: 18, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                  if (message.isNotEmpty && !compact) ...[
                    const SizedBox(height: 4),
                    Text(
                      message,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 12.5 * scale,
                      ),
                    ),
                  ],
                  if (button.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    ElevatedButton(
                      onPressed: onTapLink,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: event.accent,
                        foregroundColor: event.color,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: Text(
                        button,
                        style: TextStyle(
                          fontSize: 13 * scale,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );

    if (reducedMotion || event.entrance == 'none') return card;
    if (event.entrance == 'float') {
      return AnimatedBuilder(
        animation: ticker,
        builder: (context, child) {
          final dy = math.sin(ticker.value * math.pi * 2 * 15) * 5;
          return Transform.translate(offset: Offset(0, dy), child: child);
        },
        child: card,
      );
    }
    // drop-left (default): falls in from above, settling from the left.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) {
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(-50 * (1 - t), -140 * (1 - t)),
            child: child,
          ),
        );
      },
      child: card,
    );
  }
}

class _Particle {
  final EventParticleLayer layer;
  final double seedX;
  final double phase;
  final double sizeFactor;
  final double swayPhase;

  const _Particle(
      this.layer, this.seedX, this.phase, this.sizeFactor, this.swayPhase);
}

class _ParticlePainter extends CustomPainter {
  final List<EventParticleLayer> layers;
  final Animation<double> progress;
  final Map<String, ui.Image> images;
  final void Function(String url) onNeedImage;

  _ParticlePainter({
    required this.layers,
    required this.progress,
    required this.images,
    required this.onNeedImage,
  })  : _cachedParticles = _buildParticles(layers),
        super(repaint: progress);

  static const int _budget = 24;

  /// Computed once per layer configuration, not on every frame.
  final List<_Particle> _cachedParticles;

  static List<_Particle> _buildParticles(List<EventParticleLayer> layers) {
    final totalDensity =
        layers.fold<int>(0, (sum, layer) => sum + layer.density);
    if (totalDensity == 0) return const [];
    final particles = <_Particle>[];
    var seed = 42;
    double nextRandom() {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return seed / 0x7fffffff;
    }

    for (final layer in layers) {
      var count = (layer.density / totalDensity * _budget).round();
      if (count < 1) count = 1;
      for (var i = 0; i < count && particles.length < _budget; i++) {
        particles.add(_Particle(
          layer,
          nextRandom(),
          nextRandom(),
          0.6 + nextRandom() * 0.7,
          nextRandom() * math.pi * 2,
        ));
      }
    }
    return particles;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final elapsedSeconds = progress.value * 60;
    for (final particle in _cachedParticles) {
      final layer = particle.layer;
      final cycle = (elapsedSeconds / layer.speed + particle.phase) % 1.0;
      final drift = switch (layer.direction) {
        'left' => -0.18,
        'right' => 0.18,
        _ => 0.0,
      };
      final rising = layer.direction == 'up';
      final yProgress = rising ? 1 - cycle : cycle;
      final sway = math.sin(elapsedSeconds * 0.9 + particle.swayPhase) * 14;
      final x = ((particle.seedX + drift * cycle) % 1.0) * size.width + sway;
      final y = yProgress * (size.height + 80) - 40;
      final baseSize = layer.size * particle.sizeFactor;
      final color = layer.color ?? Colors.white;
      final fade = (math.sin(cycle * math.pi)).clamp(0.15, 1.0);

      switch (layer.type) {
        case 'snow':
          canvas.drawCircle(
            Offset(x, y),
            baseSize * 0.16,
            Paint()..color = Colors.white.withValues(alpha: 0.85 * fade),
          );
        case 'confetti':
          final paint = Paint()
            ..color = _confettiColor(particle, color)
                .withValues(alpha: 0.9 * fade);
          canvas.save();
          canvas.translate(x, y);
          canvas.rotate(elapsedSeconds * 1.5 + particle.swayPhase);
          canvas.drawRect(
            Rect.fromCenter(
                center: Offset.zero,
                width: baseSize * 0.32,
                height: baseSize * 0.18),
            paint,
          );
          canvas.restore();
        case 'sparkles':
          _drawSparkle(canvas, Offset(x, y), baseSize * 0.5,
              color.withValues(alpha: fade));
        case 'hearts':
          _drawHeart(canvas, Offset(x, y), baseSize * 0.55,
              const Color(0xFFE75480).withValues(alpha: 0.9 * fade));
        case 'petals':
          canvas.save();
          canvas.translate(x, y);
          canvas.rotate(elapsedSeconds * 0.8 + particle.swayPhase);
          canvas.drawOval(
            Rect.fromCenter(
                center: Offset.zero,
                width: baseSize * 0.55,
                height: baseSize * 0.3),
            Paint()
              ..color =
                  const Color(0xFFF4A7C3).withValues(alpha: 0.85 * fade),
          );
          canvas.restore();
        case 'bubbles':
          canvas.drawCircle(
            Offset(x, y),
            baseSize * 0.32,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = color.withValues(alpha: 0.7 * fade),
          );
        case 'image':
          final resolved = resolveEventImageUrl(layer.imageUrl);
          final image = images[resolved];
          if (image == null) {
            if (resolved.isNotEmpty) onNeedImage(layer.imageUrl);
            _drawEmoji(canvas, Offset(x, y), baseSize, '✨', fade);
          } else {
            paintImage(
              canvas: canvas,
              rect: Rect.fromCenter(
                  center: Offset(x, y), width: baseSize, height: baseSize),
              image: image,
              opacity: fade,
              fit: BoxFit.contain,
            );
          }
        case 'gifts':
          _drawEmoji(canvas, Offset(x, y), baseSize, '🎁', fade);
        default: // emoji
          _drawEmoji(canvas, Offset(x, y), baseSize, layer.emoji, fade);
      }
    }
  }

  Color _confettiColor(_Particle particle, Color base) {
    const palette = [
      Color(0xFFEF4444),
      Color(0xFFF59E0B),
      Color(0xFF84CC16),
      Color(0xFF3B82F6),
      Color(0xFFEC4899),
    ];
    final index =
        (particle.seedX * palette.length).floor() % palette.length;
    return palette[index];
  }

  void _drawSparkle(Canvas canvas, Offset center, double radius, Color color) {
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final angle = i * math.pi / 4;
      final r = i.isEven ? radius : radius * 0.32;
      final point = Offset(
        center.dx + math.cos(angle) * r,
        center.dy + math.sin(angle) * r,
      );
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawHeart(Canvas canvas, Offset center, double size, Color color) {
    final path = Path()
      ..moveTo(center.dx, center.dy + size * 0.35)
      ..cubicTo(
        center.dx - size,
        center.dy - size * 0.25,
        center.dx - size * 0.45,
        center.dy - size,
        center.dx,
        center.dy - size * 0.35,
      )
      ..cubicTo(
        center.dx + size * 0.45,
        center.dy - size,
        center.dx + size,
        center.dy - size * 0.25,
        center.dx,
        center.dy + size * 0.35,
      );
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawEmoji(
      Canvas canvas, Offset center, double size, String emoji, double fade) {
    final painter = TextPainter(
      text: TextSpan(
        text: emoji,
        style: TextStyle(fontSize: size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.saveLayer(
      Rect.fromCenter(center: center, width: size * 2, height: size * 2),
      Paint()..color = Colors.white.withValues(alpha: fade),
    );
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ParticlePainter oldDelegate) =>
      oldDelegate.layers != layers || oldDelegate.images != images;
}
