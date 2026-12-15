import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../moments/data/orbit_moment_repository.dart';
import '../../../moments/presentation/screens/orbit_live_moment_viewer.dart';
import '../../domain/models/profile_models.dart';
import '../widgets/profile_moment_tile.dart';
import '../widgets/profile_overview_sections.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../plans/data/orbit_plan_repository.dart';
import '../../../plans/presentation/screens/orbit_live_plan_detail_screen.dart';
import '../../../circles/data/orbit_circle_repository.dart';
import '../../../location/data/orbit_location_repository.dart';
import '../../../location/presentation/orbit_location_live_map.dart';
import '../../../sos/data/orbit_sos_repository.dart';
import '../../../sos/presentation/screens/orbit_live_sos_incident_screen.dart';

/// Only authorized references and labels live in memory; never store GPS
/// samples or emergency history in a social profile.
class _ProfilePlace {
  const _ProfilePlace(this.section,this.label,this.detail,this.expiresAt,this.open);
  final String section,label,detail;
  final DateTime expiresAt;
  final Future<void> Function() open;
}

/// Uses the approved Profile Moment tile and masonry grid. Nothing is public:
/// each original and thumbnail requires M3/M5/M6/M7 authorization.
class OrbitLiveProfileMoments extends StatefulWidget {
  const OrbitLiveProfileMoments({
    this.profileId,this.circleId,this.repository,this.placesOnly=false,super.key,
  }) : assert((profileId==null)!=(circleId==null),
    'Select exactly one private Moment context.');
  final String? profileId,circleId;
  final bool placesOnly;
  final OrbitMomentRepository? repository;

  @override
  State<OrbitLiveProfileMoments> createState()=>_OrbitLiveProfileMomentsState();
}

class _OrbitLiveProfileMomentsState extends State<OrbitLiveProfileMoments>
    with WidgetsBindingObserver {
  late final OrbitMomentRepository _repo=widget.repository??OrbitMomentRepository();
  final List<OrbitLiveMoment> _authorized=[];
  final Map<String,Uint8List> _images={};
  final Map<String,String> _places={};
  bool _fetching=false,_reloadQueued=false;
  bool _loading=true;
  String? _error;
  int _epoch=0;
  Timer? _authorizationTimer,_extraTimer,_extraExpiry;
  final _extraPlaces=<_ProfilePlace>[];
  bool _extraLoading=true,_extraBusy=false,_extraError=false;
  int _extraEpoch=0;
  final _plans=OrbitPlanRepository(),_circles=OrbitCircleRepository(),_locations=OrbitLocationRepository(),_sos=OrbitSosRepository();
  bool get _extraEnabled=>widget.placesOnly&&widget.profileId!=null;

  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState(){
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'moments','circles','social'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:()=>_reload(),fallback:false)..start();

    WidgetsBinding.instance.addObserver(this);
    _authorizationTimer=Timer.periodic(const Duration(seconds:25),(_){
      if(!mounted || _fetching ||
        WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed ||
        !OrbitRealtimeRefresh.current(this))return;
      unawaited(_reload());
    });
    unawaited(_reload());
    if(_extraEnabled){
      unawaited(_reloadExtraPlaces());
      _extraTimer=Timer.periodic(const Duration(seconds:12),(_){
        if(mounted&&WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed&&
            OrbitRealtimeRefresh.current(this))unawaited(_reloadExtraPlaces());
      });
    }
  }

  @override
  void didUpdateWidget(covariant OrbitLiveProfileMoments old){
    super.didUpdateWidget(old);
    if(old.profileId!=widget.profileId||old.circleId!=widget.circleId||old.placesOnly!=widget.placesOnly){
      ++_epoch;
      _discardMedia();_clearExtraPlaces();
      unawaited(_reload());
      if(_extraEnabled)unawaited(_reloadExtraPlaces());
    }
  }

  void _discardMedia(){
    for(final bytes in _images.values){
      unawaited(MemoryImage(bytes).evict());
    }
    _images.clear();_places.clear();
    _authorized.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.inactive ||
       state==AppLifecycleState.hidden ||
       state==AppLifecycleState.paused){
      ++_epoch;
      if(mounted)setState((){
        _discardMedia();_clearExtraPlaces();
        _loading=true;
      });
    }else if(state==AppLifecycleState.resumed && mounted){
      unawaited(_reload());
      if(_extraEnabled)unawaited(_reloadExtraPlaces());
    }
  }

  @override
  void dispose(){
    _m25Refresh?.dispose();

    ++_epoch;
    _authorizationTimer?.cancel();_extraTimer?.cancel();_clearExtraPlaces();
    WidgetsBinding.instance.removeObserver(this);
    _discardMedia();
    super.dispose();
  }

  void _clearExtraPlaces(){
    ++_extraEpoch;_extraExpiry?.cancel();_extraPlaces.clear();_extraLoading=true;_extraError=false;
  }

  Future<bool> _sameOwner(String owner,String profile) async =>
    mounted&&widget.profileId==profile&&
    (WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed)&&
    await OrbitIdentityClient.instance.currentLocalSocialOwner()==owner;

  void _placeError(){
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content:Text('Place unavailable. Refresh to try again.')));
  }

  Future<List<_ProfilePlace>> _planPlaces(String profile,String owner) async {
    final result=<_ProfilePlace>[];
    for(final tab in ['upcoming','past']){
      final page=await _plans.profilePlaces(profile,tab:tab);
      for(final plan in page.items){
        if(plan.status=='cancelled')continue;
        final label=plan.placeLabel?.trim();
        if((label==null||label.isEmpty)&&(plan.latitude==null||plan.longitude==null))continue;
        result.add(_ProfilePlace('Plan locations',
          label!=null&&label.isNotEmpty?label:'Plan location',
          '${plan.title} · ${plan.startsAt.toLocal().toString().split(' ').first}',
          DateTime.now().add(const Duration(seconds:20)),()async{
            try{
              if(!await _sameOwner(owner,profile))return;
              final fresh=await _plans.detail(plan.id);
              if(!await _sameOwner(owner,profile)||fresh.status=='cancelled'||
                (fresh.organizerId!=profile&&!fresh.participants.any((p)=>p.id==profile&&p.state=='joined'))){
                _placeError();return;
              }
              if(!mounted)return;
              await Navigator.of(context).push<void>(MaterialPageRoute(
                builder:(_)=>OrbitLivePlanDetailScreen(planId:plan.id)));
            }catch(_){_placeError();}
          }));
      }
    }
    return result;
  }

  /// The Orbit Map and direct-chat share actions use the same M10 grant.
  /// Never manufacture two rows or infer a source from a shared marker.
  Future<List<_ProfilePlace>> _orbitPlaces(String profile,String owner) async {
    if(profile==owner)return const [];
    final snapshot=await _locations.map();
    final marker=snapshot.focusMarker(profile,Duration.zero);
    if(marker==null)return const [];
    final received=DateTime.now();
    final remaining=120-marker.ageSeconds;
    final expiry=received.add(Duration(seconds:remaining<15?remaining:15));
    if(!expiry.isAfter(received))return const [];
    return [_ProfilePlace('Orbit & Direct Chat locations',
      marker.displayName??'Shared location',
      'Shared location · ${marker.freshness}',expiry,()async{
        try{
          if(!await _sameOwner(owner,profile))return;
          final fresh=await _locations.map();
          if(fresh.focusMarker(profile,Duration.zero)==null||
              !await _sameOwner(owner,profile)||!mounted){
            _placeError();return;
          }
          await Navigator.of(context).push<void>(MaterialPageRoute(
            builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Shared location')),
              body:OrbitLocationLiveMap(focusUserId:profile))));
        }catch(_){_placeError();}
      })];
  }

  Future<List<_ProfilePlace>> _circlePlaces(String profile,String owner) async {
    final list=await _circles.list();
    final eligible=list.items.where((c)=>c.lifecycleState=='active'&&c.role!='restricted').take(20);
    final rows=await Future.wait(eligible.map((circle)async{
      try{
        final preview=await _locations.chatPreview(senderId:profile,circleId:circle.id);
        if(preview==null||!preview.validUntil.isAfter(DateTime.now()))return null;
        return _ProfilePlace('Circle locations',circle.name,
          'Shared location · ${preview.marker.freshness}',preview.validUntil,()async{
            try{
              if(!await _sameOwner(owner,profile))return;
              final current=await _locations.chatPreview(senderId:profile,circleId:circle.id);
              if(current==null||!current.validUntil.isAfter(DateTime.now())||!await _sameOwner(owner,profile)){
                _placeError();return;
              }
              if(!mounted)return;
              await Navigator.of(context).push<void>(MaterialPageRoute(
                builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Shared location')),
                  body:OrbitLocationLiveMap(circleId:circle.id,focusUserId:profile==owner?null:profile))));
            }catch(_){_placeError();}
          });
      }on OrbitIdentityException catch(e){
        if(e.statusCode==403||e.statusCode==404)return null;
        rethrow;
      }
    }));
    return rows.whereType<_ProfilePlace>().toList();
  }

  Future<List<_ProfilePlace>> _sosPlaces(String profile,String owner) async {
    final incidents=await _sos.incidents();
    final result=<_ProfilePlace>[];
    for(final incident in incidents){
      if(incident.initiatorId!=profile||incident.status!='active'||!incident.locationActive)continue;
      final location=await _sos.location(incident.id);
      if(location==null||!location.expiresAt.isAfter(DateTime.now()))continue;
      final limit=DateTime.now().add(const Duration(seconds:15));
      result.add(_ProfilePlace('Active SOS location','SOS location',
        'Active · Responders only',location.expiresAt.isBefore(limit)?location.expiresAt:limit,()async{
          try{
            if(!await _sameOwner(owner,profile))return;
            final fresh=await _sos.incident(incident.id);
            if(fresh.initiatorId!=profile||fresh.status!='active'||!fresh.locationActive){_placeError();return;}
            final current=await _sos.location(incident.id);
            if(current==null||!current.expiresAt.isAfter(DateTime.now())||!await _sameOwner(owner,profile)){
              _placeError();return;
            }
            if(!mounted)return;
            await Navigator.of(context).push<void>(MaterialPageRoute(
              builder:(_)=>OrbitLiveSosIncidentScreen(incidentId:incident.id)));
          }catch(_){_placeError();}
        }));
    }
    return result;
  }

  Future<void> _reloadExtraPlaces() async{
    final profile=widget.profileId;
    if(!_extraEnabled||profile==null||_extraBusy||!mounted)return;
    _extraBusy=true;
    final epoch=++_extraEpoch;
    try{
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(owner==null)throw StateError('Signed out');
      bool failed=false;
      Future<List<_ProfilePlace>> safe(Future<List<_ProfilePlace>> future)async{
        try{return await future;}catch(_){failed=true;return [];}
      }
      final result=await Future.wait([
        safe(_planPlaces(profile,owner)),safe(_circlePlaces(profile,owner)),safe(_sosPlaces(profile,owner)),
         safe(_orbitPlaces(profile,owner)),
      ]);
      if(!await _sameOwner(owner,profile)||!mounted||epoch!=_extraEpoch)return;
      final now=DateTime.now();
      final rows=result.expand((r)=>r).where((r)=>r.expiresAt.isAfter(now)).toList();
      _extraExpiry?.cancel();
      setState((){_extraPlaces..clear()..addAll(rows);_extraLoading=false;_extraError=failed;});
      _scheduleExtraExpiry();
    }catch(_){
      if(mounted&&epoch==_extraEpoch)setState((){_extraPlaces.clear();_extraLoading=false;_extraError=true;});
    }finally{_extraBusy=false;}
  }

  void _scheduleExtraExpiry(){
    _extraExpiry?.cancel();
    if(_extraPlaces.isEmpty)return;
    final earliest=_extraPlaces.map((r)=>r.expiresAt).reduce((a,b)=>a.isBefore(b)?a:b);
    _extraExpiry=Timer(earliest.difference(DateTime.now()),(){
      if(!mounted)return;
      setState(()=>_extraPlaces.removeWhere((r)=>!r.expiresAt.isAfter(DateTime.now())));
      _scheduleExtraExpiry();
    });
  }

  Widget _placeSection(String title,List<({String name,String when,Uint8List? bytes,VoidCallback open})> rows)=>
    ProfileOverviewSections(
      profile:ProfileData(id:widget.profileId??'',name:'',bio:'',circleCount:0,friendCount:0,momentCount:0,moments:const []),
      placesOnly:true,livePlacesTitle:title,livePlaces:rows,
      onMomentPressed:(_){},onSeeAllMoments:(){},onSeeFriends:(){},onOpenOrbit:(){},onSeeAllPlaces:(){});

  Future<void> _reload() async {
    if(!mounted)return;
    if(_fetching){_reloadQueued=true;return;}
    _fetching=true;
    final epoch=++_epoch;
    final pics=<String,Uint8List>{};
    final places=<String,String>{};
    try{
      final feed=await _repo.feed(
        profileId:widget.profileId,circleId:widget.circleId,maxItems:40);
      final shown=<OrbitLiveMoment>[];
      for(final moment in feed){
        if(!mounted || epoch!=_epoch)break;
        try{
          if(widget.placesOnly){
            final label=await _repo.place(moment);
            if(label==null||label.trim().isEmpty)continue;
            places[moment.id]=label;
          }
          final thumb=await _repo.photo(moment);
          // Permission could change while the download/decrypt was running.
          if(!await _repo.remainsAuthorized(moment)){
            unawaited(MemoryImage(thumb).evict());
            continue;
          }
          if(!mounted || epoch!=_epoch){
            unawaited(MemoryImage(thumb).evict());
            break;
          }
          pics[moment.id]=thumb;
          shown.add(moment);
        }catch(_){
          // A denied or expired Moment never leaves a stale public thumbnail.
        }
      }
      if(!mounted || epoch!=_epoch)return;
      setState((){
        _discardMedia();
        _authorized.addAll(shown);
        _images.addAll(pics);_places.addAll(places);
        _loading=false;_error=null;
      });
    }catch(_){
      if(mounted && epoch==_epoch)setState((){
        _discardMedia();
        _error=widget.placesOnly?'Places are unavailable. Check your connection.':'Moments are unavailable. Check your connection.';
        _loading=false;
      });
    }finally{
      _fetching=false;
      if(_reloadQueued){_reloadQueued=false;if(mounted&&OrbitRealtimeRefresh.current(this))unawaited(_reload());}
      if(!mounted||epoch!=_epoch){
        for(final bytes in pics.values)unawaited(MemoryImage(bytes).evict());
      }
    }
  }

  Future<void> _open(OrbitLiveMoment moment) async {
    if(!mounted || !await _repo.remainsAuthorized(moment)){
      if(mounted)unawaited(_reload());
      return;
    }
    final current=_authorized.indexWhere((m)=>m.id==moment.id);
    if(current<0)return;
    String author='Orbit member';
    try{author=await _repo.name(moment.creatorId);}catch(_){}
    if(!mounted)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder:(_)=>OrbitLiveMomentViewer(
        moment:moment,repository:_repo,author:author,
        playlist:List<OrbitLiveMoment>.from(_authorized),
        initialIndex:current),
    ));
    if(mounted)unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    if(_loading&&!widget.placesOnly)return const Center(child:Padding(
      padding:EdgeInsets.all(24),
      child:CircularProgressIndicator(color:AppColors.primaryEnd)));
    if(_error!=null&&!widget.placesOnly)return Column(children:[
      Text(_error!,style:AppTypography.bodyMuted,textAlign:TextAlign.center),
      TextButton(onPressed:()=>unawaited(_reload()),
        child:const AppGradientActionLabel('Try again')),
    ]);
    if(widget.placesOnly){
      final momentRows=<({String name,String when,Uint8List? bytes,VoidCallback open})>[
        for(final m in _authorized)if(_places.containsKey(m.id))
          (name:_places[m.id]!,when:MaterialLocalizations.of(context).formatMediumDate(m.publishedAt.toLocal()),
            bytes:_images[m.id],open:()=>unawaited(_open(m)))];
      final active=_extraPlaces.where((r)=>r.expiresAt.isAfter(DateTime.now())).toList();
      if(momentRows.isEmpty&&active.isEmpty&&!_loading&&_error==null&&(!_extraEnabled||!_extraLoading)&&!_extraError)
        return const Padding(padding:EdgeInsets.all(22),
          child:Text('No shared places yet',textAlign:TextAlign.center,style:AppTypography.bodyMuted));
      return Column(children:[
        if(momentRows.isNotEmpty)_placeSection('Recently Been',momentRows),
        for(final section in ['Active SOS location','Orbit & Direct Chat locations','Circle locations','Plan locations'])
          if(active.any((r)=>r.section==section))
            _placeSection(section,[
              for(final r in active)if(r.section==section)
                (name:r.label,when:r.detail,bytes:null,open:()=>unawaited(r.open()))]),
        if(_loading||(_extraEnabled&&_extraLoading))const Padding(padding:EdgeInsets.all(12),
          child:CircularProgressIndicator(color:AppColors.primaryEnd)),
        if(_error!=null)TextButton(onPressed:()=>unawaited(_reload()),
          child:const AppGradientActionLabel('Retry Moment places')),
        if(_extraError)TextButton(onPressed:()=>unawaited(_reloadExtraPlaces()),
          child:const AppGradientActionLabel('Retry places')),
      ]);
    }
    if(_authorized.isEmpty)return const Padding(
      padding:EdgeInsets.all(22),
      child:Text('No Moments yet',textAlign:TextAlign.center,
        style:TextStyle(fontFamily:AppTypography.fontFamily,
          color:AppColors.textMuted,fontSize:14)));
    return MasonryGridView.count(
      physics:const NeverScrollableScrollPhysics(),shrinkWrap:true,
      crossAxisCount:2,mainAxisSpacing:8,crossAxisSpacing:8,
      itemCount:_authorized.length,
      itemBuilder:(context,i) {
        final item=_authorized[i];
        return ProfileMomentTile(
          key:ValueKey<String>('m7_profile_'+item.id),
          moment:ProfileMomentData(id:item.id,
            imageBytes:_images[item.id],aspectRatio:0.9),
          onTap:()=>unawaited(_open(item)),
        );
      },
    );
  }
}
