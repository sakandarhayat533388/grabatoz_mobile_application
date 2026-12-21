import 'dart:convert';

import 'package:flutter/material.dart';

import 'app_theme.dart' show parseHexColor;

/// Seasonal event published from Website Appearance → Event Effects,
/// delivered inside the public `/api/theme` payload as `eventEffects`.
///
/// Rendering rules (from the integration doc): show only when the theme
/// is enabled, the event is enabled, the schedule allows it, and the
/// current screen is in scope. `showOnMobile` is legacy and ignored.
class EventParticleLayer {
  final String type;
  final String direction;
  final int density;
  final double size;
  final double speed;
  final Color? color;
  final String emoji;
  final String imageUrl;

  const EventParticleLayer({
    required this.type,
    required this.direction,
    required this.density,
    required this.size,
    required this.speed,
    required this.color,
    required this.emoji,
    required this.imageUrl,
  });

  static const supportedTypes = {
    'snow',
    'confetti',
    'sparkles',
    'gifts',
    'hearts',
    'petals',
    'bubbles',
    'emoji',
    'image',
  };
}

class EventEffects {
  final bool enabled;
  final String preset;
  final String scope; // 'home' | 'all'
  final String startsAt;
  final String endsAt;
  final bool showDecoration;
  final bool showOffer;
  final String title;
  final String titleAr;
  final String message;
  final String messageAr;
  final String buttonText;
  final String buttonTextAr;
  final String link;
  final Color color;
  final Color accent;
  final String artwork; // 'preset' | 'gifts' | 'lantern' | 'custom'
  final String artworkUrl;
  final int decorationSize;
  final String entrance; // 'drop-left' | 'float' | 'none'
  final List<EventParticleLayer> layers;

  /// Stable identity of the active configuration (savedEvents excluded),
  /// used for session dismissal: a newly published event shows again,
  /// library-only edits do not.
  final String identity;

  const EventEffects({
    required this.enabled,
    required this.preset,
    required this.scope,
    required this.startsAt,
    required this.endsAt,
    required this.showDecoration,
    required this.showOffer,
    required this.title,
    required this.titleAr,
    required this.message,
    required this.messageAr,
    required this.buttonText,
    required this.buttonTextAr,
    required this.link,
    required this.color,
    required this.accent,
    required this.artwork,
    required this.artworkUrl,
    required this.decorationSize,
    required this.entrance,
    required this.layers,
    required this.identity,
  });

  /// Preset artwork + color fallbacks (saved animation/copy always win).
  static const _presets = {
    'winter': ('gifts', '#174963', '#baddea'),
    'christmas': ('gifts', '#822b35', '#f1ce87'),
    'newyear': ('gifts', '#252745', '#edce8f'),
    'ramadan': ('lantern', '#194b44', '#edd095'),
    'eid': ('lantern', '#55346b', '#f0d091'),
    'sale': ('gifts', '#34551c', '#d8edac'),
    'custom': ('gifts', '#614196', '#f1ce87'),
  };

  String get resolvedArtwork {
    if (artwork == 'gifts' || artwork == 'lantern' || artwork == 'custom') {
      return artwork;
    }
    return _presets[preset]?.$1 ?? 'gifts';
  }

  bool get hasCard => showOffer || showDecoration;
  bool get hasParticles => layers.isNotEmpty;

  /// Schedule check: startsAt inclusive, endsAt exclusive, empty = open.
  /// Unparseable or inverted ranges suppress the event.
  bool withinSchedule(DateTime now) {
    if (!enabled) return false;
    final start = startsAt.isEmpty ? null : DateTime.tryParse(startsAt);
    final end = endsAt.isEmpty ? null : DateTime.tryParse(endsAt);
    if (startsAt.isNotEmpty && start == null) return false;
    if (endsAt.isNotEmpty && end == null) return false;
    if (start != null && end != null && !end.isAfter(start)) return false;
    return (start == null || !now.isBefore(start)) &&
        (end == null || now.isBefore(end));
  }

  /// Next instant at which visibility can change on its own, if any.
  DateTime? nextBoundary(DateTime now) {
    final start = startsAt.isEmpty ? null : DateTime.tryParse(startsAt);
    final end = endsAt.isEmpty ? null : DateTime.tryParse(endsAt);
    if (start != null && now.isBefore(start)) return start;
    if (end != null && now.isBefore(end)) return end;
    return null;
  }

  static String _str(dynamic v) => v is String ? v : '';
  static int _int(dynamic v, int fallback) =>
      v is num ? v.round() : (int.tryParse('${v ?? ''}') ?? fallback);
  static double _double(dynamic v, double fallback) =>
      v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? fallback);

  static EventEffects? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final json = Map<String, dynamic>.from(raw);

    final preset = _str(json['preset']);
    final presetDefaults = _presets[preset] ?? _presets['custom']!;
    final accent =
        parseHexColor(_str(json['accent'])) ?? parseHexColor(presetDefaults.$3)!;
    final color =
        parseHexColor(_str(json['color'])) ?? parseHexColor(presetDefaults.$2)!;

    // Primary particle layer from the top-level animation fields.
    final layers = <EventParticleLayer>[];
    final animation = _str(json['animation']);
    if (animation.isNotEmpty &&
        animation != 'none' &&
        EventParticleLayer.supportedTypes.contains(animation)) {
      layers.add(EventParticleLayer(
        type: animation,
        direction: _str(json['direction']).isEmpty
            ? 'left'
            : _str(json['direction']),
        density: _str(json['intensity']) == 'medium' ? 40 : 22,
        size: _double(json['particleSize'], 28).clamp(8, 80),
        speed: _double(json['speed'], 14).clamp(5, 40),
        color: accent,
        emoji: _str(json['particleEmoji']).isEmpty
            ? '✨'
            : _str(json['particleEmoji']),
        imageUrl: _str(json['particleImageUrl']),
      ));
    }
    final rawLayers = json['layers'];
    if (rawLayers is List) {
      for (final entry in rawLayers) {
        if (entry is! Map) continue;
        final layer = Map<String, dynamic>.from(entry);
        final type = _str(layer['type']);
        if (!EventParticleLayer.supportedTypes.contains(type)) continue;
        layers.add(EventParticleLayer(
          type: type,
          direction:
              _str(layer['direction']).isEmpty ? 'down' : _str(layer['direction']),
          density: _int(layer['density'], 10).clamp(1, 40),
          size: _double(layer['size'], 18).clamp(8, 80),
          speed: _double(layer['speed'], 17).clamp(5, 40),
          color: parseHexColor(_str(layer['color'])) ?? accent,
          emoji: _str(layer['emoji']).isEmpty ? '✨' : _str(layer['emoji']),
          imageUrl: _str(layer['imageUrl']),
        ));
      }
    }

    // Identity: normalized active config without the admin library.
    final identityMap = Map<String, dynamic>.from(json)..remove('savedEvents');
    final sortedKeys = identityMap.keys.toList()..sort();
    final identity = jsonEncode({
      for (final k in sortedKeys) k: identityMap[k],
    });

    return EventEffects(
      enabled: json['enabled'] == true,
      preset: preset,
      scope: _str(json['scope']) == 'home' ? 'home' : 'all',
      startsAt: _str(json['startsAt']),
      endsAt: _str(json['endsAt']),
      showDecoration: json['showDecoration'] == true,
      showOffer: json['showOffer'] == true,
      title: _str(json['title']),
      titleAr: _str(json['titleAr']),
      message: _str(json['message']),
      messageAr: _str(json['messageAr']),
      buttonText: _str(json['buttonText']),
      buttonTextAr: _str(json['buttonTextAr']),
      link: _str(json['link']),
      color: color,
      accent: accent,
      artwork: _str(json['artwork']).isEmpty ? 'preset' : _str(json['artwork']),
      artworkUrl: _str(json['artworkUrl']),
      decorationSize: _int(json['decorationSize'], 160).clamp(80, 260),
      entrance: _str(json['entrance']),
      layers: layers,
      identity: identity,
    );
  }
}
