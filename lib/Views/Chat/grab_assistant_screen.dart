import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../Configs/config.dart';
import '../../Utils/appcolors.dart';

/// Grab Assistant chat — the same AI agent as the website.
///
/// The agent only answers on approved website origins (grabatoz.ae), so the
/// app opens the hosted chat page (Configss.assistantChatPage), which embeds
/// the agent widget full-screen. The page talks back through the
/// 'GrabAssistantBridge' JavaScript channel: {type: 'close'} pops this
/// screen, {type: 'openUrl', url: ...} opens links (incl. WhatsApp) in the
/// system browser/app.
class GrabAssistantScreen extends StatefulWidget {
  const GrabAssistantScreen({super.key});

  @override
  State<GrabAssistantScreen> createState() => _GrabAssistantScreenState();
}

class _GrabAssistantScreenState extends State<GrabAssistantScreen> {
  InAppWebViewController? _controller;
  double _progress = 0;
  bool _hasError = false;

  // The hosted page expects window.GrabAssistantBridge.postMessage(...);
  // flutter_inappwebview exposes callHandler instead, so shim it before the
  // page's own script runs.
  static const String _bridgeShim = '''
    window.GrabAssistantBridge = {
      postMessage: function (message) {
        if (window.flutter_inappwebview) {
          window.flutter_inappwebview.callHandler('GrabAssistantBridge', message);
        }
      }
    };
  ''';

  Future<void> _openExternal(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['https', 'http', 'tel', 'mailto'].contains(uri.scheme)) {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _onBridgeMessage(List<dynamic> args) {
    if (args.isEmpty || !mounted) return;
    try {
      final event = jsonDecode(args.first.toString());
      if (event is! Map<String, dynamic>) return;
      if (event['type'] == 'close') {
        Navigator.of(context).maybePop();
      } else if (event['type'] == 'openUrl' && event['url'] is String) {
        _openExternal(event['url'] as String);
      }
    } catch (_) {
      // Ignore malformed bridge messages.
    }
  }

  bool _isChatPage(Uri uri) {
    return uri.scheme == 'https' &&
        (uri.host == 'www.grabatoz.ae' || uri.host == 'grabatoz.ae') &&
        uri.path == '/app-assistant.html';
  }

  void _showError() {
    if (!mounted) return;
    setState(() {
      _hasError = true;
      _progress = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kPrimaryColor,
        foregroundColor: Colors.white,
        title: Text('chat_title'.tr),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            InAppWebView(
              initialUrlRequest:
                  URLRequest(url: WebUri(Configss.assistantChatPage)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                useShouldOverrideUrlLoading: true,
              ),
              initialUserScripts: UnmodifiableListView([
                UserScript(
                  source: _bridgeShim,
                  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                ),
              ]),
              onWebViewCreated: (controller) {
                _controller = controller;
                controller.addJavaScriptHandler(
                  handlerName: 'GrabAssistantBridge',
                  callback: _onBridgeMessage,
                );
              },
              shouldOverrideUrlLoading: (controller, navigationAction) async {
                final uri = navigationAction.request.url;
                if (uri == null) return NavigationActionPolicy.ALLOW;
                if (_isChatPage(uri) ||
                    uri.scheme == 'about' ||
                    uri.scheme == 'data' ||
                    uri.scheme == 'blob') {
                  return NavigationActionPolicy.ALLOW;
                }
                // Product links, WhatsApp, etc. open outside the chat.
                await _openExternal(uri.toString());
                return NavigationActionPolicy.CANCEL;
              },
              onProgressChanged: (controller, progress) {
                if (!mounted) return;
                setState(() => _progress = progress / 100);
              },
              onLoadStop: (controller, url) {
                if (!mounted) return;
                setState(() => _progress = 1);
              },
              onReceivedError: (controller, request, error) {
                if (request.isForMainFrame == true) _showError();
              },
              onReceivedHttpError: (controller, request, response) {
                if (request.isForMainFrame == true &&
                    (response.statusCode ?? 0) >= 400) {
                  _showError();
                }
              },
            ),
            if (_progress < 1 && !_hasError)
              LinearProgressIndicator(
                value: _progress == 0 ? null : _progress,
                color: kPrimaryColor,
              ),
            if (_hasError)
              Positioned.fill(
                child: ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.chat_bubble_outline,
                            size: 48, color: kPrimaryColor),
                        const SizedBox(height: 12),
                        Text('chat_load_error'.tr),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _hasError = false;
                              _progress = 0;
                            });
                            _controller?.reload();
                          },
                          child: Text('chat_retry'.tr),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
