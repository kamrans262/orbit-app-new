import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:flutter/material.dart';
import '../../profile/data/orbit_profile_avatar_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gl;

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/app_circular_icon_button.dart';
import '../../orbit/domain/models/orbit_models.dart';
import '../../orbit/presentation/widgets/orbit_map_marker.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../../circles/presentation/widgets/orbit_circle_confirmation.dart';
import '../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../../profile/presentation/screens/orbit_preferences_screens.dart';
import '../data/orbit_location_models.dart';
import '../../../core/formatting/orbit_display_labels.dart';
import '../data/orbit_location_permission_service.dart';
import '../data/orbit_location_repository.dart';
import '../data/orbit_m10_rollout.dart';
import 'orbit_location_share_sheet.dart';
import 'orbit_sponsored_map_overlay.dart';
import '../../realtime/presentation/orbit_realtime_refresh.dart';
import '../../realtime/data/orbit_realtime_contract.dart';

/// Public basemap readiness is independent of private location sharing.
/// The native check detects missing local configuration, not provider billing
/// or remote API-key restrictions. No credential is exposed to Dart.
abstract final class OrbitMapProvider {
  static const channel=MethodChannel('orbit/map_provider');
  static Future<bool> configured() async {
    if(!OrbitM10Rollout.mapConfigured)return false;
    try{return await channel.invokeMethod<bool>('configured')==true;}
    on PlatformException{return false;}
    on MissingPluginException{return false;}
  }
}

/// Placed inside the EXISTING Orbits screen, behind its existing draggable panel.
/// Markers are ONLY the M10 server's viewer-authorized projection, never demos.
class OrbitLocationLiveMap extends StatefulWidget {
  const OrbitLocationLiveMap({super.key,this.repository,this.permissions,
    this.onMarkersChanged,this.onPersonPressed,this.onAvatarsChanged,this.focusUserId,
    this.friendAvatarMediaIds=const {},this.circleId,this.selectedFriendId,
    this.friendFocusRevision=0,this.bottomOverlayHeight=0});
  final String? selectedFriendId;
  final int friendFocusRevision;
  final double bottomOverlayHeight;
  final String? focusUserId;
  final String? circleId;
  // Independently authorized friend profile photos; never create a photo grant.
  final Map<String,String> friendAvatarMediaIds;
  final OrbitLocationRepository? repository;
  final OrbitLocationPermissionService? permissions;
  final ValueChanged<List<OrbitLocationMarker>>? onMarkersChanged;
  final ValueChanged<Map<String,Uint8List>>? onAvatarsChanged;
  final ValueChanged<String>? onPersonPressed;
  @override
  State<OrbitLocationLiveMap> createState()=>_OrbitLocationLiveMapState();
}
class _OrbitLocationLiveMapState extends State<OrbitLocationLiveMap>
    with WidgetsBindingObserver {
  late final OrbitLocationRepository _repo=widget.repository??OrbitLocationRepository();
  late final OrbitLocationPermissionService _gps=widget.permissions??const OrbitLocationPermissionService();
  OrbitLocationCapabilities? _cap;
  OrbitLocationMapSnapshot? _snapshot;
  List<OrbitLocationShare> _shares=const [];
  gl.GoogleMapController? _map;
  final Map<String,Uint8List> _avatarBytes={};
  final Map<String,String> _avatarMediaIds={};
  List<_OrbitPinGroup> _pinGroups=const [];
  int _projectSerial=0;
  StreamSubscription<Position>? _locations;
  WebSocketChannel? _realtime;
  StreamSubscription<dynamic>? _realtimeEvents;
  Timer? _ticketExpiry;
  int _wsSerial=0;
  Timer? _refreshTimer;
  OrbitRealtimeRefresh? _firebaseRefresh;
  bool _styleReady=false,_loading=false,_sending=false,_foreground=true,_didZoom=false;
  bool _centeringOnDevice=false,_gpsFixPending=false,_initialCenterAttempted=false,_userMovedCamera=false;
  gl.CameraPosition? _lastCamera;
  bool? _providerConfigured;
  DateTime? _lastSent;
  String? _accountOwner;
  int _epoch=0;
  int _centerSerial=0;
  String? _message,_friendFocusMessage;
  DateTime? _snapshotReceivedAt;
  int _focusGeneration=0;
  bool _friendFocusPending=false,_friendFocusBusy=false;
  bool _focusRefreshRequested=false;
  int _mapRevision=0;
  int _sponsoredRevision=0;
  bool _sponsoredMoving=false;
  bool _refreshAgain=false;
  bool? _tabActive;
  @override
  void didChangeDependencies(){
    super.didChangeDependencies();
    final active=TickerMode.of(context),was=_tabActive;_tabActive=active;
    if(active&&was==false)WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      // Map positions are time-limited; revalidate without clearing the map.
      final binding=_firebaseRefresh;
      binding?.becameVisible(recoverIfUncovered:true);
      // Revalidate expiring locations and active grants, not an unchanged empty map.
      if(_snapshot==null||_active||(_snapshot?.markers.isNotEmpty??false))binding?.poll();
    });
  }

  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_checkProvider());
    if(OrbitM10Rollout.enabled) {
      _firebaseRefresh=OrbitRealtimeRefresh(modules:const {'location','circles','social'},
        visible:()=>OrbitRealtimeRefresh.current(this)&&_foreground,
        // Keep the last authorized projection during a bounded HTTPS read.
        // A denial, expired grant or failed verification still clears it.
        refresh:()=>_refresh(silent:true),minimumInterval:const Duration(seconds:10))..start();
      unawaited(_refresh());
      _refreshTimer=Timer.periodic(const Duration(seconds:20),(_){
        if(!_foreground)return;
        if(_active&&!OrbitRealtimeRefresh.current(this)){
          // Outgoing sharing needs its existing permission/GPS heartbeat even on another tab.
          unawaited(_refresh(silent:true));return;
        }
        if(OrbitRealtimeRefresh.current(this)) {
          final binding=_firebaseRefresh;
          if(binding==null)return;
          // Nonempty location projections expire; keep their bounded privacy check.
          if(_active||_snapshot==null||(_snapshot?.markers.isNotEmpty??false))binding.poll();
          else binding.pollWhenUncovered();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant OrbitLocationLiveMap oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.selectedFriendId!=widget.selectedFriendId||
        oldWidget.friendFocusRevision!=widget.friendFocusRevision){
      ++_focusGeneration;
      _friendFocusMessage=null;
      _focusRefreshRequested=false;
      _friendFocusPending=widget.selectedFriendId!=null;
      if(_friendFocusPending){
        ++_centerSerial;_centeringOnDevice=false;
        _didZoom=true;_userMovedCamera=true;
        WidgetsBinding.instance.addPostFrameCallback((_){
          if(mounted)unawaited(_focusSelectedFriend());
        });
      }
    }
    if(oldWidget.bottomOverlayHeight!=widget.bottomOverlayHeight){
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(mounted)unawaited(_syncAnnotations());
      });
    }
  }

  // Reauthorize once per tap; ordinary polls may deliver a new marker later.
  void _requestFriendFocusRefresh(){
    if(_focusRefreshRequested)return;
    _focusRefreshRequested=true;
    if(_loading){_refreshAgain=true;return;}
    unawaited(_refresh(silent:true));
  }

  Future<void> _focusSelectedFriend() async{
    final friend=widget.selectedFriendId,map=_map;
    if(!_friendFocusPending||_friendFocusBusy||friend==null||!mounted||!_foreground)return;
    final generation=_focusGeneration;
    if(_providerConfigured==false){
      _friendFocusPending=false;
      return;
    }
    final snapshot=_snapshot,received=_snapshotReceivedAt,owner=_accountOwner;
    if(snapshot==null||received==null||owner==null){
      if(!_focusRefreshRequested){_requestFriendFocusRefresh();return;}
      if(_loading||_refreshAgain)return;
      setState(()=>_friendFocusMessage=_message??'Location not shared');
      return;
    }
    final age=DateTime.now().difference(received);
    final marker=snapshot.focusMarker(friend,age);
    if(marker==null){
      if(!_focusRefreshRequested){_requestFriendFocusRefresh();return;}
      if(_loading||_refreshAgain)return;
      setState(()=>_friendFocusMessage='Location not shared');
      return;
    }
    if(marker!=null&&(map==null||!_styleReady))return;
    _friendFocusBusy=true;
    bool current()=>mounted&&_foreground&&generation==_focusGeneration&&
      widget.selectedFriendId==friend&&_accountOwner==owner&&_snapshot==snapshot;
    try{
      if(await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner||!current())return;
      if(map==null||map!=_map)return;
      _friendFocusPending=false;
      setState(()=>_friendFocusMessage=null);
      await map.animateCamera(gl.CameraUpdate.newLatLngZoom(
        gl.LatLng(marker.latitude,marker.longitude),
        marker.precision=='precise'?15:13));
    }catch(_){
      if(current()){
        _friendFocusPending=false;
        setState(()=>_friendFocusMessage='Could not open location');
      }
    }finally{
      _friendFocusBusy=false;
      if(mounted&&_friendFocusPending&&(generation!=_focusGeneration||_snapshot!=snapshot))
        unawaited(_focusSelectedFriend());
    }
  }

  Future<void> _checkProvider() async {
    final configured=await OrbitMapProvider.configured();
    if(mounted){setState(()=>_providerConfigured=configured);unawaited(_focusSelectedFriend());}
  }

  @override
  void dispose(){
    ++_epoch;
    _firebaseRefresh?.dispose();
    _refreshTimer?.cancel();
    _dropRealtime();
    unawaited(_locations?.cancel());
    _locations=null;
    WidgetsBinding.instance.removeObserver(this);
    _purgeAvatars(notify:false);_pinGroups=const [];
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state!=AppLifecycleState.resumed) {
      _foreground=false;
      ++_epoch;
      _locations?.cancel();
      _locations=null;
      _dropRealtime();
      _lastSent=null;
      _cap=null;_snapshot=null;_snapshotReceivedAt=null;_shares=const [];
      ++_focusGeneration;_friendFocusPending=false;_friendFocusMessage=null;
      unawaited(_clearAnnotations());
      _purgeAvatars();
      _map=null;_styleReady=false;
      // A focused friend's camera is not retained across authorization loss.
      if(widget.focusUserId!=null||widget.selectedFriendId!=null){_lastCamera=null;_didZoom=false;_userMovedCamera=false;}
      ++_centerSerial;_centeringOnDevice=false;
      if(mounted){widget.onMarkersChanged?.call(const []);setState(() {});}
    } else {
      if(mounted)setState(()=>_foreground=true);
      if(widget.focusUserId==null&&!_userMovedCamera)_initialCenterAttempted=false;
      unawaited(_checkProvider());
      if(OrbitRealtimeRefresh.current(this))unawaited(_refresh(silent:true));
    }
  }

  bool get _active => _cap?.global.canShare==true && _shares.any((s)=>s.active&&s.duration!='chat_snapshot');
  Future<void> _refresh({bool silent=false,bool reportFailure=false}) async{
    if(!OrbitM10Rollout.enabled||!_foreground)return;
    if(_loading){if(!silent||reportFailure)_refreshAgain=true;return;}
    _loading=true;
    final serial=++_epoch;
    if(!silent&&mounted)setState(()=>_message=null);
    String phase='account';
    try{
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(owner==null||owner.isEmpty)throw const FormatException('Sign in to view Orbits.');
      if(_accountOwner!=owner){
        final switched=_accountOwner!=null;
        _accountOwner=owner;
        if(switched){
          ++_centerSerial;_centeringOnDevice=false;
          ++_focusGeneration;_friendFocusPending=false;_friendFocusMessage=null;
          _lastCamera=null;_didZoom=false;_userMovedCamera=false;_initialCenterAttempted=false;
          final map=_map;
          if(map!=null){
            await map.moveCamera(gl.CameraUpdate.newCameraPosition(const gl.CameraPosition(target:gl.LatLng(20,0),zoom:2)));
            if(widget.focusUserId==null){_initialCenterAttempted=true;unawaited(_centerOnMyDevice(requestPermission:false));}
          }
        }
        _locations?.cancel();_locations=null;_lastSent=null;
        _snapshot=null;_snapshotReceivedAt=null;_shares=const [];_cap=null;
        widget.onMarkersChanged?.call(const []);
        _purgeAvatars();
        await _clearAnnotations();
        if(mounted)setState((){});
      }
      // Incoming positions are independently authorized. A failure reading
      // one's own sharing preferences must not hide incoming locations.
      OrbitLocationCapabilities? cap;
      List<OrbitLocationShare> shares=const [];
      try{
        phase='capabilities';cap=await _repo.capabilities();
        phase='shares';shares=await _repo.shares();
      }catch(e){
        cap=null;shares=const [];
        debugPrint('Orbit location $phase: ${e.runtimeType} HTTP ${e is OrbitIdentityException?e.statusCode:'n/a'}');
      }
      phase='map';
      final snapshot=await _repo.map(circleId:widget.circleId);
      if(!mounted||serial!=_epoch||!_foreground||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner||!mounted||serial!=_epoch||!_foreground)return;
      setState((){
        _cap=cap;_shares=shares;_snapshot=snapshot;_snapshotReceivedAt=DateTime.now();
        _message=null;
      });
      debugPrint('Orbit map authorized markers: ${snapshot.markers.length}');
      widget.onMarkersChanged?.call(snapshot.markers);
      // Never carry one viewer's photo or media id into the next authorized snapshot.
      final mediaIds={for(final m in snapshot.markers)
        if(m.avatarMediaId!=null)m.userId:m.avatarMediaId!};
      for(final id in _avatarBytes.keys.toList()){
        if(_avatarMediaIds[id]!=mediaIds[id]){
          final old=_avatarBytes.remove(id);
          _avatarMediaIds.remove(id);
          if(old!=null)unawaited(MemoryImage(old).evict());
        }
      }
      widget.onAvatarsChanged?.call(Map.unmodifiable(_avatarBytes));
      await _syncAnnotations();
      unawaited(_loadAuthorizedAvatars(serial));
      await _syncGps();
      unawaited(_syncRealtime());
    }catch(e){
      if(!mounted||serial!=_epoch)return;
      debugPrint('Orbit location $phase: ${e.runtimeType} HTTP ${e is OrbitIdentityException?e.statusCode:'n/a'}');
      // Never keep old position grants after auth/revocation/network failure.
      _locations?.cancel();_locations=null;
      _dropRealtime();
      setState((){
        _cap=null;_shares=const [];_snapshot=null;_snapshotReceivedAt=null;
        // Show failed reads without implying there are no authorized shares.
        _message=e is OrbitIdentityException && e.statusCode==404
          ? 'Location sharing unavailable.'
          : 'Could not refresh locations. Try again.';
      });
      widget.onMarkersChanged?.call(const []);
      _purgeAvatars();
      await _clearAnnotations();
    }finally{
      _loading=false;
      if(mounted){
        if(_refreshAgain&&_foreground){_refreshAgain=false;unawaited(_refresh(reportFailure:true));}
        else unawaited(_focusSelectedFriend());
      }
    }
  }

  void _purgeAvatars({bool notify=true}) {
    for(final bytes in _avatarBytes.values){
      unawaited(MemoryImage(bytes).evict()); // Flutter decoded-image cache.
    }
    _avatarBytes.clear();
    _avatarMediaIds.clear();
    if(notify&&mounted)widget.onAvatarsChanged?.call(const {});
  }

  Future<void> _clearAnnotations() async {
    ++_projectSerial;
    if(mounted)setState(()=>_pinGroups=const []);
  }
  void _onMapCreated(gl.GoogleMapController controller) {
    _map=controller;
    unawaited(_syncAnnotations());
  }

  // Uses the existing Flutter OrbitMapMarker widgets over Google Maps so real
  // private M6 photo bytes never enter third-party tile providers.
  Future<void> _syncAnnotations() async {
    final map=_map;
    if(map==null||!_styleReady||!mounted||!_foreground)return;
    final serial=++_projectSerial;
    final markers=_snapshot?.markers??const <OrbitLocationMarker>[];
    if(markers.isEmpty){
      if(mounted)setState(()=>_pinGroups=const []);
      return;
    }
    try{
      // Normal Orbit never jumps to the first friend's position.
      // Only an explicitly requested, still-authorized focus may move it.
      final focus=widget.focusUserId;
      if(widget.selectedFriendId==null&&!_didZoom&&!_userMovedCamera&&focus!=null){
        final target=markers.where((m)=>m.userId==focus).firstOrNull;
        if(target!=null){
          _didZoom=true;
          await map.animateCamera(gl.CameraUpdate.newLatLngZoom(
            gl.LatLng(target.latitude,target.longitude),12));
        }
      }
      final points=await Future.wait(markers.map((p)=>
        map.getScreenCoordinate(gl.LatLng(p.latitude,p.longitude))));
      if(!mounted||serial!=_projectSerial||!_foreground)return;
      // Android projects physical pixels; iOS projects UIKit logical points.
      final pixelRatio=!kIsWeb&&defaultTargetPlatform==TargetPlatform.android
        ?MediaQuery.devicePixelRatioOf(context):1.0;
      final groups=<_OrbitPinGroup>[];
      for(var i=0;i<markers.length;i++){
        final px=points[i].x/pixelRatio,py=points[i].y/pixelRatio;
        if(!px.isFinite||!py.isFinite)continue;
        // Cluster after projection, not by world-coordinate distance.
        final existing=groups.indexWhere((group)=>
          math.sqrt(math.pow(group.x-px,2)+math.pow(group.y-py,2))<58);
        if(existing>=0){
          groups[existing].add(markers[i],px,py);
        }else{
          groups.add(_OrbitPinGroup(markers[i],px,py));
        }
      }
      if(mounted&&serial==_projectSerial)setState(()=>_pinGroups=groups);
    }catch(_){
      if(mounted&&serial==_projectSerial)setState(()=>_pinGroups=const []);
    }
  }
  Future<void> _loadAuthorizedAvatars(int serial) async{
    final markers=_snapshot?.markers??const <OrbitLocationMarker>[];
    final withGrant=markers.where((m)=>m.avatarMediaId!=null).take(40).toList();
    if(withGrant.isEmpty)return;
    try{
      for(final m in withGrant){
        if(!mounted||!_foreground||serial!=_epoch)return;
        if(_avatarBytes.containsKey(m.userId))continue;
        try{
          final image=await OrbitProfileAvatarService.instance.load(m.avatarMediaId!);
          // A revoked marker or mismatched grant cannot outlive the request.
          if(!mounted||!_foreground||serial!=_epoch)return;
          if(!(_snapshot?.markers.any((x)=>x.userId==m.userId&&
            x.avatarMediaId==m.avatarMediaId)??false))continue;
          _avatarBytes[m.userId]=image;
          _avatarMediaIds[m.userId]=m.avatarMediaId!;
          widget.onAvatarsChanged?.call(Map.unmodifiable(_avatarBytes));
          setState((){});
        }catch(_){
          // Owner-only encrypted media or revoked grant -> existing initials.
        }
      }
    }catch(_){}
  }

  void _dropRealtime() {
    ++_wsSerial;
    _ticketExpiry?.cancel();_ticketExpiry=null;
    _realtimeEvents?.cancel();_realtimeEvents=null;
    _realtime?.sink.close();_realtime=null;
  }
  Future<void> _syncRealtime() async {
    if(OrbitRealtimeRollout.selected||!mounted||!_foreground||_cap?.realtimeAvailable!=true||
       !OrbitM10Rollout.realtimeConfigured){
      _dropRealtime();return;
    }
    if(_realtime!=null)return;
    final serial=++_wsSerial;
    try{
      final info=await _repo.realtimeTicket();
      if(!mounted||!_foreground||serial!=_wsSerial)return;
      // WSS host is deployment-approved. Never accept arbitrary backend URL.
      if(info['url']!=OrbitM10Rollout.realtimeSocketUrl)return;
      final socket=WebSocketChannel.connect(Uri.parse(OrbitM10Rollout.realtimeSocketUrl));
      _realtime=socket;
      await socket.ready.timeout(const Duration(seconds:7));
      if(!mounted||!_foreground||serial!=_wsSerial){
        socket.sink.close();return;
      }
      // Ticket is sent as the first message over TLS, never in the URL/log.
      socket.sink.add(jsonEncode({'type':'subscribe','ticket':info['ticket']}));
      _realtimeEvents=socket.stream.listen((raw){
        if(!mounted||!_foreground||serial!=_wsSerial)return;
        try{
          final event=jsonDecode(raw as String);
          if(event is Map && event['v']==1 &&
             event['type']=='location.invalidated') {
            // Never trust GPS within a socket event. Always reauthorize REST.
            unawaited(_refresh());
          }
        }catch(_){}
      },onError:(_){
        if(mounted&&serial==_wsSerial)_dropRealtime();
      },onDone:(){
        if(mounted&&serial==_wsSerial)_dropRealtime();
      });
      // Server tickets expire at 60s. Explicitly renew on the next refresh.
      _ticketExpiry=Timer(const Duration(seconds:48),(){
        if(!mounted||serial!=_wsSerial)return;
        _dropRealtime();unawaited(_syncRealtime());
      });
    }catch(_){
      if(mounted&&serial==_wsSerial)_dropRealtime();
      // Preserve the safe 20s authorized REST refresh fallback.
    }
  }

  Future<void> _syncGps() async{
    if(!_foreground||!_active){
      _locations?.cancel();_locations=null;return;
    }
    try{
      if(!await _gps.granted()){
        await _stopAfterPermissionFailure();return;
      }
      // A stationary device might never emit a distance-filtered stream event.
      // Refresh only existing active grants before the server's 120s TTL expires.
      if(!_gpsFixPending&&(_lastSent==null||DateTime.now().difference(_lastSent!).inSeconds>=40)){
        _gpsFixPending=true;
        unawaited(_gps.current().then(_sendPosition).catchError((Object e){
          debugPrint('Orbit GPS fix unavailable: ${e.runtimeType}');
        }).whenComplete(()=>_gpsFixPending=false));
      }
      if(_locations!=null)return;
      _locations=_gps.foregroundStream().listen((position){
        unawaited(_sendPosition(position));
      },onError:(Object e){
        _locations=null;
        debugPrint('Orbit GPS stream interrupted: ${e.runtimeType}');
        // A temporary GPS timeout is not withdrawal of user consent.
        // Only confirmed permission loss revokes existing shares.
        unawaited(_gps.granted().then((allowed)async{if(!allowed&&mounted&&_foreground)await _stopAfterPermissionFailure();}).catchError((Object _){}));
      },cancelOnError:true);
    }catch(_){await _stopAfterPermissionFailure();}
  }

  Future<void> _stopAfterPermissionFailure() async{
    _locations?.cancel();_locations=null;
    try{await _repo.stopAll();}catch(_){}
    if(mounted)await _refresh();
  }

  Future<void> _sendPosition(Position p) async{
    if(!_foreground||!mounted||!_active||_sending)return;
    final now=DateTime.now();
    if(_lastSent!=null&&now.difference(_lastSent!).inSeconds<24)return;
    if(_cap?.global.activity=='While moving' &&
       (!p.speed.isFinite||p.speed<1.0))return;
    if(!p.latitude.isFinite||!p.longitude.isFinite||!p.accuracy.isFinite||
       p.accuracy<0||p.accuracy>500)return;
    if(p.timestamp.isAfter(now.add(const Duration(seconds:15)))||
       now.difference(p.timestamp)>const Duration(seconds:90))return;
    final sampleEpoch=_epoch;
    _sending=true;
    try {
      // A user switch cannot inherit another account's GPS stream or grants.
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(!mounted||!_foreground||sampleEpoch!=_epoch||!_active)return;
      if(owner==null||owner!=_accountOwner){
        _locations?.cancel();_locations=null;
        if(mounted)await _refresh();
        return;
      }
      if(!await _gps.granted()){
        if(mounted&&_foreground)await _stopAfterPermissionFailure();
        return;
      }
      // Permission/lifecycle/account changes while awaiting OS APIs are a veto.
      if(!mounted||!_foreground||sampleEpoch!=_epoch||!_active)return;
      final accepted=await _repo.sample(latitude:p.latitude,longitude:p.longitude,
        accuracy:p.accuracy,observedAt:p.timestamp,heading:p.heading,speed:p.speed);
      if(accepted){_lastSent=now;debugPrint('Orbit GPS sample accepted');}
      else if(mounted)await _refresh();
    }on OrbitIdentityException catch(e){
      debugPrint('Orbit GPS upload rejected: HTTP ${e.statusCode}');
      if(e.statusCode==401||e.statusCode==403||e.statusCode==404||e.statusCode==409){
        _locations?.cancel();_locations=null;
        if(mounted)await _refresh();
      }
    }catch(_){
      // Network failure is not interpreted as proof that GPS was delivered.
    }finally{_sending=false;}
  }

  // Explicitly requested local map positioning. This never creates a share,
  // sends a GPS sample to Orbit or exposes coordinates to other members.
  Future<void> _centerOnMyDevice({bool requestPermission=true}) async {
    final map=_map;
    if(!mounted||!_foreground||map==null||_centeringOnDevice)return;
    final serial=++_centerSerial;
    bool current()=>mounted&&_foreground&&map==_map&&serial==_centerSerial;
    setState(()=>_centeringOnDevice=true);
    try{
      if(!await _gps.granted(request:requestPermission)) {
        if(requestPermission&&current())setState(()=>_message=
          'Allow location access to center the map. Your location stays private.');
        return;
      }
      final position=await _gps.current();
      if(!current())return;
      if(!requestPermission&&_userMovedCamera)return;
      if(!position.latitude.isFinite||!position.longitude.isFinite||
         position.latitude < -90||position.latitude > 90||
         position.longitude < -180||position.longitude > 180) {
        throw const FormatException('Invalid device position.');
      }
      // This action is purely local; do not call OrbitLocationRepository.sample.
      _didZoom=true;
      await map.animateCamera(gl.CameraUpdate.newLatLngZoom(
        gl.LatLng(position.latitude,position.longitude),14));
      if(requestPermission&&current())setState(()=>_message=null);
    }catch(_){
      if(requestPermission&&current())setState(()=>_message=
        'Could not find your location. Try again.');
    }finally{
      if(current())setState(()=>_centeringOnDevice=false);
    }
  }

  Future<void> _share() async {
    if(!mounted)return;
    var cap=_cap;
    if(cap==null){await _refresh();cap=_cap;}
    if(!mounted)return;
    if(cap==null){
      setState(()=>_message='Could not share location. Reconnect and retry.');
      return;
    }
    if(!cap.global.canShare){
      setState(()=>_message='Check location privacy and turn off Ghost Mode.');
      return;
    }
    final success=await showOrbitLocationShareSheet(context:context,
      repository:_repo,capabilities:cap);
    if(success==true&&mounted)await _refresh();
  }
  Future<void> _privacy() async{
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder:(_)=>const OrbitPrivacyPreferencesScreen()));
    if(mounted)await _refresh();
  }
  Future<void> _stop() async{
    final approved=await showOrbitCircleConfirmation(context:context,
      title:'Stop sharing location?',
      description:'Stop all active location shares and updates?',
      confirmLabel:'Stop sharing',destructive:true);
    if(!approved||!mounted)return;
    _locations?.cancel();_locations=null;
    try{await _repo.stopAll();}catch(_){
      if(mounted)setState(()=>_message='Could not stop sharing. Try again.');
    }
    if(mounted)await _refresh();
  }
  Future<void> _manage() async{
    if(_shares.isEmpty)return;
    await showOrbitCircleSheet<void>(context:context,title:'Location sharing',
      builder:(sheet)=>Column(mainAxisSize:MainAxisSize.min,children:[
        for(final s in _shares.where((x)=>x.active))
          Padding(padding:const EdgeInsets.only(bottom:10),child:
            OrbitCircleSheetAction(title:'Stop '+OrbitDisplayLabels.audience(s.audienceType)+' · '+OrbitDisplayLabels.duration(s.duration)+' · '+OrbitDisplayLabels.status(s.precision),
              icon:Icons.location_off_outlined,destructive:true,onTap:()async{
                final accepted=await showOrbitCircleConfirmation(context:sheet,
                  title:'Stop sharing?',description:'This audience will no longer see your location.',
                  confirmLabel:'Stop sharing',destructive:true);
                if(!accepted)return;
                try{await _repo.revoke(s.id);}
                catch(_){if(sheet.mounted)ScaffoldMessenger.of(sheet).showSnackBar(
                  const SnackBar(content:Text('Could not stop sharing. Try again.')));return;}
                if(sheet.mounted)Navigator.of(sheet).pop();
              })),
      ]));
    if(mounted)await _refresh();
  }

  @override
  Widget build(BuildContext context){
    final configured=_providerConfigured==true;
    final toolbarTop=(MediaQuery.paddingOf(context).top+14).clamp(56.0,double.infinity).toDouble();
    // Empty/pending private data belongs to the existing people panel,
    // not a permanent banner over the default public basemap.
    final subtitle= _providerConfigured==null?'Preparing map…'
      :!configured?'Map unavailable.'
      :_friendFocusMessage??_message;
    return Stack(children:[
      Positioned.fill(child:!_foreground
        ?const ColoredBox(color:AppColors.background)
        // Do not gate public map tiles on private data, permission, Ghost
        // Mode, consent, active shares, server capabilities or rollout.
        :configured
        ?Listener(
          onPointerMove:(_){_userMovedCamera=true;if(_friendFocusPending){++_focusGeneration;_friendFocusPending=false;}},
          child:gl.GoogleMap(
          key:ValueKey('orbit_map_$_mapRevision'),
          initialCameraPosition:_lastCamera??const gl.CameraPosition(
            target:gl.LatLng(20,0),zoom:2),
          padding:EdgeInsets.only(bottom:widget.bottomOverlayHeight),
           mapType:gl.MapType.normal,
          myLocationEnabled:false,
          myLocationButtonEnabled:false,
          mapToolbarEnabled:false,
          compassEnabled:false,
          zoomControlsEnabled:false,
          onMapCreated:(controller){
            debugPrint('Orbit native GoogleMap view created');
            _onMapCreated(controller);
            if(mounted)setState((){_styleReady=true;++_sponsoredRevision;});
            unawaited(_syncAnnotations());
            unawaited(_focusSelectedFriend());
             // The local fix takes priority irrespective of shared markers.
            // Never request GPS consent merely to browse the map.
            if(widget.selectedFriendId==null&&widget.focusUserId==null&&!_userMovedCamera&&(!_initialCenterAttempted||_lastCamera==null)){
              _initialCenterAttempted=true;
              unawaited(_centerOnMyDevice(requestPermission:false));
            }
          },
          onCameraMoveStarted:(){
            ++_projectSerial;
            if(mounted)setState((){
              _pinGroups=const [];
              _sponsoredMoving=true;
            });
          },
          onCameraMove:(position)=>_lastCamera=position,
          onCameraIdle:(){
            unawaited(_syncAnnotations());
            if(mounted)setState((){
              _sponsoredMoving=false;
              ++_sponsoredRevision;
            });
          },
        ))
        // Map tiles do not grant access to private member locations.
        :const ColoredBox(color:AppColors.background)),
      // No private GPS is used for ads: the isolated overlay requests
      // sponsor venues only within the currently visible map bounds.
      if(_foreground && _styleReady && configured && !_sponsoredMoving && _map!=null)
        Positioned.fill(child:OrbitSponsoredMapOverlay(
          map:_map!,revision:_sponsoredRevision,
          friendPositions:[for(final group in _pinGroups)Offset(group.x,group.y)],
          bottomInset:widget.bottomOverlayHeight,
        )),
      // Render the original Orbit avatar component at authorized coordinates.
      // Never synthesize profile photos or reveal names for absent records.
      if(_foreground && _styleReady && configured && OrbitM10Rollout.enabled)
        ..._pinGroups.map((group)=>Positioned(
          left:group.x-24,top:group.y-24,
          child:group.members.length==1
            ?Tooltip(
              message:(group.members.first.displayName??'Orbit member')+
                ' · '+group.members.first.freshness,
              child:OrbitMapMarker(
                key:ValueKey(group.members.first.userId),
                person:OrbitPersonData(id:group.members.first.userId,
                  name:group.members.first.displayName??'Orbit member',
                  imagePath:null,markerX:0,markerY:0,
                  imageBytes:_avatarBytes[group.members.first.userId],
                  avatarMediaId:group.members.first.avatarMediaId??widget.friendAvatarMediaIds[group.members.first.userId]),
                onTap:()=>widget.onPersonPressed?.call(group.members.first.userId)))
            :Semantics(label:'Location cluster of '+group.members.length.toString()+
                ' people',button:true,
              child:Material(shape:const CircleBorder(),color:AppColors.primaryEnd,
                elevation:3,child:InkWell(customBorder:const CircleBorder(),
                onTap:()=>_map?.animateCamera(gl.CameraUpdate.zoomIn()),
                child:SizedBox(width:46,height:46,child:Center(
                  child:Text(group.members.length.toString(),
                    style:const TextStyle(fontFamily:AppTypography.fontFamily,
                      color:Colors.white,fontWeight:FontWeight.w700))))))),
        )),
      Positioned(left:15,right:15,top:toolbarTop,child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
        Row(key:const Key('orbit_map_toolbar'),crossAxisAlignment:CrossAxisAlignment.center,children:[
          if(_foreground && configured && _styleReady)
            AppCircularIconButton(
              icon:Icons.my_location_outlined,iconGradient:AppColors.primaryGradient,
              semanticLabel:_centeringOnDevice?'Locating…':'My location',
              onPressed:(){
                ++_focusGeneration;_friendFocusPending=false;
                setState(()=>_friendFocusMessage=null);
                unawaited(_centerOnMyDevice());
              }),
          const Spacer(),
          AppCircularIconButton(icon:Icons.refresh_rounded,
            iconGradient:AppColors.primaryGradient,semanticLabel:'Refresh map',
            onPressed:(){
              // Recreate only on explicit refresh, retaining the current camera.
              ++_projectSerial;
              setState((){_map=null;_styleReady=false;_pinGroups=const [];_mapRevision++;});
              unawaited(_checkProvider());
              unawaited(_refresh(reportFailure:true));
            }),
          const SizedBox(width:12),
          AppCircularIconButton(icon:Icons.privacy_tip_outlined,
            iconGradient:AppColors.primaryGradient,semanticLabel:'Location privacy',
            onPressed:()=>unawaited(_privacy())),
          const SizedBox(width:12),
          AppCircularIconButton(icon:Icons.add_location_alt_outlined,
            iconGradient:AppColors.primaryGradient,semanticLabel:'Share location',
            onPressed:()=>unawaited(_share())),
        ]),
        if(subtitle!=null)...[
          const SizedBox(height:10),
          Align(alignment:Alignment.centerRight,child:DecoratedBox(
            decoration:BoxDecoration(color:AppColors.white,
              borderRadius:BorderRadius.circular(30)),
            child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:8),
              child:Text(subtitle,maxLines:2,overflow:TextOverflow.ellipsis,
                style:const TextStyle(fontFamily:AppTypography.fontFamily,
                  fontSize:11,color:AppColors.textMuted))))),
        ],
        if(_active)Row(mainAxisAlignment:MainAxisAlignment.end,children:[
          TextButton.icon(onPressed:()=>unawaited(_manage()),
            icon:const Icon(Icons.group_outlined,size:17),
            label:AppGradientActionLabel('Sharing · '+_shares.where((s)=>s.active).length.toString())),
          TextButton.icon(onPressed:()=>unawaited(_stop()),
            icon:const Icon(Icons.location_off_outlined,size:17),
            label:const AppGradientActionLabel('Stop')),
        ]),
      ])),
    ]);
  }
}

class _OrbitPinGroup {
  _OrbitPinGroup(OrbitLocationMarker marker,this.x,this.y):members=[marker];
  final List<OrbitLocationMarker> members;
  double x,y;
  void add(OrbitLocationMarker marker,double px,double py) {
    final count=members.length;
    x=(x*count+px)/(count+1);
    y=(y*count+py)/(count+1);
    members.add(marker);
  }
}
