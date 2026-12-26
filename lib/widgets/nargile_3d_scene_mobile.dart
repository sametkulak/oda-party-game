// ignore_for_file: deprecated_member_use
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

class Nargile3DScene extends StatefulWidget {
  const Nargile3DScene({super.key, this.onStepCompleted, this.initialStep = 0, this.initialScore = 0});
  final int initialStep;
  final int initialScore;
  final ValueChanged<int>? onStepCompleted;

  @override
  State<Nargile3DScene> createState() => _Nargile3DSceneState();
}

class _Nargile3DSceneState extends State<Nargile3DScene> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..addJavaScriptChannel('NargileGame', onMessageReceived: (message) {
        try {
          final data = jsonDecode(message.message) as Map<String, dynamic>;
          final step = data['stepIndex'];
          if (step is int) widget.onStepCompleted?.call(step);
        } catch (_) {}
      })
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF080811))
      ..loadRequest(Uri.parse(
        'https://sametkulak.github.io/oda-party-game/nargile-3d.html?step=${widget.initialStep}&score=${widget.initialScore}',
      ));
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}