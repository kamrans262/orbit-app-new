import 'package:flutter/material.dart';

import '../../../../core/widgets/app_circular_icon_button.dart';
import '../../../../app/theme/app_colors.dart';

import '../../../more_menu/presentation/widgets/more_menu_tile.dart';
import '../../domain/models/home_models.dart';
import 'home_media_image.dart';

/// Real M5 Circle preview using the approved Orbit Menu row, rather
/// than the My Circles grid or Home's circular friend avatars.
/// The M5 API has no per-Circle image or persistent favorite field yet.
class HomeCircleSummaryTile extends StatelessWidget {
  const HomeCircleSummaryTile({
    required this.data,
    required this.onTap,
    this.onFavoritePressed,
    super.key,
  });

  final HomeCircleSummaryData data;
  final VoidCallback onTap;
  final VoidCallback? onFavoritePressed;

  @override
  Widget build(BuildContext context) {
    final memberLabel = data.memberCount == 1
        ? '1 member'
        : '${data.memberCount} members';
    return MoreMenuTile(
      icon: Icons.groups_outlined,
      iconColor: const Color(0xFF7C3AED),
      iconBackgroundColor: const Color(0xFFF2EAFE),
      title: data.name,
      subtitle: data.role=='visitor'?'Public · $memberLabel':memberLabel,
      onTap: onTap,
      // Original Orbit artwork is only a placeholder, never an invented
      // member photo or an unauthorized encrypted user image.
      leadingWidget: ClipOval(
        child: HomeMediaImage(
          path: 'assets/your_circle.png',
          fit: BoxFit.cover,
          fallback: HomeAvatar(imagePath: '', name: data.name, size: 42),
        ),
      ),
      trailingWidget: data.role=='visitor'?AppCircularIconButton(
        key:ValueKey('home_join_circle_${data.id}'),
        onPressed:onTap,
        icon:Icons.add_rounded,
        size:36,
        iconSize:26,
        iconColor:Colors.white,
        backgroundGradient:AppColors.primaryGradient,
        semanticLabel:'Join ${data.name}',
      ):IconButton(
        tooltip: data.isFavorite?'Remove from favorites':'Add to favorites',
        onPressed:onFavoritePressed,
        icon:Icon(data.isFavorite?Icons.favorite_rounded:Icons.favorite_border_rounded,
          size:20,color:const Color(0xFFFF4757)),
        padding:EdgeInsets.zero,
        constraints:const BoxConstraints(minWidth:40,minHeight:40),
      ),
    );
  }
}
