import '../../../core/orbit_read_failure.dart';
import '../../realtime/presentation/orbit_realtime_refresh.dart';
import '../../realtime/data/orbit_realtime_runtime.dart' show OrbitRealtimeRuntime;
import 'dart:io';
import 'dart:typed_data';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../auth/data/orbit_identity_client.dart';
import '../../circles/data/orbit_circle_repository.dart';
import '../../presence/presentation/orbit_presence_runtime.dart';
import '../../group_chat/domain/models/group_chat_models.dart';
import '../../group_chat/presentation/screens/group_chat_screen.dart';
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

/// Wraps the APPROVED GroupChatScreen with live M5 Circle roles and M13
/// ciphertext mailbox. No generated participants or fake media messages.
class OrbitLiveGroupChatScreen extends StatefulWidget {
  const OrbitLiveGroupChatScreen({
    required this.circleId,required this.circleName,
    super.key,this.messaging,this.coordinator,this.circles});
  final String circleId,circleName;
  final OrbitMessagingApi? messaging;
  final OrbitMessagingCoordinator? coordinator;
  final OrbitCircleRepository? circles;
  @override
  State<OrbitLiveGroupChatScreen> createState()=>_OrbitLiveGroupChatScreenState();
}
class _OrbitLiveGroupChatScreenState extends State<OrbitLiveGroupChatScreen>
    with WidgetsBindingObserver{
  late final OrbitMessagingApi _api=widget.messaging??OrbitMessagingApi();
  late final OrbitMessagingCoordinator _messenger=widget.coordinator??
    OrbitMessagingCoordinator(api:_api);
  late final OrbitCircleRepository _circles=widget.circles??OrbitCircleRepository();
  final OrbitMessagingMediaBridge _media=OrbitMessagingMediaBridge();
  final Map<String,OrbitEncryptedChatMedia> _videoManifests={};
  bool _recoveringMedia=false;
  bool _sharingLocation=false;
  bool _publishingLocation=false;
  final _location=OrbitLocationRepository();
  bool get _foreground=>WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed;
  bool _syncing=false,_syncAgain=false,_openingVideo=false;
  bool _recoveringDevice=false;
  bool get _needsDeviceRecovery=>_error==orbitMessagingIdentityChangedMessage;
  int _activeMediaSends=0;
  DateTime? _lastMediaRecovery;
  List<GroupChatMessage> _messages=const [];
  // A successful location grant and encrypted chat publication are separate.
  // Keep an account/thread-scoped in-flight card until mailbox reconciliation.
  GroupChatMessage? _locationPreview;
  String? _locationPreviewThread;
  bool _locationPreviewDurable=false;
  List<GroupChatMessage> get _visibleMessages {
    final p=_locationPreview;
    if(p==null||!_cryptoReady||p.senderId!=_owner||
      _locationPreviewThread!=_thread?.id||_messages.any((m)=>m.id==p.id))return _messages;
    return [..._messages,p]..sort((a,b)=>a.createdAt.compareTo(b.createdAt));
  }
  void _reconcileLocationPreview(List<GroupChatMessage> next,String owner,String thread,bool ready){
    final p=_locationPreview;
    if(p==null)return;
    if(!ready||p.senderId!=owner||_locationPreviewThread!=thread||
      next.any((m)=>m.id==p.id)||_messenger.redactedMessageIds(owner,thread).contains(p.id)||
      (_locationPreviewDurable&&p.id.startsWith('local-'))){
      _locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;
    }
  }
  List<GroupChatMessage> _olderMessages=const [];
  List<GroupParticipant> _participants=const [];
  OrbitConversation? _thread;
  String? _owner;
  bool _loading=true,_cryptoReady=false;
  String? _error;
  Timer? _timer;
  OrbitLiveTypingRuntime? _typingRuntime;
  int _typingCount=0;
  int _epoch=0;
  DateTime? _lastOutboxRetry;
  OrbitRealtimeRefresh? _m25Refresh;
  final _presence=OrbitPresenceRuntime.instance;
  late final String _presenceSource='group-chat-${identityHashCode(this)}';
  void _presenceChanged(){if(mounted)setState((){});}
  int get _onlineCount=>_participants.where((p)=>p.id!=_owner && _presence.member(widget.circleId,p.id)?.state=='active_now').length;
  bool get _hasIdle=>_participants.any((p)=>p.id!=_owner&&_presence.member(widget.circleId,p.id)?.state=='idle');
  @override
  void initState(){
    super.initState();
    _presence.addListener(_presenceChanged);
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'messaging','social','circles'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:_load,fallback:false,minimumInterval:const Duration(milliseconds:800),debounce:const Duration(milliseconds:200))..start();

    WidgetsBinding.instance.addObserver(this);
    _load();
    _typingRuntime=OrbitLiveTypingRuntime(read:_api.typingNow,
      scope:()=>_cryptoReady?_thread?.id:null,
      visible:()=>OrbitRealtimeRefresh.current(this),onChanged:(ids){
        final next=ids.length;
        if(mounted&&_typingCount!=next)setState(()=>_typingCount=next);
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state==AppLifecycleState.resumed){unawaited(_load());_typingRuntime?.request();}
    else {
      
      _media.clearPlaybackCache();
      _typingRuntime?.clear();
      // Keep roster references; avatar widgets enforce image lifecycle.
    }
  }
  @override
  void dispose(){
    _m25Refresh?.dispose();
    _presence.removeListener(_presenceChanged);
    _presence.unwatch(widget.circleId,source:_presenceSource);
    

    _epoch++;
    _videoManifests.clear();
    _media.clearPlaybackCache();
    _timer?.cancel();
    _typingRuntime?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  String _time(DateTime date){
    final local=date.toLocal(),h=local.hour;
    return (h%12==0?12:h%12).toString()+':'+local.minute.toString().padLeft(2,'0')
      +(h>=12?' PM':' AM');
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

  Future<List<GroupParticipant>> _loadParticipants() async {
    final people=<GroupParticipant>[];
    for(var page=1;page<=10;page++){
      final result=await _circles.members(widget.circleId,page:page);
      people.addAll(result.items.map((m)=>GroupParticipant(
        id:m.id,name:m.name,avatarPath:null,avatarMediaId:m.avatarMediaId)));
      if(!result.hasMore)break;
    }
    return people;
  }

  Future<void> _sync() async {
    final epoch=++_epoch;
    String phase='conversation';
    if(_thread==null && mounted)setState(()=>_loading=true);
    try{
      final owner=await _api.owner;
      final conversation=await _api.circle(widget.circleId);
      phase='participants';
      final people=await _loadParticipants();
      phase='encryption';
      final ready=await _messenger.secureReady();
      final names={for(final item in people)item.id:item.name};
      List<GroupChatMessage> next=const [];
      if(ready){
        phase='history';
        final history=await _messenger.refresh(conversation);
        next=await _renderHistory(history,conversation,owner,names);
        final redacted=_messenger.redactedMessageIds(owner,conversation.id);
        _olderMessages=_olderMessages.where(
          (item)=>!redacted.contains(item.id)).toList(growable:false);
        final ids=next.map((item)=>item.id).toSet();
        next=[..._olderMessages.where((item)=>!ids.contains(item.id)),
          ...next]..sort((a,b)=>a.createdAt.compareTo(b.createdAt));
      }
      if(!mounted||epoch!=_epoch||await _api.owner!=owner||!mounted||epoch!=_epoch)return;
      if(!ready)_olderMessages=const [];
      setState((){
        _reconcileLocationPreview(next,owner,conversation.id,ready);
        _thread=conversation;_owner=owner;
        _participants=people;_messages=next;_cryptoReady=ready;
        _loading=false;
        _error=ready?null:(_messenger.readinessIssue??'Secure Circle messaging is unavailable.');
      });
      if(ready)unawaited(_recoverPendingMedia(conversation));
      unawaited(_presence.watch(widget.circleId,source:_presenceSource));
      _typingRuntime?.request();
    }on OrbitMessagingSecurityException{
      if(!mounted||epoch!=_epoch)return;
      _typingRuntime?.clear();
      
      _presence.unwatch(widget.circleId,source:_presenceSource);
      setState((){
        _thread=null;_locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;_participants=const [];_messages=const [];
        _videoManifests.clear();_media.clearPlaybackCache();
        _olderMessages=const [];
        _loading=false;_cryptoReady=false;
        _error='A Circle message could not be verified. '
          'It was not acknowledged or deleted. Reconnect to retry safely.';
      });
    }catch(error){
      debugPrint('Orbit group chat $phase: ${error.runtimeType} HTTP ${error is OrbitIdentityException?error.statusCode:'n/a'}');
      if(!mounted||epoch!=_epoch)return;
      if(orbitTemporaryReadFailure(error)&&_thread!=null){
        setState((){_loading=false;_cryptoReady=false;_error='Connection interrupted. Reconnect to send securely.';});return;
      }
      _presence.unwatch(widget.circleId,source:_presenceSource);
      setState((){
        _thread=null;_locationPreview=null;_locationPreviewThread=null;_locationPreviewDurable=false;_participants=const [];_messages=const [];
        _videoManifests.clear();_media.clearPlaybackCache();
        _olderMessages=const [];
        _loading=false;_cryptoReady=false;
        _error=orbitMessagingOpenError(error,phase:phase,fallback:'Circle messaging is unavailable. Verify membership, privacy and individual Circle consent.');
      });
    }
  }
  Future<List<GroupChatMessage>> _renderHistory(
      List<OrbitLocalDecryptedMessage> history,
      OrbitConversation thread,String owner,Map<String,String> names) async {
    final reactionState=OrbitReactionReducer.fold(history,localUser:owner);
    final reviewIds=await _messenger.vault.reviewRequiredMessageIds(thread.id);
    final readNames=<String,List<String>>{};
    final deliveredDevices=<String,int>{};
    // Read metadata is filtered on the server against each recipient's
    // current consent, privacy choice, and Circle membership.
    final recent=history.where((entry)=>
      entry.senderId==owner && !entry.id.startsWith('local-') &&
      entry.kind!='reaction').toList()
      ..sort((a,b)=>b.createdAt.compareTo(a.createdAt));
    await Future.wait(recent.take(5).map((entry) async {
      try{
        final receipt=await _api.receipts(thread.id,entry.id);
        final ids=receipt['read_recipient_ids'];
        readNames[entry.id]=ids is List
          ?ids.whereType<String>().map((id)=>
            names[id]??'Circle member').toList(growable:false)
          :const <String>[];
        deliveredDevices[entry.id]=
          (receipt['delivered_devices'] as num?)?.toInt()??0;
      }catch(_){
        // An unavailable receipt never proves delivery or reading.
      }
    }));
    final loaded=<GroupChatMessage>[];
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
        ?GroupChatMessageType.sentText:GroupChatMessageType.receivedText;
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
        type=entry.senderId==owner?GroupChatMessageType.sentMultiImage:GroupChatMessageType.receivedMultiImage;
        albumBytes=await Future.wait(album.parts.map((photo) async {
          try{return await _media.open(photo);}catch(_){return null;}
        }));
        text=null;
      }else if(manifest!=null){
        try {
          if(manifest.kind!='video'){
            bytes=await _media.open(manifest);
          }
          if(manifest.kind=='image'){
            type=entry.senderId==owner
              ?GroupChatMessageType.sentImage:GroupChatMessageType.receivedImage;
          }else if(manifest.kind=='voice'){
            type=entry.senderId==owner
              ?GroupChatMessageType.sentVoice:GroupChatMessageType.receivedVoice;
            audioLength=Duration(milliseconds:manifest.durationMs??1000);
          }else{
            type=GroupChatMessageType.futureVideo;
          }
          text=null;
        }catch(_){
          text='Encrypted media is no longer available.';
          type=entry.senderId==owner
            ?GroupChatMessageType.sentText:GroupChatMessageType.receivedText;
        }
      }
      loaded.add(GroupChatMessage(
        id:entry.id,type:type,senderId:entry.senderId,
        readEnvelopeId:entry.envelopeId,
        senderName:entry.senderId==owner
          ?'You':names[entry.senderId]??'Circle member',
        isMine:entry.senderId==owner,text:text,
        imageBytes:manifest?.kind=='image'?bytes:null,
        images:album==null?const []:List<String>.filled(album.parts.length,''),
        albumBytes:albumBytes,albumId:album?.albumId,
        videoMediaId:manifest?.kind=='video'?manifest!.mediaId:null,
        audioBytes:manifest?.kind=='voice'?bytes:null,
        audioDuration:audioLength,
        reactions:reactionState[entry.id]?.counts??const <String,int>{},
        selectedReaction:reactionState[entry.id]?.selected,
        readRecipientNames:readNames[entry.id]??const <String>[],
        deliveredDevices:deliveredDevices[entry.id]??0,
        isQueued:entry.id.startsWith('local-') && !reviewIds.contains(entry.id),
        isFailed:reviewIds.contains(entry.id),
        timestamp:_time(entry.createdAt),createdAt:entry.createdAt));
    }
    return loaded;
  }

  Future<List<GroupChatMessage>> _loadOlder() async {
    final thread=_thread;
    final owner=_owner;
    if(thread==null||owner==null||!_cryptoReady){
      return const <GroupChatMessage>[];
    }
    List<OrbitLocalDecryptedMessage> raw;
    try{
      raw=await _messenger.loadOlder(thread);
    }on OrbitIdentityException catch(error){
      if(!mounted)return const <GroupChatMessage>[];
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
      return const <GroupChatMessage>[];
    }
    if(!mounted||raw.isEmpty)return const <GroupChatMessage>[];
    final names={for(final member in _participants)member.id:member.name};
    final rendered=await _renderHistory(raw,thread,owner,names);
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
      
      if(!mounted)return;
      await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
        builder:(_)=>OrbitPrivateChatVideoViewer(loadFile:()=>_media.openVideo(manifest))));
    }finally{_openingVideo=false;}
  }

  Future<void> _more() async {
    final thread=_thread;
    if(thread==null)return;
    await OrbitMessagingConversationActions(
      api:_api,coordinator:_messenger).openCircle(context,
      thread:thread,
      showFailedReview:_messages.any((m)=>m.isFailed),
      onFailedCleared:()=>unawaited(_load()),
      evidenceCandidates:_messages.where((message)=>
        !message.id.startsWith('local-') &&
        (message.type==GroupChatMessageType.receivedText ||
         message.type==GroupChatMessageType.sentText) &&
        message.text!=null && message.text!.trim().isNotEmpty
      ).map<OrbitReportableMessage>((message)=>(
        id:message.id,text:message.text!.trim())).toList(growable:false),
      onClose:()=>Navigator.of(context).maybePop());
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
      onError:(_){/* Respect Circle Ghost Mode/consent. */}));
  }


  Future<void> _send(String text) async {
    final thread=_thread;
    if(thread==null || !_cryptoReady)throw OrbitIdentityException(
      'Verified group encryption is required.',503);
    final sticker=OrbitChatSticker.tryParse(text);
    final result=sticker==null
      ?await _messenger.sendText(thread,text)
      :await _messenger.sendSticker(thread,sticker);
    if(result.queued){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('Encrypted Circle message queued, not yet delivered.')));
      if(result.clientId==null)throw OrbitMessagingSecurityException(
        'Encrypted queue has no stable retry ID.',503);
      throw OrbitQueuedMessageException(result.clientId!);
    }
    if(!result.accepted)throw OrbitMessagingSecurityException('Encrypted Circle message was not acknowledged.',503);
    _refreshAfterConfirmedSend();
  }
  Future<void> _sendReply(String targetId,String text) async {
    final thread=_thread;
    if(thread==null||!_cryptoReady)throw OrbitIdentityException(
      'Verified encryption required before replying.',503);
    final outcome=await _messenger.sendReply(
      thread,targetId:targetId,text:text);
    if(outcome.queued){
      if(outcome.clientId==null)throw OrbitMessagingSecurityException(
        'Encrypted queue has no stable retry ID.',503);
      throw OrbitQueuedMessageException(outcome.clientId!);
    }
    if(!outcome.accepted)throw OrbitIdentityException(
      'Encrypted reply was not acknowledged.',503);
    _refreshAfterConfirmedSend();
  }

  Future<void> _sendPhotoAlbum(String albumId,List<String> paths) async {
    final thread=_thread;
    if(thread==null||!_cryptoReady)throw OrbitMessagingSecurityException('Verified encryption required for photos.',503);
    _activeMediaSends++;
    try{
      final result=await _sendAlbum(thread,albumId,paths);
      if(result.queued){
        if(result.clientId==null)throw OrbitMessagingSecurityException('Album retry identifier unavailable.',503);
        throw OrbitQueuedMessageException(result.clientId!);
      }
      if(!result.accepted)throw OrbitMessagingSecurityException('Album was not acknowledged.',503);
      _refreshAfterConfirmedSend();
    }finally{_activeMediaSends--;}
  }

  Future<void> _sendAttachment(File file,String kind,int? duration) async {
    final thread=_thread;
    if(thread==null||!_cryptoReady)throw OrbitIdentityException(
      'Verified encryption required before encrypted media upload.',503);
    _activeMediaSends++;
    try{
      final manifest=await _media.stage(conversation:thread,original:file,
        kind:kind,durationMs:duration);
      final outcome=await _commitStagedMedia(thread,manifest);
      if(outcome.queued){
        if(outcome.clientId==null)throw OrbitMessagingSecurityException(
          'Encrypted queue has no stable retry ID.',503);
        throw OrbitQueuedMessageException(outcome.clientId!);
      }
      if(!outcome.accepted)throw OrbitMessagingSecurityException('Encrypted attachment was not acknowledged.',503);
      _refreshAfterConfirmedSend();
    }finally{
      _activeMediaSends--;
      if(kind=='voice'){
        await OrbitChatVoiceRecorder.discardTemporaryCapture(file);
      }
    }
  }

  Future<void> _shareLocation() async {
    final thread=_thread,owner=_owner;
    if(_sharingLocation||thread==null||owner==null||!_cryptoReady)return;
    _sharingLocation=true;
    OrbitLocationShare? created;
    bool sampleAccepted=false;
    GroupChatMessage? preview;
    bool sameChat()=>mounted&&_thread?.id==thread.id&&_owner==owner&&_cryptoReady;
    void showPreview(GroupChatMessage value,{bool durable=false}){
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
      if(!cap.global.allowsAudience('circle')){
        notice('Turn off Ghost Mode, enable location sharing and choose My Circle or Everyone in Privacy Settings.');
        return;
      }
      final confirmed=await showOrbitCircleConfirmation(context:context,
        title:'Share your location',
        description:'Share your approximate location with authorized members of ${widget.circleName} only, for up to one hour. Location is visible only while fresh and authorized. You can stop sharing in Orbit.',
        confirmLabel:'Share location');
      if(!confirmed||!mounted||!_foreground)return;
      const gps=OrbitLocationPermissionService();
      if(!await gps.granted(request:true)){
        notice('Allow device location to share your location.');return;
      }
      final position=await gps.current();
      if(!mounted||!_foreground||_thread?.id!=thread.id||await _api.owner!=owner)return;
      created=await _location.create(audienceType:'circle',audienceId:widget.circleId,
        precision:'approximate',duration:'one_hour');
      if(!mounted||!_foreground||await _api.owner!=owner)throw const FormatException('Location sharing interrupted.');
      sampleAccepted=await _location.sample(latitude:position.latitude,longitude:position.longitude,
        accuracy:position.accuracy,observedAt:position.timestamp,speed:position.speed,heading:position.heading);
      if(!sampleAccepted)throw const FormatException('Location sample not accepted.');
      if(!mounted||!_foreground||_thread?.id!=thread.id||await _api.owner!=owner)return;
      // Suppress stale mailbox snapshots while promoting this one card
      // from the local outbox ID to the canonical server ID.
      _publishingLocation=true;
      ++_epoch;
      final clientId=const Uuid().v4();
      final now=DateTime.now();
      preview=GroupChatMessage(id:'local-'+clientId,
        type:GroupChatMessageType.sentText,senderId:owner,senderName:'You',
        isMine:true,text:'orbit:location-share:v1',timestamp:_time(now),
        createdAt:now,isSending:true);
      showPreview(preview!);
      final result=await _messenger.sendLocationShare(thread,clientId:clientId,expectedOwner:owner);
      if(!sameChat()||await _api.owner!=owner||!sameChat())return;
      if(result.queued&&result.clientId!=null){
        showPreview(preview!.copyWith(id:'local-'+result.clientId!,
          isSending:false,isQueued:true),durable:true);
      }else if(result.accepted&&result.messageId!=null){
        showPreview(preview!.copyWith(id:result.messageId!,isSending:false));
      }else{
        throw OrbitMessagingSecurityException('Encrypted location message was not acknowledged.',503);
      }
      if(mounted)unawaited(_load());
    }on OrbitQueuedMessageException catch(error){
      if(preview!=null&&sameChat()&&await _api.owner==owner){
        showPreview(preview!.copyWith(id:'local-'+error.clientId,
          isSending:false,isQueued:!error.needsReview,isFailed:error.needsReview),durable:true);
        if(error.needsReview)notice(error.failureReason??'Location shared; encrypted chat send needs review.');
        unawaited(_load());
      }
    }catch(error){
      if(created!=null&&!sampleAccepted){
        try{if(await _api.owner==owner)await _location.revoke(created.id);}catch(_){}
      }
      if(sampleAccepted&&preview!=null&&sameChat()){
        showPreview(preview!.copyWith(isSending:false,isFailed:true));
        notice('Location shared. '+orbitMessagingSendError(error));
        unawaited(_load());
      }else if(!sampleAccepted){
        notice('Location sharing was not confirmed. Check permissions and Sharing in Orbit.');
      }
    }finally{
      _sharingLocation=false;
      final refresh=_publishingLocation;
      _publishingLocation=false;
      if(refresh&&mounted)unawaited(_load());
    }
  }

  Future<OrbitChatLocationPreview?> _chatLocationPreview(String senderId) async{
    final owner=_owner,thread=_thread;
    if(owner==null||thread==null||!_cryptoReady||!_foreground)return null;
    if(await _api.owner!=owner)return null;
    final preview=await _location.chatPreview(senderId:senderId,circleId:widget.circleId);
    if(!mounted||!_foreground||!_cryptoReady||_owner!=owner||_thread?.id!=thread.id||await _api.owner!=owner)return null;
    return preview;
  }

  void _openSharedLocation(GroupChatMessage message){
    Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Shared location')),
        body:OrbitLocationLiveMap(circleId:widget.circleId,
          focusUserId:message.isMine?null:message.senderId))));
  }

  Future<void> _react(String messageId,String? selected,
      Map<String,int> counts) async {
    final thread=_thread;
    if(thread==null||!_cryptoReady)throw OrbitIdentityException(
      'Encrypted messaging is unavailable.',503);
    final result=await _messenger.sendReaction(
      thread,targetId:messageId,selected:selected);
    if(!result.accepted||result.queued)throw OrbitIdentityException(
      'Encrypted reaction was queued but not delivered.',503);
  }

  void _refreshAfterConfirmedSend(){
    if(mounted)WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted)unawaited(_load());
    });
  }

  void _videoUnavailable(){
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content:Text('Encrypted video calls are not provisioned.')));
  }
  @override
  Widget build(BuildContext context)=>Listener(
    behavior:HitTestBehavior.translucent,
    onPointerDown:(_)=>_presence.recordActivity(),
    onPointerMove:(_)=>_presence.recordActivity(),
    child:GroupChatScreen(
    key:ValueKey(widget.circleId),
    title:_messenger.pilotActive?'${widget.circleName} · Test':widget.circleName,participants:_participants,
    memberCount:_participants.length,
    messages:_visibleMessages,currentUserId:_owner??'signed-out',
    isOnline:_onlineCount>0,
    presenceLabel:_onlineCount>0?'$_onlineCount online':_hasIdle?'Recently active':'Circle chat',
    viewState:_loading?GroupChatViewState.loading:
      _error!=null?GroupChatViewState.error:GroupChatViewState.loaded,
    errorMessage:_error??'Circle chat unavailable.',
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
    typingNotice:_typingCount>0
      ?(_typingCount==1?'A member is typing…':'Members are typing…')
      :null,
    onVideoCall:_videoUnavailable,
    onSendMessage:_send,
    onShareLocation:()=>unawaited(_shareLocation()),
    onOpenSharedLocation:_openSharedLocation,
    locationPreviewLoader:_chatLocationPreview,
    onSendReply:_sendReply,
    onSendMedia:_sendAttachment,
    onSendPhotoAlbum:_sendPhotoAlbum,
    onMessageReactionChanged:_react,
    liveMode:true,encryptedTransportReady:_cryptoReady,
    hasMoreOlder:_cryptoReady && _owner!=null && _thread!=null &&
      _messenger.hasOlderMessages(_owner!,_thread!.id),
    onLoadOlder:_loadOlder,
  ));
}
