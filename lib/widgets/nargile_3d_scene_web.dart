// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:convert';
import 'dart:html' as html;
import 'dart:ui_web' as ui;
import 'package:flutter/material.dart';

class Nargile3DScene extends StatefulWidget {
  const Nargile3DScene({super.key, this.onStepCompleted, this.initialStep = 0, this.initialScore = 0});
  final int initialStep;
  final int initialScore;
  final ValueChanged<int>? onStepCompleted;

  @override
  State<Nargile3DScene> createState() => _Nargile3DSceneState();
}

class _Nargile3DSceneState extends State<Nargile3DScene> {

  static bool _registered = false;
  static bool _listenerRegistered = false;
  static ValueChanged<int>? _stepCallback;
  static int _initialStep = 0;
  static int _initialScore = 0;

  @override
  Widget build(BuildContext context) {
    _stepCallback = widget.onStepCompleted;
    _initialStep = widget.initialStep;
    _initialScore = widget.initialScore;
    if (!_listenerRegistered) {
      html.window.onMessage.listen((event) {
        try {
          final data = event.data is String ? jsonDecode(event.data as String) : event.data;
          if (data is Map && data['channel'] == 'NargileGame' && data['stepIndex'] is int) {
            _stepCallback?.call(data['stepIndex'] as int);
          }
        } catch (_) {}
      });
      _listenerRegistered = true;
    }
    if (!_registered) {
      // ignore: undefined_prefixed_name
      ui.platformViewRegistry.registerViewFactory(
        'oda-nargile-3d-scene',
        (int viewId) {
          final frame = html.IFrameElement()
            ..src = 'nargile-3d.html?step=$_initialStep&score=$_initialScore'
            ..style.border = '0'
            ..style.width = '100%'
            ..style.height = '100%'
            ..allow = 'fullscreen'
            ..allowFullscreen = true;
          return frame;
        },
      );
      _registered = true;
    }
    return const HtmlElementView(viewType: 'oda-nargile-3d-scene');
  }
}