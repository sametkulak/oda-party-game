// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:ui_web' as ui;
import 'package:flutter/material.dart';

class Nargile3DScene extends StatelessWidget {
  const Nargile3DScene({super.key});

  static bool _registered = false;

  @override
  Widget build(BuildContext context) {
    if (!_registered) {
      // ignore: undefined_prefixed_name
      ui.platformViewRegistry.registerViewFactory(
        'oda-nargile-3d-scene',
        (int viewId) {
          final frame = html.IFrameElement()
            ..src = 'nargile-3d.html'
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