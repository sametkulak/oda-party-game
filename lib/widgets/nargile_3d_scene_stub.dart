// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

class Nargile3DScene extends StatelessWidget {
  const Nargile3DScene({super.key, this.onStepCompleted, this.initialStep = 0, this.initialScore = 0});
  final int initialStep;
  final int initialScore;
  final ValueChanged<int>? onStepCompleted;

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Color(0xFF080811),
        child: Center(child: Text('3D sahne bu platformda kullanılamıyor')),
      );
}