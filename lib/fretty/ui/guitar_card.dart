import 'package:flutter/material.dart';

import '../tone.dart';
import 'look.dart';

/// Where to put the pickup switch and the two knobs on the Pacifica.
class GuitarCard extends StatelessWidget {
  const GuitarCard({super.key, required this.setup, this.onTap});
  final GuitarSetup setup;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Look.sand,
        borderRadius: Look.radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                PickupDrawing(pickup: setup.pickup),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Set your Pacifica to',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Look.soft)),
                      const SizedBox(height: 4),
                      Text(setup.pickup.label, style: Look.body),
                      const SizedBox(height: 2),
                      Text('Volume ${setup.volume}   Tone ${setup.tone}',
                          style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w500,
                              color: Look.ink)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class PickupDrawing extends StatelessWidget {
  const PickupDrawing({super.key, required this.pickup});
  final Pickup pickup;

  @override
  Widget build(BuildContext context) {
    Widget coil(bool lit, {bool wide = false}) => AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          width: wide ? 28 : 15,
          height: 40,
          decoration: BoxDecoration(
            color: lit ? Look.accent : Colors.white,
            border: Border.all(color: lit ? Look.accent : Look.ink, width: 1.6),
            borderRadius: BorderRadius.circular(wide ? 4 : 8),
          ),
          child: wide
              ? Center(
                  child: Container(
                      width: 1.6, color: lit ? Colors.white : Look.ink))
              : null,
        );
    const small =
        TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Look.soft);
    return ExcludeSemantics(
      child: SizedBox(
        width: 104,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Neck', style: small),
                  Text('Bridge', style: small)
                ]),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  coil(pickup.lit[0]),
                  coil(pickup.lit[1]),
                  coil(pickup.lit[2], wide: true),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
