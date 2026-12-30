import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/widgets/app_bottom_navigation_bar.dart';
import '../../../moments/presentation/screens/moments_screen.dart';
import '../../../profile/presentation/navigation/profile_navigation.dart';
import '../../domain/models/orbit_models.dart';
import '../widgets/orbit_gift_grid.dart';
import '../widgets/orbit_map_marker.dart';
import '../widgets/orbit_message_action_row.dart';
import '../widgets/orbit_person_avatar.dart';
import '../widgets/orbit_person_strip_item.dart';

import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../direct_chat/presentation/screens/direct_chat_screen.dart';
import '../../../messaging/presentation/orbit_messaging_navigation.dart';

import '../../../check_in/presentation/screens/check_in_screen.dart';
import '../../../check_in/presentation/navigation/orbit_check_in_navigation.dart';
import '../../../location/data/orbit_location_models.dart';
import '../../../location/presentation/orbit_location_live_map.dart';
import '../../../advertising/presentation/orbit_person_sponsored_banner.dart';
import '../../../friends/data/orbit_social_repository.dart';
import '../../../friends/presentation/screens/orbit_person_screen.dart';
import '../../../moments/presentation/screens/orbit_live_moments_screen.dart';
import '../../../moments/data/orbit_moment_repository.dart';
import '../../../moments/presentation/screens/orbit_live_moment_viewer.dart';
import '../../../moments/presentation/orbit_moment_camera_launcher.dart';
import '../../../profile/domain/models/profile_models.dart';
import '../../../profile/presentation/widgets/profile_moment_tile.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';

abstract final class OrbitKeys {
  static const map = Key('orbit_map');
  static const sheet = Key('orbit_sheet');
  static const peopleList = Key('orbit_people_list');
  static const checkInButton = Key('orbit_check_in_button');
  static const expandedHeader = Key('orbit_expanded_header');
  static const giftGrid = Key('orbit_gift_grid');
  static const bottomNavigation = Key('orbit_bottom_navigation');
  static const sheetHandle = Key('orbit_sheet_handle');
  static const timeLabel = Key('orbit_time_label');
  static const liveBadge = Key('orbit_live_badge');
  static const bestFriendsChip = Key('orbit_best_friends_chip');

  static Key person(String id) => Key('orbit_person_$id');
  static Key marker(String id) => Key('orbit_marker_$id');
}

class OrbitScreen extends StatefulWidget {
  const OrbitScreen({
    required this.people,
    required this.gifts,
    required this.onCheckInPressed,
    required this.onPersonSelected,
    required this.onCameraPressed,
    required this.onSendPressed,
    required this.onGiftPressed,
    required this.onTabSelected,
    required this.onAddPressed,
    this.mapAssetPath = 'assets/orbit_map.png',
    this.liveMode = false,
    this.managedTabs=false,
    this.focusUserId,
    super.key,
  });

  static const List<OrbitGiftData> approvedGifts=<OrbitGiftData>[
        OrbitGiftData(id: 'shoe', emoji: '\u{1F45F}', label: 'Shoe'),
        OrbitGiftData(id: 'money', emoji: '\u{1F4B8}', label: 'Flying money'),
        OrbitGiftData(id: 'hand', emoji: '\u{1F91F}', label: 'Hand gesture'),
        OrbitGiftData(id: 'donut', emoji: '\u{1F369}', label: 'Donut'),
        OrbitGiftData(id: 'dog', emoji: '\u{1F436}', label: 'Dog'),
        OrbitGiftData(id: 'pizza', emoji: '\u{1F355}', label: 'Pizza'),
        OrbitGiftData(id: 'pineapple', emoji: '\u{1F34D}', label: 'Pineapple'),
        OrbitGiftData(
          id: 'sunglasses',
          emoji: '\u{1F60E}',
          label: 'Sunglasses face',
        ),
        OrbitGiftData(id: 'smile', emoji: '\u{1F60A}', label: 'Smiling face'),
        OrbitGiftData(id: 'party', emoji: '\u{1F389}', label: 'Party popper'),
        OrbitGiftData(id: 'cat', emoji: '\u{1F431}', label: 'Cat'),
        OrbitGiftData(id: 'leaves', emoji: '\u{1F343}', label: 'Leaves'),
       ];

  /// Uses the original Orbits draggable sheet and navigation; no demo people.
  factory OrbitScreen.live({ValueChanged<int>? onTabSelected,
    VoidCallback? onAddPressed,bool managedTabs=false,String? focusUserId})=>OrbitScreen(
    people:const [],gifts:approvedGifts,liveMode:true,managedTabs:managedTabs,focusUserId:focusUserId,
    onCheckInPressed:(){},onPersonSelected:(_){},
    onCameraPressed:(){},onSendPressed:(_,__){},
    onGiftPressed:(_){},onTabSelected:onTabSelected??(_){},
    onAddPressed:onAddPressed??(){});

  factory OrbitScreen.demo({
    ValueChanged<int>? onTabSelected,
    VoidCallback? onAddPressed,
  }) {
    return OrbitScreen(
      people: const <OrbitPersonData>[
        OrbitPersonData(
          id: 'suzie',
          name: 'Suzie',
          imagePath: 'assets/Emma.png',
          markerX: 0.23,
          markerY: 0.22,
          isNew: true,
        ),
        OrbitPersonData(
          id: 'daisy',
          name: 'Daisy',
          imagePath: 'assets/Mike.png',
          markerX: 0.64,
          markerY: 0.18,
          isNew: true,
        ),
        OrbitPersonData(
          id: 'saqe',
          name: 'Saqe',
          imagePath: 'assets/Sophia.png',
          markerX: 0.48,
          markerY: 0.42,
          isNew: true,
        ),
        OrbitPersonData(
          id: 'beth',
          name: 'Beth',
          imagePath: 'assets/Emma.png',
          markerX: 0.78,
          markerY: 0.51,
          isNew: true,
        ),
      ],
      gifts: approvedGifts,
      onCheckInPressed: () {},
      onPersonSelected: (person) {},
      onCameraPressed: () {},
      onSendPressed: (person, message) {},
      onGiftPressed: (gift) {},
      onTabSelected: onTabSelected ?? (index) {},
      onAddPressed: onAddPressed ?? () {},
    );
  }

  final List<OrbitPersonData> people;
  final List<OrbitGiftData> gifts;
  final String mapAssetPath;
  final bool liveMode;
  final bool managedTabs;
  final String? focusUserId;
  final VoidCallback onCheckInPressed;
  final ValueChanged<OrbitPersonData> onPersonSelected;
  final VoidCallback onCameraPressed;
  final void Function(OrbitPersonData person, String message) onSendPressed;
  final ValueChanged<OrbitGiftData> onGiftPressed;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onAddPressed;

  @override
  State<OrbitScreen> createState() => _OrbitScreenState();
}

class _OrbitScreenState extends State<OrbitScreen> with WidgetsBindingObserver {
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  final TextEditingController _messageController = TextEditingController();

  OrbitPersonData? _selectedPerson;
  List<OrbitPersonData> _authorizedPeople=const [];
  List<OrbitLocationMarker> _authorizedMarkers=const [];
  Map<String,Uint8List> _authorizedAvatars=const {};
  final Set<String> _authorizedIds={};
  final _social=OrbitSocialRepository();
  final _moments=OrbitMomentRepository();
  final _friends=<String,OrbitPerson>{};
  final _latest=<String,OrbitLiveMoment>{};
  final _photos=<String,Uint8List>{};
  Set<String> _seen={};
  Timer? _peopleTimer;
  OrbitRealtimeRefresh? _peopleRefresh;
  bool _peopleLoading=false,_sending=false,_checkingPeopleAccess=false,_peopleLoaded=false;
  int? _peopleRevision;
  int _peopleEpoch=0;
  String? _owner;
  bool? _tabActive;
  bool _expandedContent = false;
  int _friendFocusRevision=0;
  int _sheetOpeningRevision=0;
  bool _sheetOpening=false;
  double _collapsedFraction = 0.30;
  double _expandedTargetFraction = 0.56;
  double _maxExpandedFraction = 0.86;

  @override
  void initState() {
    super.initState();
    if(widget.liveMode){
      WidgetsBinding.instance.addObserver(this);
      _peopleRefresh=OrbitRealtimeRefresh(modules:const {'social','circles','moments','check_in'},
        visible:()=>OrbitRealtimeRefresh.current(this),refresh:_loadPeople,
        minimumInterval:const Duration(seconds:25))..start();
      _peopleTimer=Timer.periodic(const Duration(seconds:25),(_){
        if(!OrbitRealtimeRefresh.current(this))return;
        final binding=_peopleRefresh;
        if(binding==null)return;
        if(!_peopleLoaded||!binding.hasLiveCoverage){binding.poll();}
        else{unawaited(_checkPeopleAccess());}
      });
      WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)unawaited(_loadPeople());});
    }
    if(!widget.managedTabs)SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
    );
  }

  @override
  void didChangeDependencies(){
    super.didChangeDependencies();
    final active=TickerMode.of(context),was=_tabActive;_tabActive=active;
    if(widget.liveMode&&active&&was==false)WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted)return;
      final binding=_peopleRefresh;
      binding?.becameVisible(recoverIfUncovered:true);
      if(!_peopleLoaded)binding?.poll();
      else unawaited(_checkPeopleAccess());
    });
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(!widget.liveMode)return;
    if(state==AppLifecycleState.paused||state==AppLifecycleState.hidden){
      ++_peopleEpoch;_peopleLoaded=false;
      if(mounted)setState((){_clearMomentPhotos();_rebuildAuthorizedPeople();});
    }else if(state==AppLifecycleState.resumed&&OrbitRealtimeRefresh.current(this)){
      unawaited(_loadPeople());
    }
  }
  void _clearMomentPhotos(){
    for(final bytes in _photos.values){unawaited(MemoryImage(bytes).evict());}
    _photos.clear();_latest.clear();_seen={};
  }
  @override
  void dispose() {
    ++_peopleEpoch;_peopleTimer?.cancel();_peopleRefresh?.dispose();
    WidgetsBinding.instance.removeObserver(this);_clearMomentPhotos();
    _sheetController.dispose();
    _messageController.dispose();
    if(!widget.managedTabs)SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      behavior: HitTestBehavior.translucent,
      child: Scaffold(
        backgroundColor: AppColors.background,
        bottomNavigationBar: AppBottomNavigationBar(
          key: OrbitKeys.bottomNavigation,
          selectedIndex: 1,
          onTabSelected: _handleBottomTabSelected,
          onAddPressed: widget.onAddPressed,
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            _collapsedFraction = (220 / constraints.maxHeight)
                .clamp(0.27, 0.42)
                .toDouble();
            _expandedTargetFraction = ((_selectedPerson?.momentBytes!=null?520:350) / constraints.maxHeight)
                .clamp(0.43, 0.72)
                .toDouble();
            _maxExpandedFraction = math
                .max(_expandedTargetFraction + 0.10, 0.82)
                .clamp(0.82, 0.92)
                .toDouble();

            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if(widget.liveMode)
                  OrbitLocationLiveMap(
                    focusUserId:widget.focusUserId,
                    selectedFriendId:_expandedContent?_selectedPerson?.id:null,
                    friendFocusRevision:_friendFocusRevision,
                    bottomOverlayHeight:constraints.maxHeight*(_expandedContent&&_selectedPerson!=null
                      ?_expandedTargetFraction:_collapsedFraction),
                    friendAvatarMediaIds:{for(final f in _friends.values)
                      if(f.avatarMediaId!=null)f.id:f.avatarMediaId!},
                    onMarkersChanged:_receiveAuthorizedMarkers,
                    onAvatarsChanged:_receiveAuthorizedAvatars,
                    onPersonPressed:_tapMarker,
                  )
                else ...<Widget>[
                  _OrbitMapBackground(assetPath: widget.mapAssetPath),
                  _OrbitMapMarkers(
                    people: widget.people,onPersonPressed: _selectPerson),
                  const _OrbitMapHud(),
                ],
                NotificationListener<DraggableScrollableNotification>(
                  onNotification: _handleSheetNotification,
                  child: DraggableScrollableSheet(
                    key: OrbitKeys.sheet,
                    controller: _sheetController,
                    minChildSize: _collapsedFraction,
                    initialChildSize: _collapsedFraction,
                    maxChildSize: _maxExpandedFraction,
                    builder: (context, scrollController) {
                      return _OrbitBottomPanel(
                        scrollController: scrollController,
                        expanded: _expandedContent && _selectedPerson != null,
                        enableSponsored:widget.liveMode,
                        people: widget.liveMode?_authorizedPeople:widget.people,
                        showCheckIn:true,
                        gifts: widget.gifts,
                        selectedPerson: _selectedPerson,
                        messageController: _messageController,
                        onPersonPressed: _selectPerson,
                        onCheckInPressed: _openCheckIn,
                        onCameraPressed: widget.liveMode?()=>OrbitMomentCameraLauncher.openLive(context):widget.onCameraPressed,
                        onProfilePressed:widget.liveMode?(){final id=_selectedPerson?.id;if(id!=null)unawaited(_openLivePerson(id));}:null,
                        onMomentPressed:widget.liveMode?()=>unawaited(_openLatestMoment()):null,
                        onSendPressed: _sendMessage,
                        onGiftPressed: widget.liveMode?_sendGift:widget.onGiftPressed,
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _receiveAuthorizedMarkers(List<OrbitLocationMarker> markers) {
    if(!mounted||!widget.liveMode)return;
    final ids=markers.map((m)=>m.userId).toSet();
    setState((){
      _authorizedMarkers=List.unmodifiable(markers);
      _authorizedAvatars=Map.fromEntries(_authorizedAvatars.entries.where(
        (e)=>ids.contains(e.key)));
      _authorizedIds..clear()..addAll(ids);
      _rebuildAuthorizedPeople();
      if(_selectedPerson!=null&&!ids.contains(_selectedPerson!.id)&&!_friends.containsKey(_selectedPerson!.id)){
        _selectedPerson=null;_expandedContent=false;
      }
    });
  }
  void _receiveAuthorizedAvatars(Map<String,Uint8List> photos){
    if(!mounted||!widget.liveMode)return;
    setState((){
      _authorizedAvatars=Map.fromEntries(photos.entries.where(
        (e)=>_authorizedIds.contains(e.key)));
      _rebuildAuthorizedPeople();
    });
  }
  // A quiet, bounded access check is not a feed refresh. Keep expiry and
  // revocation enforced even when no new realtime signal reaches this device.
  Future<void> _checkPeopleAccess() async{
    if(!mounted||_peopleLoading||_checkingPeopleAccess||
        !OrbitRealtimeRefresh.current(this))return;
    _checkingPeopleAccess=true;
    final epoch=_peopleEpoch,owner=_owner;
    bool current()=>mounted&&epoch==_peopleEpoch&&owner==_owner&&
      !_peopleLoading&&OrbitRealtimeRefresh.current(this);
    try{
      if(owner==null||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner){
        if(current()){
          setState((){_peopleLoaded=false;_friends.clear();_clearMomentPhotos();_rebuildAuthorizedPeople();});
          _peopleRefresh?.request();
        }
        return;
      }
      final revision=await _social.currentRevision();
      if(!current())return;
      if(revision!=_peopleRevision){
        await _loadPeople();return;
      }
      final previous=Map<String,OrbitLiveMoment>.of(_latest);
      final invalid=<String>[];
      for(final entry in previous.entries){
        if(!current())return;
        if(!await _moments.remainsAuthorized(entry.value))invalid.add(entry.key);
      }
      if(!current()||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner||!current())return;
      if(invalid.isNotEmpty)setState((){
        for(final id in invalid){
          _latest.remove(id);
          final bytes=_photos.remove(id);
          if(bytes!=null)unawaited(MemoryImage(bytes).evict());
        }
        _rebuildAuthorizedPeople();
      });
    }catch(_){
      // Preserve the existing fail-closed behavior when authorization cannot
      // be verified. A later realtime event or recovery read may restore it.
      if(current())setState((){
        _peopleLoaded=false;_friends.clear();_clearMomentPhotos();_rebuildAuthorizedPeople();
      });
    }finally{_checkingPeopleAccess=false;}
  }
  Future<void> _loadPeople() async{
    if(!mounted||_peopleLoading||WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed)return;
    _peopleLoading=true;final epoch=++_peopleEpoch;
    final photos=<String,Uint8List>{};
    try{
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(!mounted||epoch!=_peopleEpoch)return;
      if(owner==null||(_owner!=null&&_owner!=owner)){
        setState((){_friends.clear();_clearMomentPhotos();_selectedPerson=null;
          _authorizedMarkers=const [];_authorizedIds.clear();_authorizedAvatars=const {};
          _expandedContent=false;_messageController.clear();_rebuildAuthorizedPeople();});
      }
      _owner=owner;
      if(owner==null)return;
      final friends=<String,OrbitPerson>{};
      int? revision;
      for(var page=1;page<=10;page++){
        final result=await _social.friends(page:page);
        revision??=result.revision;
        for(final p in result.items){friends[p.id]=p;}
        if(!result.hasMore)break;
      }
      if(!mounted||epoch!=_peopleEpoch||
          await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      // Start authorized avatar widgets immediately after the Friends read.
      // Moment authorization and encrypted thumbnails are independent work.
      if(!mounted||epoch!=_peopleEpoch)return;
      setState((){
        _friends..clear()..addAll(friends);
        for(final id in _latest.keys.where((id)=>!friends.containsKey(id)).toList()){
          _latest.remove(id);
          final bytes=_photos.remove(id);
          if(bytes!=null)unawaited(MemoryImage(bytes).evict());
        }
        _rebuildAuthorizedPeople();
      });
      final latest=<String,OrbitLiveMoment>{};
      Set<String> seen={};
      var feedVerified=true;
      try{
        final feed=await _moments.feed(rail:true,maxItems:40);
        for(final m in feed){
          if(!friends.containsKey(m.creatorId)||m.mediaKind!='image'||latest.containsKey(m.creatorId))continue;
          if(await _moments.remainsAuthorized(m))latest[m.creatorId]=m;
        }
        seen=await _moments.seenMomentIds(latest.values.map((m)=>m.id));
        for(final m in latest.values.take(12)){
          if(!mounted||epoch!=_peopleEpoch)break;
          try{
            final old=_latest[m.creatorId];
            final retained=old?.id==m.id&&old?.audienceRevision==m.audienceRevision&&
              old?.contextId==m.contextId&&old?.mediaId==m.mediaId&&old?.publishVersion==m.publishVersion
              ?_photos[m.creatorId]:null;
            final bytes=retained??await _moments.photo(m);
            if(await _moments.remainsAuthorized(m))photos[m.creatorId]=bytes;
          }catch(_){}
        }
      }catch(_){feedVerified=false;latest.clear();photos.clear();seen={};}
      if(!mounted||epoch!=_peopleEpoch||
          await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      setState((){
        for(final e in _photos.entries){if(!identical(photos[e.key],e.value))unawaited(MemoryImage(e.value).evict());}
        _friends..clear()..addAll(friends);
        _latest..clear()..addAll(latest);
        _photos..clear()..addAll(photos);
        _seen=seen;_peopleRevision=revision;_peopleLoaded=feedVerified;_rebuildAuthorizedPeople();
      });
    }catch(_){
      if(mounted&&epoch==_peopleEpoch)setState((){
        _peopleLoaded=false;_friends.clear();_clearMomentPhotos();_rebuildAuthorizedPeople();
      });
    }finally{
      if(!mounted||epoch!=_peopleEpoch){
        for(final bytes in photos.values){if(!_photos.containsValue(bytes))unawaited(MemoryImage(bytes).evict());}
      }
      _peopleLoading=false;
      if(mounted&&epoch!=_peopleEpoch&&OrbitRealtimeRefresh.current(this))unawaited(_loadPeople());
    }
  }
  void _rebuildAuthorizedPeople(){
    final markers={for(final m in _authorizedMarkers)m.userId:m};
    final ids={..._friends.keys,...markers.keys};
    _authorizedPeople=ids.map((id){
      final friend=_friends[id],m=markers[id],moment=_latest[id];
      return OrbitPersonData(id:id,name:friend?.name??m?.displayName??'Orbit member',
        imagePath:null,imageBytes:_authorizedAvatars[id],
        avatarMediaId:friend?.avatarMediaId??m?.avatarMediaId,markerX:0,markerY:0,
        allowFriendAvatarLookup:friend!=null,
        momentBytes:_photos[id],momentId:moment?.id,
        isNew:moment!=null&&!_seen.contains(moment.id));
    }).toList(growable:false);
    if(_selectedPerson!=null){
      final next=_authorizedPeople.where((p)=>p.id==_selectedPerson!.id).firstOrNull;
      _selectedPerson=next;
      if(next==null){_expandedContent=false;_messageController.clear();}
    }
  }
  void _tapMarker(String id){
    final person=_authorizedPeople.where((p)=>p.id==id).firstOrNull;
    if(person!=null)_selectPerson(person);
  }
  Future<void> _openLatestMoment() async{
    final person=_selectedPerson;
    final moment=_latest[person?.id];
    if(moment==null||person==null)return;
    try{
      if(!await _moments.remainsAuthorized(moment)||!mounted)return;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>
        OrbitLiveMomentViewer(moment:moment,repository:_moments,author:person.name)));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('This Moment is no longer available.')));
    }finally{if(mounted)unawaited(_loadPeople());}
  }

  Future<void> _openLivePerson(String userId) async {
    if(!widget.liveMode||(!_authorizedIds.contains(userId)&&!_friends.containsKey(userId)))return;
    try{
      // Real identity is resolved only after an authorized M4 person preview.
      final person=await OrbitSocialRepository().preview(userId);
      if(!mounted||(!_authorizedIds.contains(userId)&&!_friends.containsKey(userId)))return;
      await Navigator.of(context).push<void>(AppFadeSlidePageRoute(
        builder:(_)=>OrbitPersonScreen(person:person)));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('Profile unavailable.')));
    }
  }

  void _handleBottomTabSelected(int index) {
    if(widget.managedTabs){widget.onTabSelected(index);return;}
    if (index == 3) {
      unawaited(_openProfile());
      return;
    }
    if (index != 2) {
      widget.onTabSelected(index);
      return;
    }

    unawaited(_openMoments());
  }

  Future<void> _openProfile() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!mounted) {
      return;
    }

    final targetIndex = await openProfileScreen(
      context: context,
      onAddPressed: widget.onAddPressed,
    );
    if (!mounted) {
      return;
    }

    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
    );
    if (!mounted || targetIndex == null) {
      return;
    }
    _handleBottomTabSelected(targetIndex);
  }

  Future<void> _openMoments() async {
    if(widget.liveMode){
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder:(_)=>OrbitLiveMomentsScreen(onTabSelected:(_){},
          onAddPressed:widget.onAddPressed)));
      return;
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!mounted) {
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (momentsContext) => MomentsScreen.demo(
          onTabSelected: (momentsIndex) {
            if (momentsIndex == 1) {
              Navigator.of(momentsContext).pop();
              return;
            }
            if (momentsIndex == 0) {
              Navigator.of(momentsContext).pop();
              widget.onTabSelected(0);
              return;
            }
            widget.onTabSelected(momentsIndex);
          },
          onAddPressed: () {},
        ),
      ),
    );

    if (mounted) {
      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
      );
    }
  }

  bool _handleSheetNotification(DraggableScrollableNotification notification) {
    if (!mounted) {
      return false;
    }

    final collapseThreshold = _collapsedFraction + 0.045;

    // Dragging the sheet must never select or reopen a person automatically.
    // Expanded person content is entered only through an explicit person tap.
    // A downward drag may collapse an already-open person panel back to the
    // compact people list.
    if (!_sheetOpening && notification.extent <= collapseThreshold && _expandedContent) {
      setState(() => _expandedContent = false);
    }
    return false;
  }

  void _openCheckIn() {
    FocusManager.instance.primaryFocus?.unfocus();
    if(widget.liveMode){
      unawaited(OrbitCheckInNavigation.openComposer(context));
      return;
    }
    Navigator.of(context).push<void>(
      AppFadeSlidePageRoute<void>(
        builder: (_) => CheckInScreen.demo(
          onCheckInSent: (_) {
            widget.onCheckInPressed();
          },
        ),
      ),
    );
  }

  void _selectPerson(OrbitPersonData person) {
    if(widget.liveMode&&!_friends.containsKey(person.id)){unawaited(_openLivePerson(person.id));return;}
    if(_expandedContent&&_selectedPerson?.id==person.id){
      FocusManager.instance.primaryFocus?.unfocus();
      ++_sheetOpeningRevision;_sheetOpening=false;
      setState(()=>_expandedContent=false);
      if(_sheetController.isAttached)unawaited(_sheetController.animateTo(_collapsedFraction,
        duration:const Duration(milliseconds:280),curve:Curves.easeOutCubic));
      return;
    }
    final opening=++_sheetOpeningRevision;
    _sheetOpening=true;
    setState(() {
      _selectedPerson = person;
      _expandedContent = true;
      if(widget.liveMode)++_friendFocusRevision;
      _messageController.clear();
    });
    widget.onPersonSelected(person);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || opening!=_sheetOpeningRevision) return;
      if (!_sheetController.isAttached) {
        _sheetOpening=false;
        return;
      }
      unawaited(_sheetController.animateTo(
        _expandedTargetFraction,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      ));
      // Opening notifications are not a user's downward drag.
      unawaited(Future<void>.delayed(const Duration(milliseconds:340),(){
        if(mounted&&opening==_sheetOpeningRevision)_sheetOpening=false;
      }));
    });
  }

  void _sendGift(OrbitGiftData gift){
    final person=_selectedPerson;
    if(person!=null)unawaited(_sendLive(person,gift.emoji,clearDraft:false));
  }

  Future<void> _sendLive(OrbitPersonData person,String text,{bool clearDraft=true}) async{
    if(_sending||!_friends.containsKey(person.id))return;
    FocusManager.instance.primaryFocus?.unfocus();
    _sending=true;
    try{
      final owner=_owner;
      if(owner==null||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner||!mounted)return;
      // Open immediately. The chat route verifies current server consent,
      // device keys and thread access before attempting the initial send.
      await OrbitMessagingNavigation.openDirect(context,peerId:person.id,peerName:person.name,
        initialDraft:text,initialOwner:owner,onInitialSubmitted:(){
          if(mounted&&_owner==owner&&clearDraft&&_selectedPerson?.id==person.id&&
              _messageController.text.trim()==text)_messageController.clear();
        });
    }finally{_sending=false;}
  }

  void _sendMessage() {
    final person = _selectedPerson;
    if (person == null) {
      return;
    }

    final initialMessage = _messageController.text.trim();
    if(widget.liveMode){
      unawaited(_sendLive(person,initialMessage));
      return;
    }
    widget.onSendPressed(person, initialMessage);
    _messageController.clear();
    FocusManager.instance.primaryFocus?.unfocus();

    Navigator.of(context).push<void>(
      AppFadeSlidePageRoute<void>(
        builder: (_) => DirectChatScreen.demo(
          personName: person.name,
          avatarPath: person.imagePath,
          initialMessage: initialMessage,
        ),
      ),
    );
  }
}

class _OrbitMapBackground extends StatelessWidget {
  const _OrbitMapBackground({required this.assetPath});

  final String assetPath;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SizedBox.expand(
          key: OrbitKeys.map,
          child: ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              child: Image.asset(
                assetPath,
                width: constraints.maxWidth,
                fit: BoxFit.fitWidth,
                alignment: Alignment.topCenter,
                filterQuality: FilterQuality.high,
                errorBuilder: (context, error, stackTrace) {
                  return SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: const ColoredBox(
                      color: Color(0xFFE9EEF5),
                      child: Center(
                        child: Icon(
                          Icons.map_outlined,
                          size: 48,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _OrbitMapHud extends StatelessWidget {
  const _OrbitMapHud();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Stack(
              children: <Widget>[
                const Positioned(
                  top: 36,
                  left: 15,
                  child: Text(
                    '9:41',
                    key: OrbitKeys.timeLabel,
                    style: TextStyle(
                      fontFamily: AppTypography.fontFamily,
                      fontFamilyFallback: const <String>[
                        'Noto Color Emoji',
                        'Apple Color Emoji',
                        'Segoe UI Emoji',
                      ],
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1A1A1A),
                    ),
                  ),
                ),
                const Positioned(top: 34, right: 15, child: _LiveBadge()),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF22C55E),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        key: OrbitKeys.liveBadge,
        padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: const <Widget>[
            Icon(Icons.circle, size: 11, color: Colors.white),
            SizedBox(width: 6),
            Text(
              'LIVE',
              style: TextStyle(
                fontFamily: AppTypography.fontFamily,
                fontFamilyFallback: const <String>[
                  'Noto Color Emoji',
                  'Apple Color Emoji',
                  'Segoe UI Emoji',
                ],
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrbitMapMarkers extends StatelessWidget {
  const _OrbitMapMarkers({required this.people, required this.onPersonPressed});

  final List<OrbitPersonData> people;
  final ValueChanged<OrbitPersonData> onPersonPressed;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const markerSize = 46.0;
        final usableHeight = constraints.maxHeight * 0.64;

        return Stack(
          children: people
              .map((person) {
                final x = person.markerX.clamp(0.0, 1.0);
                final y = person.markerY.clamp(0.0, 1.0);
                final left =
                    x * math.max(0.0, constraints.maxWidth - markerSize);
                final top = y * math.max(0.0, usableHeight - markerSize);

                return Positioned(
                  key: OrbitKeys.marker(person.id),
                  left: left,
                  top: top,
                  child: OrbitMapMarker(
                    person: person,
                    onTap: () => onPersonPressed(person),
                  ),
                );
              })
              .toList(growable: false),
        );
      },
    );
  }
}

class _OrbitBottomPanel extends StatelessWidget {
  const _OrbitBottomPanel({
    required this.scrollController,
    required this.expanded,
    this.showCheckIn = true,
    this.enableSponsored=false,
    required this.people,
    required this.gifts,
    required this.selectedPerson,
    required this.messageController,
    required this.onPersonPressed,
    required this.onCheckInPressed,
    required this.onCameraPressed,
    required this.onSendPressed,
    required this.onGiftPressed,
    this.onProfilePressed,this.onMomentPressed,
  });

  final VoidCallback? onProfilePressed,onMomentPressed;
  final ScrollController scrollController;
  final bool expanded;
  final bool showCheckIn,enableSponsored;
  final List<OrbitPersonData> people;
  final List<OrbitGiftData> gifts;
  final OrbitPersonData? selectedPerson;
  final TextEditingController messageController;
  final ValueChanged<OrbitPersonData> onPersonPressed;
  final VoidCallback onCheckInPressed;
  final VoidCallback onCameraPressed;
  final VoidCallback onSendPressed;
  final ValueChanged<OrbitGiftData> onGiftPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 14,
            offset: Offset(0, -3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          // Only one vertical ListView may attach to the draggable sheet
          // controller. The new panel slides from the appropriate side;
          // keeping the outgoing scrollable mounted causes a double attachment.
          layoutBuilder:(current,previous)=>current??const SizedBox.shrink(),
          transitionBuilder:(child,animation)=>SlideTransition(
            position:Tween<Offset>(begin:child.key==const ValueKey<String>('collapsed')
              ?const Offset(-1,0):const Offset(1,0),end:Offset.zero).animate(animation),child:child),
          child: expanded && selectedPerson != null
              ? _ExpandedPanelContent(
                  key: ValueKey<String>('expanded-${selectedPerson!.id}'),
                  scrollController: scrollController,
                  person: selectedPerson!,
                  showSponsored:enableSponsored,
                  gifts: gifts,
                  messageController: messageController,
                  onCameraPressed: onCameraPressed,
                  onSendPressed: onSendPressed,
                  onGiftPressed: onGiftPressed,
                  onHeaderPressed:onProfilePressed,onMomentPressed:onMomentPressed,
                )
              : _CollapsedPanelContent(
                  key: const ValueKey<String>('collapsed'),
                  scrollController: scrollController,
                  people: people,
                  onPersonPressed: onPersonPressed,
                  onCheckInPressed: onCheckInPressed,
                  showCheckIn:showCheckIn,
                ),
        ),
      ),
    );
  }
}

class _OrbitSheetHandle extends StatelessWidget {
  const _OrbitSheetHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        key: OrbitKeys.sheetHandle,
        width: 44,
        height: 5,
        decoration: BoxDecoration(
          color: const Color(0xFFECEFF5),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

class _CollapsedPanelContent extends StatelessWidget {
  const _CollapsedPanelContent({
    required this.scrollController,
    required this.people,
    required this.onPersonPressed,
    required this.onCheckInPressed,
    this.showCheckIn=true,
    super.key,
  });

  final ScrollController scrollController;
  final List<OrbitPersonData> people;
  final ValueChanged<OrbitPersonData> onPersonPressed;
  final VoidCallback onCheckInPressed;
  final bool showCheckIn;

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(15, 10, 15, 12),
      children: <Widget>[
        const _OrbitSheetHandle(),
        const SizedBox(height: 12),
        if (people.isEmpty)
          const SizedBox(
            height: 104,
            child: Center(
              child: Text(
                'No people yet.',
                style: TextStyle(
                  fontFamily: AppTypography.fontFamily,
                  fontFamilyFallback: const <String>[
                    'Noto Color Emoji',
                    'Apple Color Emoji',
                    'Segoe UI Emoji',
                  ],
                  fontSize: 14,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ),
          )
        else
          SizedBox(
            key: OrbitKeys.peopleList,
            height: 104,
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 8.0;
                const itemWidth = 82.0;

                return ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: people.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(width: gap),
                  itemBuilder: (context, index) {
                    final person = people[index];
                    return KeyedSubtree(
                      key: OrbitKeys.person(person.id),
                      child: OrbitPersonStripItem(
                        person: person,
                        width: itemWidth,
                        onTap: () => onPersonPressed(person),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        const SizedBox(height: 12),
        if(showCheckIn) Center(
          child: KeyedSubtree(
            key: OrbitKeys.checkInButton,
            child: _CheckInButton(onPressed: onCheckInPressed),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _CheckInButton extends StatelessWidget {
  const _CheckInButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[Color(0xFFC857D6), Color(0xFF7C5CFC)],
        ),
        borderRadius: BorderRadius.circular(30),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x337C5CFC),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(30),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 150, minHeight: 49),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 13, 28, 13),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: const <Widget>[
                  Icon(
                    Icons.location_on_outlined,
                    size: 21,
                    color: Colors.white,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Check In',
                    style: TextStyle(
                      fontFamily: AppTypography.fontFamily,
                      fontFamilyFallback: const <String>[
                        'Noto Color Emoji',
                        'Apple Color Emoji',
                        'Segoe UI Emoji',
                      ],
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExpandedPanelContent extends StatelessWidget {
  const _ExpandedPanelContent({
    required this.scrollController,
    required this.person,
    required this.gifts,
    required this.messageController,
    required this.onCameraPressed,
    required this.onSendPressed,
    required this.onGiftPressed,
    this.onHeaderPressed,this.onMomentPressed,
    this.showSponsored=false,
    super.key,
  });

  final VoidCallback? onHeaderPressed,onMomentPressed;
  final bool showSponsored;
  final ScrollController scrollController;
  final OrbitPersonData person;
  final List<OrbitGiftData> gifts;
  final TextEditingController messageController;
  final VoidCallback onCameraPressed;
  final VoidCallback onSendPressed;
  final ValueChanged<OrbitGiftData> onGiftPressed;

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(15, 10, 15, 24),
      children: <Widget>[
        const _OrbitSheetHandle(),
        const SizedBox(height: 14),
        Row(
          key: OrbitKeys.expandedHeader,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            GestureDetector(onTap:onHeaderPressed,child:OrbitPersonAvatar(person: person)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                person.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppTypography.fontFamily,
                  fontFamilyFallback: const <String>[
                    'Noto Color Emoji',
                    'Apple Color Emoji',
                    'Segoe UI Emoji',
                  ],
                  fontSize: 24,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F1724),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Divider(height: 1, thickness: 1, color: Color(0xFFE8E8E8)),
        const SizedBox(height: 13),
        // The sponsored person panel has a Message button, never a typing
        // box next to an ad. Tapping still opens the existing private chat.
        if(showSponsored)
          Align(alignment:Alignment.centerLeft,
            child:OutlinedButton.icon(
              onPressed:onSendPressed,
              icon:const Icon(Icons.chat_bubble_outline_rounded),
              label:const Text('Message'),
              style:OutlinedButton.styleFrom(
                foregroundColor:AppColors.primaryEnd,
                minimumSize:const Size(124,44)),
            ))
        else
          OrbitMessageActionRow(
            personName: person.name,
            controller: messageController,
            onCameraPressed: onCameraPressed,
            onSendPressed: onSendPressed,
          ),
        if(person.momentBytes!=null&&onMomentPressed!=null)...[
          const SizedBox(height:10),
          Align(alignment:Alignment.centerLeft,child:SizedBox(width:110,
            child:ProfileMomentTile(moment:ProfileMomentData(id:person.momentId??person.id,
              imageBytes:person.momentBytes,aspectRatio:0.9),onTap:onMomentPressed!))),
        ],
        if(gifts.isNotEmpty)...[
          const SizedBox(height:10),
          KeyedSubtree(key: OrbitKeys.giftGrid,child: OrbitGiftGrid(items: gifts, onTap: onGiftPressed)),
        ],
        if(showSponsored)const OrbitPersonSponsoredBanner(),
      ],
    );
  }
}
