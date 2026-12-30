import 'package:flutter/material.dart';

import '../../../../app/theme/app_typography.dart';
import '../../../advertising/presentation/orbit_ad_image_contrast.dart';
import '../../domain/models/home_models.dart';
import 'home_media_image.dart';

abstract final class PromoBannerKeys {
  static const logo = Key('promo_banner_logo');
  static const title = Key('promo_banner_title');
}

class PromoBannerCard extends StatefulWidget {
  const PromoBannerCard({required this.data, required this.onTap, this.onAdOption, super.key});

  final PromoBannerData data;
  final VoidCallback onTap;
  /// Only set for real sponsored ads. In demos, retain the approved card action.
  final ValueChanged<String>? onAdOption;

  @override
  State<PromoBannerCard> createState() => _PromoBannerCardState();
}

class _PromoBannerCardState extends State<PromoBannerCard> {
  Future<OrbitAdImageContrast>? _contrast;

  @override
  void initState() {
    super.initState();
    _analyzeImage();
  }

  @override
  void didUpdateWidget(covariant PromoBannerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data.imageBytes, widget.data.imageBytes)) {
      _analyzeImage();
    }
  }

  void _analyzeImage() {
    final bytes = widget.data.imageBytes;
    _contrast = bytes == null || bytes.isEmpty
        ? null
        : OrbitAdImageContrast.analyze(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final analysis = _contrast;
    if (analysis == null) return _buildBanner(null);
    return FutureBuilder<OrbitAdImageContrast>(
      future: analysis,
      builder: (context, snapshot) => _buildBanner(
        snapshot.connectionState == ConnectionState.done
            ? snapshot.data ?? OrbitAdImageContrast.pending
            : OrbitAdImageContrast.pending,
      ),
    );
  }

  Widget _buildBanner(OrbitAdImageContrast? contrast) {
    final data = widget.data;
    return Material(
      color: const Color(0xFFF4F0FF),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onAdOption == null ? widget.onTap : null,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: HomeMediaImage(
                path: data.backgroundImagePath,
                bytes: data.imageBytes,
                fit: BoxFit.cover,
                alignment: Alignment.centerRight,
                fallback: const ColoredBox(color: Color(0xFFF4F0FF)),
              ),
            ),
            if (contrast != null && contrast.scrimOpacity > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Keep contrast across the full text column, then fade
                      // towards the existing 32px CTA and right-hand image.
                      final width = constraints.maxWidth;
                      final textStop = width > 0
                          ? ((width - 60) / width).clamp(0.0, 1.0).toDouble()
                          : 1.0;
                      final shade = contrast.scrim.withValues(
                        alpha: contrast.scrimOpacity,
                      );
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: <Color>[
                              shade,
                              shade,
                              contrast.scrim.withValues(alpha: 0),
                            ],
                            stops: <double>[0, textStop, 1],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 82),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(mainAxisSize:MainAxisSize.min,children:[
                            Text('Sponsored',key: PromoBannerKeys.logo,
                              style:TextStyle(fontFamily:AppTypography.fontFamily,
                                fontSize:12,fontWeight:FontWeight.w600,
                                color:contrast?.foreground ?? const Color(0xFF818A9D))),
                            if(widget.onAdOption!=null)PopupMenuButton<String>(
                              tooltip:'Ad options',
                              icon:const Icon(Icons.more_horiz_rounded,size:19),
                              onSelected:widget.onAdOption!,
                              itemBuilder:(_)=>const [
                                PopupMenuItem(value:'why',child:Text('Why this ad')),
                                PopupMenuItem(value:'hide',child:Text('Hide ad')),
                                PopupMenuItem(value:'report',child:Text('Report ad')),
                                PopupMenuItem(value:'remove',child:Text('Remove ads')),
                              ],
                            ),
                          ]),
                          const SizedBox(height: 10),
                          Text(
                            data.title,
                            key: PromoBannerKeys.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppTypography.fontFamily,
                              fontFamilyFallback: const <String>[
                                'Noto Color Emoji',
                                'Apple Color Emoji',
                                'Segoe UI Emoji',
                              ],
                              fontSize: 16,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              color: contrast?.foreground ?? const Color(0xFF0F1724),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            data.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppTypography.fontFamily,
                              fontFamilyFallback: const <String>[
                                'Noto Color Emoji',
                                'Apple Color Emoji',
                                'Segoe UI Emoji',
                              ],
                              fontSize: 12,
                              height: 1.2,
                              fontWeight: FontWeight.w500,
                              color: contrast?.foreground ?? const Color(0xFF4A4A6A),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    InkWell(
                      borderRadius:BorderRadius.circular(22),
                      onTap:widget.onAdOption!=null ? widget.onTap : null,
                      child:const SizedBox.square(
                        dimension: 38,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: Color(0xFF7C3AED),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
