import '../../../realtime/data/orbit_realtime_runtime.dart' show OrbitRealtimeRuntime;
import '../../../../core/orbit_read_failure.dart';
import '../../../realtime/data/orbit_realtime_contract.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../core/navigation/orbit_moment_link.dart';
import '../../../../core/popups/orbit_popup_variants.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/widgets/app_primary_button.dart';

import '../../data/orbit_moment_repository.dart';
import '../../../activity/data/orbit_activity_repository.dart';
import '../../../advertising/data/orbit_advertising_repository.dart';
import '../../../billing/presentation/orbit_live_subscription_screen.dart';
import '../../../check_in/data/orbit_check_in_repository.dart';
import '../../../check_in/presentation/navigation/orbit_check_in_navigation.dart';
import '../../data/orbit_m7_rollout.dart';
import '../../data/orbit_moment_offline_cache.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../domain/models/moments_models.dart';
import '../screens/moment_camera_screen.dart';
import '../screens/moments_screen.dart';
import '../screens/orbit_live_moment_viewer.dart';
import '../widgets/orbit_inline_moment_comments.dart';
import '../orbit_moment_author_navigation.dart';

/// The authenticated replacement for MomentsScreen.demo. It passes real
/// server-authorized data to the existing styled MomentsScreen only.
class OrbitLiveMomentsScreen extends StatefulWidget {
  const OrbitLiveMomentsScreen({required this.onTabSelected,this.onAddPressed,
    this.circleId,this.profileId,this.activity,this.advertising,this.managedTabs=false,super.key});
  final bool managedTabs;
  final ValueChanged<int> onTabSelected;
  final VoidCallback? onAddPressed;
  final String? circleId, profileId;
  final OrbitActivityRepository? activity;
  final OrbitAdvertisingRepository? advertising;
  @override
  State<OrbitLiveMomentsScreen> createState()=>_OrbitLiveMomentsScreenState();
}
class _OrbitLiveMomentsScreenState extends State<OrbitLiveMomentsScreen> with WidgetsBindingObserver {
  final OrbitMomentRepository _repo=OrbitMomentRepository();
  late final OrbitActivityRepository _activity=widget.activity??
      OrbitActivityRepository();
  final OrbitCheckInRepository _checkIns=OrbitCheckInRepository();
  late final OrbitAdvertisingRepository _advertising=widget.advertising??
      OrbitAdvertisingRepository();
  OrbitSponsoredDecision? _sponsored;
  bool _sponsorImpressionAccepted=false;
  bool _sponsorLoading=false;
  int _sponsorEpoch=0;
  Timer? _sponsorExpiry;
  bool _sponsorMeasuring=false;
  List<({String activityId,OrbitCheckInRecord record,DateTime at})>
      _activityCheckIns=const [];
  final OrbitMomentOfflineCache _offline=OrbitMomentOfflineCache();
  List<OrbitLiveMoment> _items=const [];
  List<OrbitLiveMoment> _rail=const [];
  final Map<String,Uint8List> _previews={};
  final Map<String,String> _names={};
  final Map<String,Uint8List> _authorAvatars={};
  final Map<String,String> _authorAvatarIds={};
  final Map<String,String> _captions={};
  final Map<String,String> _places={};
  final Set<String> _likes={};
  final Set<String> _reactionPending={};
  final Map<String,int> _likeOverrides={},_commentOverrides={};
  final Set<String> _expandedComments={};
  int _engagementMutation=0;
  final Set<String> _bookmarked={};
  bool _savedOnly=false,_bookmarkWriting=false;
  int _savedLimit=30;
  void _switchSaved(bool value){
    if(value==_savedOnly||_bookmarkWriting)return;
    ++_loadEpoch;
    setState((){
      _savedOnly=value;_savedLimit=30;_busy=true;_error=null;
      _evictDecodedMedia();_items=const [];_rail=const [];
      _activityCheckIns=const [];_bookmarked.clear();_seen.clear();
      _likes.clear();_names.clear();_clearSponsored();
      _showingOfflinePreviews=false;_hasMore=false;
    });
    unawaited(_load());
  }
  final Set<String> _seen={};
  bool _busy=true;
  String? _loadedOwner;
  bool _initialLoadComplete=false;
  bool _autoRetryInFlight=false;
  bool _backgroundCleared=false;
  bool _viewerOpening=false;
  DateTime? _lastSuccessfulLoad;
  DateTime? _retryNotBefore;
  final Map<String,DateTime> _cacheLeaseAt={};
  bool _showingOfflinePreviews=false;
  String? _error;
  int _pendingPublishCount=0;
  String? _pendingWarning;
  bool _retrying=false;
  bool _publishingNow=false;
  bool _loadingMore=false;
  bool _hasMore=false;
  int _feedLimit=30;
  bool _feedRequestInFlight=false;
  bool _feedRefreshQueued=false;
  Timer? _authorizationRefresh;
  int _loadEpoch=0;

  OrbitRealtimeRefresh? _m25Refresh;
  bool? _tabActive;
  @override
  void didChangeDependencies(){
    super.didChangeDependencies();
    final active=TickerMode.of(context),was=_tabActive;_tabActive=active;
    if(active&&was==false)WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      // A pending event and the tab-return access check share one lane.
      _m25Refresh?.becameVisible();
      _m25Refresh?.poll();
    });
  }
  @override
  void initState(){
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'moments','activity','check_in','social','circles'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:()=>_load(background:true),fallback:false,
      minimumInterval:const Duration(seconds:25))..start();

    WidgetsBinding.instance.addObserver(this);
    _authorizationRefresh=Timer.periodic(const Duration(seconds:25),(_){
      if(!mounted || _busy ||
          WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed ||
          !OrbitRealtimeRefresh.current(this)||_viewerOpening)return;
      // Do not poll a healthy transport; preserve HTTPS recovery if any
      // feed dependency is unavailable, even in a legacy build.
      _m25Refresh?.pollWhenUncovered();
    });
    unawaited(_load(retryDrafts:true));
  }

  void _evictDecodedMedia() {
    for(final bytes in _previews.values) {
      unawaited(MemoryImage(bytes).evict());
    }
    _previews.clear();
    for(final bytes in _authorAvatars.values){unawaited(MemoryImage(bytes).evict());}
    _authorAvatars.clear();_authorAvatarIds.clear();
    _captions.clear();
    _places.clear();
    _cacheLeaseAt.clear();
    _expandedComments.clear();_likeOverrides.clear();_commentOverrides.clear();
    _reactionPending.clear();++_engagementMutation;
  }

  void _clearSponsored(){
    _sponsorExpiry?.cancel();_sponsorExpiry=null;
    _sponsorMeasuring=false;
    ++_sponsorEpoch;
    _sponsorLoading=false;
    final item=_sponsored;
    if(item!=null)unawaited(MemoryImage(item.imageBytes).evict());
    _sponsored=null;
    _sponsorImpressionAccepted=false;
  }

  void _expireSponsored(OrbitSponsoredDecision? value){
    _sponsorExpiry?.cancel();
    if(value==null)return;
    final remaining=value.expiresAt.difference(DateTime.now().toUtc());
    _sponsorExpiry=Timer(remaining.isNegative?Duration.zero:remaining,(){
      if(!mounted||!value.sameAuthorization(_sponsored))return;
      setState((){
        _sponsored=null;_sponsorImpressionAccepted=false;
        _sponsorMeasuring=false;
      });
      unawaited(MemoryImage(value.imageBytes).evict());
    });
  }

  Future<void> _refreshSponsored() async {
    if(!mounted||_sponsorLoading||_busy||_showingOfflinePreviews||
       widget.circleId!=null||widget.profileId!=null||
       WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed ||
       ModalRoute.of(context)?.isCurrent!=true)return;
    _sponsorLoading=true;
    final serial=++_sponsorEpoch;
    final previous=_sponsored;
    // Keep a verified card stable while refreshing its server authorization.
    OrbitSponsoredDecision? next;
    try{
      next=await _advertising.load(OrbitAdvertisingRepository.momentsPlacement,
        previous:previous);
      final current=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(!mounted||serial!=_sponsorEpoch||_showingOfflinePreviews||
         widget.circleId!=null||widget.profileId!=null||
         (next!=null&&next.owner!=current)||
         WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed||
         ModalRoute.of(context)?.isCurrent!=true){
        if(next!=null&&!identical(next.imageBytes,previous?.imageBytes))
          unawaited(MemoryImage(next.imageBytes).evict());
        return;
      }
      setState((){
        if(next==null||!next.sameAuthorization(previous)){
          _sponsorImpressionAccepted=false;_sponsorMeasuring=false;
        }
        _sponsored=next;
      });
      _expireSponsored(next);
    }catch(_){
      if(mounted&&serial==_sponsorEpoch){
        setState((){
          _sponsorExpiry?.cancel();_sponsorExpiry=null;
          _sponsored=null;
          _sponsorMeasuring=false;
          _sponsorImpressionAccepted=false;
        });
      }
    }finally{
      if(previous!=null&&!identical(previous.imageBytes,next?.imageBytes)){
        unawaited(MemoryImage(previous.imageBytes).evict());
      }
      if(serial==_sponsorEpoch)_sponsorLoading=false;
    }
  }

  bool _sponsorCurrent(OrbitSponsoredDecision value)=>mounted &&
    value.sameAuthorization(_sponsored) && !value.expired &&
    WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed &&
    ModalRoute.of(context)?.isCurrent==true && !_showingOfflinePreviews && widget.circleId==null && widget.profileId==null;

  Future<void> _sponsorVisible(int milliseconds) async {
    final value=_sponsored;
    if(value==null||_sponsorImpressionAccepted||_sponsorMeasuring||!_sponsorCurrent(value))return;
    _sponsorMeasuring=true;
    try{
      final accepted=await _advertising.impression(value,milliseconds);
      if(_sponsorCurrent(value)&&accepted)_sponsorImpressionAccepted=true;
    }catch(_){
      // Never fabricate a measurement after a denial.
    }finally{
      if(value.sameAuthorization(_sponsored))_sponsorMeasuring=false;
    }
  }

  Future<void> _openSponsored() async {
    final value=_sponsored;
    if(value==null||!_sponsorImpressionAccepted||!_sponsorCurrent(value))return;
    try{
      final accepted=await _advertising.click(value);
      final current=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(!accepted||current!=value.owner||!_sponsorCurrent(value))return;
      await launchUrl(value.destination,mode:LaunchMode.externalApplication);
    }catch(_){
      // Revoked or unavailable advertiser destinations never open.
    }
  }

  Future<void> _sponsorOption(String option)async {
    final ad=_sponsored;
    if(ad==null||!_sponsorCurrent(ad))return;
    if(option=='why'){
      await showDialog<void>(context:context,builder:(dialog)=>AlertDialog(
        title:const Text('Why this ad?'),
        content:const Text('This is a sponsored Moment feed placement. Your private Moment audience, messages, friends and location are not passed to the advertiser.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog),
          child:const Text('Close'))]));
    }else if(option=='remove'){
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder:(_)=>const OrbitLiveSubscriptionScreen()));
    }else if(option=='hide'||option=='report'){
      try{
        if(await _advertising.feedback(ad,option)&&_sponsorCurrent(ad))
          setState(_clearSponsored);
      }catch(_){}
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state==AppLifecycleState.paused || state==AppLifecycleState.hidden) {
      if(_backgroundCleared)return;
      _backgroundCleared=true;
      ++_loadEpoch;
      // Keep feed and scroll state; the resume read revalidates access.
      if(mounted)setState(_clearSponsored);
    }else if(state==AppLifecycleState.resumed && _backgroundCleared) {
      _backgroundCleared=false;
      if(OrbitRealtimeRefresh.current(this))unawaited(_load(background:true));
    }
  }

  @override
  void dispose() {
    _m25Refresh?.dispose();

    ++_loadEpoch;
    _authorizationRefresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _evictDecodedMedia();
    _activityCheckIns=const [];
    _clearSponsored();
    super.dispose();
  }

  Future<bool> _showValidOfflinePreviews(int epoch) async {
    try{
      final previews=await _offline.read();
      if(previews.isEmpty || !mounted || epoch!=_loadEpoch)return false;
      final items=<OrbitLiveMoment>[];
      final bytes=<String,Uint8List>{};
      final labels=<String,String>{};
      for(final preview in previews){
        items.add(OrbitLiveMoment(
          id:preview.id,creatorId:preview.creatorId,
          mediaId:preview.mediaId,contextId:preview.contextId,
          publishedAt:preview.publishedAt));
        bytes[preview.id]=preview.bytes;
        labels[preview.creatorId]='Offline preview';
      }
      setState((){
        _evictDecodedMedia();
        _items=items;
        _rail=items.where((m)=>DateTime.now().toUtc()
          .isBefore(m.publishedAt.add(const Duration(hours:24)))).toList();
        _previews..clear()..addAll(bytes);
        _names..clear()..addAll(labels);
        _likes.clear();_bookmarked.clear();_seen.clear();
        _captions.clear();_places.clear();
        _clearSponsored();
        _showingOfflinePreviews=true;
        _hasMore=false;
        _error=null;
        _busy=false;
      });
      return true;
    }catch(_){return false;}
  }

  Future<void> _load({bool incremental=false,bool retryDrafts=false,bool background=false}) async {
    if(!mounted)return;
    if(background){
      if(_viewerOpening||_backgroundCleared||!OrbitRealtimeRefresh.current(this))return;
      final retryAt=_retryNotBefore;
      if(retryAt!=null&&DateTime.now().isBefore(retryAt))return;
      final last=_lastSuccessfulLoad;
      if(last!=null&&DateTime.now().difference(last)<const Duration(seconds:10))return;
    }
    if(_feedRequestInFlight){if(!background)_feedRefreshQueued=true;return;}
    if(!OrbitM7Rollout.enabled){
      ++_loadEpoch;
      setState((){
        _evictDecodedMedia();
        _items=const [];
        _rail=const [];
        _activityCheckIns=const [];
        _clearSponsored();
        _names.clear();
        _likes.clear();
        _bookmarked.clear();
        _seen.clear();
        _showingOfflinePreviews=false;
        _hasMore=false;
        _pendingPublishCount=0;
        _pendingWarning=null;
        _error='Moments unavailable.';
        _busy=false;
      });
      return;
    }
    _feedRequestInFlight=true;
    final epoch=++_loadEpoch;
    final engagementAtStart=_engagementMutation;
    final savedMode=_savedOnly;
    if(!background&&!_initialLoadComplete){
      setState((){_busy=true;_error=null;});
    }
    try {
      // Resume only this account's encrypted outbox while foregrounded.
      // Failures leave the original ciphertext queued without fake success.

      final owner=await _repo.currentUserId();
      if(owner==null)throw OrbitIdentityException('Sign in to view Moments.',401);
      if(!mounted||epoch!=_loadEpoch)return;
      if(_loadedOwner!=null&&_loadedOwner!=owner){
        setState((){_evictDecodedMedia();_items=const [];_rail=const [];
          _activityCheckIns=const [];_names.clear();_seen.clear();_clearSponsored();_busy=true;});
      }
      _loadedOwner=owner;
      String? pendingProblem;
      var waiting=0;
      try{waiting=await _repo.pendingPublishCount();}catch(_){}
      if(waiting>0){
        try{pendingProblem=await _repo.pendingDraftNotice();}catch(_){}
      }
      if(mounted && epoch==_loadEpoch &&
          (waiting!=_pendingPublishCount||pendingProblem!=_pendingWarning))setState((){
        _pendingPublishCount=waiting;
        _pendingWarning=pendingProblem;
      });
      // Fetch one extra item to expose real authenticated cursor continuation.
      final savedPage=savedMode?await _repo.savedMoments(limit:_savedLimit,
        circleId:widget.circleId,profileId:widget.profileId):null;
      var page=savedPage?.items??await _repo.feed(maxItems:_feedLimit+1,
        circleId:widget.circleId,profileId:widget.profileId);
      final public=!savedMode&&widget.circleId==null&&widget.profileId==null&&await _repo.publicEnabled();
      if(public&&page.length<=_feedLimit){
        final extra=await _repo.publicFeed(maxItems:_feedLimit+1-page.length);
        final seen=page.map((m)=>m.id).toSet();
        page=[...page,...extra.where((m)=>seen.add(m.id))];
      }
      if(!mounted||epoch!=_loadEpoch)return;
      final hasMore=savedPage?.hasMore??(page.length>_feedLimit);
      final moments=savedMode?page:page.take(_feedLimit).toList(growable:false);
      var rail=savedMode?<OrbitLiveMoment>[]:widget.circleId!=null||widget.profileId!=null
        ? moments.where((m)=>DateTime.now().difference(m.publishedAt)
          <const Duration(hours:24)).take(20).toList(growable:false)
        : await _repo.feed(rail:true,maxItems:20);
      if(public&&rail.isEmpty)rail=await _repo.publicFeed(rail:true,maxItems:20);
      final seen=await _repo.seenMomentIds(rail.map((m)=>m.id));
      Set<String> saved=<String>{};
      try{saved=await _repo.bookmarkedMomentIds(moments);}catch(_){
        // Corrupt local bookmark metadata must not block the authorized feed.
      }
      final names=<String,String>{};
      final previews=<String,Uint8List>{};
      final captions=<String,String>{};
      final places=<String,String>{};
      final unique=<String>{};
      final prefetch=<OrbitLiveMoment>[
        for(final m in [...rail,...moments])
          if(unique.add(m.id))m,
      ];
      // A fresh server feed is authoritative. Keep decrypted bytes only
      // when the same account, media, context and audience revision match.
      final previous={for(final m in [..._rail,..._items])m.id:m};
      final stable=<String>{};
      for(final m in prefetch){
        final prior=previous[m.id];
        if(!_showingOfflinePreviews&&prior!=null&&prior.mediaId==m.mediaId&&
           prior.contextId==m.contextId&&prior.audienceRevision==m.audienceRevision&&
           prior.publishVersion==m.publishVersion)stable.add(m.id);
      }
      if(await _repo.currentUserId()!=owner)throw OrbitIdentityException('Moment account changed.',401);
      if(!mounted||epoch!=_loadEpoch)return;
      List<({String activityId,OrbitCheckInRecord record,DateTime at})>
          activityCheckIns=const [];
      try {
        if(!savedMode)activityCheckIns=await _loadActivityCheckIns();
      }on OrbitIdentityException catch(e){
        if(e.statusCode==401||e.statusCode==403||e.statusCode==409)rethrow;
        // An unapplied M18 backend must not break the existing M7 feed.
      }catch(_){
        // Never show a previous M18 Activity cache after a failed refresh.
      }
      if(!mounted||epoch!=_loadEpoch)return;
      bool sameList(List<OrbitLiveMoment> previous,List<OrbitLiveMoment> next)=>
        previous.length==next.length&&List.generate(next.length,(i)=>i).every((i)=>
          previous[i].id==next[i].id&&previous[i].contextId==next[i].contextId&&
          previous[i].mediaId==next[i].mediaId&&
          previous[i].audienceRevision==next[i].audienceRevision&&
          previous[i].publishVersion==next[i].publishVersion&&
          previous[i].myReaction==next[i].myReaction&&
          previous[i].creatorDisplayName==next[i].creatorDisplayName&&
          previous[i].creatorAvatarMediaId==next[i].creatorAvatarMediaId&&
          previous[i].interactionContext==next[i].interactionContext&&
          previous[i].likeCount==next[i].likeCount&&previous[i].commentCount==next[i].commentCount);
      final sameCheckIns=_activityCheckIns.length==activityCheckIns.length&&
        List.generate(activityCheckIns.length,(i)=>i).every((i)=>
          _activityCheckIns[i].activityId==activityCheckIns[i].activityId&&
          _activityCheckIns[i].record.label==activityCheckIns[i].record.label&&
          _activityCheckIns[i].record.creatorName==activityCheckIns[i].record.creatorName);
      final authorizedAvatars=<String,String>{};
      for(final m in prefetch){
        final avatar=m.creatorAvatarMediaId;
        if(avatar!=null&&avatar.isNotEmpty)authorizedAvatars[m.creatorId]=avatar;
      }
      // Do not rebuild unchanged, freshly authorized feed content.
      if(background&&_initialLoadComplete&&!_showingOfflinePreviews&&_error==null&&
         sameList(_items,moments)&&sameList(_rail,rail)&&sameCheckIns&&
         prefetch.every((m)=>stable.contains(m.id)&&_previews.containsKey(m.id))&&
         authorizedAvatars.entries.every((entry)=>_authorAvatarIds[entry.key]==entry.value&&_authorAvatars.containsKey(entry.key))&&
         _likeOverrides.isEmpty&&_commentOverrides.isEmpty&&
         _seen.length==seen.length&&_seen.containsAll(seen)&&
         _bookmarked.length==saved.length&&_bookmarked.containsAll(saved)){
        _lastSuccessfulLoad=DateTime.now();_retryNotBefore=null;
        return;
      }
      // Immediately remove revoked/expired entries while new media loads.
      setState((){
        final active={for(final m in moments)m.id:m};
        _expandedComments.removeWhere((id)=>!stable.contains(id)||!active.containsKey(id)||
          previous[id]?.interactionContext!=active[id]?.interactionContext);
        _likeOverrides.removeWhere((id,_)=>!stable.contains(id));
        _commentOverrides.removeWhere((id,_)=>!stable.contains(id));
        _items=moments;_rail=rail;
        for(final id in _authorAvatars.keys.toList()){
          if(authorizedAvatars[id]!=_authorAvatarIds[id]){
            final bytes=_authorAvatars.remove(id);
            _authorAvatarIds.remove(id);
            if(bytes!=null)unawaited(MemoryImage(bytes).evict());
          }
        }
        for(final id in _previews.keys.toList()){
          if(!stable.contains(id)){
            final bytes=_previews.remove(id);
            if(bytes!=null)unawaited(MemoryImage(bytes).evict());
          }
        }
        _captions.removeWhere((id,_)=>!stable.contains(id));
        _places.removeWhere((id,_)=>!stable.contains(id));
        _cacheLeaseAt.removeWhere((id,_)=>!stable.contains(id));
        _activityCheckIns=activityCheckIns;
      });
      final retained=Set<Uint8List>.identity()..addAll(_previews.values);
      previews.addAll(_previews);
      captions.addAll(_captions);places.addAll(_places);
      for(final m in prefetch){
        final name=m.creatorDisplayName??_names[m.creatorId];
        if(name!=null&&!_showingOfflinePreviews)names[m.creatorId]=OrbitMomentRepository.firstName(name);
      }
      // Next-two bounded prefetch: three authorized thumbnail/decrypt requests
      // at most. Avoid serial head-of-line latency and unbounded media memory.
      for(var index=0;index<prefetch.length;index+=3){
        final batch=prefetch.skip(index).take(3);
        await Future.wait(batch.map((m) async {
          try {
            names[m.creatorId]??=OrbitMomentRepository.firstName(await _repo.name(m.creatorId));
          }catch(_){names[m.creatorId]??='Orbit member';}
          try {
            if(stable.contains(m.id)&&previews.containsKey(m.id))return;
            previews[m.id]=await _repo.photo(m);
            final text=await _repo.caption(m);
            if(text!=null)captions[m.id]=text;
            final place=await _repo.place(m);
            if(place!=null)places[m.id]=place;
          }catch(e){
            debugPrint('[OrbitMomentSync] Feed preview unavailable: ${e is OrbitIdentityException?e.statusCode:e.runtimeType}');
            // An expired or revoked key never uses a public-media fallback.
          }
        }));
        if(!mounted || epoch!=_loadEpoch)break;
      }
      if(!mounted || epoch!=_loadEpoch){
        for(final bytes in previews.values){if(!retained.contains(bytes))unawaited(MemoryImage(bytes).evict());}
        return;
      }
      // Load each authorized author avatar once, separately from Moment media.
      // The server's reference is not itself a key grant.
      final avatars=Map<String,Uint8List>.of(_authorAvatars);
      final avatarIds=Map<String,String>.of(_authorAvatarIds);
      final missing=authorizedAvatars.entries.where((entry)=>
        avatarIds[entry.key]!=entry.value||!avatars.containsKey(entry.key)).toList();
      for(var index=0;index<missing.length;index+=3){
        await Future.wait(missing.skip(index).take(3).map((entry)async{
          try{
            avatars[entry.key]=await _repo.authorAvatar(entry.value);
            avatarIds[entry.key]=entry.value;
          }catch(_){}
        }));
        if(!mounted||epoch!=_loadEpoch)return;
      }
      // A new authenticated feed is authoritative: evict any stale audience
      // entries before issuing new short server-bound encrypted preview leases.
      try {
        if(!savedMode){
        await _offline.reconcile(moments
          .map((m)=>'${m.id}|${m.contextId}|${m.audienceRevision}').toSet());
        for(final m in prefetch.take(3)){
          if(!mounted || epoch!=_loadEpoch)break;
          final lastLease=_cacheLeaseAt[m.id];
          if(lastLease!=null&&DateTime.now().difference(lastLease)<const Duration(minutes:3))continue;
          final preview=previews[m.id];
          if(preview==null || preview.length>OrbitMomentOfflineCache.maxPreviewBytes)continue;
          try {
            final lease=await _repo.offlinePreviewLease(m);
            if(!mounted || epoch!=_loadEpoch)break;
            await _offline.save(
              id:m.id,mediaId:m.mediaId,creatorId:m.creatorId,
              contextId:m.contextId,audienceRevision:m.audienceRevision,
              publishedAt:m.publishedAt,
              issuedAt:lease.issued,expiresAt:lease.expires,
              viewExpiresAt:lease.viewExpires,preview:preview);
            if(mounted&&epoch==_loadEpoch)_cacheLeaseAt[m.id]=DateTime.now();
          }catch(_){
            // Failure to obtain current server lease disables offline reuse.
          }
        }
        }
      }catch(_){}
      if(!mounted || epoch!=_loadEpoch)return;
      if(await _repo.currentUserId()!=owner)throw OrbitIdentityException('Moment account changed.',401);
      if(!mounted||epoch!=_loadEpoch)return;
      setState((){
        _showingOfflinePreviews=false;
        _initialLoadComplete=true;
        _lastSuccessfulLoad=DateTime.now();_retryNotBefore=null;
        _error=null;
        _items=moments;_rail=rail;
        _activityCheckIns=activityCheckIns;
        _hasMore=hasMore && (savedMode?_savedLimit<250:_feedLimit<240);
        if(engagementAtStart==_engagementMutation){
          _likes..clear()..addAll(moments.where((item)=>item.myReaction=='like').map((item)=>item.id));
          _likeOverrides.clear();_commentOverrides.clear();
        }
        _bookmarked..clear()..addAll(saved);
        _previews..clear()..addAll(previews);
        _names..clear()..addAll(names);
        _authorAvatars..clear()..addAll(avatars);
        _authorAvatarIds..clear()..addAll(avatarIds);
        _seen..clear()..addAll(seen);
        _captions..clear()..addAll(captions);
        _places..clear()..addAll(places);
        _busy=false;
      });
      // A missing/disabled M20 backend never blocks or redesigns M7 Moments.
      if(!savedMode)unawaited(_refreshSponsored());
      if(retryDrafts&&waiting>0)unawaited(_resumeDraftsOnce());
    }on OrbitIdentityException catch(error){
      if(error.statusCode==429)_retryNotBefore=DateTime.now().add(error.retryAfter??const Duration(minutes:1));
      if(orbitTemporaryReadFailure(error)){
        if(!savedMode&&await _showValidOfflinePreviews(epoch))return;
      }else{
        // A server authorization denial is never an offline-cache fallback.
        try{
          final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
          if(owner!=null)await _offline.purge(owner);
        }catch(_){}
      }
      if(mounted && epoch==_loadEpoch)setState((){
        _evictDecodedMedia();
        _items=const [];_rail=const [];
        _activityCheckIns=const [];
        _clearSponsored();
        _names.clear();_likes.clear();_bookmarked.clear();
        _showingOfflinePreviews=false;_busy=false;_initialLoadComplete=true;
        _error='Unable to verify private Moments. Check your connection.';
      });
    }catch(_){
      if(mounted && epoch==_loadEpoch)setState((){
        _evictDecodedMedia();
        _items=const [];
        _rail=const [];
        _clearSponsored();
        _names.clear();
        _likes.clear();
        _busy=false;_initialLoadComplete=true;
        _error='Unable to load encrypted Moments. Check your connection and try again.';
      });
    }finally{
      _feedRequestInFlight=false;
      if(_feedRefreshQueued){
        _feedRefreshQueued=false;
        if(mounted&&WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed&&!_viewerOpening&&ModalRoute.of(context)?.isCurrent==true)unawaited(_load());
      }
    }
  }
  Future<void> _loadMore() async {
    if(!mounted || _busy || _loadingMore || !_hasMore ||
       _showingOfflinePreviews || !OrbitM7Rollout.enabled)return;
    setState((){
      _loadingMore=true;
      if(_savedOnly){_savedLimit=(_savedLimit+30).clamp(30,250);}
      else{_feedLimit=(_feedLimit+30).clamp(30,240);}
    });
    try{
      await _load(incremental:true);
    }finally{
      if(mounted)setState(()=>_loadingMore=false);
    }
  }

  Future<void> _resumeDraftsOnce() async{
    if(!mounted||_autoRetryInFlight||_retrying||_publishingNow)return;
    _autoRetryInFlight=true;
    try{
      final completed=await _repo.resumePendingPublishes();
      if(mounted&&completed>0)unawaited(_load());
    }catch(_){
      if(mounted)setState(()=>_pendingWarning='Waiting for connection or a secure retry');
    }finally{_autoRetryInFlight=false;}
  }

  Future<void> _retryEncryptedDrafts() async {
    if(!mounted || _retrying)return;
    setState(()=>_retrying=true);
    try{
      await _repo.resumePendingPublishes(force:true);
      if(mounted)setState(()=>_pendingWarning=null);
    }catch(_){
      if(mounted)setState(()=>_pendingWarning=
        'Encrypted draft was not sent. Retry when connected.');
    }finally{
      if(mounted){
        setState(()=>_retrying=false);
        unawaited(_load());
      }
    }
  }
  Future<void> _discardUnrecoverable() async {
    if(!mounted || _retrying)return;
    await showDiscardMomentDraftPopup(context,onDiscard:() async {
      try{
        await _repo.discardUnrecoverableDrafts();
        if(mounted)unawaited(_load());
      }catch(_){
        if(mounted)setState(()=>_pendingWarning=
          'Encrypted drafts could not be discarded securely.');
      }
    });
  }

  String _relative(DateTime timestamp) {
    final d=DateTime.now().difference(timestamp);
    if(d.inMinutes<1)return 'Just now';
    if(d.inHours<1)return d.inMinutes.toString()+'m ago';
    if(d.inDays<1)return d.inHours.toString()+'h ago';
    return d.inDays.toString()+'d ago';
  }
  List<OrbitLiveMoment> _storyGroups(){
    final groups=<String,List<OrbitLiveMoment>>{};
    final newest=<String,DateTime>{};
    for(final m in _rail){
      groups.putIfAbsent('${m.contextId}|${m.creatorId}',()=>[]).add(m);
      if(newest[m.contextId]==null||m.publishedAt.isAfter(newest[m.contextId]!)){
        newest[m.contextId]=m.publishedAt;
      }
    }
    final entries=groups.values.toList()..sort((a,b){
      final byContext=newest[b.first.contextId]!.compareTo(newest[a.first.contextId]!);
      if(byContext!=0)return byContext;
      final byCircle=a.first.contextId.compareTo(b.first.contextId);
      if(byCircle!=0)return byCircle;
      return b.first.publishedAt.compareTo(a.first.publishedAt);
    });
    return [for(final group in entries) ...group.reversed];
  }

  Future<void> _openViewer(OrbitLiveMoment item,
      {bool storyGroup=false,bool comments=false}) async {
    if(!mounted||_viewerOpening)return;
    if(_showingOfflinePreviews){
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text(
          'Offline previews are read-only. Reconnect to verify this Moment.')));
      return;
    }
    final playlist=storyGroup?_storyGroups():<OrbitLiveMoment>[];
    final start=storyGroup?playlist.indexWhere((m)=>
      m.creatorId==item.creatorId&&m.contextId==item.contextId&&!_seen.contains(m.id)):-1;
    final first=start>=0?start:playlist.indexWhere((m)=>
      m.creatorId==item.creatorId&&m.contextId==item.contextId);
    _viewerOpening=true;
    try{await Navigator.of(context).push<void>(MaterialPageRoute(
      builder:(_)=>OrbitLiveMomentViewer(moment:item,repository:_repo,
        author:_names[item.creatorId]??'Orbit member',
        authorNames:Map<String,String>.from(_names),
        playlist:playlist,initialIndex:first<0?0:first,
        enableStoryAds:storyGroup && !comments && widget.circleId==null &&
            widget.profileId==null,
        openComments:comments,onViewed:(id){
          if(mounted)setState(()=>_seen.add(id));
        })));}finally{_viewerOpening=false;}
    // Viewer actions may have changed the feed; only reconcile authorized
    // metadata, retaining already decoded, unchanged media and scroll state.
    if(mounted)unawaited(_load(background:true));
  }
  void _openById(String id,{bool storyGroup=false,bool comments=false}){
    for(final moment in [..._rail,..._items]){
      if(moment.id==id){
        unawaited(_openViewer(moment,storyGroup:storyGroup,comments:comments));return;
      }
    }
  }
  OrbitLiveMoment? _feedMoment(String id){
    for(final m in _items){if(m.id==id)return m;}
    return null;
  }

  void _toggleComments(MomentImageFeedItem item){
    if(_showingOfflinePreviews||_feedMoment(item.id)==null)return;
    setState((){
      if(!_expandedComments.remove(item.id))_expandedComments.add(item.id);
    });
  }

  Widget? _inlineComments(MomentImageFeedItem item){
    if(!_expandedComments.contains(item.id)||_showingOfflinePreviews)return null;
    final moment=_feedMoment(item.id);
    if(moment==null)return null;
    return OrbitInlineMomentComments(
      key:ValueKey('${_loadedOwner}|${moment.id}|${moment.interactionContext}|${moment.audienceRevision}'),
      moment:moment,repository:_repo,
      authorNames:Map<String,String>.of(_names),
      authorAvatars:Map<String,Uint8List>.of(_authorAvatars),
      onClose:()=>setState(()=>_expandedComments.remove(item.id)),
      onCountChanged:(count){
        final current=_feedMoment(item.id);
        if(!mounted||current==null||current.interactionContext!=moment.interactionContext||
           current.audienceRevision!=moment.audienceRevision||!_expandedComments.contains(item.id))return;
        if((_commentOverrides[item.id]??current.commentCount)==count)return;
        setState((){_commentOverrides[item.id]=count;++_engagementMutation;});
      },
    );
  }

  Future<void> _react(MomentImageFeedItem item,bool liked) async {
    if(_showingOfflinePreviews||!_reactionPending.add(item.id))return;
    final moment=_feedMoment(item.id);
    final owner=_loadedOwner;
    if(moment==null){_reactionPending.remove(item.id);return;}
    try {
      await _repo.react(moment,liked:liked);
      if(!mounted||_loadedOwner!=owner||_feedMoment(item.id)?.interactionContext!=moment.interactionContext)return;
      setState((){
        final old=_likes.contains(item.id);
        if(liked)_likes.add(item.id);else _likes.remove(item.id);
        final count=_likeOverrides[item.id]??moment.likeCount;
        if(count!=null&&old!=liked)_likeOverrides[item.id]=(count+(liked?1:-1)).clamp(0,1<<31).toInt();
        ++_engagementMutation;
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('The reaction could not be saved.')));
    }finally{_reactionPending.remove(item.id);}
  }
  
  Future<void> _shareAuthorizedMoment(MomentImageFeedItem item) async {
    if(_showingOfflinePreviews)return;
    OrbitLiveMoment? selected;
    for(final m in _items)if(m.id==item.id){selected=m;break;}
    if(selected==null)return;
    try{
      // Sharing this reference never shares ciphertext, keys or privileges.
      // The receiving installation must authenticate and pass current ACLs.
      final current=await _repo.authorizedMoment(selected.id);
      if(!mounted || current.id!=selected.id)return;
      await Share.share('View this private Moment in Orbit if you have access:\n'+
        OrbitMomentLink.create(current.id).toString());
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('This private Moment is no longer shareable.')));
    }
  }

  Future<void> _setBookmark(MomentImageFeedItem item,bool saved) async {
    if(_showingOfflinePreviews||_bookmarkWriting)return;
    final current=_feedMoment(item.id),owner=_loadedOwner;
    if(current==null||owner==null)return;
    _bookmarkWriting=true;
    try {
      await _repo.setBookmark(current,saved:saved,expectedOwner:owner);
      if(!mounted||await _repo.currentUserId()!=owner||_loadedOwner!=owner)return;
      if(_feedRequestInFlight){
        ++_loadEpoch;
        _feedRefreshQueued=true;
      }
      setState((){
        if(saved)_bookmarked.add(item.id);
        else{
          _bookmarked.remove(item.id);
          if(_savedOnly){
            _items=_items.where((m)=>m.id!=item.id).toList();
            final bytes=_previews.remove(item.id);
            if(bytes!=null)unawaited(MemoryImage(bytes).evict());
            _captions.remove(item.id);_places.remove(item.id);
          }
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text(saved?'Moment saved':'Removed from Saved')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Could not update Saved Moments. Try again.')));
    }finally{_bookmarkWriting=false;}
  }

  MomentCameraScreen _camera() => MomentCameraScreen(
    audienceLoader:() {
      if(!OrbitM7Rollout.enabled)throw StateError('Moments unavailable.');
      return _repo.audienceOptions();
    },
    publishMoment:OrbitM7Rollout.enabled ? (request,progress) async {
      if(mounted)setState((){
        _publishingNow=true;
      });
      try{
        final receipt=await _repo.publish(request,progress);
        if(mounted)unawaited(_load());
        return receipt;
      }finally{
        if(mounted)setState(()=>_publishingNow=false);
      }
    } : null,
  );

  /// The unconfirmed item belongs in the local feed, not a fabricated
  /// backend Moment. It has no like/comment/share actions or fake receipt.
  Widget? _pendingCard(){
    if(_publishingNow || _pendingPublishCount==0)return null;
    final label='Moment draft waiting to send';
    return Material(
      color:AppColors.background,
      elevation:2,
      borderRadius:BorderRadius.circular(20),
      child:Padding(padding:const EdgeInsets.all(12),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          Row(children:[
            const Icon(Icons.lock_outline_rounded,
              color:AppColors.primaryEnd,size:22),
            const SizedBox(width:8),
            Expanded(child:Text(label,style:AppTypography.body)),
          ]),
          const SizedBox(height:8),
          if(!_publishingNow &&
             ((_pendingWarning??'').startsWith('Draft needs review') ||
              (_pendingWarning??'').startsWith('Encrypted draft is incomplete')))
            AppPrimaryButton(label:'Discard unrecoverable draft',
              enabled:!_retrying,
              onPressed:()=>unawaited(_discardUnrecoverable()))
          else if(!_publishingNow && _pendingPublishCount>0)
            AppPrimaryButton(
              label:_retrying?'Sending…':'Retry encrypted draft',
              enabled:!_retrying,
              onPressed:()=>unawaited(_retryEncryptedDrafts())),
        ]),
      ),
    );
  }
  Future<List<({String activityId,OrbitCheckInRecord record,DateTime at})>>
      _loadActivityCheckIns() async {
    // Never mix Circle- or profile-specific Moments with a global feed.
    if(widget.circleId!=null||widget.profileId!=null)return const [];
    final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
    if(owner==null||owner.isEmpty)return const [];
    final capabilities=await _activity.capabilities();
    if(!capabilities.available || !capabilities.checkIns)return const [];
    // Backend changes endpoint explicitly instructs authoritative refresh.
    await _activity.requiresRefresh();
    final pointers=await _activity.currentPointers(
      maximum:(_feedLimit+1).clamp(1,240));
    final selected=<OrbitActivityItem>[],seen=<String>{};
    for(final pointer in pointers) {
      if(pointer.sourceType!='check_in'||!seen.add(pointer.sourceId))continue;
      selected.add(pointer);
      if(selected.length>=24)break; // Bounded requests and private memory.
    }
    final resolved=<({String activityId,OrbitCheckInRecord record,DateTime at})>[];
    for(var offset=0;offset<selected.length;offset+=3) {
      final batch=selected.skip(offset).take(3);
      final fetched=await Future.wait(batch.map((entry) async {
        try {
          // M12 enforces the current audience version and block relationship.
          final detail=await _checkIns.detail(entry.sourceId);
          if(detail.id!=entry.sourceId)return null;
          return (activityId:entry.id,record:detail,at:entry.occurredAt);
        }on OrbitIdentityException catch(e){
          if(e.statusCode==401||e.statusCode==403||e.statusCode==409)rethrow;
          return null;
        }catch(_){return null;}
      }));
      resolved.addAll(fetched.whereType<
        ({String activityId,OrbitCheckInRecord record,DateTime at})>());
    }
    if(owner!=await OrbitIdentityClient.instance.currentLocalSocialOwner()){
      throw OrbitIdentityException('Activity owner changed.',409);
    }
    return List<({String activityId,OrbitCheckInRecord record,DateTime at})>
      .unmodifiable(resolved);
  }

  Future<void> _openActivityCheckIn(String cardId) async {
    if(!mounted || !cardId.startsWith('activity-check-in:'))return;
    try {
      final pointer=await _activity.item(
        cardId.substring('activity-check-in:'.length));
      if(pointer.sourceType!='check_in' || !mounted)return;
      await OrbitCheckInNavigation.openDetail(context,pointer.sourceId,
        repository:_checkIns);
    }catch(_){
      // No local preview or fake sheet after source revocation.
    }finally{
      if(mounted)unawaited(_load());
    }
  }

  @override
  Widget build(BuildContext context){
    final groups=<String,OrbitLiveMoment>{};
    final groupUnseen=<String,bool>{};
    final newestInContext=<String,DateTime>{};
    for(final m in _rail){
      final groupKey=m.contextId+'|'+m.creatorId;
      groups.putIfAbsent(groupKey,()=>m);
      final previous=newestInContext[m.contextId];
      if(previous==null || m.publishedAt.isAfter(previous)){
        newestInContext[m.contextId]=m.publishedAt;
      }
      groupUnseen[groupKey]=(groupUnseen[groupKey]??false) ||
        !_seen.contains(m.id);
    }
    // Preserve the internal Circle -> sender organization, with Circles
    // ordered by newest eligible content and senders newest first.
    final grouped=groups.values.toList()..sort((a,b){
      final byContext=newestInContext[b.contextId]!
        .compareTo(newestInContext[a.contextId]!);
      if(byContext!=0)return byContext;
      final byCircle=a.contextId.compareTo(b.contextId);
      if(byCircle!=0)return byCircle;
      return b.publishedAt.compareTo(a.publishedAt);
    });
    final stories=<MomentStoryData>[
      const MomentStoryData(id:'add',name:'You',isAddStory:true),
      for(final m in grouped)MomentStoryData(
        id:m.id,name:_names[m.creatorId]??OrbitMomentRepository.firstName(m.creatorDisplayName),
        imageBytes:_authorAvatars[m.creatorId]??_previews[m.id],ageLabel:_relative(m.publishedAt),
        isCircle:m.contextId.startsWith('circle:'),
        isUnseen:groupUnseen[m.contextId+'|'+m.creatorId]??false),
    ];
    final momentCards=<MomentFeedItem>[
      for(final m in _items)MomentImageFeedItem(
        id:m.id,
        author:MomentAuthorData(id:m.creatorId,
          name:_names[m.creatorId]??OrbitMomentRepository.firstName(m.creatorDisplayName),
          imageBytes:_authorAvatars[m.creatorId]),
        timeLabel:_relative(m.publishedAt),
        imagePath:null,imageBytes:_previews[m.id],
        title:_captions[m.id]??'',
        location:_places[m.id]??'',
        likeCount:_likeOverrides[m.id]??m.likeCount??0,
        commentCount:_commentOverrides[m.id]??m.commentCount??0,
        countsKnown:!_showingOfflinePreviews&&m.likeCount!=null&&m.commentCount!=null,
        isLiked:_likes.contains(m.id),
        isBookmarked:_bookmarked.contains(m.id),
      ),
    ];
    // Render M18 authorized Check-Ins with an already approved text card.
    // The M7 image stream remains authoritative and is never hidden when
    // the M18 projector is late, disabled, or not yet deployed.
    final ordered=<({DateTime at,MomentFeedItem card})>[
      for(var i=0;i<_items.length;i++)
        (at:_items[i].publishedAt,card:momentCards[i]),
      if(!_showingOfflinePreviews)
        for(final entry in _activityCheckIns)
          (at:entry.at,card:MomentTextFeedItem(
            id:'activity-check-in:'+entry.activityId,
            author:MomentAuthorData(id:entry.record.creatorId,
              name:entry.record.creatorName),
            timeLabel:_relative(entry.at),
            text:'Check-In · '+entry.record.label,isCheckIn:true)),
    ]..sort((a,b)=>b.at.compareTo(a.at));
    final feed=<MomentFeedItem>[for(final entry in ordered)entry.card];
    // M20 uses the already approved Moments promo card; no new placement in
    // Circle/profile/private/offline/notifications/messaging/SOS screens.
    final ad=_sponsored;
    // Ads are never shown before the fourth organic Moment. Check-ins do not
    // count toward the sponsored-Moment cadence. Never show an empty ad slot.
    final naturalMoments=feed.where((item)=>item is MomentImageFeedItem).length;
    if(!_savedOnly&&ad!=null&&!ad.expired&&!_showingOfflinePreviews&&
       widget.circleId==null&&widget.profileId==null&&naturalMoments>=4){
      var seenOrganic=0, insertAt=feed.length;
      for(var index=0;index<feed.length;index++){
        if(feed[index] is MomentImageFeedItem)seenOrganic++;
        if(seenOrganic==4){insertAt=index+1;break;}
      }
      feed.insert(insertAt,MomentPromoFeedItem(
        id:'ad:'+ad.id,
        backgroundImagePath:'',logoImagePath:'',
        title:ad.title,subtitle:ad.subtitle,
        imageBytes:ad.imageBytes,
        minimumVisibleMs:ad.minimumVisibleMs,
        onVisible:(milliseconds)=>unawaited(_sponsorVisible(milliseconds)),
        onAdOption:(option)=>unawaited(_sponsorOption(option)),
      ));
    }
    return Stack(children:[
      MomentsScreen(
      key:const Key('orbit_m7_live_moments'),
      stories:stories,feedItems:feed,privateMode:true,
      pendingCard:_pendingCard(),
      hasMore:_hasMore && !_showingOfflinePreviews,
      loadingMore:_loadingMore,
      onLoadMore:()=>unawaited(_loadMore()),
      privateReadOnly:_showingOfflinePreviews,
      privateBookmarking:true,savedOnly:_savedOnly,onSavedOnlyChanged:_switchSaved,
      privateSharing:true,
      viewState:_busy?MomentsViewState.loading:
        _error!=null?MomentsViewState.error:
        _showingOfflinePreviews && feed.isEmpty?MomentsViewState.error:
        feed.isEmpty?MomentsViewState.empty:MomentsViewState.populated,
      errorMessage:_error??'Moments unavailable.',
      onRefresh:()=>_load(retryDrafts:true),
      onSearchPressed:(){},onFilterPressed:()=>unawaited(_load()),
      onMessagesPressed:(){},
      onStoryPressed:(story)=>_openById(story.id,storyGroup:true),
      onLikeChanged:(item,liked)=>unawaited(_react(item,liked)),
      onCommentPressed:_toggleComments,
      commentsBuilder:_inlineComments,
      onAuthorPressed:(item){
        final moment=_feedMoment(item.id);
        if(moment!=null&&!_showingOfflinePreviews){
          unawaited(openMomentAuthor(context,_repo,moment,onAddPressed:widget.onAddPressed));
        }
      },
      onBookmarkChanged:(item,value)=>unawaited(_setBookmark(item,value)),
      onSharePressed:(item)=>unawaited(_shareAuthorizedMoment(item)),
      onTextMenuPressed:(item){},
      onFeedItemPressed:(item){
        if(item is MomentPromoFeedItem){
          unawaited(_openSponsored());
        }else if(item is MomentTextFeedItem && item.isCheckIn){
          unawaited(_openActivityCheckIn(item.id));
        }else{_openById(item.id);}
      },
      onTabSelected:widget.onTabSelected,onAddPressed:(){},managedTabs:widget.managedTabs,
      cameraBuilder:(_)=>_camera(),
    ),
    if(_showingOfflinePreviews)Positioned(
      top:68,left:16,right:16,
      child:Material(
        color:AppColors.background,
        elevation:2,
        borderRadius:BorderRadius.circular(16),
        child:Padding(padding:const EdgeInsets.all(12),
          child:Text('Offline preview · access will expire soon',
            textAlign:TextAlign.center,style:AppTypography.bodyMuted)),
      ),
    ),

    ]);
  }
}
