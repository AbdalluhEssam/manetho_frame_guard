// ignore: deprecated_member_use  (3.50 prefers package:material_ui; material.dart keeps this repo buildable on any Flutter 3.x)
import 'package:flutter/material.dart';

import '../analysis/frame_check.dart';

/// Green for a check that passed, red for one that did not. Colour is never the
/// only signal: the icon and the value are there too, because red/green alone
/// is unreadable for a lot of people and on a bright screen outdoors.
const Color kPassColor = Color(0xFF32D74B);
const Color kFailColor = Color(0xFFFF453A);

/// One row per check: label, the number behind it, pass/fail.
class MetricChip extends StatelessWidget {
  const MetricChip({super.key, required this.result});

  final CheckResult result;

  @override
  Widget build(BuildContext context) {
    final color = result.passed ? kPassColor : kFailColor;
    final textTheme = Theme.of(context).textTheme;
    return Tooltip(
      message: result.detail ?? result.message,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.7)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              result.passed ? Icons.check_circle : Icons.error,
              size: 16,
              color: color,
            ),
            const SizedBox(width: 6),
            Text(
              result.label,
              style: textTheme.labelLarge?.copyWith(color: Colors.white),
            ),
            const SizedBox(width: 6),
            Text(
              result.valueText,
              style: textTheme.labelLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
