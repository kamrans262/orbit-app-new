import '../../../realtime/data/orbit_realtime_contract.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:audioplayers/audioplayers.dart';
import '../../../location/presentation/orbit_location_live_map.dart';
import '../../data/orbit_sos_audio.dart';

import '../../../auth/data/orbit_identity_client.dart';
import '../../data/orbit_sos_repository.dart';
import 'sos_responder_map_screen.dart';

/// Existing approved responder screen, backed by fresh, authorized API reads.
/// Coordinates never survive backgrounding, revocation or a changed account.
class OrbitLiveSosIncidentScreen extends StatefulWidget {
  const OrbitLiveSosIncidentScreen({required this.incidentId,this.repository,this.startRecording=false,super.key});
  final bool startRecording;
  final String incidentId;
  final OrbitSosRepository? repository;
  @override
  State<OrbitLiveSosIncidentScreen> createState()=>_OrbitLiveSosIncidentScreenState();
}

class _OrbitLiveSosIncidentScreenState extends State<OrbitLiveSosIncidentScreen>
    with WidgetsBindingObserver {
  late final OrbitSosRepository _repo=widget.repository??OrbitSosRepository();
  OrbitSosIncident? _incident;
  OrbitSosLocation? _location;
  Timer? _timer,_locationExpiry;
  String? _owner;
  String? _error,_locationIssue,_placeName;
  int _epoch=0;
  bool _loading=true,_providerReady=false,_recording=false,_hasAudio=false,_playing=false,_captureRequested=false,_audioBusy=false;
  String? _audioStatus;
  OrbitSosAudioCapture? _capture;
  final AudioPlayer _player=AudioPlayer();
  StreamSubscription<void>? _playDone;
  bool _foreground=true;

  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState() {
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'sos'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:()=>_refresh(),fallback:false)..start();

    WidgetsBinding.instance.addObserver(this);
    _playDone=_player.onPlayerComplete.listen((_){if(mounted)setState(()=>_playing=false);});
    unawaited(OrbitMapProvider.configured().then((ready){if(mounted)setState(()=>_providerReady=ready);}));
    unawaited(_refresh());
    _timer=Timer.periodic(const Duration(seconds:15),(_){
      if(mounted && WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent==true){if(OrbitRealtimeRollout.selected){_m25Refresh?.poll();}else{unawaited(_refresh());}}
    });
  }
  @override
  void dispose(){
    _m25Refresh?.dispose();
    _foreground=false;_capture?.cancel();unawaited(_playDone?.cancel());unawaited(_player.dispose());
_epoch++;_timer?.cancel();_locationExpiry?.cancel();WidgetsBinding.instance.removeObserver(this);super.dispose();}
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.paused || state==AppLifecycleState.hidden ||
        state==AppLifecycleState.inactive){
      ++_epoch;_foreground=false;_locationExpiry?.cancel();_capture?.cancel();unawaited(_stopPlayback());
      if(mounted)setState((){_location=null;_placeName=null;_incident=null;_loading=true;_hasAudio=false;});
    }else if(state==AppLifecycleState.resumed){_foreground=true;unawaited(_refresh());}
  }

  Future<void> _refresh() async {
    final request=++_epoch;
    try {
      final owner=await _repo.owner();
      final incident=await _repo.incident(widget.incidentId);
      OrbitSosLocation? location;
      String? locationIssue;
      if(incident.status=='active' && incident.locationActive){
        try{
          location=await _repo.location(incident.id);
          if(location==null)locationIssue='Location no longer available';
        }on OrbitIdentityException catch(error){
          locationIssue=error.statusCode==401||error.statusCode==403
            ?'Location access unavailable'
            :'Could not load location. Try again.';
        }catch(_){locationIssue='Location unavailable';}
      }
      if(!mounted||request!=_epoch ||
          await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      if(incident.status!='active'||incident.role!='initiator')_capture?.cancel();
      final hasAudio=incident.role=='initiator' && await OrbitSosAudioVault.exists(owner,incident.id).catchError((Object _) => false);
      final currentOwner=await _repo.owner();
      if(!mounted||request!=_epoch||!_foreground||currentOwner!=owner)return;
      _locationExpiry?.cancel();
      final remaining=location?.expiresAt.difference(DateTime.now());
      if(remaining!=null&&remaining<=Duration.zero){location=null;locationIssue='Location expired';}
      if(location!=null&&remaining!=null){
        _locationExpiry=Timer(remaining,(){if(mounted)setState((){_location=null;_placeName=null;_locationIssue='Location expired';});});
      }
      final old=_location;
      final same=old!=null&&location!=null&&old.latitude==location.latitude&&
        old.longitude==location.longitude&&_owner==owner;
      setState((){_owner=owner;_incident=incident;_location=location;
        if(!same)_placeName=null;
        _locationIssue=locationIssue;_error=null;_loading=false;_hasAudio=hasAudio;});
      if(location!=null&&_placeName==null)unawaited(_resolvePlace(location,owner,request));
      if(widget.startRecording&&!_captureRequested&&!hasAudio&&incident.status=='active'&&incident.role=='initiator'&&incident.recordingConsented){
        _captureRequested=true;
        WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&_foreground&&ModalRoute.of(context)?.isCurrent==true)unawaited(_record(owner,incident.id));});
      }
    }catch(_) {
      if(!mounted||request!=_epoch)return;
      _locationExpiry?.cancel();_capture?.cancel();unawaited(_stopPlayback());
      setState((){_location=null;_placeName=null;_incident=null;_owner=null;_hasAudio=false;
        _loading=false;_error='Could not check SOS status. Reconnect and retry.';});
    }
  }

  Future<void> _resolvePlace(OrbitSosLocation location,String owner,int request) async {
    // The OS geocoder receives only a coarse locality hint, never the exact
    // emergency GPS sample, incident ID or account identifier.
    String? label;
    try{
      final value=await const MethodChannel('orbit/location_label').invokeMethod<String>('locality',{
        'latitude':(location.latitude*100).round()/100,
        'longitude':(location.longitude*100).round()/100,
      }).timeout(const Duration(seconds:6));
      if(value!=null&&value.trim().isNotEmpty&&value.length<=100)label=value.trim();
    }catch(_){}
    if(label==null||!mounted||!_foreground||request!=_epoch)return;
    if(await _repo.owner().catchError((Object _)=>'')!=owner)return;
    if(!mounted||!_foreground||request!=_epoch||_location!=location||
        !DateTime.now().isBefore(location.expiresAt))return;
    setState(()=>_placeName=label);
  }

  String _locationLabel(OrbitSosIncident incident){
    final location=_location;
    if(location==null||!DateTime.now().isBefore(location.expiresAt))
      return incident.locationActive?(_locationIssue??'Location unavailable'):'Location not shared';
    final captured=location.capturedAt;
    final fresh=captured!=null&&DateTime.now().difference(captured).abs()<=const Duration(minutes:2);
    final name=_placeName??'SOS location';
    // A point captured at activation is not a live tracking stream.
    if(fresh)return name;
    return captured==null?name:'$name · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(captured.toLocal()))}';
  }

  bool _audioAuthorized(String owner,String id,{bool active=false})=>mounted&&_foreground&&
    ModalRoute.of(context)?.isCurrent==true&&_owner==owner&&_incident?.id==id&&_incident?.role=='initiator'&&
    (!active||_incident?.status=='active');

  Future<void> _record(String owner,String id) async {
    if(!_audioAuthorized(owner,id,active:true)||_capture!=null)return;
    final capture=OrbitSosAudioCapture();
    _capture=capture;
    setState((){_recording=true;_audioStatus=null;});
    try{
      final bytes=await capture.capture();
      if(bytes==null){if(mounted)setState(()=>_audioStatus='Recording interrupted or microphone unavailable');return;}
      try{
        if(await _repo.owner()!=owner||!_audioAuthorized(owner,id,active:true))return;
        final current=await _repo.incident(id);
        if(current.role!='initiator'||current.status!='active'||!current.recordingConsented)return;
        await OrbitSosAudioVault.save(owner,id,bytes,valid:()=>!capture.cancelled&&_audioAuthorized(owner,id,active:true)&&identical(_capture,capture));
        if(_audioAuthorized(owner,id))setState(()=>_hasAudio=true);
      }finally{bytes.fillRange(0,bytes.length,0);}
    }catch(_){if(mounted)setState(()=>_audioStatus='Recording could not be saved on this device');}
    finally{
      if(identical(_capture,capture))_capture=null;
      if(mounted)setState(()=>_recording=false);
    }
  }

  Future<void> _stopPlayback() async {
    try{await _player.stop();await _player.release();}catch(_){}
    if(mounted)setState(()=>_playing=false);
  }

  Future<void> _togglePlayback() async {
    if(_audioBusy)return;
    if(_playing){await _stopPlayback();return;}
    final owner=_owner,incident=_incident;
    if(owner==null||incident==null||!_audioAuthorized(owner,incident.id))return;
    setState(()=>_audioBusy=true);
    try{
      if(await _repo.owner()!=owner)return;
      final fresh=await _repo.incident(incident.id);
      if(fresh.role!='initiator'||!_audioAuthorized(owner,incident.id))return;
      final bytes=await OrbitSosAudioVault.read(owner,incident.id);
      if(bytes==null){if(mounted)setState(()=>_hasAudio=false);return;}
      if(!_audioAuthorized(owner,incident.id)){bytes.fillRange(0,bytes.length,0);return;}
      // AudioPlayer owns the bytes until playback ends.
      await _player.play(BytesSource(bytes,mimeType:'audio/wav'));
      if(!_audioAuthorized(owner,incident.id)){await _stopPlayback();return;}
      setState(()=>_playing=true);
    }catch(_){if(mounted)setState(()=>_audioStatus='Audio playback unavailable');}
    finally{if(mounted)setState(()=>_audioBusy=false);}
  }

  Future<void> _deleteRecording() async {
    final owner=_owner,id=_incident?.id;
    if(owner==null||id==null||_audioBusy||!_audioAuthorized(owner,id))return;
    setState(()=>_audioBusy=true);
    try{
      await _stopPlayback();
      if(await _repo.owner()!=owner||!_audioAuthorized(owner,id))return;
      await OrbitSosAudioVault.remove(owner,id);
      if(mounted)setState((){_hasAudio=false;_audioStatus='Recording deleted from this device';});
    }catch(_){if(mounted)setState(()=>_audioStatus='Could not delete local recording');}
    finally{if(mounted)setState(()=>_audioBusy=false);}
  }

  Future<bool> _act(bool resolve) async {
    try {
      final owner=_owner;
      if(owner==null || await _repo.owner()!=owner)return false;
      final fresh=await _repo.incident(widget.incidentId);
      if(fresh.role!='initiator' || fresh.status!='active')return false;
      final updated=resolve
        ?await _repo.resolve(fresh.id,fresh.revision)
        :await _repo.cancel(fresh.id,fresh.revision);
      if(!mounted||await _repo.owner()!=owner)return false;
      ++_epoch;_locationExpiry?.cancel();_capture?.cancel();unawaited(_stopPlayback());
      setState((){_incident=updated;_location=null;});
      return updated.status==(resolve?'resolved':'cancelled');
    }catch(_){if(mounted)unawaited(_refresh());return false;}
  }

  Future<bool> _acknowledge() async {
    try{
      final owner=_owner;
      if(owner==null || await _repo.owner()!=owner)return false;
      final result=await _repo.acknowledge(widget.incidentId);
      if(!mounted||await _repo.owner()!=owner)return false;
      ++_epoch;
      setState(()=>_incident=result);
      unawaited(_refresh());
      return result.role=='responder' && result.myResponse=='acknowledged';
    }catch(_){if(mounted)unawaited(_refresh());return false;}
  }

  SosResponderSession _toSession(OrbitSosIncident incident) {
    // The server intentionally withholds the other responders' identities
    // from recipients. Display only their own verified response instead.
    final records=incident.role=='responder'
      ?<SosResponderPerson>[
        if(incident.myResponse!=null)SosResponderPerson(id:_owner??'self',name:'You',
          status:incident.myResponse=='acknowledged'?'Acknowledged SOS':
            incident.status=='active'?'Awaiting your response':'SOS closed'),
      ]
      :incident.responders.map((r)=>SosResponderPerson(
        id:r.id,name:r.name,status:r.state=='acknowledged'
          ?'Acknowledged SOS':incident.status=='active'?'Awaiting response':'No response before closure',
      )).toList(growable:false);
    return SosResponderSession(id:incident.id,serverConfirmed:incident.serverAccepted,
      originatorName:incident.role=='initiator'?'You':incident.initiatorName,
      circleName:'Private SOS',status:incident.status,
      responders:records,isOriginator:incident.role=='initiator',
      deliveryLabel:incident.deliveryDescription,
      recordingLabel:incident.role=='initiator'?(_recording?'Recording audio on this device (up to 10 seconds)':_audioStatus??(_hasAudio?'Recording saved privately on this device':incident.recordingConsented?'Recording not available on this device':'Not recording')):'No audio shared with responders',
      locationLabel:_locationLabel(incident));
  }

  @override
  Widget build(BuildContext context){
    final incident=_incident;
    if(_loading || incident==null){
      return Scaffold(backgroundColor:const Color(0xFF0D0F20),body:SafeArea(child:
        Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(_loading)const CircularProgressIndicator(),
          if(!_loading)...[
            const Icon(Icons.warning_amber_rounded,color:Colors.white70,size:34),
            const SizedBox(height:12),
            Padding(padding:const EdgeInsets.all(20),child:Text(_error??'Incident unavailable.',
              textAlign:TextAlign.center,style:const TextStyle(color:Colors.white))),
            TextButton(onPressed:_refresh,child:const AppGradientActionLabel('Retry')),
          ],
          TextButton(onPressed:()=>Navigator.of(context).maybePop(),child:const AppGradientActionLabel('Back')),
        ])),));
    }
    Widget? map;
    final loc=_location;
    if(_providerReady && loc!=null && incident.status=='active' && DateTime.now().isBefore(loc.expiresAt)){
      final target=LatLng(loc.latitude,loc.longitude);
      map=GoogleMap(
        key:ValueKey('sos-authorized-map-${incident.id}'),
        initialCameraPosition:CameraPosition(target:target,zoom:15),
        markers:{Marker(markerId:const MarkerId('authorized-sos-location'),position:target,
          infoWindow:const InfoWindow(title:'Shared SOS location'))},
        myLocationEnabled:false,myLocationButtonEnabled:false,
        zoomControlsEnabled:false,mapToolbarEnabled:false,
      );
    }
    return SosResponderMapScreen(
      session:_toSession(incident),liveMap:map,
      mapUnavailableLabel:!incident.locationActive?'Location not shared':!_providerReady?'Map unavailable':loc==null?(_locationIssue??'SOS location unavailable'):'Location expired',
      recordingControls:incident.role=='initiator'&&(_recording||_hasAudio)?Wrap(spacing:8,children:[
        if(_recording)TextButton(onPressed:()=>_capture?.cancel(),child:const Text('Cancel recording',style:TextStyle(color:Colors.white))),
        if(_hasAudio)TextButton(onPressed:_audioBusy?null:()=>unawaited(_togglePlayback()),child:Text(_playing?'Stop audio':'Play recording',style:const TextStyle(color:Colors.white))),
        if(_hasAudio)TextButton(onPressed:_audioBusy?null:()=>unawaited(_deleteRecording()),child:const Text('Delete recording',style:TextStyle(color:Colors.white70))),
      ]):null,
      onResolve:incident.role=='initiator' && incident.status=='active'
        ?(_)=>_act(true):null,
      onCancel:incident.role=='initiator' && incident.status=='active'
        ?(_)=>_act(false):null,
      onEngage:incident.canAcknowledge
        ?(_)=>_acknowledge():null,
    );
  }
}
