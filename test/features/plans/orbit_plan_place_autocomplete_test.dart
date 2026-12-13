import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/plans/data/orbit_place_autocomplete.dart';
import 'package:orbit_ui/features/plans/presentation/widgets/orbit_plan_place_field.dart';

void main(){
  testWidgets('Places results parse, deduplicate and reject invalid labels',(tester)async{
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(OrbitPlaceAutocomplete.channel,(call)async{
      expect(call.method,'autocomplete');
      expect(call.arguments,{'input':'chase'});
      return '{"suggestions":[{"placePrediction":{"text":{"text":"Chase, Multan"}}},{"placePrediction":{"text":{"text":"Chase, Multan"}}},{"queryPrediction":{"text":{"text":"ignored"}}}]}';
    });
    addTearDown(()=>messenger.setMockMethodCallHandler(OrbitPlaceAutocomplete.channel,null));
    expect(await const OrbitPlaceAutocomplete().search('chase'),['Chase, Multan']);
    expect(await const OrbitPlaceAutocomplete().search('ch'),isEmpty);
  });
  testWidgets('debounce, stale result rejection and explicit autofill',(tester)async{
    final controller=TextEditingController();
    addTearDown(controller.dispose);
    final requests=<String,Completer<List<String>>>{};
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:OrbitPlanPlaceField(
      controller:controller,search:(query)=>(requests[query]=Completer<List<String>>()).future))));
    final field=find.byType(TextField);
    await tester.enterText(field,'cha');
    await tester.pump(const Duration(milliseconds:400));
    expect(requests.containsKey('cha'),isTrue);
    await tester.enterText(field,'chase');
    await tester.pump(const Duration(milliseconds:400));
    requests['chase']!.complete(['Chase, Multan']);
    await tester.pump();
    requests['cha']!.complete(['Old result']);
    await tester.pump();
    expect(find.text('Old result'),findsNothing);
    expect(find.text('Google Maps'),findsOneWidget);
    await tester.tap(find.text('Chase, Multan'));
    await tester.pumpAndSettle();
    expect(controller.text,'Chase, Multan');
    expect(find.text('Google Maps'),findsNothing);
    expect(requests.length,2);
  });
  testWidgets('manual location remains editable after Places failure',(tester)async{
    final controller=TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:OrbitPlanPlaceField(
      controller:controller,search:(_)async=>throw PlatformException(code:'denied')))));
    await tester.enterText(find.byType(TextField),'Meeting point');
    await tester.pump(const Duration(milliseconds:400));
    await tester.pump();
    expect(find.textContaining('enter a location manually'),findsOneWidget);
    expect(controller.text,'Meeting point');
  });
}
