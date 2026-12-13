import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/profile/domain/models/profile_models.dart';
import 'package:orbit_ui/features/profile/presentation/widgets/profile_overview_sections.dart';

void main(){
  testWidgets('real Places use approved Recently Been card without demo map',(tester)async{
    var opened=false;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ProfileOverviewSections(
      profile:const ProfileData(id:'owner',name:'Friend',bio:'',circleCount:0,friendCount:0,momentCount:0,moments:[]),
      placesOnly:true,livePlaces:[(name:'Shared meeting place',when:'Today',bytes:null,open:(){opened=true;})],
      onMomentPressed:(_){},onSeeAllMoments:(){},onSeeFriends:(){},onOpenOrbit:(){},onSeeAllPlaces:(){}))));
    expect(find.text('Recently Been'),findsOneWidget);
    expect(find.text('Shared meeting place'),findsOneWidget);
    expect(find.text('Santa Monica'),findsNothing);
    expect(find.text('My Orbit'),findsNothing);
    await tester.tap(find.text('Shared meeting place'));
    expect(opened,isTrue);
  });
}
