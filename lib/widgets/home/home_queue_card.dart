import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

class HomeQueueCard extends StatelessWidget {
  const HomeQueueCard(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap,
      required this.keyValue,
      super.key,
      this.count});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String keyValue;
  final int? count;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
        color: c.card,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
            key: Key(keyValue),
            onTap: onTap,
            borderRadius: BorderRadius.circular(15),
            child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: c.cardBorder)),
                child: Row(children: [
                  Icon(icon, color: c.petrol, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(title,
                            style: TextStyle(
                                color: c.text,
                                fontWeight: FontWeight.w900,
                                fontSize: 12)),
                        const SizedBox(height: 3),
                        Text(subtitle,
                            style: TextStyle(color: c.muted, fontSize: 10))
                      ])),
                  if (count != null && count! > 0)
                    CircleAvatar(
                        radius: 13,
                        backgroundColor: c.pendingBackground,
                        child: Text('$count',
                            style: TextStyle(
                                color: c.pendingText,
                                fontSize: 10,
                                fontWeight: FontWeight.w900)))
                  else
                    Icon(Icons.chevron_left_rounded, color: c.muted),
                ]))));
  }
}
