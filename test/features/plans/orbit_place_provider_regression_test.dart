import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/plans/data/orbit_place_autocomplete.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel=OrbitPlaceAutocomplete.channel;
  tearDown(()=>messenger.setMockMethodCallHandler(channel,null));

  for(final provider in ['google','apple']){
    test('Place autocomplete preserves $provider attribution and deduplicates labels',()async{
      messenger.setMockMethodCallHandler(channel,(call)async{
        expect(call.method,'autocomplete');
        expect(call.arguments,{'input':'London'});
        return jsonEncode({
          if(provider=='apple')'provider':'apple',
          'suggestions':[
            for(final label in ['London, UK','London, UK','London Bridge'])
              {'placePrediction':{'text':{'text':label}}},
          ],
        });
      });
      final result=await const OrbitPlaceAutocomplete().searchWithProvider(' London ');
      expect(result.provider,provider);
      expect(result.labels,['London, UK','London Bridge']);
    });
  }
}
