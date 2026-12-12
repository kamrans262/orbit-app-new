import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/core/widgets/app_secondary_button.dart';
import 'package:orbit_ui/features/circles/presentation/widgets/circle_setting_toggle.dart';
import 'package:orbit_ui/features/check_in/presentation/navigation/orbit_check_in_navigation.dart';
import 'package:orbit_ui/features/check_in/domain/models/check_in_models.dart';
import 'package:orbit_ui/features/check_in/data/orbit_check_in_repository.dart';
import 'package:orbit_ui/features/check_in/presentation/screens/check_in_screen.dart';
import 'package:orbit_ui/features/orbit/presentation/screens/orbit_screen.dart';

void main() {
  test('pending location reference has no GPS payload and requires explicit opt-in',(){
    const base=OrbitPendingCheckIn(clientId:'test',type:'home',
      audience:[OrbitCheckInScope.friends]);
    expect(base.toJson().containsKey('place_ref'),isFalse);
    const attached=OrbitPendingCheckIn(clientId:'test',type:'home',
      audience:[OrbitCheckInScope.friends],attachLocation:true);
    expect(attached.toJson()['place_ref'],orbitCheckInCurrentLocationRef);
    expect(attached.toJson().containsKey('latitude'),isFalse);
    expect(OrbitPendingCheckIn.fromJson(attached.toJson()).attachLocation,isTrue);
  });

  testWidgets('review uses existing secondary button and explicit location opt-in',(tester)async{
    bool? result;
    final submission=CheckInSubmission(activityId:'home',activityName:'Home',
      sentAt:DateTime.now(),interactionType:CheckInInteractionType.tap);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>
      TextButton(child:const Text('Open review'),onPressed:()async{
        result=await OrbitCheckInNavigation.showCheckInReview(context,
          submission:submission,audienceLabel:'All Friends',supportsLocation:true);
      })))));
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSecondaryButton),findsOneWidget);
    final toggle=find.byType(CircleSettingToggle);
    expect(tester.widget<CircleSettingToggle>(toggle).value,isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<CircleSettingToggle>(toggle).value,isTrue);
    await tester.tap(find.text('Publish Check-In'));
    await tester.pumpAndSettle();
    expect(result,isTrue);
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AppSecondaryButton));
    await tester.pumpAndSettle();
    expect(result,isNull);
  });

  testWidgets('Orbit Check in opens CheckInScreen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: OrbitScreen.demo()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(OrbitKeys.checkInButton));
    await tester.pumpAndSettle();

    expect(find.byType(CheckInScreen), findsOneWidget);
    expect(find.text('How are you?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
