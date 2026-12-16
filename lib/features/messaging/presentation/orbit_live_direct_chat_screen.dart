import '../../../core/orbit_read_failure.dart';
import '../../realtime/presentation/orbit_realtime_refresh.dart';
import '../../realtime/data/orbit_realtime_runtime.dart' show OrbitRealtimeRuntime;
import 'dart:io';
import 'dart:typed_data';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter/services.dart';

import '../../auth/data/orbit_identity_client.dart';
import '../../friends/data/orbit_social_repository.dart';
import '../../presence/data/orbit_presence_models.dart';
import '../../presence/presentation/orbit_presence_runtime.dart';
import '../../moments/data/orbit_moment_repository.dart';
import '../../direct_chat/domain/models/direct_chat_models.dart';
import '../../direct_chat/presentation/screens/direct_chat_screen.dart';
import '../../direct_chat/presentation/widgets/live_location_card.dart';
import '../data/orbit_messaging_api.dart';
import '../data/orbit_messaging_coordinator.dart';
import '../data/orbit_messaging_local_vault.dart';
import '../data/orbit_messaging_models.dart';
import '../data/orbit_messaging_media_bridge.dart';
import '../data/orbit_messaging_reactions.dart';
import '../data/orbit_messaging_stickers.dart';
import '../data/orbit_messaging_replies.dart';
import '../../../core/navigation/app_fade_slide_page_route.dart';
import 'orbit_chat_voice_recorder.dart';
import 'orbit_live_typing_runtime.dart';
import '../../realtime/data/orbit_realtime_contract.dart';
import 'orbit_private_chat_video_viewer.dart';
import 'orbit_messaging_conversation_actions.dart';
import 'orbit_messaging_device_recovery.dart';
import '../../location/data/orbit_location_repository.dart';
import '../../location/data/orbit_location_permission_service.dart';
import '../../location/data/orbit_location_models.dart';
import '../../location/presentation/orbit_location_live_map.dart';
import '../../circles/presentation/widgets/orbit_circle_confirmation.dart';

/// The original direct-chat widget, not a competing screen. Never constructs
/// demo Miami messages or shows a fabricated live-location card.
class OrbitLiveDirectChatScreen extends StatefulWidget {
  const OrbitLiveDirectChatScreen({required this.peerId,required this.peerName,
    super.key,this.messaging,this.coordinator,this.initialDraft,this.initialOwner,this.onInitialSubmitted});
  final String peerId,peerName;
  final String? initialDraft,initialOwner;
  final VoidCallback? onInitialSubmitted;
  final OrbitMessagingApi? messaging;
  final OrbitMessagingCoordinator? coordinator;
  @override
  State<OrbitLiveDirectChatScreen> createState()=>_OrbitLiveDirectChatScreenState();
}
class _OrbitLiveDirectChatScreenState extends State<OrbitLiveDirectChatScreen>
    with WidgetsBindingObserver{
  late final OrbitMessagingApi _api=widget.messaging??OrbitMessagingApi();
  late final OrbitMessagingCoordinator _messenger=widget.coordinator??
    OrbitMessagingCoordinator(api:_api);
  final OrbitMessagingMediaBridge _media=OrbitMessagingMediaBridge();
  final Map<String,OrbitEncryptedChatMedia> _videoManifests={};
  bool _recoveringMedia=false;
  bool _sharingLocation=false;
  bool _publishingLocation=false;
  bool _initialSubmitted=false;
  final _location=OrbitLocationRepository();
  bool _syncing=false,_syncAgain=false,_openingVideo=false;
  bool _recoveringDevice=false;
  bool get _needsDeviceRecovery=>_error==orbitMessagingIdentityChangedMessage;
  int _activeMediaSends=0;
  DateTime? _lastMediaRecovery;
  List<DirectChatMessage> _messages=const [];
  // A successful location grant and encrypted chat publication are separate.
  // Keep an account/thread-scoped in-flight card until mailbox reconciliation.
  DirectChatMessage? _locationPreview;
  String? _locationPreviewThread;
  bool _locationPreviewDurable=false;
  List<DirectChatMessage> get _visibleMessages {
    final p=_locationPreview;
    if(p==null||!_cryptoReady||p.senderId!=_owner||
      _locationPreviewThread!=_thread?.id||_messages.any((m)=>m.id==p.id))return _messages;
    return [..._messages,p]..sort((a,b)=>a.createdAt.compareTo(b.createdAt));
  }
  void _reconcileLocationPreview(List<DirectChatMessage> next,String owner,String thread,bool ready){
    final p=_locationPreview;
    if(p==null)return;
    if(!ready||p.senderId!=owner||_locationPreviewThread!=thread||
      next.any((m)=>m.id==p.id)||_messenger.redactedMessageIds(owner,thread).contains(p.id)||
      (_locationPreviewDurable&&p.id.startsWith('local-'))){
      _locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;
    }
  }
  List<DirectChatMessage> _olderMessages=const [];
  OrbitConversation? _thread;
  String? _owner;
  bool _loading=true,_cryptoReady=false;
  String? _error;
  Timer? _timer;
  OrbitLiveTypingRuntime? _typingRuntime;
  bool _otherTyping=false;
  OrbitPresenceMember? _peerPresence;
  Uint8List? _peerAvatar;
  String? _peerAvatarId;
  Timer? _peerTimer,_peerLocationExpiry;
  bool _peerLocationLoading=false;
  String? _peerLocationName;
  DateTime? _peerLocationUntil;
  bool _peerLocationFresh=false;
  void _clearPeerLocation(){
    _peerLocationExpiry?.cancel();_peerLocationExpiry=null;
    _peerLocationName=null;_peerLocationUntil=null;_peerLocationFresh=false;
  }
  String get _headerStatus {
    if(_otherTyping)return 'Typing…';
    if(_foreground&&_cryptoReady&&_peerLocationUntil?.isAfter(DateTime.now())==true){
      final name=_peerLocationName??'Approximate location';
      return (_peerLocationFresh?'Live · ':'Location paused · ')+name;
    }
    return _peerOnline?'Online':(_peerPresence?.labelAt(DateTime.now())??'Location not shared');
  }
  Future<void> _refreshPeerLocation() async{
    if(_peerLocationLoading||!mounted||!_foreground||!_cryptoReady||_owner==null)return;
    _peerLocationLoading=true;
    final owner=_owner,generation=_presenceGeneration,peer=widget.peerId;
    bool current()=>mounted&&_foreground&&_cryptoReady&&_owner==owner&&
      generation==_presenceGeneration&&widget.peerId==peer;
    try{
      final preview=await _chatLocationPreview(peer);
      if(!current())return;
      if(preview==null||!preview.validUntil.isAfter(DateTime.now())){
        setState(_clearPeerLocation);return;
      }
      // Only an already-authorized approximate projection reaches the OS
      // geocoder. Never pass a device's raw GPS, account ID or street address.
      String? name;
      try{
        final value=await const MethodChannel('orbit/location_label').invokeMethod<String>('locality',{
          'latitude':preview.marker.latitude,'longitude':preview.marker.longitude,
        }).timeout(const Duration(seconds:6));
        if(value!=null&&value.trim().isNotEmpty&&value.length<=100)name=value.trim();
      }catch(_){/* No fabricated place when the platform geocoder is unavailable. */}
      if(!current()||await _api.owner!=owner||!current())return;
      if(!preview.validUntil.isAfter(DateTime.now())){setState(_clearPeerLocation);return;}
      _peerLocationExpiry?.cancel();
      setState((){
        _peerLocationName=name;_peerLocationUntil=preview.validUntil;
        _peerLocationFresh=preview.marker.state=='updated';
      });
      _peerLocationExpiry=Timer(preview.validUntil.difference(DateTime.now()),(){
        if(current())setState(_clearPeerLocation);
      });
    }catch(_){if(current())setState(_clearPeerLocation);}
    finally{_peerLocationLoading=false;}
  }
  void _clearPeerAvatar(){final bytes=_peerAvatar;_peerAvatar=null;_peerAvatarId=null;if(bytes!=null)unawaited(MemoryImage(bytes).evict());}
  final _social=OrbitSocialRepository();
  bool _presenceLoading=false;
  int _presenceGeneration=0;
  bool get _foreground=>WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed;
  Future<void> _refreshPeerPresence() async {
    unawaited(_refreshPeerLocation());
    if(_presenceLoading||!_foreground||_owner==null||!_cryptoReady)return;
    _presenceLoading=true;
    final owner=_owner,generation=_presenceGeneration;
    try{
      final person=await _social.preview(widget.peerId);
      if(!mounted||!_foreground||generation!=_presenceGeneration||owner==null||_owner!=owner||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      if(!mounted||!_foreground||generation!=_presenceGeneration||_owner!=owner)return;
      if(person.id!=widget.peerId)throw const FormatException('Person mismatch');
      final id=person.avatarMediaId;
      setState((){
        _peerPresence=person.presence;
        if(id!=_peerAvatarId)_clearPeerAvatar();
      });
      if(id!=null&&_peerAvatar==null){
        Uint8List? bytes;
        try{bytes=await OrbitMomentRepository(expectedOwner:owner).authorAvatar(id);}catch(_){}
        if(!mounted||!_foreground||generation!=_presenceGeneration||_owner!=owner||!_cryptoReady||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner){if(bytes!=null)unawaited(MemoryImage(bytes).evict());return;}
        if(mounted&&generation==_presenceGeneration&&_owner==owner)setState((){_clearPeerAvatar();_peerAvatar=bytes;_peerAvatarId=bytes==null?null:id;});
      }
    }catch(_){if(mounted&&generation==_presenceGeneration&&_owner==owner)setState((){_peerPresence=null;_clearPeerAvatar();_clearPeerLocation();});}
    finally{_presenceLoading=false;}
  }
  bool get _peerOnline=>_foreground && _peerPresence?.validAt(DateTime.now())==true && _peerPresence?.state=='active_now';
  bool _relayWasOffline=false;
  int _epoch=0;
  DateTime? _lastOutboxRetry;

  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState(){
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'messaging','social','circles','presence'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:_load,fallback:false,minimumInterval:const Duration(milliseconds:800),debounce:const Duration(milliseconds:200))..start();

    WidgetsBinding.instance.addObserver(this);
    _load();
    _peerTimer=Timer.periodic(const Duration(seconds:15),(_){if(mounted&&_foreground&&ModalRoute.of(context)?.isCurrent==true)unawaited(_refreshPeerPresence());});
    _typingRuntime=OrbitLiveTypingRuntime(read:_api.typingNow,
      scope:()=>_cryptoReady?_thread?.id:null,
      visible:()=>OrbitRealtimeRefresh.current(this),onChanged:(ids){
        final next=ids.contains(widget.peerId);
        if(mounted&&_otherTyping!=next)setState(()=>_otherTyping=next);
      })..start();
    _timer=Timer.periodic(const Duration(seconds:8),(_){
      if(!mounted || ModalRoute.of(context)?.isCurrent!=true ||
          WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed)return;
      final realtime=OrbitRealtimeRuntime.instance;
      if(OrbitRealtimeRollout.selected && realtime.connected && realtime.allows('messaging')){
        // Healthy realtime delivers invalidations; no periodic chat reload.
        final thread=_thread;
        if(thread!=null&&_cryptoReady)unawaited(_recoverPendingMedia(thread));
        return;
      }
      // Bounded silent fallback when realtime is unavailable.
      if(OrbitRealtimeRollout.selected){_m25Refresh?.poll();}else{unawaited(_load());}
    });
  }
  @override
  void dispose(){
    _m25Refresh?.dispose();
    _peerTimer?.cancel();++_presenceGeneration;_clearPeerAvatar();_clearPeerLocation();

    _epoch++;
    unawaited(_messenger.stopRelay());
    _videoManifests.clear();
    _media.clearPlaybackCache();
    _timer?.cancel();
    _typingRuntime?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state==AppLifecycleState.resumed){unawaited(_load());_typingRuntime?.request();}
    else {_media.clearPlaybackCache();++_presenceGeneration;if(mounted)setState((){_peerPresence=null;_clearPeerAvatar();_clearPeerLocation();});_typingRuntime?.clear();unawaited(_messenger.stopRelay());}
  }
  String _time(DateTime date) {
    final local=date.toLocal();
    final hour=local.hour>12?local.hour-12:local.hour==0?12:local.hour;
    return hour.toString()+':'+local.minute.toString().padLeft(2,'0');
  }
  Future<bool> _retryQueuedCiphertext() async {
    final now=DateTime.now();
    if(_lastOutboxRetry!=null &&
        now.difference(_lastOutboxRetry!)<const Duration(minutes:1))return false;
    _lastOutboxRetry=now;
    OrbitMessagingRetryResult outcome;
    try{
      outcome=await _messenger.retryPending();
    }on OrbitIdentityException catch(error){
      if(error.statusCode==null||error.statusCode==408||
          error.statusCode==429||
          (error.statusCode!=null&&error.statusCode! >= 500)){
        // The encrypted queue is retained on transient network failures.
        return false;
      }
      rethrow;
    }
    if(outcome.needsReview>0 && mounted &&
        ModalRoute.of(context)?.isCurrent==true){
      // Keep failed ciphertext in the encrypted local queue. Never mark it
      // delivered or automatically re-encrypt after consent/key revocation.
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content:Text('Some queued encrypted messages need review '
          'before they can be delivered.')));
    }
    return outcome.sent>0;
  }

  Future<OrbitMessagingSendResult> _commitStagedMedia(
      OrbitConversation thread,OrbitEncryptedChatMedia manifest) async {
    // Preserve the staged encrypted upload until the ciphertext outbox is
    // durably committed, even if the HTTPS acknowledgement is lost.
    try{
      final result=await _messenger.sendMedia(thread,manifest);
      if(result.queued || result.accepted){
        try{await _media.acknowledgeStaged(manifest);}
        catch(_){ /* Keep checkpoint for stable-ID retry. */ }
      }
      return result;
    }on OrbitQueuedMessageException {
      // The failed ciphertext is still preserved in the local outbox.
      try{await _media.acknowledgeStaged(manifest);}
      catch(_){ /* Account-bound cleanup can retry later. */ }
      rethrow;
    }
  }

  Future<OrbitMessagingSendResult> _commitAlbum(OrbitConversation thread,
      String albumId,List<OrbitEncryptedChatMedia> photos) async {
    try{
      final result=await _messenger.sendAlbum(thread,albumId,photos);
      if(result.accepted||result.queued){
        for(final photo in photos){
          try{await _media.acknowledgeStaged(photo);}catch(_){}
        }
      }
      return result;
    }on OrbitQueuedMessageException{
      for(final photo in photos){
        try{await _media.acknowledgeStaged(photo);}catch(_){}
      }
      rethrow;
    }
  }

  Future<OrbitMessagingSendResult> _sendAlbum(OrbitConversation thread,
      String albumId,List<String> paths) async {
    if(paths.length<2||paths.length>10)throw const FormatException('Select 2 to 10 photos.');
    final photos=<OrbitEncryptedChatMedia>[];
    Object? failure;
    // Checkpoint every selected photo; recovery never publishes separate bubbles.
    for(var i=0;i<paths.length;i++){
      try{
        photos.add(await _media.stage(conversation:thread,original:File(paths[i]),
          kind:'image',albumId:albumId,albumIndex:i,albumCount:paths.length));
      }catch(error){failure??=error;}
    }
    if(failure!=null)throw failure;
    return _commitAlbum(thread,albumId,photos);
  }

  Future<void> _retry() async {
    if(!_needsDeviceRecovery){await _load();return;}
    final owner=_owner;
    if(_recoveringDevice||owner==null||!mounted)return;
    _recoveringDevice=true;
    ++_epoch;
    try{await showOrbitMessagingDeviceRecovery(context,expectedOwner:owner);}
    finally{_recoveringDevice=false;}
  }

  Future<void> _load() async {
    if(!mounted||_recoveringDevice||_needsDeviceRecovery||_publishingLocation)return;
    if(_syncing){_syncAgain=true;return;}
    _syncing=true;
    try{await _sync();}finally{
      _syncing=false;
      if(mounted&&_syncAgain){_syncAgain=false;unawaited(_load());}
    }
  }

  Future<void> _recoverPendingMedia(OrbitConversation thread) async {
    if(!mounted||_recoveringMedia||_activeMediaSends>0)return;
    final now=DateTime.now();
    if(_lastMediaRecovery!=null&&now.difference(_lastMediaRecovery!)<const Duration(seconds:25))return;
    _lastMediaRecovery=now;
    _recoveringMedia=true;
    bool published=false;
    try{
      try{published=await _retryQueuedCiphertext();}catch(_){}
      final recovered=await _media.resumePending(thread);
      final albums=<String,List<OrbitEncryptedChatMedia>>{};
      for(final part in recovered){
        if(part.albumId!=null)(albums[part.albumId!]??=<OrbitEncryptedChatMedia>[]).add(part);
      }
      for(final entry in albums.entries){
        if(!mounted||_thread?.id!=thread.id||_activeMediaSends>0)break;
        try{
          if(await _messenger.albumAlreadyQueuedOrPublished(thread,entry.key)){
            for(final part in entry.value){await _media.acknowledgeStaged(part);}
            continue;
          }
          final photos=OrbitEncryptedChatAlbum.completeParts(entry.value);
          if(photos==null)continue;
          final result=await _commitAlbum(thread,entry.key,photos);
          published=published||result.accepted||result.queued;
        }catch(_){}
      }
      for(final pending in recovered.where((part)=>part.albumId==null)){
        if(!mounted||_thread?.id!=thread.id||_activeMediaSends>0)break;
        try{
          if(await _messenger.mediaAlreadyQueuedOrPublished(thread,pending)){
            await _media.acknowledgeStaged(pending);continue;
          }
          final result=await _commitStagedMedia(thread,pending);
          published=published||result.accepted||result.queued;
        }catch(_){}
      }
    }catch(_){}finally{_recoveringMedia=false;}
    if(mounted&&published)unawaited(_load());
  }

  Future<void> _sync() async {
    final epoch=++_epoch;
    String phase='conversation';
    if(_thread==null && mounted)setState(()=>_loading=true);
    try {
      final owner=await _api.owner;
      final thread=await _api.direct(widget.peerId);
      phase='encryption';
      final ready=await _messenger.secureReady();
      if(!mounted||epoch!=_epoch||await _api.owner!=owner||!mounted||epoch!=_epoch)return;
      // Enable the verified composer while the first history sync runs.
      // Never expose old history from a different account/thread.
      if(ready&&(_thread==null||_owner!=owner||_thread?.id!=thread.id)){
        setState((){_locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;_thread=thread;_owner=owner;_cryptoReady=true;_messages=const [];_olderMessages=const [];_error=null;});
      }
      List<DirectChatMessage> next=const [];
      if(ready){
        phase='history';
        if(_relayWasOffline){await _messenger.stopRelay();_relayWasOffline=false;_lastOutboxRetry=null;}
        else if(_messenger.relayActive){await _messenger.revalidateRelay(thread);}
        final history=await _messenger.refresh(thread);
        next=await _renderHistory(history,thread,owner);
        final redacted=_messenger.redactedMessageIds(owner,thread.id);
        _olderMessages=_olderMessages.where(
          (item)=>!redacted.contains(item.id)).toList(growable:false);
        final ids=next.map((item)=>item.id).toSet();
        next=[..._olderMessages.where((item)=>!ids.contains(item.id)),
          ...next]..sort((a,b)=>a.createdAt.compareTo(b.createdAt));
      }
      if(!mounted||epoch!=_epoch||await _api.owner!=owner||!mounted||epoch!=_epoch)return;
      if(!ready){_olderMessages=const [];await _messenger.stopRelay();}
      setState((){
        if(_owner!=owner||!ready){++_presenceGeneration;_peerPresence=null;_clearPeerAvatar();_clearPeerLocation();}
        _reconcileLocationPreview(next,owner,thread.id,ready);
        _owner=owner;_thread=thread;_cryptoReady=ready;
        _messages=next;_loading=false;
        _error=ready?null:(_messenger.readinessIssue??'Secure messaging is unavailable.');
      });
      if(ready)unawaited(_recoverPendingMedia(thread));
      unawaited(_refreshPeerPresence());
      _typingRuntime?.request();
    }on OrbitMessagingSecurityException{
      await _messenger.stopRelay();
      if(!mounted||epoch!=_epoch)return;
      _typingRuntime?.clear();
      setState((){
        ++_presenceGeneration;_peerPresence=null;_clearPeerAvatar();_clearPeerLocation();_loading=false;_cryptoReady=false;_thread=null;_locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;
        _messages=const [];
        _olderMessages=const [];
        _videoManifests.clear();_media.clearPlaybackCache();
        _error='An encrypted message could not be verified. '
          'It was not acknowledged or deleted. Reconnect to retry safely.';
      });
    }catch(error){
      debugPrint('Orbit direct chat $phase: ${error.runtimeType} HTTP ${error is OrbitIdentityException?error.statusCode:'n/a'}');
      if(!mounted||epoch!=_epoch)return;
      final thread=_thread;
      if(error is OrbitIdentityException &&
         error.statusCode==null&&
         thread!=null&&await _messenger.canRelay(thread)){
        if(!mounted||epoch!=_epoch)return;
        // Existing chat rendering; offline previews remain local only.
        _relayWasOffline=true;
        await _messenger.retryRelayOffline(thread);
        final owner=await _api.owner;
        final history=await _messenger.relayHistory(thread);
        final next=await _renderHistory(history,thread,owner,offline:true);
        if(!mounted||epoch!=_epoch)return;
        setState((){_messages=next;_loading=false;_cryptoReady=true;_error=null;_otherTyping=false;});
        return;
      }
      await _messenger.stopRelay();
      if(!mounted||epoch!=_epoch)return;
      if(orbitTemporaryReadFailure(error)&&_thread!=null){
        setState((){_loading=false;_cryptoReady=false;_error='Connection interrupted. Reconnect to send securely.';});return;
      }
      setState((){
        ++_presenceGeneration;_peerPresence=null;_clearPeerAvatar();_clearPeerLocation();_loading=false;_cryptoReady=false;_thread=null;_locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;
        _messages=const [];
        _olderMessages=const [];
        _videoManifests.clear();_media.clearPlaybackCache();
        _error=orbitMessagingOpenError(error,phase:phase,fallback:'This conversation is unavailable. Verify friendship, device trust and privacy settings.');
      });
    }
  }
  Future<List<DirectChatMessage>> _renderHistory(
      List<OrbitLocalDecryptedMessage> history,
      OrbitConversation thread,String owner,{bool offline=false}) async {
    final reactionState=OrbitReactionReducer.fold(history,localUser:owner);
    final reviewIds=await _messenger.vault.reviewRequiredMessageIds(thread.id);
    // Only the newest few sent messages need receipt polling on shared
    // hosting. Sender acknowledgements remain different from device
    // delivered and explicit recipient-opt-in read acknowledgements.
    final status=<String,DirectChatDeliveryStatus>{};
    final newest=history.where((e)=>e.senderId==owner &&
      !e.id.startsWith('local-') &&
      (e.kind=='text'||e.kind=='reply')).toList().reversed.take(5);
    await Future.wait((offline?<OrbitLocalDecryptedMessage>[]:newest).map((entry) async {
      try{
        final r=await _api.receipts(thread.id,entry.id);
        final reads=(r['read_users'] as num?)?.toInt()??0;
        final delivered=(r['delivered_devices'] as num?)?.toInt()??0;
        status[entry.id]=reads>0?DirectChatDeliveryStatus.read:
          delivered>0?DirectChatDeliveryStatus.delivered:
            DirectChatDeliveryStatus.sent;
      }catch(_){status[entry.id]=DirectChatDeliveryStatus.sent;}
    }));
    final loaded=<DirectChatMessage>[];
    for(final entry in history){
      if(entry.kind=='reaction')continue;
      final reply=entry.kind=='reply'
        ?OrbitEncryptedReply.fromText(entry.text):null;
      final manifest=OrbitEncryptedChatMedia.tryParse(entry.text);
      final parsedAlbum=entry.kind=='image'?OrbitEncryptedChatAlbum.tryParse(entry.text):null;
      final album=parsedAlbum!=null&&parsedAlbum.parts.every((p)=>p.contentKey?.owner==entry.senderId)?parsedAlbum:null;
      final validSticker=entry.kind=='sticker' &&
        OrbitChatSticker.tryParse(entry.text)!=null;
      final malformedMedia=manifest==null && album==null &&
        const ['image','voice','video'].contains(entry.kind);
      if(manifest!=null && manifest.kind=='video'){
        _videoManifests[manifest.mediaId]=manifest;
      }
      var type=entry.senderId==owner
        ?DirectChatMessageType.sentText:DirectChatMessageType.receivedText;
      String? text=malformedMedia
        ?'Encrypted media is unavailable.'
        :entry.kind=='sticker' && !validSticker
          ?'Sticker unavailable.':entry.text;
      if(reply!=null){
        final original=history.where((e)=>e.id==reply.targetId).toList();
        final source=original.isEmpty?null:original.first;
        final quote=source==null?'Original message'
          :source.kind=='sticker'?'Sticker'
          :const ['image','video','voice'].contains(source.kind)
            ?'Encrypted attachment':source.text;
        text='↪ '+(quote.length>60?quote.substring(0,60)+'…':quote)+
          '\n'+reply.text;
      }
      Uint8List? bytes;
      Duration? audioLength;
      List<Uint8List?> albumBytes=const [];
      if(album!=null){
        type=entry.senderId==owner?DirectChatMessageType.sentMultiImage:DirectChatMessageType.receivedMultiImage;
        albumBytes=await Future.wait(album.parts.map((photo) async {
          try{if(offline)return null;return await _media.open(photo);}catch(_){return null;}
        }));
        text=null;
      }else if(manifest!=null){
        try{
          if(offline)throw const FormatException('Media requires internet.');
          if(manifest.kind!='video'){
            bytes=await _media.open(manifest);
          }
          if(manifest.kind=='image'){
            type=entry.senderId==owner
              ?DirectChatMessageType.sentImage:DirectChatMessageType.receivedImage;
          }else if(manifest.kind=='voice'){
            type=entry.senderId==owner
              ?DirectChatMessageType.sentAudio:DirectChatMessageType.receivedAudio;
            audioLength=Duration(milliseconds:manifest.durationMs??1000);
          }else {
            type=DirectChatMessageType.futureVideo;
          }
          text=null;
        }catch(_){
          // Never render a private storage path, raw media manifest or
          // public URL when recipient access or key is revoked.
          type=entry.senderId==owner
            ?DirectChatMessageType.sentText:DirectChatMessageType.receivedText;
          text='Encrypted media is no longer available.';
        }
      }
      loaded.add(DirectChatMessage(
        id:entry.id,conversationId:thread.id,
        readEnvelopeId:entry.envelopeId,
        type:type,senderId:entry.senderId,
        senderName:entry.senderId==owner?'You':widget.peerName,
        isMine:entry.senderId==owner,text:text,
        audioBytes:manifest?.kind=='voice'?bytes:null,
        audioDuration:audioLength,
        imageBytes:manifest?.kind=='image'?bytes:null,
        images:album==null?const []:List<String>.filled(album.parts.length,''),
        albumBytes:albumBytes,albumId:album?.albumId,
        videoMediaId:manifest?.kind=='video'?manifest!.mediaId:null,
        reactions:reactionState[entry.id]?.counts??const <String,int>{},
        selectedReaction:reactionState[entry.id]?.selected,
        timestamp:_time(entry.createdAt),createdAt:entry.createdAt,
        showDeliveryStatus:entry.senderId==owner,
        deliveryStatus:entry.senderId==owner
          ?entry.id.startsWith('local-')
            ?reviewIds.contains(entry.id)
              ?DirectChatDeliveryStatus.failed
              :DirectChatDeliveryStatus.waiting
            :status[entry.id]??DirectChatDeliveryStatus.sent
          :DirectChatDeliveryStatus.delivered));
    }
    return loaded;
  }

  Future<List<DirectChatMessage>> _loadOlder() async {
    final thread=_thread;
    final owner=_owner;
    if(thread==null||owner==null||!_cryptoReady){
      return const <DirectChatMessage>[];
    }
    List<OrbitLocalDecryptedMessage> raw;
    try{
      raw=await _messenger.loadOlder(thread);
    }on OrbitIdentityException catch(error){
      if(!mounted)return const <DirectChatMessage>[];
      if(error.statusCode==401||error.statusCode==403||
          error.statusCode==404||error.statusCode==409){
        // Revoked access and failed authentication must clear stale bubbles.
        setState((){
          _cryptoReady=false;_thread=null;_locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;
          _messages=const [];_olderMessages=const [];
          _error='Earlier encrypted messages cannot be verified. '
            'Reconnect to check permissions and message keys.';
        });
      }else{
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
          content:Text('Earlier messages are unavailable. '
            'Reconnect and scroll up to retry.')));
      }
      return const <DirectChatMessage>[];
    }
    if(!mounted||raw.isEmpty)return const <DirectChatMessage>[];
    final rendered=await _renderHistory(raw,thread,owner);
    final known={..._olderMessages.map((item)=>item.id),
      ..._messages.map((item)=>item.id)};
    _olderMessages=[...rendered.where((item)=>!known.contains(item.id)),
      ..._olderMessages];
    return rendered;
  }

  Future<void> _playVideo(String mediaId) async {
    if(_openingVideo)return;
    final manifest=_videoManifests[mediaId];
    if(manifest==null||!_cryptoReady)return;
    _openingVideo=true;
    try{
      await _messenger.stopRelay();
      if(!mounted)return;
      await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
        builder:(_)=>OrbitPrivateChatVideoViewer(loadFile:()=>_media.openVideo(manifest))));
    }finally{_openingVideo=false;}
  }

  Future<void> _more() async {
    OrbitConversation thread;
    try{
      // Even when a contact's identity changed and decryption is held,
      // the user must be able to reach the independent key-review action.
      thread=_thread??await _api.direct(widget.peerId);
    }catch(_){return;}
    if(!mounted)return;
    await OrbitMessagingConversationActions(
      api:_api,coordinator:_messenger).openDirect(context,
      thread:thread,peerId:widget.peerId,
      showEncryptionReview:_messenger.cipher.independentlyVerified,
      relayActive:_messenger.relayActive,
      onToggleRelay:_messenger.cipher.independentlyVerified?() async{
        if(_messenger.relayActive){await _messenger.stopRelay(revoke:true);}
        else{await _messenger.startRelay(thread);}
        if(mounted)setState((){});
      }:null,
      showFailedReview:_messages.any((m)=>
        m.deliveryStatus==DirectChatDeliveryStatus.failed),
      onFailedCleared:()=>unawaited(_load()),
      evidenceCandidates:_messages.where((message)=>
        !message.id.startsWith('local-') &&
        (message.type==DirectChatMessageType.receivedText ||
         message.type==DirectChatMessageType.sentText) &&
        message.text!=null && message.text!.trim().isNotEmpty
      ).map<OrbitReportableMessage>((message)=>(
        id:message.id,text:message.text!.trim())).toList(growable:false),
      onClose:(){unawaited(_messenger.stopRelay());Navigator.of(context).maybePop();});
  }

  void _viewed(String envelopeId){
    final thread=_thread;
    if(thread==null||!_cryptoReady)return;
    unawaited(_messenger.viewed(thread,envelopeId,
      const Duration(milliseconds:700)).catchError((_){
        // The server alone enforces the user's read-receipt privacy opt-out.
      }));
  }

  void _setTyping(bool active){
    final thread=_thread;
    if(thread==null||!_cryptoReady)return;
    unawaited(_api.typing(thread.id,active).then<void>((_) {},
      onError:(_){/* Respect Ghost Mode and server typing opt-out. */}));
  }


  Future<void> _send(DirectChatMessage message) async {
    final thread=_thread;
    if(thread==null || !_cryptoReady){
      throw OrbitIdentityException('Encrypted messaging is unavailable.',503);
    }
    final mediaSend=const [DirectChatMessageType.sentImage,DirectChatMessageType.sentMultiImage,DirectChatMessageType.futureVideo,DirectChatMessageType.sentAudio].contains(message.type);
    if(mediaSend)_activeMediaSends++;
    try{
    OrbitMessagingSendResult result;
    if(message.type==DirectChatMessageType.sentMultiImage){
      if(!message.id.startsWith('local-'))throw const FormatException('Invalid album ID.');
      result=await _sendAlbum(thread,message.id.substring(6),message.images);
    }else if(message.type==DirectChatMessageType.sentImage){
      final path=message.imageUrl;
      if(path==null)throw OrbitIdentityException(
        'Image is unavailable for encrypted upload.',422);
      final manifest=await _media.stage(conversation:thread,
        original:File(path),kind:'image');
      result=await _commitStagedMedia(thread,manifest);
    }else if(message.type==DirectChatMessageType.futureVideo){
      final path=message.videoUrl;
      if(path==null||message.videoDuration==null){
        throw OrbitIdentityException('Video is unavailable.',422);
      }
      final manifest=await _media.stage(conversation:thread,
        original:File(path),kind:'video',
        durationMs:message.videoDuration!.inMilliseconds);
      result=await _commitStagedMedia(thread,manifest);
    }else if(message.type==DirectChatMessageType.sentAudio){
      final path=message.audioUrl;
      if(path==null)throw OrbitIdentityException(
        'Voice recording is unavailable.',422);
      final recording=File(path);
      try{
        final manifest=await _media.stage(conversation:thread,
          original:recording,kind:'voice',
          durationMs:message.audioDuration?.inMilliseconds);
        result=await _commitStagedMedia(thread,manifest);
      }finally{
        await OrbitChatVoiceRecorder.discardTemporaryCapture(recording);
      }
    }else if(message.replyToId!=null){
      if(message.replyToId!.startsWith('local-relay-'))throw OrbitIdentityException(
        'Wait for the encrypted message to synchronize.',503);
      result=await _messenger.sendReply(thread,
        targetId:message.replyToId!,text:message.text??'');
    }else{
      final sticker=OrbitChatSticker.tryParse(message.text);
      result=sticker==null
        ?await _messenger.sendText(thread,message.text??'')
        :await _messenger.sendSticker(thread,sticker);
    }
    if(result.queued||result.accepted)_confirmInitial(message,thread);
    if(result.queued){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('Encrypted message queued offline; not yet delivered.')));
      if(result.clientId==null){
        throw OrbitMessagingSecurityException(
          'Encrypted queue did not return a stable retry identifier.',503);
      }
      throw OrbitQueuedMessageException(result.clientId!);
    }
    if(!result.accepted)throw OrbitMessagingSecurityException('Encrypted message was not acknowledged.',503);
    // Replace the temporary bubble with canonical encrypted server message IDs,
    // making reply/reaction targets valid across every approved device.
    if(mounted)WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted)unawaited(_load());
    });
    }on OrbitQueuedMessageException{
      _confirmInitial(message,thread);
      rethrow;
    }finally{if(mediaSend)_activeMediaSends--;}
  }

  void _confirmInitial(DirectChatMessage message,OrbitConversation thread){
    if(_initialSubmitted||widget.initialOwner!=_owner||message.conversationId!=thread.id||
      message.text!=widget.initialDraft||message.replyToId!=null)return;
    _initialSubmitted=true;widget.onInitialSubmitted?.call();
  }

  Future<void> _shareLocation() async {
    final thread=_thread,owner=_owner;
    if(_sharingLocation||thread==null||owner==null||!_cryptoReady)return;
    _sharingLocation=true;
    OrbitLocationShare? created;
    bool sampleAccepted=false;
    DirectChatMessage? preview;
    bool sameChat()=>mounted&&_thread?.id==thread.id&&_owner==owner&&_cryptoReady;
    void showPreview(DirectChatMessage value,{bool durable=false}){
      if(!sameChat())return;
      setState((){
        _locationPreview=_messages.any((m)=>m.id==value.id)?null:value;
        _locationPreviewThread=thread.id;
        _locationPreviewDurable=durable;
      });
    }
    void notice(String text){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(text)));
    }
    try{
      final cap=await _location.capabilities();
      if(!mounted)return;
      if(!cap.global.sharing){
        notice('Enable Location Sharing in Privacy Settings.');
        return;
      }
      final confirmed=await showOrbitCircleConfirmation(context:context,
        title:'Share your location',
        description:'Share your approximate location with ${widget.peerName} only, for up to one hour. You can stop sharing in Orbit.',
        confirmLabel:'Share location');
      if(!confirmed||!mounted||!_foreground)return;
      const gps=OrbitLocationPermissionService();
      if(!await gps.granted(request:true)){
        notice('Allow device location to share your location.');return;
      }
      final position=await gps.current();
      if(!mounted||!_foreground||_thread?.id!=thread.id||await _api.owner!=owner)return;
      created=await _location.createChatSnapshot(peerId:widget.peerId,
        latitude:position.latitude,longitude:position.longitude,
        accuracy:position.accuracy,observedAt:position.timestamp);
      if(!mounted||!_foreground||_thread?.id!=thread.id||await _api.owner!=owner){
        if(await _api.owner==owner)await _location.revoke(created.id);
        return;
      }
      sampleAccepted=true;
      // Suppress stale mailbox snapshots while promoting this one card
      // from the local outbox ID to the canonical server ID.
      _publishingLocation=true;
      ++_epoch;
      final clientId=const Uuid().v4();
      final now=DateTime.now();
      preview=DirectChatMessage(id:'local-'+clientId,
        conversationId:thread.id,type:DirectChatMessageType.sentText,
        senderId:owner,senderName:'You',isMine:true,text:OrbitChatLocationReference.encode(created.id),
        timestamp:_time(now),createdAt:now,showDeliveryStatus:true,
        deliveryStatus:DirectChatDeliveryStatus.sending);
      showPreview(preview!);
      final result=await _messenger.sendLocationShare(thread,clientId:clientId,expectedOwner:owner,snapshotId:created.id);
      if(!sameChat()||await _api.owner!=owner||!sameChat())return;
      if(result.queued&&result.clientId!=null){
        showPreview(preview!.copyWith(id:'local-'+result.clientId!,
          deliveryStatus:DirectChatDeliveryStatus.waiting),durable:true);
      }else if(result.accepted&&result.messageId!=null){
        showPreview(preview!.copyWith(id:result.messageId!,
          deliveryStatus:DirectChatDeliveryStatus.sent));
      }else{
        throw OrbitMessagingSecurityException('Encrypted location message was not acknowledged.',503);
      }
      if(mounted)unawaited(_load());
    }on OrbitQueuedMessageException catch(error){
      if(preview!=null&&sameChat()&&await _api.owner==owner){
        showPreview(preview!.copyWith(id:'local-'+error.clientId,
          deliveryStatus:error.needsReview?DirectChatDeliveryStatus.failed:DirectChatDeliveryStatus.waiting),durable:true);
        if(error.needsReview)notice(error.failureReason??'Location shared; encrypted chat send needs review.');
        unawaited(_load());
      }
    }catch(error){
      debugPrint('Orbit direct location: ${error.runtimeType} HTTP ${error is OrbitIdentityException?error.statusCode:'n/a'}');
      if(created!=null&&!sampleAccepted){
        try{if(await _api.owner==owner)await _location.revoke(created.id);}catch(_){}
      }
      if(sampleAccepted&&preview!=null&&sameChat()){
        showPreview(preview!.copyWith(deliveryStatus:DirectChatDeliveryStatus.failed));
        notice('Location shared. '+orbitMessagingSendError(error));
        unawaited(_load());
      }else if(!sampleAccepted){
        notice(error is OrbitIdentityException&&[403,409,422,429].contains(error.statusCode)
          ?error.message:'Could not obtain or share your location. Check GPS permission and try again.');
      }
    }finally{
      _sharingLocation=false;
      final refresh=_publishingLocation;
      _publishingLocation=false;
      if(refresh&&mounted)unawaited(_load());
    }
  }

  Future<OrbitChatLocationPreview?> _chatLocationPreview(String senderId,{String? snapshotId}) async{
    final owner=_owner,thread=_thread;
    if(owner==null||thread==null||!_cryptoReady||!_foreground)return null;
    if(await _api.owner!=owner)return null;
    final preview=await _location.chatPreview(senderId:senderId,peerId:widget.peerId,snapshotId:snapshotId);
    if(!mounted||!_foreground||!_cryptoReady||_owner!=owner||_thread?.id!=thread.id||await _api.owner!=owner)return null;
    return preview;
  }

  void _openSharedLocation(DirectChatMessage message){
    final id=OrbitChatLocationReference.snapshotId(message.text);
    if(id!=null){
      Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(builder:(_)=>Scaffold(
        appBar:AppBar(title:const Text('Shared location')),
        body:SafeArea(child:Padding(padding:const EdgeInsets.all(16),child:LiveLocationCard(
          title:'Shared location',subtitle:'Location unavailable or expired',expandedMap:true,
          previewExpiresAt:message.createdAt.add(const Duration(hours:1)),
          previewLoader:()=>_chatLocationPreview(message.senderId,snapshotId:id),onViewMap:(){}))))));
      return;
    }
    // The chat body never contains coordinates. M10 performs current
    // authorization, expiry and freshness checks before any marker appears.
    Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Shared location')),
        body:OrbitLocationLiveMap(focusUserId:message.isMine?null:widget.peerId))));
  }

  Future<void> _react(String id,String? selected,Map<String,int> counts) async {
    final thread=_thread;
    if(thread==null||!_cryptoReady||id.startsWith('local-relay-'))throw OrbitIdentityException(
      'Wait for the encrypted message to synchronize.',503);
    final result=await _messenger.sendReaction(
      thread,targetId:id,selected:selected);
    if(!result.accepted||result.queued)throw OrbitIdentityException(
      'Encrypted reaction was queued but not delivered.',503);
  }

  @override
  Widget build(BuildContext context)=>Listener(
    behavior:HitTestBehavior.translucent,
    onPointerDown:(_)=>OrbitPresenceRuntime.instance.recordActivity(),
    onPointerMove:(_)=>OrbitPresenceRuntime.instance.recordActivity(),
    child:DirectChatScreen(
    person:DirectChatPerson(id:widget.peerId,name:widget.peerName,avatarBytes:_peerAvatar,
      statusText:_headerStatus,
      isOnline:_peerOnline),
    messages:_visibleMessages,
    conversationId:_thread?.id??'unavailable',
    currentUserId:_owner??'signed-out',
    viewState:_loading?DirectChatViewState.loading:
      _error!=null?DirectChatViewState.error:DirectChatViewState.loaded,
    errorMessage:_error??'This conversation is unavailable.',
    onRetry:_retry,retryLabel:_needsDeviceRecovery?'Recover secure messaging':'Try again',onBack:()=>Navigator.of(context).maybePop(),
    onMorePressed:_more,
    onOpenVideo:_playVideo,
    onTypingChanged:_setTyping,
    onMessageViewed:_viewed,
    onDeleteMessage:(messageId) async {
      final thread=_thread;
      if(thread==null||!_cryptoReady){
        throw OrbitMessagingSecurityException(
          'Verified encrypted deletion is unavailable.',503);
      }
      await _messenger.redactOwn(thread,messageId);
      if(mounted)unawaited(_load());
    },
    onSendMessage:_send,
    initialDraft:widget.initialOwner==_owner&&_cryptoReady&&!_initialSubmitted?widget.initialDraft:null,
    onShareLocation:_shareLocation,
    onOpenSharedLocation:_openSharedLocation,
    locationPreviewLoader:_chatLocationPreview,
    locationSnapshotLoader:(sender,id)=>_chatLocationPreview(sender,snapshotId:id),
    onReactionChanged:_react,
    liveMode:true,encryptedTransportReady:_cryptoReady,
    hasMoreOlder:_cryptoReady && _owner!=null && _thread!=null &&
      _messenger.hasOlderMessages(_owner!,_thread!.id),
    onLoadOlder:_loadOlder,
  ));
}
