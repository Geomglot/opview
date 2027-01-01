// the button that switches between Classic and Detailed, for a driver who does not know about the swipe

import 'package:flutter/material.dart';
import 'package:opview/services/app_settings.dart';

/// switches to the other view, named on the button
class ViewButton extends StatelessWidget {
  final OnroadLayout to;
  final double unit;
  final VoidCallback onTap;

  const ViewButton({super.key, required this.to, required this.unit, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('viewButton'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        // counts as a tap on the button too, for a finger in a moving car
        padding: EdgeInsets.symmetric(horizontal: 6 * unit, vertical: 8 * unit),
        child: Container(
          height: 36 * unit,
          padding: EdgeInsets.symmetric(horizontal: 12 * unit),
          decoration: BoxDecoration(
            color: const Color(0xB3141414),
            borderRadius: BorderRadius.circular(18 * unit),
            border: Border.all(color: const Color(0x59FFFFFF), width: unit),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(to == OnroadLayout.detailed ? Icons.dashboard_outlined : Icons.fullscreen, size: 18 * unit, color: Colors.white),
              SizedBox(width: 6 * unit),
              Text(
                onroadLayoutLabel(to),
                style: TextStyle(color: Colors.white, fontSize: 15 * unit, fontWeight: FontWeight.w600, height: 1.0),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
