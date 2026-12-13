import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../app/theme/app_typography.dart';
import '../../domain/models/orbit_models.dart';

class OrbitGiftGrid extends StatelessWidget {
  const OrbitGiftGrid({required this.items, required this.onTap, super.key});

  final List<OrbitGiftData> items;
  final ValueChanged<OrbitGiftData> onTap;
  // Local artwork; encrypted message payload remains the original emoji.
  static const _assetCodes = <int>{0x1f45f,0x1f4b8,0x1f91f,0x1f369,0x1f436,0x1f355,0x1f34d,0x1f60e,0x1f60a,0x1f389,0x1f431,0x1f343};

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: Text(
            'No gifts available.',
            style: TextStyle(
              fontFamily: AppTypography.fontFamily,
              fontFamilyFallback: const <String>[
                'Noto Color Emoji',
                'Apple Color Emoji',
                'Segoe UI Emoji',
              ],
              fontSize: 14,
              color: Color(0xFF94A3B8),
            ),
          ),
        ),
      );
    }

    return GridView.builder(
      shrinkWrap: true,
      primary: false,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        crossAxisSpacing: 10,
        mainAxisSpacing: 6,
        mainAxisExtent: 52,
      ),
      itemBuilder: (context, index) {
        final item = items[index];
        return Semantics(
          button: true,
          label: item.label ?? item.id,
          child: InkResponse(
            onTap: () => onTap(item),
            radius: 36,
            child: Center(
              child: item.emoji.runes.length==1 && _assetCodes.contains(item.emoji.runes.first)
                ? SvgPicture.asset(
                    'assets/gifts/${item.emoji.runes.first.toRadixString(16)}.svg',
                    key:ValueKey('orbit-gift-${item.id}'),
                    width:36,height:36,excludeFromSemantics:true,
                  )
                : Text(item.emoji,textAlign:TextAlign.center,
                    style:TextStyle(inherit:false,fontSize:32,height:1,
                      fontFamily:AppTypography.emojiFontFamily(context),
                      fontFamilyFallback:AppTypography.emojiFontFallback)),
            ),
          ),
        );
      },
    );
  }
}
