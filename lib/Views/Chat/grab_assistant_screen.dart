import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../Configs/config.dart';
import '../../Utils/appcolors.dart';
import '../../Utils/product_link_opener.dart';

/// Grab Assistant chat — native screen for the same AI agent as the website.
///
/// Talks to the agent API directly (GET /config, POST /chat) with plain
/// app requests (no Origin/Referer headers); the platform treats those as
/// the native app and allows them. Product links in replies open the
/// product inside the app; other links open externally.
class GrabAssistantScreen extends StatefulWidget {
  const GrabAssistantScreen({super.key});

  @override
  State<GrabAssistantScreen> createState() => _GrabAssistantScreenState();
}

class _ChatMessage {
  final String role; // 'v' visitor, 'a' assistant, 'e' error
  final String text;
  final String? whatsapp;

  const _ChatMessage(this.role, this.text, {this.whatsapp});

  Map<String, dynamic> toJson() => {
        'r': role,
        't': text,
        if (whatsapp != null) 'w': whatsapp,
      };

  factory _ChatMessage.fromJson(Map<String, dynamic> json) => _ChatMessage(
        (json['r'] ?? 'a').toString(),
        (json['t'] ?? '').toString(),
        whatsapp: json['w']?.toString(),
      );
}

class _GrabAssistantScreenState extends State<GrabAssistantScreen> {
  static const String _sessionKey = 'grab_assistant_session';
  static const String _messagesKey = 'grab_assistant_messages';
  static const String _atKey = 'grab_assistant_at';
  static const int _keepMs = 7 * 24 * 3600 * 1000; // fresh chat after a week

  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();

  // Agent config (defaults from the live website agent; refreshed at runtime
  // from GET /config so dashboard changes appear in the app).
  String _name = 'Grabatoz Assistant';
  String _subtitle = "Live Support · We're always ready to help";
  String _greeting = 'Hi! 👋 How can I help you today?';
  Color _color = const Color(0xFF83CC14);
  List<String> _suggestions = const [
    'What do you sell?',
    'Do you deliver?',
    'Talk to a person',
  ];
  String _whatsapp = 'https://wa.me/971505033860';
  int _maxMessage = 1000;

  String _session = '';
  List<_ChatMessage> _messages = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadHistory();
    _fetchConfig();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final at = prefs.getInt(_atKey) ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - at > _keepMs) {
      await prefs.remove(_sessionKey);
      await prefs.remove(_messagesKey);
      await prefs.remove(_atKey);
      return;
    }
    final raw = prefs.getString(_messagesKey);
    if (!mounted) return;
    setState(() {
      _session = prefs.getString(_sessionKey) ?? '';
      if (raw != null) {
        try {
          final list = jsonDecode(raw) as List<dynamic>;
          _messages = list
              .whereType<Map<String, dynamic>>()
              .map(_ChatMessage.fromJson)
              .toList();
        } catch (_) {
          _messages = [];
        }
      }
    });
    _scrollToBottom(jump: true);
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed =
        _messages.length > 60 ? _messages.sublist(_messages.length - 60) : _messages;
    await prefs.setString(_sessionKey, _session);
    await prefs.setString(
        _messagesKey, jsonEncode(trimmed.map((m) => m.toJson()).toList()));
    await prefs.setInt(_atKey, DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> _fetchConfig() async {
    try {
      final response = await http
          .get(Uri.parse('${Configss.assistantApiBase}/config'))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return;
      final cfg = jsonDecode(response.body);
      if (cfg is! Map<String, dynamic> || !mounted) return;
      setState(() {
        _name = (cfg['name'] ?? _name).toString();
        _subtitle = (cfg['subtitle'] ?? _subtitle).toString();
        _greeting = (cfg['greeting'] ?? _greeting).toString();
        _whatsapp = (cfg['whatsapp'] ?? _whatsapp).toString();
        _maxMessage = (cfg['max_message'] as num?)?.toInt() ?? _maxMessage;
        final color = _parseColor(cfg['color']?.toString());
        if (color != null) _color = color;
        final suggestions = cfg['suggestions'];
        if (suggestions is List && suggestions.isNotEmpty) {
          _suggestions =
              suggestions.map((s) => s.toString()).toList(growable: false);
        }
      });
    } catch (_) {
      // Keep built-in defaults; chat send handles its own errors.
    }
  }

  Color? _parseColor(String? hex) {
    if (hex == null) return null;
    final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex.trim());
    if (match == null) return null;
    return Color(int.parse('FF${match.group(1)}', radix: 16));
  }

  void _scrollToBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (jump) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut);
      }
    });
  }

  Future<void> _send(String rawText) async {
    var text = rawText.trim();
    if (text.isEmpty || _busy) return;
    if (text.length > _maxMessage) text = text.substring(0, _maxMessage);

    setState(() {
      _messages = _messages.where((m) => m.role != 'e').toList();
      _messages.add(_ChatMessage('v', text));
      _busy = true;
    });
    _input.clear();
    _saveHistory();
    _scrollToBottom();

    try {
      final response = await http
          .post(
            Uri.parse('${Configss.assistantApiBase}/chat'),
            // Plain app request: no Origin/Referer headers (the platform
            // treats header-less requests as the native app and allows
            // them; a fake Origin would be blocked again).
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'message': text,
              if (_session.isNotEmpty) 'session': _session,
            }),
          )
          .timeout(const Duration(seconds: 60));
      final data = jsonDecode(response.body);
      if (!mounted) return;
      if (response.statusCode == 200 &&
          data is Map<String, dynamic> &&
          (data['reply'] ?? '').toString().isNotEmpty) {
        setState(() {
          if (data['session'] != null) _session = data['session'].toString();
          _messages.add(_ChatMessage('a', data['reply'].toString(),
              whatsapp: data['whatsapp']?.toString()));
          _busy = false;
        });
      } else {
        final error =
            data is Map<String, dynamic> ? data['error'] : null;
        final code = error is Map ? error['code']?.toString() : null;
        if (code == 'chat_full') _session = '';
        _failSend(
          text,
          code == 'website_not_allowed'
              ? 'chat_unavailable'.tr
              : ((error is Map ? error['message']?.toString() : null) ??
                  'chat_unavailable'.tr),
        );
      }
    } catch (_) {
      if (!mounted) return;
      _failSend(text, 'chat_unavailable'.tr);
    }
    _saveHistory();
    _scrollToBottom();
  }

  // Like the website widget: give the text back and show an error bubble
  // with a WhatsApp fallback so the customer can still reach support.
  void _failSend(String text, String errorText) {
    setState(() {
      _messages.removeLast();
      _messages.add(_ChatMessage('e', errorText, whatsapp: _whatsapp));
      _busy = false;
    });
    _input.text = text;
    _input.selection =
        TextSelection.fromPosition(TextPosition(offset: text.length));
  }

  Future<void> _resetChat() async {
    if (_busy) return;
    setState(() {
      _session = '';
      _messages = [];
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionKey);
    await prefs.remove(_messagesKey);
    await prefs.remove(_atKey);
  }

  Future<void> _openExternal(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['https', 'http', 'tel', 'mailto'].contains(uri.scheme)) {
      return;
    }
    // Product links open inside the app, not on the website. Anything
    // else (or a product that fails to load) opens externally as before.
    if (await openProductLinkInApp(value)) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  // Plain text -> spans: tappable links and *bold* / **bold**, like the
  // website widget. Everything else stays literal text.
  List<TextSpan> _spans(String text, TextStyle base, Color linkColor) {
    final spans = <TextSpan>[];
    final pattern = RegExp(
        r'(https?:\/\/[^\s<]+[^\s<.,;:!?)\]"])|(\*\*[^*\n]+\*\*)|(\*[^*\n<>]+\*)');
    var start = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > start) {
        spans.add(TextSpan(text: text.substring(start, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('http')) {
        spans.add(TextSpan(
          text: token,
          style: base.copyWith(
              color: linkColor, decoration: TextDecoration.underline),
          recognizer: TapGestureRecognizer()
            ..onTap = () => _openExternal(token),
        ));
      } else {
        final inner =
            token.startsWith('**') ? token.substring(2, token.length - 2) : token.substring(1, token.length - 1);
        spans.add(TextSpan(
            text: inner,
            style: base.copyWith(fontWeight: FontWeight.bold)));
      }
      start = match.end;
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start)));
    }
    return spans;
  }

  Widget _bubble(_ChatMessage message) {
    final isVisitor = message.role == 'v';
    final isError = message.role == 'e';
    final bg = isVisitor ? _color : Colors.white;
    final fg = isVisitor ? Colors.white : kSecondaryColor;
    final baseStyle = TextStyle(color: fg, fontSize: 14, height: 1.35);

    return Align(
      alignment:
          isVisitor ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Container(
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: isVisitor
              ? null
              : Border.all(
                  color: isError ? Colors.red.shade200 : Colors.grey.shade300),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text.rich(TextSpan(
                style: baseStyle,
                children: _spans(message.text, baseStyle,
                    isVisitor ? Colors.white : _color))),
            if (message.whatsapp != null && message.whatsapp!.isNotEmpty) ...[
              const SizedBox(height: 8),
              InkWell(
                onTap: () => _openExternal(message.whatsapp!),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF25D366),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.chat, size: 16, color: Colors.white),
                      const SizedBox(width: 6),
                      Text('chat_whatsapp'.tr,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visitorSaid = _messages.any((m) => m.role == 'v');

    return Scaffold(
      backgroundColor: const Color(0xFFF6F7F9),
      appBar: AppBar(
        backgroundColor: _color,
        foregroundColor: Colors.white,
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Image.network(
                  Configss.assistantLogoUrl,
                  errorBuilder: (context, error, stackTrace) =>
                      Icon(Icons.chat_bubble_outline, color: _color, size: 20),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_name,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  Text(_subtitle,
                      style: const TextStyle(fontSize: 11),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'chat_new_chat'.tr,
            onPressed: _resetChat,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.symmetric(vertical: 10),
                children: [
                  _bubble(_ChatMessage('a', _greeting)),
                  if (!visitorSaid && _suggestions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _suggestions
                            .map((s) => ActionChip(
                                  label: Text(s),
                                  backgroundColor: Colors.white,
                                  side: BorderSide(color: _color),
                                  labelStyle: TextStyle(color: _color),
                                  onPressed:
                                      _busy ? null : () => _send(s),
                                ))
                            .toList(),
                      ),
                    ),
                  ..._messages.map(_bubble),
                  if (_busy)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: const _TypingDots(),
                      ),
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 6,
                    offset: const Offset(0, -1),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: _maxMessage,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _send,
                      decoration: InputDecoration(
                        hintText: 'chat_input_hint'.tr,
                        counterText: '',
                        filled: true,
                        fillColor: const Color(0xFFF1F3F5),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: _busy ? Colors.grey.shade400 : _color,
                    shape: const CircleBorder(),
                    child: IconButton(
                      icon: const Icon(Icons.send, color: Colors.white),
                      onPressed: _busy ? null : () => _send(_input.text),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final phase = (_controller.value * 3 - i).clamp(0.0, 1.0);
            final opacity = 0.25 + 0.75 * (phase < 0.5 ? phase * 2 : 2 - phase * 2);
            return Container(
              width: 7,
              height: 7,
              margin: EdgeInsets.only(right: i == 2 ? 0 : 4),
              decoration: BoxDecoration(
                color: Colors.grey.shade600.withValues(alpha: opacity),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      },
    );
  }
}
