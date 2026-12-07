// ignore: deprecated_member_use  (3.50 prefers package:material_ui; material.dart keeps this repo buildable on any Flutter 3.x)
import 'package:flutter/material.dart';

import 'camera/camera_screen.dart';
import 'ui/camera_palette.dart';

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
        scaffoldBackgroundColor: CameraPalette.background,
        colorScheme:
            ColorScheme.fromSeed(
              seedColor: CameraPalette.ready,
              brightness: Brightness.dark,
            ).copyWith(
              primary: CameraPalette.ready,
              onPrimary: CameraPalette.background,
              surface: CameraPalette.panel,
              onSurface: CameraPalette.text,
              onSurfaceVariant: CameraPalette.muted,
            ),
      ),
      home: const CameraScreen(),
    );
  }
}
