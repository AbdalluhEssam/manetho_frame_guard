// ignore: deprecated_member_use  (3.50 prefers package:material_ui; material.dart keeps this repo buildable on any Flutter 3.x)
import 'package:flutter/material.dart';

import '../analysis/frame_check.dart';
import 'camera_palette.dart';

/// One row per check: label, the number behind it, pass/fail.
class MetricChip extends StatelessWidget {
  const MetricChip({super.key, required this.label, required this.result});

  final String label;
  final CheckResult? result;

  @override
  Widget build(BuildContext context) {
    final result = this.result;
    final color = switch (result?.passed) {
      true => CameraPalette.ready,
      false => CameraPalette.warning,
      null => CameraPalette.muted,
    };
    final textTheme = Theme.of(context).textTheme;
    // The Level number reports roll. A warning may also come from pitch.
    final value = switch (result) {
      null => '—',
      CheckResult(id: 'tilt') => '${result.value.toStringAsFixed(1)}° roll',
      _ => result.valueText,
    };
    final tile = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: CameraPalette.panel,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            switch (result?.passed) {
              true => Icons.check_circle_outline,
              false => Icons.error_outline,
              null => Icons.more_horiz,
            },
            size: 16,
            color: color,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: textTheme.labelMedium),
                Text(
                  value,
                  style: textTheme.bodyMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (result == null) return tile;
    return Tooltip(
      message: '${result.message}\n${result.detail ?? result.valueText}',
      child: tile,
    );
  }
}
