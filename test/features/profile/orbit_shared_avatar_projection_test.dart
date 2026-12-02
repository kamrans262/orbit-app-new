import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/circles/data/orbit_circle_repository.dart';
import 'package:orbit_ui/features/circles/domain/models/friend_details_models.dart';
import 'package:orbit_ui/features/home/domain/models/home_models.dart';
import 'package:orbit_ui/features/home/presentation/widgets/home_media_image.dart';
import 'package:orbit_ui/features/profile/presentation/widgets/orbit_authorized_avatar_image.dart';

void main(){
  const media='123e4567-e89b-12d3-a456-426614174000';
  test('Authorized Circle photo references survive parsing and favorite changes',(){
    final circle=OrbitCircle.fromJson({'id':'circle','name':'Friends',
      'avatar_members':[{'id':'me','display_name':'Me','avatar_media_id':media},
      {'id':'friend','display_name':'Friend','avatar_media_id':null}]});
    expect(circle.avatarMembers.first.avatarMediaId,media);
    expect(circle.avatarMembers.last.avatarMediaId,isNull);
    final row=FriendMemberData(id:'me',name:'Me',status:'Member',imagePath:null,avatarMediaId:media);
    expect(row.copyWith(isFavorite:true).avatarMediaId,media);
    const home=FavoritePersonData(id:'me',name:'Me',status:'Friend',imagePath:'',avatarMediaId:media);
    expect(home.copyWith(isFavorite:true).avatarMediaId,media);
  });
  testWidgets('Missing profile photo keeps the original initials fallback',(tester)async{
    await tester.pumpWidget(const MaterialApp(home:Center(child:HomeAvatar(imagePath:'',name:'Alice',size:46))));
    expect(find.text('A'),findsOneWidget);
    expect(find.byType(OrbitAuthorizedAvatarImage),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
