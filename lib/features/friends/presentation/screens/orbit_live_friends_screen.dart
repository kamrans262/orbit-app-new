import '../../../../core/orbit_read_failure.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../circles/domain/models/friend_details_models.dart';
import '../../data/orbit_friend_snapshot.dart';
import '../../data/orbit_social_repository.dart';
import '../../../profile/data/orbit_profile_avatar_service.dart';
import '../../data/orbit_favorites_repository.dart';
import 'friends_screen.dart';
import 'orbit_discover_friends_screen.dart';
import 'orbit_friend_requests_screen.dart';
import 'orbit_person_screen.dart';

class OrbitLiveFriendsScreen extends StatefulWidget {
  const OrbitLiveFriendsScreen({super.key, this.repository, this.snapshotStore});
  final OrbitSocialRepository? repository;
  final OrbitFriendSnapshotStore? snapshotStore;
  @override
  State<OrbitLiveFriendsScreen> createState() => _OrbitLiveFriendsScreenState();
}

class _OrbitLiveFriendsScreenState extends State<OrbitLiveFriendsScreen>
    with WidgetsBindingObserver {
  late final OrbitSocialRepository _repo = widget.repository ?? OrbitSocialRepository();
  late final OrbitFriendSnapshotStore _store = widget.snapshotStore ?? OrbitFriendSnapshotStore();
  final List<OrbitPerson> _people = [];
  final _favoriteRepo=OrbitFavoritesRepository();
  Set<String>? _favorites;
  bool _savingFavorite=false, _checkingRevision=false;
  Timer? _revisionTimer;
  bool _busy = false, _hasMore = false, _offline = false;
  String? _error;
  int _page = 0, _revision = 0, _epoch = 0;

  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState() {
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'social','circles'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:_checkRevision,fallback:false,minimumInterval:const Duration(seconds:10))..start();

    WidgetsBinding.instance.addObserver(this);
    _load(reset: true);
    _revisionTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      // A stale offline view must not remain stuck after connectivity returns.
      // Refresh via authenticated server read; never replay offline mutations.
      if(!OrbitRealtimeRefresh.current(this))return;
      // Revision-only authorization check shares the event cooldown.
      // An offline snapshot is recovered by the same lane.
      _m25Refresh?.poll();
    });
  }
  @override
  void dispose() {
    _m25Refresh?.dispose();

    _epoch++;
    _revisionTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_offline) {
        _load(reset: true);
      } else {
        _checkRevision();
      }
    }
  }
  bool _outage(Object e) => e is OrbitIdentityException &&
      orbitTemporaryReadFailure(e);

  Future<void> _load({bool reset = false}) async {
    if (_busy) return;
    final epoch = ++_epoch;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await _repo.friends(page: reset ? 1 : _page + 1);
      final loaded=<OrbitPerson>[...result.items];
      var last=result;
      if(reset){
        final previousPage=_page;
        for(var page=2;page<=previousPage&&last.hasMore;page++){
          last=await _repo.friends(page:page);loaded.addAll(last.items);
        }
      }
      Set<String>? favorites;
      try{favorites=await _favoriteRepo.load();}catch(_){}
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _favorites=favorites??_favorites;
        if (reset) _people.clear();
        final known = _people.map((p) => p.id).toSet();
        _people.addAll(loaded.where((p) => known.add(p.id)));
        _hasMore = last.hasMore;
        _page = last.page;
        _revision = result.revision;
        _offline = false;
      });
      // A storage/Keychain error must never turn a successfully loaded
      // server-authorized Friends list into a false network failure.
      try { await _store.save(_people); } catch (_) {}
      unawaited(OrbitProfileAvatarService.instance.syncOwn());
    } catch (failure) {
      if (!mounted || epoch != _epoch) return;
      if (_outage(failure)) {
        OrbitFriendSnapshot? cached;
        try { cached = await _store.read(); } catch (_) { cached = null; }
        if (!mounted || epoch != _epoch) return;
        setState(() {
          if(cached!=null){_people..clear()..addAll(cached.people);}
          _offline = true;
          _hasMore = false;
          _error = cached == null&&_people.isEmpty
              ? 'Friends unavailable. Reconnect to verify your session.'
              : null;
        });
      } else {
        await _store.clear();
        if (!mounted || epoch != _epoch) return;
        setState(() {
          _people.clear();
          _hasMore = false;
          _offline = false;
          _error = 'Your permissions could not be verified. Sign in again.';
        });
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _checkRevision() async {
    if (_busy || _checkingRevision || !OrbitRealtimeRefresh.current(this)) return;
    if(_offline){await _load(reset:true);return;}
    _checkingRevision=true;
    try {
      final revision = await _repo.currentRevision();
      if (!mounted || _busy) return;
      if (revision != _revision) {
        await _load(reset: true);
      }
    } on OrbitIdentityException catch (failure) {
      if (!mounted) return;
      if (!orbitTemporaryReadFailure(failure)) {
        await _store.clear();
        if (!mounted) return;
        setState(() {
          _people.clear();
          _hasMore = false;
          _error = 'Your session permissions changed. Sign in again.';
        });
      }
    } catch (_) {
      // Foreground retry still validates current server authorization.
    } finally {_checkingRevision=false;}
  }

  Future<void> _go(Widget screen) async {
    if (_offline) return;
    await Navigator.of(context).push<void>(
      AppFadeSlidePageRoute<void>(builder: (_) => screen));
    if (mounted) await _load(reset: true);
  }

  Future<void> _saveFavorite(FriendMemberData p) async {
    if(_savingFavorite||_offline||_favorites==null)return;
    setState(()=>_savingFavorite=true);
    try{
      await _favoriteRepo.save('person',p.id,p.isFavorite);
      if(mounted)setState(()=>_favorites=orbitUpdatedFavorites(_favorites,'person',p.id,p.isFavorite));
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Favorite could not be saved. Please retry.')));}
    finally{if(mounted)setState(()=>_savingFavorite=false);}
  }

  @override
  Widget build(BuildContext context) => FriendsScreen(
    liveMode: true, offlineStale: _offline,
    friends: orbitFavoritesFirst(_people,(p)=>_favorites?.contains('person:${p.id}')==true).map((p) => FriendMemberData(
      id: p.id, name: p.name,
      status: p.username.isEmpty ? 'Orbit friend' : '@' + p.username,
      imagePath: null,avatarMediaId:_offline?null:p.avatarMediaId,
      isFavorite:!_offline&&_favorites?.contains('person:${p.id}')==true,
      onFavoriteTap:_offline||_busy||_savingFavorite||_favorites==null?null:(p)=>unawaited(_saveFavorite(p)),
    )).toList(growable: false),
    isLoading: _busy && _people.isEmpty, errorMessage: _error,
    onRefresh: () => _load(reset:true),
    onRetry: () => _load(reset: true),
    hasMore: !_offline && _hasMore,
    onLoadMore: _offline ? null : () => _load(),
    onBack: () => Navigator.of(context).maybePop(),
    onDiscover: _offline ? null : () => _go(OrbitDiscoverFriendsScreen(repository: _repo)),
    onRequests: _offline ? null : () => _go(OrbitFriendRequestsScreen(repository: _repo)),
    onFriendPressed: _offline ? null : (f) =>
      _go(OrbitPersonScreen(person: _people.firstWhere((p) => p.id == f.id), repository: _repo)),
  );
}
