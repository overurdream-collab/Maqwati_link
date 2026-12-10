import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/premium_tokens.dart';

/// Lightweight depth effect inspired by the approved mockup. No image
/// downloads, animations, shaders or 3D model are required at runtime.
class SpaceServiceTile extends StatelessWidget {
  const SpaceServiceTile({
    super.key,
    required this.title,
    required this.icon,
    required this.onTap,
    this.featured = false,
    this.count = 0,
  });

  final String title;
  final IconData icon;
  final VoidCallback onTap;
  final bool featured;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final border = BorderRadius.circular(16);
    return Semantics(
      button: true,
      label: count > 0 ? '$title، $count بانتظار التأكيد' : title,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: featured ? c.pale : c.card,
        shape: RoundedRectangleBorder(
          borderRadius: border,
          side: BorderSide(color: featured ? c.petrol : c.cardBorder),
        ),
        child: InkWell(
          borderRadius: border,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _RaisedGlyph(icon: icon),
                    if (count > 0)
                      PositionedDirectional(
                        top: -3,
                        end: -10,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.petrol,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Text(
                              count > 99 ? '99+' : '$count',
                              style: TextStyle(
                                color: c.card,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(13) * 2.4,
                  child: Center(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.text,
                        fontSize: 13,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RaisedGlyph extends StatelessWidget {
  const _RaisedGlyph({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final gradient = context.premium.accessibleAction;
    final bottom = gradient.colors.last;
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: gradient,
        border: Border.all(color: Colors.white.withValues(alpha: .30)),
        boxShadow: [
          BoxShadow(
            color: bottom.withValues(alpha: .33),
            blurRadius: 6,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.translate(
            offset: const Offset(0, 2),
            child: Icon(icon, size: 25, color: bottom),
          ),
          Icon(icon, size: 25, color: Colors.white),
        ],
      ),
    );
  }
}
