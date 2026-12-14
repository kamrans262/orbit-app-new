import '../../../../core/orbit_read_failure.dart';
import '../../../profile/presentation/widgets/orbit_authorized_avatar_image.dart';
import '../../../realtime/data/orbit_realtime_contract.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import '../../../../core/formatting/orbit_display_labels.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../data/orbit_circle_repository.dart';
import '../widgets/orbit_circle_sheet.dart';
import '../../../../core/widgets/app_action_row.dart';
import '../../data/orbit_circle_change_source.dart';
import '../../data/orbit_m5_firebase_change_source.dart';
import '../../domain/models/friend_details_models.dart';
import 'friend_details_screen.dart';
import 'orbit_live_circle_settings_screen.dart';
import 'orbit_live_invite_member_screen.dart';
import '../../../presence/data/orbit_presence_rollout.dart';
import '../../../ping/presentation/navigation/orbit_ping_navigation.dart';
import '../../../ping/data/orbit_ping_repository.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../messaging/presentation/orbit_messaging_navigation.dart';
import '../../../messaging/data/orbit_messaging_api.dart';
import '../../../friends/data/orbit_favorites_repository.dart';
import '../widgets/orbit_circle_confirmation.dart';
import '../../../presence/presentation/orbit_presence_runtime.dart';
import '../../../presence/presentation/orbit_circle_presence_settings_screen.dart';

class OrbitLiveCircleDetailScreen extends StatefulWidget {
  const OrbitLiveCircleDetailScreen({required this.circleId,super.key,this.repository,this.changeSource});
  final String circleId;
  final OrbitCircleRepository? repository;
  final OrbitCircleChangeSource? changeSource;
  @override
  State<OrbitLiveCircleDetailScreen> createState() => _OrbitLiveCircleDetailScreenState();
}

class _OrbitLiveCircleDetailScreenState extends State<OrbitLiveCircleDetailScreen>
    with WidgetsBindingObserver {
  late final OrbitCircleRepository _repo=widget.repository ?? OrbitCircleRepository();
  final OrbitPingRepository _pings=OrbitPingRepository();
  final OrbitMessagingApi _messaging=OrbitMessagingApi();
  final _favoriteRepo=OrbitFavoritesRepository();
  Set<String>? _favorites;
  String? _owner;
  bool _savingFavorite=false;
  OrbitCircle? _circle;
  List<OrbitCircleMember> _members = const [];
  bool _loading = true;
  String? _error;
  int _epoch = 0;
  Timer? _authorizationRefresh;
  StreamSubscription<OrbitCircleInvalidation>? _invalidationSubscription;
  bool _revalidating = false;

  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState() {
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'circles','social'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:()=>_refresh(silent:true),fallback:false)..start();

    WidgetsBinding.instance.addObserver(this);
    if (OrbitPresenceRollout.enabled) {
      OrbitPresenceRuntime.instance.addListener(_presenceChanged);
    }
    if (widget.changeSource == null) {
      OrbitM5FirebaseChangeSource.instance.setBootstrap(_repo.realtimeBootstrap);
    }
    _invalidationSubscription=(widget.changeSource ??
        OrbitM5FirebaseChangeSource.instance).invalidations.listen((event) {
      if(event.circleId==widget.circleId && mounted &&
          !_loading && !_revalidating) _refresh(silent:true);
    });
    _authorizationRefresh=Timer.periodic(const Duration(seconds:25),(_){
      if(!mounted || _loading || _revalidating ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) return;
      if(OrbitRealtimeRollout.selected){_m25Refresh?.poll();}else{
      _refresh(silent:true);
      }
    });
    if (widget.changeSource == null) {
      unawaited(OrbitM5FirebaseChangeSource.instance.watchCircles(
        [widget.circleId],
      ));
    }
    _refresh();
  }

  @override
  void dispose() {
    _m25Refresh?.dispose();

    _epoch++;
    _authorizationRefresh?.cancel();
    _invalidationSubscription?.cancel();
    if (OrbitPresenceRollout.enabled) {
      OrbitPresenceRuntime.instance.removeListener(_presenceChanged);
      OrbitPresenceRuntime.instance.unwatch(widget.circleId);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _presenceChanged() {
    if (mounted && !_loading) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state == AppLifecycleState.resumed) _refresh(silent:true);
  }

  Future<void> _refresh({bool silent = false}) async {
    if(silent && _revalidating)return;
    if(silent) _revalidating=true;
    final epoch=++_epoch;
    if(!silent && mounted) setState(() {_loading=_circle==null;_error=null;});
    try {
      final circle=await _repo.detail(widget.circleId);
      final members=<OrbitCircleMember>[];
      for (var p=1;p<=20;p++) {
        final result=await _repo.members(widget.circleId,page:p);
        members.addAll(result.items);
        if(!result.hasMore) break;
      }
      Set<String>? favorites;
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      try{favorites=await _favoriteRepo.load();}catch(_){}
      if(!mounted || epoch!=_epoch) return;
      setState(() {_circle=circle; _members=members; _loading=false;_favorites=favorites??_favorites;_owner=owner;_error=null;});
      if (OrbitPresenceRollout.enabled && OrbitPresenceRuntime.instance.started) {
        unawaited(OrbitPresenceRuntime.instance.watch(widget.circleId));
      }
    } catch (error) {
      if(!mounted || epoch!=_epoch) return;
      if(orbitTemporaryReadFailure(error)&&_circle!=null){setState(()=>_loading=false);return;}
      setState(() {
        _circle=null;_members=const [];
        if (OrbitPresenceRollout.enabled) {
          OrbitPresenceRuntime.instance.unwatch(widget.circleId);
        }
        _error='Circle unavailable. Reconnect and retry.';
        _loading=false;
      });
    } finally {
      if(silent) _revalidating=false;
    }
  }

  String? _temporaryNotice() {
    final circle=_circle;
    if(circle==null || circle.expiresAt==null)return null;
    if(circle.lifecycleState=='read_only') {
      return 'This temporary Circle has expired. '
        'It stays read-only for 72 hours, then moves to archive without deleting data.';
    }
    final remaining=circle.expiresAt!.difference(DateTime.now());
    if(remaining.isNegative)return 'Temporary Circle expiry is being verified.';
    if(remaining<=const Duration(hours:24)) {
      return 'This Circle expires within 24 hours. '
        'It becomes read-only at its expiry time.';
    }
    return null;
  }

  Future<void> _memberPreview(OrbitCircleMember member) async {
    if (_circle == null) return;
    final me=await OrbitIdentityClient.instance.currentLocalSocialOwner();
    if(!mounted)return;
    bool consent=false;
    bool messageConsent=false,needsMessageGlobal=false;
    if(member.id==me){
      try{consent=await _pings.circleConsent(widget.circleId);}catch(_){}
      try{
        final status=await _messaging.consent(widget.circleId);
        messageConsent=status['enabled']==true;
        needsMessageGlobal=!const ['My Circle','Everyone'].contains(status['global_eligibility']);
      }catch(_){}
    }
    if(!mounted)return;
    await showOrbitCircleSheet<void>(
      context: context,
      title: 'Circle member',
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(children: [
              ClipOval(child:SizedBox.square(dimension:60,child:OrbitAuthorizedAvatarImage(mediaId:member.avatarMediaId,
                fallback:const CircleAvatar(radius:30,backgroundColor:Color(0xFFF2EAFE),
                  child:Icon(Icons.person_outline_rounded,size:30,color:AppColors.primaryEnd))))),
              const SizedBox(height: 12),
              Text(member.name, textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamily,
                  fontSize: 18, fontWeight: FontWeight.w600,
                  color: Color(0xFF0F1724),
                )),
              if (member.username.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('@${member.username}', textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: AppTypography.fontFamily,
                    fontSize: 13, color: Color(0xFF64748B),
                  )),
              ],
            ]),
          ),
          const SizedBox(height: 10),
          if(member.id!=me)
            OrbitCircleSheetAction(
              title: 'Ping '+member.name,
              icon: Icons.notifications_active_outlined,
              onTap: () {
                Navigator.of(sheet).pop();
                OrbitPingNavigation.openPerson(context,
                  recipientId: member.id, recipientName: member.name,
                  contextType: 'circle', circleId: widget.circleId);
              },
            )
          else
            OrbitCircleSheetAction(
              title: consent ? 'Disable Circle Pings' : 'Allow Circle Pings',
              icon: Icons.notifications_active_outlined,
              onTap: () async {
                Navigator.of(sheet).pop();
                if(!mounted)return;
                final approved=await showOrbitCircleConfirmation(
                  context:context,
                  title:consent?'Disable Circle Pings?':'Allow Pings in this Circle?',
                  description:consent
                    ? 'Stop allowing members of this Circle to Ping you.'
                    : 'Allow members of this Circle to Ping you. '
                      'Your Privacy Settings must also allow My Circle Pings. '
                      'You can revoke this permission at any time.',
                  confirmLabel:consent?'Disable':'Allow Pings',
                  cancelLabel:'Cancel',
                );
                if(!approved||!mounted)return;
                try {
                  await _pings.setCircleConsent(widget.circleId,!consent);
                  if(mounted)ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content:Text(consent
                      ? 'Circle Ping permission disabled.'
                      : 'Circle Ping permission enabled.')));
                }catch(error){
                  if(mounted)ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content:Text(error is OrbitIdentityException
                      ? error.message
                      : 'Could not change Ping permission. Please retry.')));
                }
              },
            ),
          if(member.id==me) ...<Widget>[
            const SizedBox(height:10),
            OrbitCircleSheetAction(
              title:messageConsent
                ?'Revoke Circle Messaging Permission'
                :'Allow Circle Messaging',
              icon:Icons.chat_bubble_outline_rounded,
              destructive:messageConsent,
              onTap:() async {
                Navigator.of(sheet).pop();
                if(!mounted)return;
                final approved=await showOrbitCircleConfirmation(
                  context:context,
                  title:messageConsent
                    ?'Revoke Circle Messaging?'
                    :'Allow Circle Messaging?',
                  description:messageConsent
                    ?'Stop sending and receiving new Circle messages. '
                      'Members will no longer access messages through your consent.'
                    :'Allow this Circle to exchange encrypted messages with you. '
                      '${needsMessageGlobal?'This also changes global messaging privacy to My Circle. ':''}'
                      'Your global message privacy, membership and other members’ '
                      'individual permission must also allow it.',
                  confirmLabel:messageConsent?'Revoke Permission':'Allow Messaging',
                  cancelLabel:'Cancel',destructive:messageConsent,
                );
                if(!approved||!mounted)return;
                try{
                  if(messageConsent){await _messaging.setConsent(widget.circleId,false);}
                  else{await _messaging.enableReviewedCircleConsent(widget.circleId,allowGlobalChange:needsMessageGlobal);}
                  if(mounted){
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content:Text(messageConsent
                        ?'Circle messaging permission revoked.'
                        :'Circle messaging permission granted.')));
                    await _refresh(silent:true);
                  }
                }catch(_){
                  if(mounted)ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content:Text('Could not change messaging. Check privacy settings.')));
                }
              },
            ),
          ],
          const SizedBox(height: 10),
          AppActionRow(
            leadingIcon: Icons.shield_outlined,
            iconBackgroundColor: const Color(0xFFF2EAFE),
            leadingIconColor: AppColors.primaryEnd,
            title: 'Role: ${OrbitDisplayLabels.status(member.role)}',
          ),
          const SizedBox(height: 10),
          AppActionRow(
            leadingIcon: Icons.lock_outline_rounded,
            iconBackgroundColor: Color(0xFFF2EAFE),
            leadingIconColor: AppColors.primaryEnd,
            title: OrbitPresenceRollout.enabled
              ? (OrbitPresenceRuntime.instance
                  .member(widget.circleId,member.id)?.labelAt(DateTime.now())
                   ?? 'Presence not shared • location private')
              : 'Live presence and location are private',
          ),
        ],
      ),
    );
  }

  Future<void> _openPresenceSettings() async {
    final circle=_circle;
    if (circle==null || !OrbitPresenceRollout.enabled) return;
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder:(_)=>OrbitCirclePresenceSettingsScreen(
        circleId:circle.id,circleName:circle.name)));
    if (mounted) await _refresh(silent:true);
  }

  Future<void> _openInvite() async {
    final circle=_circle;
    if(circle==null || !circle.can('invite')) return;
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder: (_) => OrbitLiveInviteMemberScreen(
        circleId:circle.id,repository:_repo)));
    if(mounted) await _refresh();
  }

  Future<void> _openSettings() async {
    final circle=_circle;
    if(circle==null) return;
    final outcome=await Navigator.of(context).push<String>(
      AppFadeSlidePageRoute<String>(
        builder: (_) => OrbitLiveCircleSettingsScreen(
          circle:circle,repository:_repo)));
    if(!mounted)return;
    if(outcome=='unavailable') {
      Navigator.of(context).maybePop();
      return;
    }
    await _refresh();
  }

  Future<void> _saveFavorite(String kind,String id,bool value) async {
    if(_savingFavorite||_favorites==null)return;
    setState(()=>_savingFavorite=true);
    try{
      await _favoriteRepo.save(kind,id,value);
      if(mounted)setState(()=>_favorites=orbitUpdatedFavorites(_favorites,kind,id,value));
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Favorite could not be saved. Please retry.')));}
    finally{if(mounted)setState(()=>_savingFavorite=false);}
  }

  @override
  Widget build(BuildContext context) => FriendDetailsScreen(
      circleName: _circle?.name ?? 'Circle',
      members: orbitFavoritesFirst(_members,(p)=>_favorites?.contains('person:${p.id}')==true).map((p) => FriendMemberData(
        id:p.id,name:p.name,
        status: [
          p.username.isEmpty ? p.role : '@${p.username} • ${p.role}',
          if (OrbitPresenceRollout.enabled)
            OrbitPresenceRuntime.instance.member(widget.circleId,p.id)
                ?.labelAt(DateTime.now()),
        ].whereType<String>().join(' • '),
        imagePath:null,avatarMediaId:p.avatarMediaId,
        isFavorite:_favorites?.contains('person:${p.id}')==true,
        onFavoriteTap:p.id==_owner||_favorites==null||_savingFavorite?null:(m)=>unawaited(_saveFavorite('person',m.id,m.isFavorite)),
        onTap:()=>_memberPreview(p),
      )).toList(growable:false),
      groups:(_circle!=null && _error==null &&
          _circle!.lifecycleState=='active')
        ?<CircleGroupData>[
          CircleGroupData(id:_circle!.id,name:'Circle Chat',
            memberCount:_members.length,memberAvatars:const [],
             memberAvatarMediaIds:_members.take(3).map((p)=>p.avatarMediaId).toList(),
             memberAvatarNames:_members.take(3).map((p)=>p.name).toList(),
            isFavorite:_favorites?.contains('group:${_circle!.id}')==true,
            onFavoriteTap:_favorites==null||_savingFavorite?null:(g)=>unawaited(_saveFavorite('group',g.id,g.isFavorite)),
            onTap:()=>OrbitMessagingNavigation.openCircle(context,
              circleId:_circle!.id,circleName:_circle!.name)),
        ]:const <CircleGroupData>[],
      onBack: () => Navigator.of(context).maybePop(),
      onAddMember: _openInvite,
      onSettingsPressed: _circle == null ? null : _openSettings,
      onPresencePressed: _circle == null || !OrbitPresenceRollout.enabled
          ? null : _openPresenceSettings,
      liveInviteMode: true,
      liveGroupNavigation:true,
      headerTitle:'Friend Details',
      lifecycleNotice:_temporaryNotice(),
      // Reuse the original two-tab Circle / Group design. M5 does not
      // provide a groups endpoint: leave the Group tab empty rather than
      // inventing groups or routing to demo group chat.
      showGroupSegment:true,
      // The social API has no persistent Circle favorites endpoint; render
      // the original hearts read-only rather than fabricating saved state.
      showFavoriteActions:true,
      favoriteChangesEnabled:_favorites!=null&&!_savingFavorite,
      showAddMemberButton: _circle?.can('invite') == true,
      viewState:_loading ? FriendDetailsViewState.loading
        : _error!=null ? FriendDetailsViewState.error
        : FriendDetailsViewState.loaded,
      errorMessage:_error ?? 'Unable to load Circle members.',
      onRetry:_refresh,
    );
}
