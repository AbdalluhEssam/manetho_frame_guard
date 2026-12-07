// ignore: deprecated_member_use  (3.50 prefers package:material_ui; material.dart keeps this repo buildable on any Flutter 3.x)
import 'package:flutter/material.dart';

import 'camera/camera_screen.dart';

void main() {
  runApp(const FrameGuardApp());
}

class FrameGuardApp extends StatelessWidget {
  const FrameGuardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Frame Guard',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3E7BFA),
          brightness: Brightness.dark,
        ),
      ),
      home: const CameraScreen(),
    );
  }
}
