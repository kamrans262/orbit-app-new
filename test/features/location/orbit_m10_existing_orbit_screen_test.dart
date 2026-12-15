import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:orbit_ui/features/location/data/orbit_location_repository.dart';
import 'package:orbit_ui/features/location/data/orbit_location_permission_service.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:orbit_ui/features/location/presentation/orbit_location_live_map.dart';
import 'package:orbit_ui/features/orbit/presentation/widgets/orbit_map_marker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/orbit/presentation/screens/orbit_screen.dart';

class _DeniedGps extends OrbitLocationPermissionService {
  const _DeniedGps();
  @override
  Future<bool> granted({bool request=false}) async=>false;
}

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(()=>FlutterSecureStorage.setMockInitialValues({}));
  tearDown((){
    messenger.setMockMethodCallHandler(OrbitMapProvider.channel,null);
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,null);
  });

  test('native map configuration is checked independently of the location API',()async{
    messenger.setMockMethodCallHandler(OrbitMapProvider.channel,(call)async{
      expect(call.method,'configured');
      expect(call.arguments,isNull);
      return true;
    });
    expect(await OrbitMapProvider.configured(),isTrue);
    messenger.setMockMethodCallHandler(OrbitMapProvider.channel,(_)async=>false);
    expect(await OrbitMapProvider.configured(),isFalse);
  });

  testWidgets('empty live Orbits still mounts the actual Google map with no member pins',(tester)async{
    messenger.setMockMethodCallHandler(OrbitMapProvider.channel,(_)async=>true);
    // Native view allocation is a platform responsibility; the test checks
    // the actual GoogleMap widget and its privacy-safe empty marker contract.
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,(call)async{
      if(call.method=='create')return 1;
      if(call.method=='resize')return {'width':400.0,'height':600.0};
      return null;
    });
    await tester.pumpWidget(MaterialApp(home:OrbitScreen.live()));
    for(var i=0;i<5;i++)await tester.pump();
    final map=find.byType(GoogleMap);
    expect(map,findsOneWidget);
    final refresh=tester.getRect(find.bySemanticsLabel('Refresh map'));
    final privacy=tester.getRect(find.bySemanticsLabel('Location privacy'));
    final share=tester.getRect(find.bySemanticsLabel('Share location'));
    expect(refresh.center.dy,closeTo(privacy.center.dy,0.1));
    expect(privacy.center.dy,closeTo(share.center.dy,0.1));
    expect(privacy.left-refresh.right,closeTo(12,0.1));
    expect(share.left-privacy.right,closeTo(12,0.1));
    expect(refresh.top,greaterThanOrEqualTo(56));
    final widget=tester.widget<GoogleMap>(map);
    expect(widget.markers,isEmpty);
    expect(widget.myLocationEnabled,isFalse);
    expect(widget.scrollGesturesEnabled,isTrue);
    expect(widget.zoomGesturesEnabled,isTrue);
    expect(find.text('No locations shared with you yet.'),findsNothing);
    expect(find.byType(OrbitMapMarker),findsNothing);
    expect(find.text('No people yet.'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for(final sharing in [false,true]){
    testWidgets('basemap remains mounted while sharing=$sharing and private data is pending, empty or fails',(tester)async{
      FlutterSecureStorage.setMockInitialValues({
        'orbit.identity.refresh.v1':'local-test-token',
        'orbit.identity.user_id.v1':'local-test-viewer',
      });
      messenger.setMockMethodCallHandler(OrbitMapProvider.channel,(_)async=>true);
      messenger.setMockMethodCallHandler(SystemChannels.platform_views,(call)async{
        if(call.method=='create')return 1;
        if(call.method=='resize')return {'width':400.0,'height':600.0};
        return null;
      });
      final pending=Completer<Map<String,dynamic>>();
      var fail=false;
      var requests=0;
      final repo=OrbitLocationRepository(request:(method,path,{body})async{
        requests++;
        expect(method,'GET');
        if(fail)throw StateError('offline');
        if(path=='/location/capabilities')return pending.future;
        if(path=='/me/location/shares')return {'data':{'shares':[]}};
        if(path=='/location/map')return {'data':{'markers':[],
          'server_time':'2026-10-27T12:00:00Z'}};
        throw StateError('unexpected request');
      });
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:OrbitLocationLiveMap(
        repository:repo,permissions:const _DeniedGps()))));
      for(var i=0;i<5;i++)await tester.pump();
      expect(requests,1);
      final map=find.byType(GoogleMap);
      expect(map,findsOneWidget);
      final mapState=tester.state(map);
      expect(find.text('Checking shared locations…'),findsNothing);
      pending.complete({'data':{'global':{
        'ghost':!sharing,'sharing':sharing,'activity':sharing?'Active':'Off',
        'visibility':sharing?'Friends':'Nobody'}}});
      for(var i=0;i<8;i++)await tester.pump();
      expect(requests,3);
      expect(tester.state(map),same(mapState));
      expect(tester.widget<GoogleMap>(map).markers,isEmpty);
      expect(find.text('No locations shared with you yet.'),findsNothing);
      expect(find.byType(OrbitMapMarker),findsNothing);
      fail=true;
      await tester.tap(find.bySemanticsLabel('Refresh map'));
      for(var i=0;i<8;i++)await tester.pump();
      expect(requests,5);
      // Explicit refresh recreates the native view, unlike automatic data refresh.
      expect(tester.state(map),isNot(same(mapState)));
      expect(find.text('Could not refresh locations. Try again.'),findsOneWidget);
      expect(find.byType(OrbitMapMarker),findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('missing SDK configuration is reported rather than presenting a blank map as ready',(tester)async{
    messenger.setMockMethodCallHandler(OrbitMapProvider.channel,(_)async=>false);
    await tester.pumpWidget(MaterialApp(home:OrbitScreen.live()));
    for(var i=0;i<5;i++)await tester.pump();
    expect(find.byType(GoogleMap),findsNothing);
    expect(find.text('Map unavailable.'),findsOneWidget);
    expect(find.byType(OrbitMapMarker),findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('live Orbits reuses sheet without demo identity or fake LIVE badge',(tester)async{
    await tester.pumpWidget(MaterialApp(home:OrbitScreen.live(
      onTabSelected:(_){},onAddPressed:(){})));
    await tester.pump();
    expect(find.byKey(OrbitKeys.sheet),findsOneWidget);
    expect(find.text('LIVE'),findsNothing);
    expect(find.text('Suzie'),findsNothing);
    expect(find.text('Location is not enabled for this build.'),findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
