import 'dart:convert';
import 'package:flutter/services.dart';

/// Only the fixed Places autocomplete endpoint is called by native code.
/// No Maps key, search history, GPS or result cache is exposed to Dart.
class OrbitPlaceAutocomplete {
  const OrbitPlaceAutocomplete();
  static const channel=MethodChannel('orbit/places');

  Future<List<String>> search(String input) async => (await searchWithProvider(input)).labels;

  Future<({List<String> labels,String provider})> searchWithProvider(String input) async {
    final query=input.trim();
    if(query.length<3||query.length>160)return (labels:const <String>[],provider:'google');
    final raw=await channel.invokeMethod<String>('autocomplete',{'input':query})
      .timeout(const Duration(seconds:12));
    if(raw==null)throw const FormatException('Places response unavailable.');
    final body=jsonDecode(raw);
    if(body is! Map)throw const FormatException('Invalid Places response.');
    final suggestions=body['suggestions'];
    final provider=body['provider']=='apple'?'apple':'google';
    if(suggestions==null)return (labels:const <String>[],provider:provider);
    if(suggestions is! List)throw const FormatException('Invalid suggestions.');
    final labels=<String>{};
    for(final suggestion in suggestions){
      if(suggestion is! Map)continue;
      final prediction=suggestion['placePrediction'];
      if(prediction is! Map)continue;
      final text=prediction['text'];
      if(text is! Map)continue;
      final label=text['text'];
      if(label is String&&label.trim().isNotEmpty&&label.length<=160){
        labels.add(label.trim());
      }
    }
    return (labels:labels.take(5).toList(growable:false),provider:provider);
  }
}
