import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../circles/domain/models/friend_details_models.dart';
import '../../data/orbit_friend_snapshot.dart';
import '../../data/orbit_social_repository.dart';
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
  bool _savingFavorite=false;
  Timer? _revisionTimer;
  bool _busy = false, _hasMore = false, _offline = false;
  String? _error;
  int _page = 0, _revision = 0, _epoch = 0;

  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState() {
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'social','circles'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:()=>_load(reset:true),fallback:false)..start();

    WidgetsBinding.instance.addObserver(this);
    _load(reset: true);
    _revisionTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      // A stale offline view must not remain stuck after connectivity returns.
      // Refresh via authenticated server read; never replay offline mutations.
      if (_offline) {
        _load(reset: true);
      } else {
        _checkRevision();
      }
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
      (e.statusCode == null || e.statusCode! >= 500);

  Future<void> _load({bool reset = false}) async {
    if (_busy) return;
    final epoch = ++_epoch;
    setState(() { _busy = true; _error = null; });
    try {
      final result = await _repo.friends(page: reset ? 1 : _page + 1);
      Set<String>? favorites;
      try{favorites=await _favoriteRepo.load();}catch(_){}
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _favorites=favorites;
        if (reset) _people.clear();
        final known = _people.map((p) => p.id).toSet();
        _people.addAll(result.items.where((p) => known.add(p.id)));
        _hasMore = result.hasMore;
        _page = result.page;
        _revision = result.revision;
        _offline = false;
      });
      // A storage/Keychain error must never turn a successfully loaded
      // server-authorized Friends list into a false network failure.
      try { await _store.save(_people); } catch (_) {}
    } catch (failure) {
      if (!mounted || epoch != _epoch) return;
      if (_outage(failure)) {
        OrbitFriendSnapshot? cached;
        try { cached = await _store.read(); } catch (_) { cached = null; }
        if (!mounted || epoch != _epoch) return;
        setState(() {
          _people..clear()..addAll(cached?.people ?? const <OrbitPerson>[]);
          _offline = cached != null;
          _hasMore = false;
          _error = cached == null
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
    if (_busy || _offline || !mounted) return;
    try {
      final revision = await _repo.currentRevision();
      if (!mounted || _busy) return;
      if (revision != _revision) {
        setState(() { _people.clear(); _hasMore = false; });
        await _store.clear();
        await _load(reset: true);
      }
    } on OrbitIdentityException catch (failure) {
      if (!mounted) return;
      if (failure.statusCode != null && failure.statusCode! < 500) {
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
    }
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
      final next=await _favoriteRepo.load();
      if(mounted)setState(()=>_favorites=next);
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Favorite could not be saved. Please retry.')));}
    finally{if(mounted)setState(()=>_savingFavorite=false);}
  }

  @override
  Widget build(BuildContext context) => FriendsScreen(
    liveMode: true, offlineStale: _offline,
    friends: _people.map((p) => FriendMemberData(
      id: p.id, name: p.name,
      status: p.username.isEmpty ? 'Orbit friend' : '@' + p.username,
      imagePath: null,avatarMediaId:_offline?null:p.avatarMediaId,
      isFavorite:!_offline&&_favorites?.contains('person:${p.id}')==true,
      onFavoriteTap:_offline||_busy||_savingFavorite||_favorites==null?null:(p)=>unawaited(_saveFavorite(p)),
    )).toList(growable: false),
    isLoading: _busy, errorMessage: _error,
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
