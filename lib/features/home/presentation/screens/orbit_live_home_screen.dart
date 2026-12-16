import 'dart:async';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../auth/data/orbit_identity_client.dart';
import '../../../advertising/data/orbit_advertising_repository.dart';
import '../../../circles/data/orbit_circle_repository.dart';
import '../../../circles/presentation/screens/orbit_live_circles_screen.dart';
import '../../../circles/presentation/screens/orbit_live_circle_detail_screen.dart';
import '../../../friends/data/orbit_social_repository.dart';
import '../../../friends/presentation/screens/orbit_live_friends_screen.dart';
import '../../../friends/presentation/screens/orbit_person_screen.dart';
import '../../../moments/data/orbit_moment_repository.dart';
import '../../../ping/data/orbit_ping_repository.dart';
import '../../../ping/data/orbit_ping_notification_preferences.dart';
import '../../../ping/presentation/navigation/orbit_ping_navigation.dart';
import '../../../check_in/presentation/navigation/orbit_check_in_navigation.dart';
import '../../../check_in/data/orbit_check_in_repository.dart';
import '../../../messaging/presentation/orbit_messaging_navigation.dart';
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

/// M8 uses the approved Home presentation. No duplicate app shell, demo
/// people, fabricated location/presence, or unauthorized stored thumbnails.
class OrbitLiveHomeScreen extends StatefulWidget {
  const OrbitLiveHomeScreen({super.key,this.dashboard,this.circles,
    this.social,this.identity,this.moments,this.advertising});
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
  late final OrbitSocialRepository _social=widget.social??OrbitSocialRepository();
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

  List<MomentData> _recent=const [];
  List<UpcomingPlanData> _upcomingPlans=const [];
  bool _planUnavailable=true;
  List<FavoritePersonData> _people=const [];
  List<FavoritePersonData> _projectedPeople=const [];
  List<HomeCircleSummaryData> _circleCards=const [];
  final Map<String,OrbitPerson> _peopleById={};
  final Map<String,OrbitLiveMoment> _byId={};
  final Map<String,String> _authors={};
  final Set<String> _presenceCircles=<String>{};
  String _name='',_owner='';
  String? _notice;
  bool _showCircles=false,_loading=false;
  Timer? _revalidation;
  bool _checkingVisibleAccess=false;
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

  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (OrbitPresenceRollout.enabled) {
      OrbitPresenceRuntime.instance.addListener(_presenceChanged);
    }
    _pushEvents=OrbitMomentPushRuntime.instance.updates.listen((_){
      if(mounted)unawaited(_revalidateVisibleAccess());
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
      if(mounted && !_loading &&
          WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed &&
          ModalRoute.of(context)?.isCurrent==true) {
        // Never reload Home or download thumbnails on a timer.
        unawaited(_revalidateVisibleAccess());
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

  bool _samePeople(List<FavoritePersonData> a,List<FavoritePersonData> b) {
    if(a.length!=b.length)return false;
    for(var i=0;i<a.length;i++){
      final x=a[i],y=b[i];
      if(x.id!=y.id||x.name!=y.name||x.status!=y.status||
          x.imagePath!=y.imagePath||x.isFavorite!=y.isFavorite||
          x.isOnline!=y.isOnline)return false;
    }
    return true;
  }

  List<FavoritePersonData> get _peopleWithPresence {
    if (!OrbitPresenceRollout.enabled) return _people;
    final projected=_people.map((person) {
      final state=OrbitPresenceRuntime.instance
          .memberInCircles(_presenceCircles,person.id);
      return FavoritePersonData(id:person.id,name:person.name,
        imagePath:person.imagePath,isFavorite:person.isFavorite,
        status:state?.labelAt(DateTime.now()) ?? person.status,
        isOnline:state?.state=='active_now' ? true : null);
    }).toList(growable:false);
    if(!_samePeople(_projectedPeople,projected))_projectedPeople=projected;
    return _projectedPeople;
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
    }
    _recent=const [];
    _upcomingPlans=const [];
    _planUnavailable=true;
    _people=const [];
    _projectedPeople=const [];
    _circleCards=const [];
    _showCircles=false;
    _peopleById.clear();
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
      if(mounted)setState(_clearProtected);
    } else if(state==AppLifecycleState.resumed && mounted){
      if(OrbitM7Rollout.enabled) {
        unawaited(OrbitMomentPushRuntime.instance.configure());
      }
      unawaited(OrbitNotificationPushRuntime.instance.configure());
      unawaited(_refreshNotificationUnread());
      unawaited(_reload());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if(mounted)unawaited(_refreshPings());
        if(mounted)unawaited(_refreshSos());
        if(mounted)unawaited(_checkins.flushPending().catchError((Object _){}));
      });
    }
  }

  @override
  void dispose(){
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

  bool _denied(Object e)=>e is OrbitIdentityException &&
    (e.statusCode==401 || e.statusCode==403 || e.statusCode==409);

  // Background access checks may remove invalid cards, but never insert new
  // cards, rebuild an unchanged list or fetch/decrypt media. New content is
  // loaded by the user's pull-to-refresh (or an initial/session-resume load).
  Future<void> _revalidateVisibleAccess() async {
    if(!mounted||_loading||_checkingVisibleAccess||
        WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed)return;
    _checkingVisibleAccess=true;
    final serial=_epoch, owner=_owner;
    bool current()=>mounted&&!_loading&&serial==_epoch&&owner==_owner;
    try{
      final localOwner=await _identity.currentLocalSocialOwner();
      if(!current())return;
      if(localOwner==null||localOwner!=owner){
        setState((){
          _clearProtected(); _owner=''; _name='';
        });
        _dropHomePresence();
        return;
      }
      if(_people.isEmpty&&_recent.isEmpty&&_circleCards.isEmpty)return;

      OrbitDashboardSnapshot? snapshot;
      if(OrbitM8Rollout.enabled){
        try{snapshot=await _dashboard.summary();}
        on OrbitIdentityException catch(e){
          if(e.statusCode!=404)rethrow;
        }
      }
      if(!current())return;

      final validPeople=<String>{};
      final validCircles=<String>{};
      final validMoments=<String>{};
      if(_people.isNotEmpty){
        try{
          final page=await _social.friends();
          final allowed=snapshot?.people.items.map((p)=>p.id).toSet();
          validPeople.addAll(page.items.where((p)=>
            allowed==null||allowed.contains(p.id)).map((p)=>p.id));
        }catch(e){if(_denied(e))rethrow;}
      }
      if(!current())return;
      if(_circleCards.isNotEmpty){
        try{
          if(snapshot!=null){
            validCircles.addAll(snapshot.circles.items.map((c)=>c.id));
          }else{
            final page=await _circles.list();
            validCircles.addAll(page.items.map((c)=>c.id));
          }
        }catch(e){if(_denied(e))rethrow;}
      }
      if(!current())return;
      if(OrbitM7Rollout.enabled&&(snapshot==null||snapshot.can('moments'))){
        final allowed=snapshot==null?null:
          {for(final m in snapshot.moments.items)m.id:m.revision};
        for(final item in _recent){
          if(!current())return;
          final moment=_byId[item.id];
          if(moment==null||(allowed!=null&&
              allowed[moment.id]!=moment.audienceRevision))continue;
          if(await _moments.remainsAuthorized(moment))validMoments.add(item.id);
        }
      }
      if(!current())return;
      final nextPeople=_people.where((p)=>validPeople.contains(p.id)).toList();
      final nextCircles=_circleCards.where((c)=>validCircles.contains(c.id)).toList();
      final nextMoments=_recent.where((m)=>validMoments.contains(m.id)).toList();
      final circlesChanged=nextCircles.length!=_circleCards.length;
      if(nextPeople.length!=_people.length||circlesChanged||
          nextMoments.length!=_recent.length){
        setState((){
          for(final item in _recent){
            if(!validMoments.contains(item.id)){
              final bytes=item.encryptedImageBytes;
              if(bytes!=null)unawaited(MemoryImage(bytes).evict());
            }
          }
          _people=nextPeople;
          _peopleById.removeWhere((id,_)=>!validPeople.contains(id));
          _circleCards=nextCircles;
          _recent=nextMoments;
          _byId.removeWhere((id,_)=>!validMoments.contains(id));
          _authors.removeWhere((id,_)=>!validMoments.contains(id));
        });
        if(circlesChanged)_syncPresenceCircles();
      }
    }catch(e){
      // Keep the existing fail-closed policy for private content.
      if(current()){
        setState((){
          _clearProtected();
          if(_denied(e)){_owner='';_name='';}
          _notice='Unable to verify Home. Pull to refresh.';
        });
        _dropHomePresence();
        if(_denied(e)){
          try{await _identity.clearDashboardSafeShell();}catch(_){}
        }
      }
    }finally{_checkingVisibleAccess=false;}
  }

  Future<void> _reload() async {
    if(_loading)return;
    _loading=true;
    final serial=++_epoch;
    try {
      final owner=await _identity.currentLocalSocialOwner();
      if(!mounted || serial!=_epoch)return;
      if(owner==null || owner.isEmpty){
        setState((){
          _clearProtected();
          _name='';
          _owner='';
          _notice='Sign in to refresh Home.';
        });
        return;
      }
      if(_owner!=owner){
        _dropHomePresence();
        // Account switch must purge all private in-memory cards before fetch.
        setState((){
          _clearProtected();
          _name='';
          _owner=owner;
        });
        final safe=await _identity.readDashboardSafeName();
        if(mounted && serial==_epoch && _owner==owner && safe!=null){
          setState(()=>_name=safe);
        }
      }
      OrbitDashboardSnapshot? snapshot;
      var partialUnavailable=false;
      if(OrbitM8Rollout.enabled) {
        try {
          snapshot=await _dashboard.summary();
        } on OrbitIdentityException catch(e) {
          if(_denied(e))rethrow;
          // 404 means M8 not rolled out; use each live M4/M5/M7 source,
          // not an old aggregate or untrusted local snapshot.
          if(e.statusCode!=404)partialUnavailable=true;
        }
      }
      if(!mounted||serial!=_epoch||_owner!=owner)return;
      String name='';
      try {
        if(snapshot!=null){
          name=snapshot.name;
        }else{
          final person=await _identity.currentUser();
          final v=person['data'];
          if(v is Map && v['display_name'] is String)name=v['display_name'] as String;
        }
        if(name.isNotEmpty && mounted && serial==_epoch && _owner==owner){
          setState(()=>_name=name);
          try{await _identity.storeDashboardSafeShell(owner,name);}catch(_){}
        }
      }catch(e){if(_denied(e))rethrow;}
      if(!mounted||serial!=_epoch||_owner!=owner)return;

      // An M8 summary is already viewer-filtered. On legacy rollout,
      // each M4/M5 API must still validate authorization directly.
      try{
        List<HomeCircleSummaryData> list=const [];
        bool show=false;
        if(snapshot!=null){
          final source=snapshot.circles;
          if(source.state==DashboardState.ready||source.state==DashboardState.empty){
            show=true;
            list=source.items.map((c)=>HomeCircleSummaryData(
              id:c.id,name:c.name,role:c.role,memberCount:c.memberCount,
              colorValue:c.colorValue)).toList(growable:false);
          }
        }else{
          final page=await _circles.list();
          show=true;
          list=page.items.take(8).map((c)=>HomeCircleSummaryData(
            id:c.id,name:c.name,role:c.role,memberCount:c.memberCount,
            colorValue:c.colorValue)).toList(growable:false);
        }
        if(mounted&&serial==_epoch&&_owner==owner) {
          setState(() {_showCircles=show; _circleCards=list;});
          _syncPresenceCircles();
        }
      }catch(e){
        if(_denied(e))rethrow;
        if(e is! OrbitIdentityException || e.statusCode!=404)partialUnavailable=true;
        if(mounted&&serial==_epoch) {
          setState(() {_circleCards=const []; _showCircles=false;});
          _syncPresenceCircles();
        }
      }

      try {
        final page=await _social.friends();
        final allowed=snapshot==null ? null :
          snapshot.people.items.map((p)=>p.id).toSet();
        final items=page.items.where((p)=>allowed==null||allowed.contains(p.id))
          .take(12).toList(growable:false);
        if(mounted&&serial==_epoch&&_owner==owner){
          final next=items.map((p)=>FavoritePersonData(id:p.id,name:p.name,
            status:'Friend',imagePath:'',isOnline:null)).toList(growable:false);
          _peopleById
            ..clear()
            ..addEntries(items.map((p)=>MapEntry(p.id,p)));
          if(!_samePeople(_people,next))setState(()=>_people=next);
        }
      }catch(e){
        if(_denied(e))rethrow;
        partialUnavailable=true;
        if(mounted&&serial==_epoch)setState((){
          _people=const [];
          _peopleById.clear();
        });
      }

      final visible=<MomentData>[];
      final authorized=<String,OrbitLiveMoment>{};
      final authors=<String,String>{};
      try {
        final canRead=OrbitM7Rollout.enabled &&
          (snapshot==null || snapshot.can('moments'));
        if(canRead) {
          final allowed=snapshot==null ? null :
            {for(final m in snapshot.moments.items)m.id:m.revision};
          final rail=await _moments.feed(rail:true);
          for(final moment in rail) {
            if(visible.length>=3)break;
            if(allowed!=null && allowed[moment.id]!=moment.audienceRevision)continue;
            try {
              if(!await _moments.remainsAuthorized(moment))continue;
              // M7 photo() chooses image thumbnail, video poster or voice waveform.
              final thumbnail=await _moments.photo(moment);
              if(!await _moments.remainsAuthorized(moment)) {
                unawaited(MemoryImage(thumbnail).evict());
                continue;
              }
              final author=await _moments.name(moment.creatorId);
              final elapsed=DateTime.now().difference(moment.publishedAt);
              final time=elapsed.inMinutes<1 ? 'Just now' :
                elapsed.inHours<1 ? elapsed.inMinutes.toString()+'m ago' :
                elapsed.inHours.toString()+'h ago';
              visible.add(MomentData(id:moment.id,name:author,timeLabel:time,
                imagePath:'',encryptedImageBytes:thumbnail,
                mediaKind:moment.mediaKind));
              authorized[moment.id]=moment;
              authors[moment.id]=author;
            }catch(_){
              // A revoked/deleted Moment is absent, never replaced by a demo tile.
            }
          }
        }
      }catch(e){
        if(_denied(e))rethrow;
        partialUnavailable=true;
      }
      if(!mounted||serial!=_epoch||_owner!=owner){
        for(final data in visible){
          final bytes=data.encryptedImageBytes;
          if(bytes!=null)unawaited(MemoryImage(bytes).evict());
        }
        return;
      }
      // All candidates have completed the existing authorization and
      // media retrieval checks. Preserve identical image providers so a
      // successful background refresh does not restart their decode.
      final previous={for(final item in _recent)item.id:item};
      final stable=visible.map((item){
        final old=previous[item.id];
        final oldMoment=_byId[item.id],newMoment=authorized[item.id];
        if(old==null||oldMoment==null||newMoment==null||
            oldMoment.contextId!=newMoment.contextId||
            oldMoment.mediaId!=newMoment.mediaId||
            oldMoment.audienceRevision!=newMoment.audienceRevision||
            oldMoment.publishVersion!=newMoment.publishVersion||
            !listEquals(old.encryptedImageBytes,item.encryptedImageBytes)){
          return item;
        }
        if(old.name==item.name&&old.timeLabel==item.timeLabel&&
            old.mediaKind==item.mediaKind)return old;
        return MomentData(id:item.id,name:item.name,timeLabel:item.timeLabel,
          imagePath:item.imagePath,mediaKind:item.mediaKind,
          encryptedImageBytes:old.encryptedImageBytes,
          senderAvatarPath:item.senderAvatarPath,isSenderOnline:item.isSenderOnline);
      }).toList(growable:false);
      for(final item in _recent){
        final bytes=item.encryptedImageBytes;
        if(bytes!=null&&!stable.any((next)=>
            identical(next.encryptedImageBytes,bytes))){
          unawaited(MemoryImage(bytes).evict());
        }
      }
      _byId..clear()..addAll(authorized);
      _authors..clear()..addAll(authors);
      final notice=partialUnavailable
          ? 'Some Home sections could not be verified. Retry.' : null;
      if(!listEquals(_recent,stable)||_notice!=notice){
        setState((){
          _recent=stable;
          _notice=notice;
        });
      }
    }catch(e){
      if(mounted && serial==_epoch) {
        setState((){
          _clearProtected();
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
      if(mounted && _owner.isNotEmpty){
        unawaited(_refreshPlans());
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

  Future<void> _refreshPlans() async {
    final serial=_epoch;
    final owner=await _identity.currentLocalSocialOwner();
    if(owner==null || owner!=_owner || !mounted)return;
    try {
      final response=await _plans.list(limit:5);
      if(!mounted||serial!=_epoch||_owner!=owner||
          await _identity.currentLocalSocialOwner()!=owner)return;
      final items=response.items.map((plan){
        final start=plan.startsAt.toLocal();
        return UpcomingPlanData(
          id:plan.id,title:plan.title,
          schedule:MaterialLocalizations.of(context).formatMediumDate(start)+
            ' · '+MaterialLocalizations.of(context).formatTimeOfDay(
              TimeOfDay.fromDateTime(start)),
          location:plan.placeLabel,participants:const <ParticipantData>[]);
      }).toList(growable:false);
      setState((){_upcomingPlans=items;_planUnavailable=false;});
    }catch(_){
      if(mounted&&serial==_epoch&&_owner==owner){
        setState((){_upcomingPlans=const [];_planUnavailable=true;});
      }
    }
  }

  Future<void> _openPlan(String id) async {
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
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder:(_)=>OrbitLiveMomentsScreen(onTabSelected:(_){},onAddPressed:(){})));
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
    onRefresh:_reload,
    showCircleSection:_showCircles,circleSummaries:_circleCards,
    onCirclePressed:(c) => Navigator.of(context).push<void>(MaterialPageRoute(
      builder:(_)=>OrbitLiveCircleDetailScreen(circleId:c.id))),
    onSeeAllCirclesPressed:()=>Navigator.of(context).push<void>(
      MaterialPageRoute(builder:(_)=>const OrbitLiveCirclesScreen())),
    peopleSectionTitle:'Friends',planUnavailable:_planUnavailable,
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
    favoritePeople:_peopleWithPresence,recentMoments:_recent,
    onNotificationPressed:()=>unawaited(_openNotifications()),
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
    onSeeAllPlansPressed:()=>unawaited(_openPlans()),
    onPromoPressed:()=>unawaited(_openSponsored()),
    onSeeAllFriendsPressed:()=>Navigator.of(context).push<void>(
      MaterialPageRoute(builder:(_)=>const OrbitLiveFriendsScreen())),
    onSeeAllMomentsPressed:_openMoments,
    onFavoritePersonPressed:(person){
      final live=_peopleById[person.id];
      if(live!=null)Navigator.of(context).push<void>(
        MaterialPageRoute(builder:(_)=>OrbitPersonScreen(person:live)));
    },
    onFavoriteToggle:(_){},
    onMomentPressed:(m)=>unawaited(_view(m)),
    onTabSelected:(_){},onAddPressed:(){},
    enableDemoCircleNavigation:false,
  );
}
