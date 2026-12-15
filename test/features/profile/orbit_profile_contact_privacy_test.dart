import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/auth/data/orbit_offline_profile_snapshot.dart';

void main(){
  test('Verified account contacts are never included in the offline profile snapshot',(){
    final now=DateTime.utc(2026,12,15);
    final encoded=OrbitOfflineProfileSnapshot.encode({
      'id':'owner','display_name':'Orbit User','username':'orbit_user','bio':'',
      'verified_emails':['private@example.com'],
      'verified_phone_numbers':['+12025550123'],
    },now);
    final data=jsonDecode(encoded) as Map;
    final profile=data['profile'] as Map;
    expect(profile.containsKey('verified_emails'),isFalse);
    expect(profile.containsKey('verified_phone_numbers'),isFalse);
    expect(OrbitOfflineProfileSnapshot.read(encoded,owner:'other',
      sessionPresent:true,now:now),isNull);
  });
}
