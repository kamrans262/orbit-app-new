import '../../../../core/orbit_read_failure.dart';
import '../../../profile/data/orbit_profile_avatar_service.dart';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../config/data/orbit_operational_hints.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../auth/data/orbit_identity_client.dart';
import '../../../advertising/data/orbit_advertising_repository.dart';
import '../../../billing/presentation/orbit_live_subscription_screen.dart';
import '../../../circles/data/orbit_circle_repository.dart';
import '../../../circles/presentation/screens/orbit_live_circles_screen.dart';
import '../../../circles/presentation/screens/orbit_live_create_circle_screen.dart';
import '../../../moments/presentation/orbit_moment_camera_launcher.dart';
import '../../../circles/presentation/screens/orbit_live_circle_detail_screen.dart';
import '../../../friends/data/orbit_social_repository.dart';
import '../../../friends/data/orbit_favorites_repository.dart';
import '../../../friends/presentation/screens/orbit_live_friends_screen.dart';
import '../../../friends/presentation/screens/orbit_discover_friends_screen.dart';
import '../../../friends/presentation/screens/orbit_person_screen.dart';
import '../../../moments/data/orbit_moment_repository.dart';
import '../../../ping/data/orbit_ping_repository.dart';
import '../../../ping/data/orbit_ping_notification_preferences.dart';
import '../../../ping/presentation/navigation/orbit_ping_navigation.dart';
import '../../../check_in/presentation/navigation/orbit_check_in_navigation.dart';
import '../../../check_in/data/orbit_check_in_repository.dart';
import '../../../messaging/presentation/orbit_messaging_navigation.dart';
import '../../../messaging/data/orbit_messaging_coordinator.dart';
import '../../../messaging/data/orbit_messaging_api.dart';
import '../../../moments/data/orbit_m7_rollout.dart';
import '../../../moments/data/orbit_moment_push_runtime.dart';
import '../../../moments/presentation/screens/orbit_live_moment_viewer.dart';
import '../../../moments/presentation/screens/orbit_live_moments_screen.dart';
import '../../../notifications/data/orbit_notification_repository.dart';
import '../../../notifications/data/orbit_notification_push_runtime.dart';
import '../../../plans/data/orbit_plan_repository.dart';
import '../../../sos/data/orbit_sos_repository.dart';
import '../../../../app/routing/app_routes.dart';
import '../../data/orbit_dashboard_repository.dart';
import '../../data/orbit_m8_rollout.dart';
import '../../../presence/data/orbit_presence_rollout.dart';
import '../../../presence/presentation/orbit_presence_runtime.dart';
import '../../domain/models/home_models.dart';
import 'home_screen.dart';
import '../widgets/home_circle_summary_tile.dart';
import '../widgets/upcoming_plan_card.dart';
import '../../../circles/presentation/widgets/orbit_circle_confirmation.dart';
import '../../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../../../realtime/data/orbit_realtime_runtime.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';

/// M8 uses the approved Home presentation. No duplicate app shell, demo
/// people, fabricated location/presence, or unauthorized stored thumbnails.
class OrbitLiveHomeScreen extends StatefulWidget {
  const OrbitLiveHomeScreen({super.key,this.dashboard,this.circles,
    this.social,this.identity,this.moments,this.advertising,this.onTabSelected});
  final ValueChanged<int>? onTabSelected;
  final OrbitDashboardRepository? dashboard;
  final OrbitCircleRepository? circles;
  final OrbitSocialRepository? social;
  final OrbitIdentityClient? identity;
  final OrbitMomentRepository? moments;
  final OrbitAdvertisingRepository? advertising;
  @override
  State<OrbitLiveHomeScreen> createState()=>_OrbitLiveHomeScreenState();
}

class _OrbitLiveHomeScreenState extends State<OrbitLiveHomeScreen>
    with WidgetsBindingObserver {
  late final OrbitIdentityClient _identity=widget.identity??OrbitIdentityClient.instance;
  late final OrbitDashboardRepository _dashboard=widget.dashboard??
      OrbitDashboardRepository(identity:_identity);
  late final OrbitCircleRepository _circles=widget.circles??
      OrbitCircleRepository(identity:_identity);
  late final OrbitSocialRepository _social=widget.social??OrbitSocialRepository(identity:_identity);
  late final OrbitMomentRepository _moments=widget.moments??
      OrbitMomentRepository(identity:_identity);
  late final OrbitPingRepository _pings=OrbitPingRepository(identity:_identity);
  late final OrbitCheckInRepository _checkins=OrbitCheckInRepository(identity:_identity);
  late final OrbitNotificationRepository _notifications=OrbitNotificationRepository(identity:_identity);
  late final OrbitPlanRepository _plans=OrbitPlanRepository(identity:_identity);
  late final OrbitSosRepository _sos=OrbitSosRepository(identity:_identity);
  late final OrbitAdvertisingRepository _advertising=widget.advertising??
      OrbitAdvertisingRepository(identity:_identity);
  OrbitSponsoredDecision? _sponsored;
  bool _sponsorImpressionAccepted=false;
  bool _sponsorLoading=false;
  int _sponsorEpoch=0;
  Timer? _sponsorExpiry;
  bool _sponsorMeasuring=false;
  final Set<String> _shownSos=<String>{};
  bool _refreshingSos=false;

  late final _favoriteRepo=OrbitFavoritesRepository(identity:_identity);
  Set<String>? _favorites;
  bool _savingFavorite=false;
  List<MomentData> _recent=const [];
  List<UpcomingPlanData> _upcomingPlans=const [];
  bool _planUnavailable=true,_planRefreshing=false,_planRefreshQueued=false;
  HomeSectionStatus _plansStatus=HomeSectionStatus.loading,
      _circlesStatus=HomeSectionStatus.loading,_friendsStatus=HomeSectionStatus.loading,
      _momentsStatus=HomeSectionStatus.loading;
  // Individual encrypted preview failures are local to Recent Moments.
  bool _momentPreviewOnlyFailure=false;
  // Negative cache is account-scoped, memory-only and reset by a full
  // manual/initial load. Changed media or audience revisions get a new key.
  final _missingMomentPreviews=<(String,String,String,int,int,String)>{};
  final Set<String> _queuedSections=<String>{};
  bool _emptyActionOpen=false;
  List<FavoritePersonData> _people=const [];
  List<HomeCircleSummaryData> _circleCards=const [];
  List<HomeCircleSummaryData> _publicCircles=const [];
  Set<String> _publicPlanIds={};
  bool _joiningPublic=false;
  final Map<String,OrbitPerson> _peopleById={};
  final Map<String,OrbitPerson> _suggestedById={};
  final Map<String,OrbitLiveMoment> _byId={};
  final Map<String,String> _authors={};
  final Set<String> _presenceCircles=<String>{};
  String _name='',_owner='';
  String? _messagingWarmOwner;
  bool _warmingMessaging=false;
  Future<void> _warmMessaging(String owner) async {
    if(_warmingMessaging||_messagingWarmOwner==owner||!mounted)return;
    _warmingMessaging=true;
    try{
      final api=OrbitMessagingApi();
      if(await api.owner!=owner||!mounted||_owner!=owner)return;
      if(await OrbitMessagingCoordinator(api:api).secureReady()&&mounted&&_owner==owner){
        _messagingWarmOwner=owner;
      }
    }catch(_){/* Chat still performs its own current readiness checks. */}
    finally{_warmingMessaging=false;}
  }
  String? _notice;
  bool _showCircles=false,_loading=false,_reloadQueued=false;
  bool _showPeople=true,_showMoments=true;
  Timer? _revalidation;
  bool _refreshingPing=false;
  final Set<String> _shownPings=<String>{};
  StreamSubscription<void>? _pushEvents;
  StreamSubscription<void>? _notificationUpdates;
  StreamSubscription<void>? _notificationOpened;
  StreamSubscription<void>? _sosPushUpdates;
  StreamSubscription<void>? _sosPushOpened;
  int? _notificationUnread;
  bool _refreshingUnread=false;
  int _epoch=0;
  OrbitRealtimeRefresh? _realtimeRefresh,_inboxRefresh;
  String? _lastDashboardRevision;
  bool _homeChangePending=false;
  DateTime? _lastAccessCheck;
  bool _momentFriendSyncBusy=false,_checkingVisibleAccess=false;
  String? _momentSyncOwner;
  DateTime? _momentSyncAt;
  bool? _tabActive;
  @override
  void didChangeDependencies(){
    super.didChangeDependencies();
    final active=TickerMode.of(context),was=_tabActive;_tabActive=active;
    if(active&&was==false)WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted){_realtimeRefresh?.becameVisible();_drainHomeChange();}
    });
  }

  @override
  void initState(){
    super.initState();
    if(OrbitRealtimeRollout.selected){
      OrbitRealtimeRuntime.instance.start();
      // M25 intentionally emits a generic revision, not a domain payload.
      // Share one lane; compare the authorized dashboard revision before
      // fetching cards again. Plans have their own independent read.
      _realtimeRefresh=OrbitRealtimeRefresh(modules:const {'circles','social','moments','plans','check_in','activity'},
        visible:()=>OrbitRealtimeRefresh.current(this),
        refresh:_handleHomeChange,minimumInterval:const Duration(seconds:25))..start();
      _inboxRefresh=OrbitRealtimeRefresh(modules:const {'notifications','sos','ping'},
        // Safety and unread badges remain session-wide even on other tabs.
        visible:()=>OrbitRealtimeRefresh.routeCurrent(this),refresh:() async {
          await Future.wait([_refreshPings(),_refreshSos(),_refreshNotificationUnread()]);
        })..start();
    }
    WidgetsBinding.instance.addObserver(this);
    if (OrbitPresenceRollout.enabled) {
      OrbitPresenceRuntime.instance.addListener(_presenceChanged);
    }
    _pushEvents=OrbitMomentPushRuntime.instance.updates.listen((_){
      if(OrbitRealtimeRefresh.current(this)){
        final binding=_realtimeRefresh;
        if(binding!=null){binding.request();}else{unawaited(_handleHomeChange());}
      }
    });
    if(OrbitM7Rollout.enabled) {
      unawaited(OrbitMomentPushRuntime.instance.configure());
    }
    _notificationUpdates=OrbitNotificationPushRuntime.instance.updates.listen((_){
      if(mounted)unawaited(_refreshNotificationUnread());
    });
    _notificationOpened=OrbitNotificationPushRuntime.instance.opened.listen((_){
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(mounted)unawaited(_openNotifications());
      });
    });
    _sosPushUpdates=OrbitNotificationPushRuntime.instance.sosUpdates.listen((_){
      if(mounted)unawaited(_refreshSos());
    });
    _sosPushOpened=OrbitNotificationPushRuntime.instance.sosOpened.listen((_){
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(mounted)Navigator.of(context).pushNamed(AppRoutes.sosInbox);
      });
    });
    unawaited(OrbitNotificationPushRuntime.instance.configure());
    unawaited(_refreshNotificationUnread());
    _revalidation=Timer.periodic(const Duration(seconds:25),(_){
      if(mounted && WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed){
        if(ModalRoute.of(context)?.isCurrent==true)
          unawaited(_refreshSponsored());
        if(OrbitM7Rollout.enabled)unawaited(_syncOwnMomentFriends());
        if(OrbitRealtimeRefresh.current(this)){
          // No feed reload or thumbnail retry on a timer.
          final last=_lastAccessCheck;
          if(last==null||DateTime.now().difference(last)>=const Duration(seconds:3)){
            unawaited(_revalidateVisibleAccess());
          }
        }
      }
      if(mounted && !_loading &&
          WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent==true) {
        // Safety inbox recovery is independent of the dashboard.
        unawaited(_refreshPings());
        unawaited(_refreshSos());
        unawaited(_refreshNotificationUnread());
      }
    });
    unawaited(_reload());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if(mounted)unawaited(_refreshPings());
      if(mounted)unawaited(_refreshSos());
      if(mounted)unawaited(_checkins.flushPending().catchError((Object _){}));
    });
  }

  Future<void> _refreshPings() async {
    if(_refreshingPing || !mounted ||
       WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed ||
       ModalRoute.of(context)?.isCurrent!=true)return;
    _refreshingPing=true;
    try {
      if(!await _pings.available())return;
      await _pings.flushPending();
      // Ping Notifications is an explicit account preference, not a grant
      // to interrupt a member whenever a Ping exists on the server.
      if(!await OrbitPingNotificationPreferences.instance.alertsEnabled())return;
      String? cursor;
      // A page may be filled entirely with already Seen Pings. Continue
      // through a bounded number of authorized pages to avoid starving
      // older unread messages and limit foreground request volume.
      for(var pageNumber=0;pageNumber<4;pageNumber++){
        final inbox=await _pings.page('inbox',cursor:cursor);
        if(!mounted || ModalRoute.of(context)?.isCurrent!=true)return;
        var displayed=false;
        for(final ping in inbox.items) {
          if(_shownPings.contains(ping.id) || ping.status=='seen')continue;
          // Do not emit a delivery receipt before the bottom sheet renders.
          _shownPings.add(ping.id);
          await OrbitPingNavigation.showIncoming(context,ping,repository:_pings);
          displayed=true;
          break;
        }
        if(displayed || inbox.nextCursor==null)break;
        cursor=inbox.nextCursor;
      }
    } catch (_) {
      // Missing backend migrations or offline service must not block Home.
    } finally {
      _refreshingPing=false;
    }
  }

  // Authenticated foreground-only check. No OS push or offline delivery
  // assertion is made; the responder opens the authoritative incident screen.
  Future<void> _refreshSos() async {
    if(_refreshingSos || !mounted ||
        WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent!=true)return;
    _refreshingSos=true;
    try {
      final actor=await _identity.currentLocalSocialOwner();
      if(actor==null)return;
      final alerts=await _sos.incidents();
      if(!mounted || ModalRoute.of(context)?.isCurrent!=true ||
          await _identity.currentLocalSocialOwner()!=actor)return;
      for(final incident in alerts){
        if(incident.role!='responder' || incident.status!='active' ||
            _shownSos.contains(incident.id))continue;
        // Aggregate acknowledgements may belong to OTHER responders.
        // Only the current recipient's own verified state can suppress this cue.
        if(incident.myResponse!='pending')continue;
        _shownSos.add(incident.id);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration:const Duration(seconds:12),
          content:const Text('An SOS alert from an Orbit contact needs attention.'),
          action:SnackBarAction(label:'View',onPressed:(){
            if(mounted)Navigator.of(context).pushNamed(
              AppRoutes.sosIncident,arguments:incident.id);
          }),
        ));
        break;
      }
    }catch(_){
      // Missing M16 backend, offline server or revoked access never produces
      // a synthetic emergency alert.
    }finally{_refreshingSos=false;}
  }

  void _presenceChanged() {
    if (mounted) setState(() {});
  }

  void _syncPresenceCircles() {
    if (!OrbitPresenceRollout.enabled || !OrbitPresenceRuntime.instance.started) return;
    final wanted=_circleCards.take(8).map((c)=>c.id).toSet();
    for(final id in _presenceCircles.difference(wanted).toList()) {
      OrbitPresenceRuntime.instance.unwatch(id,source:'home');
      _presenceCircles.remove(id);
    }
    for(final id in wanted.difference(_presenceCircles)) {
      _presenceCircles.add(id);
      unawaited(OrbitPresenceRuntime.instance.watch(id,source:'home'));
    }
  }

  void _dropHomePresence() {
    if (!OrbitPresenceRollout.enabled) return;
    for (final id in _presenceCircles.toList()) {
      OrbitPresenceRuntime.instance.unwatch(id,source:'home');
    }
    _presenceCircles.clear();
  }

  List<FavoritePersonData> get _peopleWithPresence {
    if (!OrbitPresenceRollout.enabled) return _people;
    return _people.map((person) {
      final now=DateTime.now();
      final direct=_peopleById[person.id]?.presence;
      final state=OrbitPresenceRuntime.instance
          .memberInCircles(_presenceCircles,person.id) ??
          (direct?.validAt(now)==true?direct:null);
      return FavoritePersonData(id:person.id,name:person.name,
        imagePath:person.imagePath,isFavorite:person.isFavorite,
        avatarBytes:person.avatarBytes,avatarMediaId:person.avatarMediaId,
        status:state?.labelAt(now) ?? person.status,
        isOnline:state?.state=='active_now' ? true : null);
    }).toList(growable:false);
  }

  void _evictAvatar(Uint8List? bytes){
    if(bytes!=null)unawaited(MemoryImage(bytes).evict());
  }

  void _clearProtected(){
    _sponsorExpiry?.cancel();_sponsorExpiry=null;
    _sponsorMeasuring=false;
    ++_sponsorEpoch;
    _sponsorLoading=false;
    final ad=_sponsored;
    if(ad!=null)unawaited(MemoryImage(ad.imageBytes).evict());
    _sponsored=null;
    _sponsorImpressionAccepted=false;
    for(final item in _recent) {
      final bytes=item.encryptedImageBytes;
      if(bytes!=null) unawaited(MemoryImage(bytes).evict());
      _evictAvatar(item.senderAvatarBytes);
    }
    _recent=const [];
    _upcomingPlans=const [];
    _planUnavailable=true;
    _plansStatus=_circlesStatus=_friendsStatus=_momentsStatus=HomeSectionStatus.loading;
    _momentPreviewOnlyFailure=false;
    _missingMomentPreviews.clear();
    _queuedSections.clear();
    for(final person in _people){_evictAvatar(person.avatarBytes);}
    _people=const [];
    _favorites=null;
    _circleCards=const [];
    _publicCircles=const [];
    _publicPlanIds.clear();
    _showCircles=false;
    _showPeople=true;_showMoments=true;
    _peopleById.clear();
    _suggestedById.clear();
    _byId.clear();
    _authors.clear();
    _shownPings.clear();
    _shownSos.clear();
    _notificationUnread=null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.paused || state==AppLifecycleState.inactive ||
       state==AppLifecycleState.hidden) {
      ++_epoch;
      // Preserve the mounted account's list and scroll state. Remove the
      // expiring sponsored card, not the dashboard.
      _sponsorExpiry?.cancel();_sponsorExpiry=null;
      final ad=_sponsored;
      if(ad!=null)unawaited(MemoryImage(ad.imageBytes).evict());
      if(mounted)setState(()=>_sponsored=null);
    } else if(state==AppLifecycleState.resumed && mounted){
      if(OrbitM7Rollout.enabled) {
        unawaited(OrbitMomentPushRuntime.instance.configure());
        unawaited(_syncOwnMomentFriends());
      }
      unawaited(OrbitNotificationPushRuntime.instance.configure());
      unawaited(_refreshNotificationUnread());
      if(OrbitRealtimeRefresh.current(this)){
        // An initial load invalidated by pause must not leave skeletons forever.
        if([_circlesStatus,_friendsStatus,_momentsStatus].contains(HomeSectionStatus.loading)){
          unawaited(_reload());
        }else{
          unawaited(_revalidateVisibleAccess(reloadOnOwnerChange:true));
        }
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if(mounted)unawaited(_refreshPings());
        if(mounted)unawaited(_refreshSos());
        if(mounted)unawaited(_checkins.flushPending().catchError((Object _){}));
      });
    }
  }

  @override
  void dispose(){
    _realtimeRefresh?.dispose();_inboxRefresh?.dispose();
    ++_epoch;
    _revalidation?.cancel();
    if (OrbitPresenceRollout.enabled) {
      OrbitPresenceRuntime.instance.removeListener(_presenceChanged);
      _dropHomePresence();
    }
    unawaited(_pushEvents?.cancel());
    unawaited(_notificationUpdates?.cancel());
    unawaited(_notificationOpened?.cancel());
    unawaited(_sosPushUpdates?.cancel());
    unawaited(_sosPushOpened?.cancel());
    // The shared notification runtime is session-scoped, not Home-scoped.
    // Disposing a route must not unregister an otherwise trusted device.
    if(OrbitM7Rollout.enabled) unawaited(OrbitMomentPushRuntime.instance.stop());
    WidgetsBinding.instance.removeObserver(this);
    _clearProtected();
    super.dispose();
  }

  bool get _momentSyncActive=>mounted &&
    (WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed);

  Future<void> _syncOwnMomentFriends() async {
    if(!_momentSyncActive||_loading||_momentFriendSyncBusy||!OrbitM7Rollout.enabled)return;
    _momentFriendSyncBusy=true;
    try{
      final owner=await _identity.currentLocalSocialOwner();
      if(owner==null||!_momentSyncActive||_loading)return;
      if(_momentSyncOwner!=owner){_momentSyncOwner=owner;_momentSyncAt=null;}
      final now=DateTime.now();
      if(_momentSyncAt!=null&&now.difference(_momentSyncAt!)<const Duration(seconds:25))return;
      _momentSyncAt=now;
      await _moments.syncAllFriends(owner:owner,active:()=>_momentSyncActive&&!_loading&&_momentSyncOwner==owner);
    }on OrbitIdentityException catch(e){
      if(e.statusCode==429)_momentSyncAt=DateTime.now().add(e.retryAfter??const Duration(minutes:1));
    }catch(_){/* Retry on a future foreground tick; never widen access locally. */}
    finally{_momentFriendSyncBusy=false;}
  }

  // Backend events may trigger a reload only after the authorized revision
  // changes. Timer-only access checks remove invalid content, never hydrate.
  Future<void> _handleHomeChange() async {
    if(!mounted||!OrbitRealtimeRefresh.current(this))return;
    if(_loading||_checkingVisibleAccess){_homeChangePending=true;return;}
    await _revalidateVisibleAccess(refreshChanged:true,reloadOnOwnerChange:true);
    // Plans are not included in the M8 dashboard revision. Preserve their
    // existing event-driven refresh, without a second dashboard request.
    if(mounted&&!_loading)await _refreshPlans();
  }

  void _drainHomeChange(){
    if(!_homeChangePending||!mounted||_loading||_checkingVisibleAccess||
        !OrbitRealtimeRefresh.current(this))return;
    _homeChangePending=false;
    final binding=_realtimeRefresh;
    if(binding!=null){binding.request();}else{unawaited(_handleHomeChange());}
  }

  Future<void> _revalidateVisibleAccess({bool reloadOnOwnerChange=false,bool refreshChanged=false}) async {
    if(_checkingVisibleAccess||!_momentSyncActive||_loading)return;
    _checkingVisibleAccess=true;
    _lastAccessCheck=DateTime.now();
    final serial=_epoch,owner=_owner;
    bool current()=>_momentSyncActive&&!_loading&&serial==_epoch&&owner==_owner;
    try{
      final localOwner=await _identity.currentLocalSocialOwner();
      if(!current())return;
      if(localOwner==null||localOwner.isEmpty||localOwner!=owner){
        if(owner.isNotEmpty||_people.isNotEmpty||_recent.isNotEmpty){
          setState((){_clearProtected();_owner='';_name='';});
          _dropHomePresence();
        }
        if(reloadOnOwnerChange&&localOwner!=null&&localOwner.isNotEmpty){
          await _reload();
        }
        return;
      }
      OrbitDashboardSnapshot? snapshot;
      if(OrbitM8Rollout.enabled){
        try{snapshot=await _dashboard.summary();}
        on OrbitIdentityException catch(e){
          if(_denied(e))rethrow;
          if(e.statusCode!=404&&!orbitTemporaryReadFailure(e))rethrow;
        }
      }
      if(!current())return;
      final revisionChanged=refreshChanged&&snapshot!=null&&snapshot.revision.isNotEmpty&&
          snapshot.revision!=_lastDashboardRevision;
      final hints=OrbitOperationalHints.current;
      bool hidden(DashboardState? state)=>state==DashboardState.disabled||
          state==DashboardState.permissionDenied;
      final hidePeople=hidden(snapshot?.people.state)||
          (snapshot==null&&!hints.dashboardVisible('show_people'));
      final hideMoments=hidden(snapshot?.moments.state)||
          (snapshot==null&&!hints.dashboardVisible('show_moments'));
      final validPeople=_people.map((p)=>p.id).toSet();
      final validSuggestions=_suggestedById.keys.toSet();
      if(hidePeople){
        validPeople.clear();validSuggestions.clear();
      }else{
        if(validPeople.isNotEmpty){
          try{
            final page=await _social.friends();
            validPeople.retainAll(page.items.map((p)=>p.id));
          }catch(e){
            if(_denied(e))rethrow;
            if(!orbitTemporaryReadFailure(e))validPeople.clear();
          }
        }
        if(!current())return;
        if(validSuggestions.isNotEmpty){
          try{
            final page=await _social.suggestions();
            validSuggestions.retainAll(page.items.map((p)=>p.id));
          }catch(e){
            if(_denied(e))rethrow;
            if(!orbitTemporaryReadFailure(e))validSuggestions.clear();
          }
        }
      }
      if(!current())return;
      final validMoments=<String>{};
      final allowed= snapshot==null?null:
          {for(final m in snapshot.moments.items)m.id:m.revision};
      if(!hideMoments&&OrbitM7Rollout.enabled&&
          (snapshot==null||snapshot.can('moments'))){
        for(final item in _recent){
          if(!current())return;
          final moment=_byId[item.id];
          if(moment==null)continue;
          // A new feed item can move a still-authorized old card out of the
          // summary's limited rail. Do not remove it for that reason alone.
          final revision=allowed?[moment.id];
          if(revision!=null&&revision!=moment.audienceRevision)continue;
          if(await _moments.remainsAuthorized(moment))validMoments.add(item.id);
        }
      }
      if(!current()||await _identity.currentLocalSocialOwner()!=owner||!current())return;
      final peopleChanged=validPeople.length!=_people.length||
          validSuggestions.length!=_suggestedById.length;
      final momentsChanged=validMoments.length!=_recent.length;
      if(peopleChanged||momentsChanged||(hidePeople&&_showPeople)||
          (hideMoments&&_showMoments)){
        setState((){
          if(hidePeople)_showPeople=false;
          if(hideMoments)_showMoments=false;
          if(peopleChanged){
            for(final p in _people){
              if(!validPeople.contains(p.id))_evictAvatar(p.avatarBytes);
            }
            _people=_people.where((p)=>validPeople.contains(p.id)).toList(growable:false);
            _peopleById.removeWhere((id,_)=>!validPeople.contains(id));
            _suggestedById.removeWhere((id,_)=>!validSuggestions.contains(id));
          }
          if(momentsChanged){
            for(final item in _recent){
              if(!validMoments.contains(item.id)){
                _evictAvatar(item.encryptedImageBytes);
                _evictAvatar(item.senderAvatarBytes);
              }
            }
            _recent=_recent.where((m)=>validMoments.contains(m.id)).toList(growable:false);
            _byId.removeWhere((id,_)=>!validMoments.contains(id));
            _authors.removeWhere((id,_)=>!validMoments.contains(id));
            if(_recent.isEmpty)_momentsStatus=HomeSectionStatus.unavailable;
          }
        });
      }
      // A new backend revision is a real authorized change, not a timer.
      // Legacy deployments without M8 retain the previous Circle event read.
      if(current()&&refreshChanged){
        if(revisionChanged){await _reload();}
        else if(snapshot==null){await _reload(section:'circles');}
      }
    }catch(e){
      if(current()&&_denied(e)){
        setState((){
          _clearProtected();_owner='';_name='';
          _plansStatus=_circlesStatus=_friendsStatus=_momentsStatus=HomeSectionStatus.unavailable;
          _notice='Home access must be verified. Please sign in or retry.';
        });
        _dropHomePresence();
        try{await _identity.clearDashboardSafeShell();}catch(_){}
      }
    }finally{_checkingVisibleAccess=false;_drainHomeChange();}
  }

  bool _denied(Object e)=>e is OrbitIdentityException &&
    (e.statusCode==401 || e.statusCode==403 || e.statusCode==409);

  Future<void> _reload({String? section}) async {
    if(!mounted)return;
    if(_loading){if(section==null){_reloadQueued=true;}else{_queuedSections.add(section);}return;}
    _loading=true;
    final full=section==null;
    if(full)_missingMomentPreviews.clear();
    bool includes(String name)=>full||section==name;
    final serial=full?++_epoch:_epoch;
    final loadTimer=Stopwatch()..start();
    try {
      final owner=await _identity.currentLocalSocialOwner();
      if(!mounted || serial!=_epoch)return;
      if(owner==null || owner.isEmpty){
        setState((){
          _clearProtected();
          _name='';
          _owner='';
          _plansStatus=_circlesStatus=_friendsStatus=_momentsStatus=HomeSectionStatus.unavailable;
          _notice='Sign in to refresh Home.';
        });
        return;
      }
      if(_owner!=owner){
        if(!full){_reloadQueued=true;return;}
        _dropHomePresence();
        // Account switch must purge all private in-memory cards before fetch.
        setState((){
          _clearProtected();
          _name='';
          _owner=owner;
          _lastDashboardRevision=null;
        });
        final safe=await _identity.readDashboardSafeName();
        if(mounted && serial==_epoch && _owner==owner && safe!=null){
          setState(()=>_name=safe);
        }
      }
      if(full)unawaited(_refreshPlans());
      var blocked=false;
      bool current()=>mounted&&serial==_epoch&&_owner==owner&&!blocked;
      Future<bool> stillOwner() async {
        if(!current())return false;
        final local=await _identity.currentLocalSocialOwner();
        return current()&&local==owner;
      }
      Future<void> lane(String name,Future<void> Function() work) async {
        final timer=Stopwatch()..start();
        try { await work(); }
        catch(e){
          if(_denied(e)&&current()){
            // Concurrent lanes must not publish after another lane is denied.
            blocked=true;
            setState((){
              _clearProtected();
              _plansStatus=_circlesStatus=_friendsStatus=_momentsStatus=HomeSectionStatus.unavailable;
            });
          }
          rethrow;
        }finally{
          debugPrint('[OrbitHomeTiming] $name: ${timer.elapsedMilliseconds} ms');
        }
      }
      OrbitDashboardSnapshot? fetchedSnapshot;
      var partialUnavailable=false,dashboardFailed=false;
      final dashboardTimer=Stopwatch()..start();
      if(OrbitM8Rollout.enabled) {
        try {
          fetchedSnapshot=await _dashboard.summary();
        } on OrbitIdentityException catch(e) {
          if(_denied(e))rethrow;
          // 404 means M8 not rolled out; use each live M4/M5/M7 source,
          // not an old aggregate or untrusted local snapshot.
          if(e.statusCode!=404){partialUnavailable=true;dashboardFailed=true;}
        }
      }
      debugPrint('[OrbitHomeTiming] dashboard: ${dashboardTimer.elapsedMilliseconds} ms');
      if(!await stillOwner())return;
      final snapshot=fetchedSnapshot;
      Future<void> loadName() async {
      if(!full)return;
      String name='';
      try {
        if(snapshot!=null){
          name=snapshot.name;
        }else{
          final person=await _identity.currentUser();
          final v=person['data'];
          if(v is Map && v['display_name'] is String)name=v['display_name'] as String;
        }
        if(name.isNotEmpty && await stillOwner()){
          setState(()=>_name=name);
          try{await _identity.storeDashboardSafeShell(owner,name);}catch(_){}
        }
      }catch(e){if(_denied(e))rethrow;}
      }
      Future<void> loadFavorites() async {
        if(!full)return;
        Set<String> next;
        try{next=await _favoriteRepo.load();}catch(e){if(_denied(e))rethrow;return;}
        if(!await stillOwner())return;
        setState((){
          _favorites=next;
          _circleCards=orbitFavoritesFirst(_circleCards.map((c)=>HomeCircleSummaryData(
            id:c.id,name:c.name,memberCount:c.memberCount,role:c.role,colorValue:c.colorValue,
            isFavorite:next.contains('circle:${c.id}'))),(c)=>c.isFavorite);
          _people=orbitFavoritesFirst(_people.map((p)=>p.copyWith(
            isFavorite:next.contains('person:${p.id}'))),(p)=>p.isFavorite);
        });
      }
      final hints=OrbitOperationalHints.current;
      bool visibleSection(DashboardState state)=>state==DashboardState.ready||state==DashboardState.empty;
      if(mounted&&serial==_epoch&&_owner==owner)setState((){
        if(includes('friends')&&snapshot?.people.state!=DashboardState.unavailable&&!dashboardFailed)_showPeople=snapshot==null?hints.dashboardVisible('show_people'):visibleSection(snapshot.people.state);
        if(includes('moments')&&snapshot?.moments.state!=DashboardState.unavailable&&!dashboardFailed)_showMoments=snapshot==null?hints.dashboardVisible('show_moments'):visibleSection(snapshot.moments.state);
      });
      // An M8 summary is already viewer-filtered. On legacy rollout,
      // each M4/M5 API must still validate authorization directly.
      Future<void> loadCircles() async {
      if(includes('circles'))try{
        List<HomeCircleSummaryData> list=const [];
        var verified=!dashboardFailed;
        bool show=false;
        if(snapshot!=null){
          final source=snapshot.circles;
          if(source.state==DashboardState.unavailable){
            if(current())setState(()=>_circlesStatus=HomeSectionStatus.unavailable);
            partialUnavailable=true;
            verified=false;show=_showCircles;list=_circleCards;
          }
          else if(source.state==DashboardState.ready||source.state==DashboardState.empty){
            show=true;
            list=source.items.map((c)=>HomeCircleSummaryData(
              id:c.id,name:c.name,role:c.role,memberCount:c.memberCount,
              colorValue:c.colorValue,isFavorite:_favorites?.contains('circle:${c.id}')==true)).toList(growable:false);
          }
        }else if(hints.dashboardVisible('show_circles')){
          final page=await _circles.list();
          show=true;
          list=page.items.take(hints.dashboardCircles).map((c)=>HomeCircleSummaryData(
            id:c.id,name:c.name,role:c.role,memberCount:c.memberCount,
            colorValue:c.colorValue,isFavorite:_favorites?.contains('circle:${c.id}')==true)).toList(growable:false);
        }
        List<HomeCircleSummaryData> discovery=verified?const []:_publicCircles;
        if(show&&list.isEmpty&&verified){
          try{
            final page=await _circles.discover();
            discovery=page.items.map((c)=>HomeCircleSummaryData(id:c.id,name:c.name,role:'visitor',memberCount:c.memberCount,colorValue:c.colorValue,isFavorite:false)).toList(growable:false);
          }catch(e){if(_denied(e)&&e is OrbitIdentityException&&e.statusCode!=404)rethrow;
            if(e is! OrbitIdentityException||e.statusCode!=404){verified=false;partialUnavailable=true;}}
        }
        if(await stillOwner()) {
          setState(() {_showCircles=show; _circleCards=orbitFavoritesFirst(list.map((c)=>HomeCircleSummaryData(id:c.id,name:c.name,role:c.role,memberCount:c.memberCount,colorValue:c.colorValue,isFavorite:_favorites?.contains('circle:${c.id}')==true)),(c)=>c.isFavorite); _publicCircles=discovery;
            _circlesStatus=verified?HomeSectionStatus.ready:HomeSectionStatus.unavailable;});
          _syncPresenceCircles();
        }
      }catch(e){
        if(_denied(e))rethrow;
        if(e is! OrbitIdentityException || e.statusCode!=404)partialUnavailable=true;
        if(current())setState(()=>_circlesStatus=HomeSectionStatus.unavailable);
        if(!orbitTemporaryReadFailure(e)&&current()) {
          setState(() {_circleCards=const []; _publicCircles=const []; _showCircles=false;});
          _syncPresenceCircles();
        }
      }

      }
      Future<void> loadFriends() async {
      if(includes('friends'))try {
        if(snapshot?.people.state==DashboardState.unavailable){partialUnavailable=true;
          if(current())setState(()=>_friendsStatus=HomeSectionStatus.unavailable);
        }else{
        var verified=!dashboardFailed;
        final page=_showPeople?await _social.friends():null;
        final allowed=snapshot==null ? null :
          snapshot.people.items.map((p)=>p.id).toSet();
        final items=(page?.items??<OrbitPerson>[]).where((p)=>allowed==null||allowed.contains(p.id))
          .take(snapshot==null?hints.dashboardPeople:12).toList(growable:false);
        List<OrbitPerson> suggestions=const [];
        if(_showPeople&&items.isEmpty){
          try{suggestions=(await _social.suggestions()).items;}
          catch(e){if(_denied(e)&&e is OrbitIdentityException&&e.statusCode!=404)rethrow;
            if(e is! OrbitIdentityException||e.statusCode!=404){verified=false;partialUnavailable=true;}}
        }
        final nextPeople=items.map((p)=>FavoritePersonData(id:p.id,name:p.name,status:'Friend',imagePath:'',
            isOnline:null,avatarMediaId:p.avatarMediaId,isFavorite:_favorites?.contains('person:${p.id}')==true)).toList();
        if(!await stillOwner()){
          for(final person in nextPeople){_evictAvatar(person.avatarBytes);}
          return;
        }
        if(current())setState((){
          for(final person in _people){_evictAvatar(person.avatarBytes);}
          _people=orbitFavoritesFirst(nextPeople.map((p)=>p.copyWith(isFavorite:_favorites?.contains('person:${p.id}')==true)),(p)=>p.isFavorite);
          _friendsStatus=verified?HomeSectionStatus.ready:HomeSectionStatus.unavailable;
          _suggestedById..clear()..addEntries(suggestions.map((p)=>MapEntry(p.id,p)));
          _peopleById
            ..clear()
            ..addEntries(items.map((p)=>MapEntry(p.id,p)));
        });
        }
      }catch(e){
        if(_denied(e))rethrow;
        partialUnavailable=true;
        if(current())setState(()=>_friendsStatus=HomeSectionStatus.unavailable);
        if(!orbitTemporaryReadFailure(e)&&current())setState((){
          for(final person in _people){_evictAvatar(person.avatarBytes);}
          _people=const [];
          _peopleById.clear();
          _suggestedById.clear();
        });
      }

      }
      Future<void> loadMoments() async {
        if(!includes('moments'))return;
        final previousMoments=Map<String,OrbitLiveMoment>.of(_byId);
        final previousCards={for(final item in _recent)item.id:item};
        final visible=<String,MomentData>{};
        final authorized=<String,OrbitLiveMoment>{};
        final authors=<String,String>{};
        var momentsVerified=!dashboardFailed&&snapshot?.moments.state!=DashboardState.unavailable;
        var momentFeedUnavailable=!momentsVerified;
        MomentData card(OrbitLiveMoment m,String author,{Uint8List? thumbnail,Uint8List? avatar}){
          final elapsed=DateTime.now().difference(m.publishedAt);
          final time=elapsed.inMinutes<1?'Just now':elapsed.inHours<1?
            '${elapsed.inMinutes}m ago':'${elapsed.inHours}h ago';
          return MomentData(id:m.id,name:author,timeLabel:time,imagePath:'',
            encryptedImageBytes:thumbnail,senderAvatarBytes:avatar,mediaKind:m.mediaKind);
        }
        Future<bool> publish() async {
          if(!await stillOwner())return false;
          setState((){
            for(final old in _recent){
              final next=visible[old.id];
              if(!identical(old.encryptedImageBytes,next?.encryptedImageBytes))_evictAvatar(old.encryptedImageBytes);
              if(!identical(old.senderAvatarBytes,next?.senderAvatarBytes))_evictAvatar(old.senderAvatarBytes);
            }
            _recent=visible.values.toList(growable:false);
            _byId..clear()..addAll(authorized);
            _authors..clear()..addAll(authors);
            _momentsStatus=momentsVerified?HomeSectionStatus.ready:HomeSectionStatus.unavailable;
            _momentPreviewOnlyFailure=!momentsVerified&&!momentFeedUnavailable;
          });
          return true;
        }
        Future<void> hydrate(OrbitLiveMoment moment) async {
          Uint8List? thumbnail,avatar;
          var adopted=false;
          try {
            if(!current())return;
            final key=(moment.id,moment.contextId,moment.mediaId,
              moment.publishVersion,moment.audienceRevision,moment.mediaKind);
            thumbnail=visible[moment.id]?.encryptedImageBytes;
            avatar=visible[moment.id]?.senderAvatarBytes;
            if(thumbnail==null&&!_missingMomentPreviews.contains(key)){
              try{thumbnail=await _moments.photo(moment);}
              on OrbitIdentityException catch(e){
                if(e.statusCode!=404)rethrow;
                if(!current())return;
                _missingMomentPreviews.add(key);
              }
            }
            if(thumbnail==null)momentsVerified=false;
            if(!current())return;
            if(!await _moments.remainsAuthorized(moment)){
              momentsVerified=false;
              visible.remove(moment.id);authorized.remove(moment.id);authors.remove(moment.id);
              await publish();return;
            }
            var author=authors[moment.id]??'Orbit member';
            final supplied=moment.creatorDisplayName?.trim();
            if(supplied==null||supplied.isEmpty){
              try{author=await _moments.name(moment.creatorId);}
              on OrbitIdentityException catch(e){if(e.statusCode!=404)rethrow;}
            }
            if(!current())return;
            final avatarId=moment.creatorAvatarMediaId;
            if(avatar==null&&avatarId!=null&&avatarId.isNotEmpty){
              try{avatar=await _moments.authorAvatar(avatarId);}catch(_){}
            }
            if(!await _moments.remainsAuthorized(moment)){
              momentsVerified=false;
              visible.remove(moment.id);authorized.remove(moment.id);authors.remove(moment.id);
              await publish();return;
            }
            if(!await stillOwner())return;
            visible[moment.id]=card(moment,author,thumbnail:thumbnail,avatar:avatar);
            authors[moment.id]=author;
            adopted=await publish();
          }catch(e){
            if(e is OrbitIdentityException&&e.statusCode==401)rethrow;
            momentsVerified=false;
            if(current()){
              if(!await _moments.remainsAuthorized(moment)){
                visible.remove(moment.id);authorized.remove(moment.id);authors.remove(moment.id);
              }
              await publish();
              debugPrint('[OrbitMomentSync] Home preview unavailable: ${e is OrbitIdentityException?e.statusCode:e.runtimeType}');
            }
          }finally{
            if(!adopted){_evictAvatar(thumbnail);_evictAvatar(avatar);}
          }
        }
        try {
          final canRead=_showMoments&&OrbitM7Rollout.enabled&&(snapshot==null||snapshot.can('moments'));
          if(snapshot?.moments.state==DashboardState.unavailable||(_showMoments&&!canRead)){
            partialUnavailable=true;momentsVerified=false;momentFeedUnavailable=true;
          }else if(canRead){
            final allowed=snapshot==null?null:{for(final m in snapshot.moments.items)m.id:m.revision};
            var rail=await _moments.feed(rail:true,maxItems:20);
            final personal=rail.where((m)=>allowed==null||allowed[m.id]==m.audienceRevision).toList();
            if(personal.isEmpty&&await _moments.publicEnabled())rail=await _moments.publicFeed(rail:true,maxItems:3);
            final limit=snapshot==null?hints.dashboardMoments:3;
            final candidates=rail.where((m)=>m.audienceKind=='everyone'||allowed==null||allowed[m.id]==m.audienceRevision).toList();
            // Verify only the needed cards, with at most three concurrent checks.
            for(var offset=0;offset<candidates.length&&visible.length<limit;){
              if(!current())return;
              final room=limit-visible.length;
              final batch=candidates.skip(offset).take(room<3?room:3).toList();
              offset+=batch.length;
              final checks=await Future.wait(batch.map(_moments.remainsAuthorized));
              if(!await stillOwner())return;
              for(var i=0;i<batch.length;i++){
                final m=batch[i];
                if(!checks[i]){momentsVerified=false;continue;}
                if(visible.containsKey(m.id))continue;
                final supplied=m.creatorDisplayName?.trim();
                final author=supplied!=null&&supplied.isNotEmpty?supplied:'Orbit member';
                final prior=previousMoments[m.id];
                final same=prior!=null&&prior.contextId==m.contextId&&
                  prior.mediaId==m.mediaId&&prior.audienceRevision==m.audienceRevision&&
                  prior.publishVersion==m.publishVersion&&prior.mediaKind==m.mediaKind;
                final old=same?previousCards[m.id]:null;
                authorized[m.id]=m;authors[m.id]=author;
                // Only reuse bytes after the fresh live authorization check above.
                visible[m.id]=card(m,author,thumbnail:old?.encryptedImageBytes,
                  avatar:prior?.creatorAvatarMediaId==m.creatorAvatarMediaId?old?.senderAvatarBytes:null);
              }
            }
            // Publish verified metadata immediately; encrypted media does not block the rail.
            if(!await publish())return;
            debugPrint('[OrbitHomeTiming] moment cards ready: ${loadTimer.elapsedMilliseconds} ms');
            final selected=authorized.values.toList(growable:false);
            for(var offset=0;offset<selected.length;offset+=3){
              if(!current())return;
              await Future.wait<void>(selected.skip(offset).take(3).map(hydrate));
            }
          }
        }catch(e){
          if(_denied(e))rethrow;
          partialUnavailable=true;momentsVerified=false;momentFeedUnavailable=true;
        }
        await publish();
      }
      await Future.wait<void>([
        lane('circles',loadCircles),lane('friends',loadFriends),lane('moments',loadMoments),
        if(full)lane('favorites',loadFavorites),if(full)lane('greeting',loadName),
      ]);
      if(current()&&full&&snapshot!=null)_lastDashboardRevision=snapshot.revision;
      if(current())setState((){
        if(full||partialUnavailable)_notice=partialUnavailable?'Some Home sections could not be verified.':null;
        else if(_notice=='Some Home sections could not be verified.'&&
            ![_circlesStatus,_friendsStatus].contains(HomeSectionStatus.unavailable)&&
            (_momentsStatus!=HomeSectionStatus.unavailable||_momentPreviewOnlyFailure))_notice=null;
      });
    }catch(e){
      if(mounted && serial==_epoch) {
        setState((){
          if(_denied(e)||(full&&!orbitTemporaryReadFailure(e)))_clearProtected();
          if(full||_denied(e)){_plansStatus=HomeSectionStatus.unavailable;_planUnavailable=true;}
          if(includes('circles')||_denied(e))_circlesStatus=HomeSectionStatus.unavailable;
          if(includes('friends')||_denied(e))_friendsStatus=HomeSectionStatus.unavailable;
          if(includes('moments')||_denied(e)){
            _momentsStatus=HomeSectionStatus.unavailable;
            _momentPreviewOnlyFailure=false;
          }
          _notice=_denied(e) ?
            'Home access must be verified. Please sign in or retry.' :
            'Unable to verify Home. Reconnect and retry.';
          if(_denied(e)){_owner='';_name='';}
        });
        if(_denied(e)){
          _dropHomePresence();
          try{await _identity.clearDashboardSafeShell();}catch(_){}
        }
      }
    }finally{
      _loading=false;
      if(mounted){
        if(_reloadQueued){_reloadQueued=false;_queuedSections.clear();unawaited(_reload());}
        else if(_queuedSections.isNotEmpty){final next=_queuedSections.first;_queuedSections.remove(next);unawaited(_reload(section:next));}
      }
      _drainHomeChange();
      debugPrint('[OrbitHomeTiming] ${section??'full'} total: ${loadTimer.elapsedMilliseconds} ms');
      if(full&&mounted&&serial==_epoch&&_owner.isNotEmpty&&!_loading){
        // Do not let optional encrypted work contend with the first Home read.
        unawaited(OrbitProfileAvatarService.instance.syncOwn());
        unawaited(_warmMessaging(_owner));
        if(OrbitM7Rollout.enabled)unawaited(_syncOwnMomentFriends());
        unawaited(_refreshSponsored());
      }
    }
  }

  /// Reuse only the existing Home promo slot. The M20 decision is checked
  /// again every foreground refresh, never cached across accounts or pauses.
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
    if(_sponsorLoading||!mounted||_owner.isEmpty ||
       WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed ||
       ModalRoute.of(context)?.isCurrent!=true)return;
    _sponsorLoading=true;
    final serial=++_sponsorEpoch;
    final owner=_owner;
    final previous=_sponsored;
    // Keep a verified card stable while refreshing its server authorization.
    OrbitSponsoredDecision? next;
    try{
      next=await _advertising.load(OrbitAdvertisingRepository.homePlacement,
        previous:previous);
      final current=await _identity.currentLocalSocialOwner();
      if(!mounted||serial!=_sponsorEpoch||_owner!=owner || current!=owner ||
         WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed ||
         ModalRoute.of(context)?.isCurrent!=true){
        if(next!=null&&!identical(next.imageBytes,previous?.imageBytes)){
          unawaited(MemoryImage(next.imageBytes).evict());
        }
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
      if(mounted&&serial==_sponsorEpoch&&_owner==owner){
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
    ModalRoute.of(context)?.isCurrent==true && _owner==value.owner;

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
      final current=await _identity.currentLocalSocialOwner();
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
        content:const Text('This is a sponsored placement in the Orbit Home screen. We do not share your private location, friends, messages or travel history with advertisers.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog),
          child:const Text('Close'))]));
    }else if(option=='remove'){
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder:(_)=>const OrbitLiveSubscriptionScreen()));
    }else if(option=='hide'||option=='report'){
      try{
        if(await _advertising.feedback(ad,option)&&_sponsorCurrent(ad)){
          _sponsorExpiry?.cancel();_sponsorExpiry=null;
          ++_sponsorEpoch;
          setState((){
            _sponsored=null;
            _sponsorImpressionAccepted=false;
            _sponsorMeasuring=false;
          });
        }
      }catch(_){}
    }
  }

  Future<void> _refreshPlans() async {
    if(!mounted)return;
    if(_planRefreshing){_planRefreshQueued=true;return;}
    _planRefreshing=true;
    final serial=_epoch;
    String? owner;
    try {
      owner=await _identity.currentLocalSocialOwner();
      if(owner==null || owner!=_owner || !mounted)return;
      final response=await _plans.list(limit:5);
      final public=response.items.isEmpty;
      final plans=public?await _plans.discover(limit:20):response.items;
      if(!mounted||serial!=_epoch||_owner!=owner||
          await _identity.currentLocalSocialOwner()!=owner)return;
      final items=plans.map((plan){
        final start=plan.startsAt.toLocal();
        return UpcomingPlanData(
          id:plan.id,title:plan.title,
          schedule:(public?'Public · ':'')+(plan.unscheduled?'No schedule · Open':
            (plan.isOngoing?'Ongoing · ':'')+MaterialLocalizations.of(context).formatMediumDate(start)+
            ' · '+MaterialLocalizations.of(context).formatTimeOfDay(
              TimeOfDay.fromDateTime(start))),
          location:plan.placeLabel,participants:plan.participants.map((p)=>ParticipantData(id:p.id,name:p.name,imagePath:'',lookupAvatar:true)).toList());
      }).toList(growable:false);
      setState((){_upcomingPlans=items.take(5).toList();_publicPlanIds=public?plans.map((p)=>p.id).toSet():{};_planUnavailable=false;_plansStatus=HomeSectionStatus.ready;});
    }catch(e){
      if(mounted&&serial==_epoch&&(_owner==owner||owner==null)){
        setState((){
          if(!orbitTemporaryReadFailure(e)){_upcomingPlans=const [];_publicPlanIds.clear();}
          _planUnavailable=true;_plansStatus=HomeSectionStatus.unavailable;
        });
      }
    }finally{
      _planRefreshing=false;
      if(mounted&&_planRefreshQueued){_planRefreshQueued=false;unawaited(_refreshPlans());}
    }
  }

  Future<void> _joinPublicCircle(HomeCircleSummaryData c) async {
    if(_joiningPublic)return;
    final owner=_owner;
    if(!await showOrbitCircleConfirmation(context:context,title:'Join public Circle?',description:'Join ${c.name}? Location and other sharing permissions remain separate.',confirmLabel:'Join'))return;
    if(!mounted||_joiningPublic||await _identity.currentLocalSocialOwner()!=owner)return;
    _joiningPublic=true;
    try{
      await _circles.joinPublic(c.id);
      if(mounted&&await _identity.currentLocalSocialOwner()==owner){
        await _openFavoriteRoute(OrbitLiveCircleDetailScreen(circleId:c.id),section:'circles');
      }
    }catch(_){if(mounted)_unavailable('Joining this Circle');}
    finally{_joiningPublic=false;}
  }

  Future<void> _seeCircles() async {
    if(_circleCards.isNotEmpty||_publicCircles.isEmpty){
      await _openFavoriteRoute(const OrbitLiveCirclesScreen(),section:'circles');return;
    }
    final chosen=await showOrbitCircleSheet<HomeCircleSummaryData>(context:context,title:'Discover Circles',
      builder:(sheet)=>Column(children:[for(final c in _publicCircles)
        HomeCircleSummaryTile(data:c,onTap:()=>Navigator.pop(sheet,c))]));
    if(mounted&&chosen!=null)await _joinPublicCircle(chosen);
  }

  Future<void> _seePlans() async {
    if(_publicPlanIds.isEmpty){await _openPlans();return;}
    final chosen=await showOrbitCircleSheet<UpcomingPlanData>(context:context,title:'Discover Plans',
      builder:(sheet)=>Column(children:[for(final p in _upcomingPlans)
        UpcomingPlanCard(data:p,onTap:()=>Navigator.pop(sheet,p))]));
    if(mounted&&chosen!=null)await _openPlan(chosen.id);
  }

  Future<void> _openPlan(String id) async {
    if(_publicPlanIds.contains(id)){
      if(_joiningPublic)return;
      final owner=_owner;
      if(!await showOrbitCircleConfirmation(context:context,title:'Join public Plan?',description:'Join this public Plan to participate and view its full details?',confirmLabel:'Join'))return;
      if(!mounted||_joiningPublic||await _identity.currentLocalSocialOwner()!=owner)return;
      _joiningPublic=true;
      try{await _plans.joinPublic(id);}
      catch(_){if(mounted)_unavailable('Joining this Plan');return;}
      finally{_joiningPublic=false;}
      if(!mounted||await _identity.currentLocalSocialOwner()!=owner)return;
    }
    await Navigator.of(context).pushNamed(AppRoutes.planDetail,arguments:id);
    if(mounted)unawaited(_refreshPlans());
  }

  Future<void> _openPlans() async {
    await Navigator.of(context).pushNamed(AppRoutes.plans);
    if(mounted)unawaited(_refreshPlans());
  }

  Future<void> _view(MomentData data) async {
    final moment=_byId[data.id];
    if(moment==null||!mounted)return;
    try{
      if(!await _moments.remainsAuthorized(moment)){
        if(mounted)unawaited(_revalidateVisibleAccess());
        return;
      }
    }catch(_){if(mounted)unawaited(_revalidateVisibleAccess());return;}
    if(!mounted)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder:(_)=>OrbitLiveMomentViewer(moment:moment,
        repository:_moments,author:_authors[data.id]??'Orbit member')));
    if(mounted)unawaited(_revalidateVisibleAccess());
  }

  Future<void> _refreshNotificationUnread() async {
    if(_refreshingUnread||!mounted)return;
    _refreshingUnread=true;
    try{
      final owner=await _identity.currentLocalSocialOwner();
      if(owner==null){
        if(mounted)setState(()=>_notificationUnread=null);
        return;
      }
      final count=await _notifications.unread();
      if(mounted&&await _identity.currentLocalSocialOwner()==owner){
        setState(()=>_notificationUnread=count);
      }
    }catch(_){
      if(mounted)setState(()=>_notificationUnread=null);
    }finally{_refreshingUnread=false;}
  }

  Future<void> _openNotifications() async {
    final owner=await _identity.currentLocalSocialOwner();
    if(owner==null||!mounted)return;
    // Generic provider taps never route directly to an untrusted target ID.
    await Navigator.of(context).pushNamed(AppRoutes.notificationInbox);
    if(mounted)unawaited(_refreshNotificationUnread());
  }

  void _openMoments(){
    if(widget.onTabSelected!=null){widget.onTabSelected!(2);return;}
    unawaited(_openFavoriteRoute(OrbitLiveMomentsScreen(onTabSelected:(index){
      if(index==0&&mounted)Navigator.of(context).maybePop();},onAddPressed:(){}),section:'moments'));
  }

  Future<void> _saveFavorite(String kind,String id,bool value) async {
    if(_savingFavorite||_favorites==null)return;
    final owner=_owner;
    setState(()=>_savingFavorite=true);
    try{
      await _favoriteRepo.save(kind,id,value);
      if(!mounted||_owner!=owner)return;
      setState((){
        final next=Set<String>.of(_favorites??const <String>{});
        if(value){next.add('$kind:$id');}else{next.remove('$kind:$id');}
        _favorites=next;
        _circleCards=_circleCards.map((c)=>HomeCircleSummaryData(id:c.id,name:c.name,
          memberCount:c.memberCount,role:c.role,colorValue:c.colorValue,
          isFavorite:next.contains('circle:${c.id}'))).toList(growable:false);
        _people=orbitFavoritesFirst(_people.map((p)=>p.copyWith(isFavorite:next.contains('person:${p.id}'))),(p)=>p.isFavorite);
        _circleCards=orbitFavoritesFirst(_circleCards,(c)=>c.isFavorite);
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Favorite could not be saved. Please retry.')));
    }finally{if(mounted)setState(()=>_savingFavorite=false);}
  }

  Future<void> _openFavoriteRoute(Widget screen,{required String section}) async {
    final owner=_owner;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>screen));
    if(mounted&&_owner==owner&&await _identity.currentLocalSocialOwner()==owner)await _reload(section:section);
  }

  Future<void> _createFirstPlan() async {
    if(_emptyActionOpen)return;
    final owner=_owner;
    _emptyActionOpen=true;
    try{
      final id=await Navigator.of(context).pushNamed<String>(AppRoutes.planCreate);
      if(id!=null&&mounted&&_owner==owner&&await _identity.currentLocalSocialOwner()==owner)await _refreshPlans();
    }finally{_emptyActionOpen=false;}
  }

  Future<void> _createFirstCircle() async {
    if(_emptyActionOpen)return;
    final owner=_owner;
    _emptyActionOpen=true;
    var created=false;
    try{
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>
        OrbitLiveCreateCircleScreen(repository:_circles,onCreated:(_){created=true;},
          onDetailClosed:(){
            // The create route is replaced by the Circle detail route. Recheck
            // after detail closes as well, in case the new Circle was removed.
            if(mounted&&_owner==owner)unawaited(_reload(section:'circles'));
          })));
      if(created&&mounted&&_owner==owner&&await _identity.currentLocalSocialOwner()==owner)await _reload(section:'circles');
    }finally{_emptyActionOpen=false;}
  }

  Future<void> _findFirstFriend() async {
    if(_emptyActionOpen)return;
    _emptyActionOpen=true;
    try{await _openFavoriteRoute(OrbitDiscoverFriendsScreen(repository:_social),section:'friends');}
    finally{_emptyActionOpen=false;}
  }

  void _createFirstMoment(){
    final owner=_owner;
    OrbitMomentCameraLauncher.openLive(context,onPublished:(){
      if(mounted&&_owner==owner)unawaited(_reload(section:'moments'));
    });
  }

  void _unavailable(String feature) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:Text(feature+' is not available yet. No data was shared.')));
  }

  @override
  Widget build(BuildContext context)=>HomeScreen(
    greetingName:_name,useLiveDate:true,
    notificationUnreadCount:_notificationUnread,
    dashboardNotice:_notice,
    onDashboardRetry:()=>unawaited(_reload()),
    plansStatus:_plansStatus,circlesStatus:_circlesStatus,friendsStatus:_friendsStatus,momentsStatus:_momentsStatus,
    onCreatePlan:()=>unawaited(_createFirstPlan()),onCreateCircle:()=>unawaited(_createFirstCircle()),
    onFindFriends:()=>unawaited(_findFirstFriend()),onCreateMoment:_createFirstMoment,
    showCircleSection:_showCircles,circleSummaries:_circleCards.isEmpty?_publicCircles:_circleCards,
    circleSectionTitle:_circleCards.isEmpty&&_publicCircles.isNotEmpty?'Discover Circles':'My Circles',
    planSectionTitle:_publicPlanIds.isNotEmpty?'Discover Plans':'Next Up',
    momentsSectionTitle:_recent.isNotEmpty&&_recent.every((m)=>_byId[m.id]?.audienceKind=='everyone')?'Public Moments':'Recent Moments',
     showPeopleSection:_showPeople,showMomentsSection:_showMoments,
    onCirclePressed:(c)=>c.role=='visitor'?unawaited(_joinPublicCircle(c)):unawaited(_openFavoriteRoute(OrbitLiveCircleDetailScreen(circleId:c.id),section:'circles')),
    onCircleFavorite:_circleCards.isEmpty||_favorites==null||_savingFavorite?null:(c)=>unawaited(_saveFavorite('circle',c.id,!c.isFavorite)),
    onSeeAllCirclesPressed:()=>unawaited(_seeCircles()),
    peopleSectionTitle:_people.isEmpty&&_suggestedById.isNotEmpty?'Suggested Friends':'Friends',planUnavailable:_planUnavailable,
    quickActions:const <QuickActionData>[
      QuickActionData(id:'ping',title:'Ping',icon:Icons.bolt_rounded,
        iconColor:Color(0xFF7C3AED),iconBackground:Color(0xFFF2EAFE)),
      QuickActionData(id:'sos',title:'SOS',icon:Icons.sos_rounded,
        iconColor:Color(0xFFF43F8E),iconBackground:Color(0xFFFFE1EE)),
      QuickActionData(id:'explore',title:'Explore',icon:Icons.explore_outlined,
        iconColor:Color(0xFF4978F2),iconBackground:Color(0xFFE7EDFF)),
      QuickActionData(id:'moment',title:'Moment',icon:Icons.photo_camera_outlined,
        iconColor:Color(0xFF16B88B),iconBackground:Color(0xFFE2F8F2)),
      QuickActionData(id:'checkin',title:'Check-In',icon:Icons.favorite_border_rounded,
        iconColor:Color(0xFFD40D7B),iconBackground:Color(0xFFFFE9F5)),
      QuickActionData(id:'messages',title:'Messages',icon:Icons.chat_bubble_outline_rounded,
        iconColor:Color(0xFF7C3AED),iconBackground:Color(0xFFF2EAFE)),
      // Additive scroll item: approved first six actions retain their order,
      // dimensions, icon treatment and layout.
      QuickActionData(id:'plans',title:'Plans',icon:Icons.event_note_outlined,
        iconColor:Color(0xFF7C3AED),iconBackground:Color(0xFFF2EAFE)),
    ],
    upcomingPlans:_upcomingPlans,
    promoBanner:_sponsored==null||_sponsored!.expired?null:PromoBannerData(
      id:_sponsored!.id,backgroundImagePath:'',logoImagePath:'',
      title:_sponsored!.title,subtitle:_sponsored!.subtitle,
      imageBytes:_sponsored!.imageBytes),
    promoMinimumVisibleMs:_sponsored?.minimumVisibleMs??0,
    onPromoVisible:(elapsed)=>unawaited(_sponsorVisible(elapsed)),
    onPromoOption:(option)=>unawaited(_sponsorOption(option)),
    favoritePeople:_people.isEmpty?_suggestedById.values.map((p)=>FavoritePersonData(id:p.id,name:p.name,status:'Suggested friend',imagePath:'',isOnline:null,isFavorite:false)).toList():_peopleWithPresence,recentMoments:_recent,
    onNotificationPressed:()=>unawaited(_openNotifications()),
    onChatPressed:()=>unawaited(OrbitMessagingNavigation.openList(context)),
    onQuickActionPressed:(action){
      if(action.id=='moment'){_openMoments();}
      else if(action.id=='plans'){unawaited(_openPlans());}
      else if(action.id=='sos'){
        Navigator.of(context).pushNamed(AppRoutes.sos);
      }
      else if(action.id=='messages'){
        unawaited(OrbitMessagingNavigation.openList(context));
      }
      else if(action.id=='checkin'){
        unawaited(OrbitCheckInNavigation.openComposer(context));
      }
      else if(action.id=='ping'){
        unawaited(OrbitPingNavigation.chooseFriend(context,
          social:_social,repository:_pings));
      }else {_unavailable(action.title);}
    },
    onPlanPressed:(plan)=>unawaited(_openPlan(plan.id)),
    onSeeAllPlansPressed:()=>unawaited(_seePlans()),
    onPromoPressed:()=>unawaited(_openSponsored()),
    onSeeAllFriendsPressed:()=>_openFavoriteRoute(_people.isEmpty?const OrbitDiscoverFriendsScreen():const OrbitLiveFriendsScreen(),section:'friends'),
    onSeeAllMomentsPressed:_openMoments,
    onFavoritePersonPressed:(person){
      final live=_peopleById[person.id]??_suggestedById[person.id];
      if(live!=null)unawaited(_openFavoriteRoute(OrbitPersonScreen(person:live),section:'friends'));
    },
    enableFriendFavoriteControls:_people.isNotEmpty&&_favorites!=null&&!_savingFavorite,
    onFavoriteToggle:(p)=>unawaited(_saveFavorite('person',p.id,!p.isFavorite)),
    onMomentPressed:(m)=>unawaited(_view(m)),
    onTabSelected:widget.onTabSelected??(_){},onAddPressed:(){},
     managedTabs:widget.onTabSelected!=null,onRefresh:_reload,
    enableDemoCircleNavigation:false,
  );
}
