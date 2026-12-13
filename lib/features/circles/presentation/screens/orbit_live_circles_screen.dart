import '../../../../core/orbit_read_failure.dart';
import '../../../realtime/data/orbit_realtime_contract.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../widgets/orbit_circle_confirmation.dart';
import '../widgets/orbit_circle_sheet.dart';
import '../../../../core/widgets/app_action_row.dart';
import '../../../../core/widgets/app_circular_icon_button.dart';
import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../data/orbit_circle_repository.dart';
import '../../../friends/data/orbit_favorites_repository.dart';
import '../../data/orbit_circle_change_source.dart';
import '../../data/orbit_m5_firebase_change_source.dart';
import '../../data/orbit_circle_snapshot.dart';
import '../../domain/models/friend_details_models.dart';
import 'circle_list_screen.dart';
import 'orbit_live_circle_detail_screen.dart';
import 'orbit_live_create_circle_screen.dart';
import 'orbit_circle_qr_scan_screen.dart';
import 'orbit_live_archived_circles_screen.dart';

/// Real account-bound M5 Circles surface. No M4 demo Circle identifiers
/// or fake membership/presence/location values ever reach this screen.
class OrbitLiveCirclesScreen extends StatefulWidget {
  const OrbitLiveCirclesScreen({super.key, this.repository, this.store,
    this.initialInviteCode, this.changeSource,this.showIncomingOnOpen=false});
  final bool showIncomingOnOpen;
  final OrbitCircleRepository? repository;
  final OrbitCircleSnapshotStore? store;
  final String? initialInviteCode;
  final OrbitCircleChangeSource? changeSource;

  @override
  State<OrbitLiveCirclesScreen> createState() => _OrbitLiveCirclesScreenState();
}

class _OrbitLiveCirclesScreenState extends State<OrbitLiveCirclesScreen>
    with WidgetsBindingObserver {
  late final OrbitCircleRepository _repo = widget.repository ?? OrbitCircleRepository();
  late final OrbitCircleSnapshotStore _store = widget.store ?? OrbitCircleSnapshotStore();
  List<OrbitCircle> _circles = const [];
  final _favoriteRepo=OrbitFavoritesRepository();
  Set<String>? _favorites;
  bool _savingFavorite=false;
  bool _busy = true, _offline = false, _hasArchivedCircles = false;
  bool _joining = false;
  DateTime? _qrBlockedUntil;
  String? _error;
  int _serial = 0;
  Timer? _membershipRefresh;
  StreamSubscription<OrbitCircleInvalidation>? _invalidationSubscription;
  bool _revalidating = false;

  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState() {
    super.initState();
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'circles','social'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:()=>_load(silent:true),fallback:false,minimumInterval:const Duration(seconds:25))..start();

    WidgetsBinding.instance.addObserver(this);
    if (widget.changeSource == null) {
      OrbitM5FirebaseChangeSource.instance.setBootstrap(_repo.realtimeBootstrap);
    }
    _invalidationSubscription=(widget.changeSource ??
        OrbitM5FirebaseChangeSource.instance).invalidations.listen((event) {
      // Treat event as untrusted hint only. Read Circle ACL anew from backend.
      if(OrbitRealtimeRefresh.current(this) && !_busy && !_revalidating) _load(silent:true);
    });
    _membershipRefresh=Timer.periodic(const Duration(seconds:25),(_){
      if(!mounted || _busy || _revalidating ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true) return;
      if(OrbitRealtimeRollout.selected){_m25Refresh?.poll();}else{
      _load(silent:true);
      }
    });
    _load().then((_) {
      if (!mounted || _offline || _busy || _error != null) return;
      if(widget.initialInviteCode!=null){
        _join(widget.initialInviteCode!);
      }else if(widget.showIncomingOnOpen){
        unawaited(_incoming());
      }
    });
  }

  @override
  void dispose() {
    _m25Refresh?.dispose();

    _serial++;
    _membershipRefresh?.cancel();
    _invalidationSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && OrbitRealtimeRefresh.current(this)) _load(silent:true);
  }

  bool _networkError(Object e) =>
      e is OrbitIdentityException &&
      orbitTemporaryReadFailure(e);

  Future<void> _load({bool silent = false}) async {
    if(silent && _revalidating) return;
    if(silent) _revalidating=true;
    final current = ++_serial;
    if (!silent && mounted) setState(() {_busy = _circles.isEmpty; _error = null;});
    try {
      final items = <OrbitCircle>[];
      for (var page = 1; page <= 20; page++) {
        final result = await _repo.list(page: page);
        items.addAll(result.items);
        if (!result.hasMore) break;
      }
      // The owner-only archived endpoint is the source of truth.
      // Hide the Archived action when there are no archived Circles, even
      // if archiving is enabled on the backend.
      var hasArchivedCircles = false;
      try {
        final archived = await _repo.archived(page: 1);
        hasArchivedCircles = archived.items.isNotEmpty;
      } catch (_) {
        // Route disabled, offline, or access not verified: fail closed.
        hasArchivedCircles = false;
      }
      Set<String>? favorites;
      try{favorites=await _favoriteRepo.load();}catch(_){}
      if (!mounted || current != _serial) return;
      setState(() {
        _favorites=favorites??_favorites;
        _hasArchivedCircles=hasArchivedCircles;
        _circles = items;
        _error = null;
        _offline = false;
        _busy = false;
      });
      try { await _store.save(items); } catch (_) {}
      if (widget.changeSource == null) {
        unawaited(OrbitM5FirebaseChangeSource.instance.watchCircles(
          items.map((circle) => circle.id),
        ));
      }
    } catch (error) {
      if (!mounted || current != _serial) return;
      if (_networkError(error)) {
        OrbitCircleSnapshot? cached;
        try { cached = await _store.read(); } catch (_) {}
        if (!mounted || current != _serial) return;
        setState(() {
          if(cached!=null)_circles=cached.circles;
          _offline = true;
          _hasArchivedCircles=false;
          _error = cached == null&&_circles.isEmpty
            ? 'Unable to verify Circles. Reconnect and try again.' : null;
          _busy = false;
        });
      } else {
        try { await _store.clear(); } catch (_) {}
        if (!mounted || current != _serial) return;
        setState(() {
          _circles = const [];
          _offline = false;
          _hasArchivedCircles=false;
          _error = error is OrbitIdentityException && error.statusCode == 404
            ? 'Circles are not enabled on the server yet.'
            : 'Circle access could not be verified. Sign in again or retry.';
          _busy = false;
        });
      }
    } finally {
      if(silent) _revalidating=false;
    }
  }

  void _notify(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _create() async {
    if (_offline || _busy) return;
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder: (_) => OrbitLiveCreateCircleScreen(repository: _repo)));
    if (mounted) await _load();
  }

  Future<void> _open(OrbitCircle circle) async {
    if (_offline) return;
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder: (_) => OrbitLiveCircleDetailScreen(
        circleId: circle.id, repository: _repo)));
    if (mounted) await _load();
  }

  // Camera decoding is local. An authenticated preview is requested exactly
  // once per intentional join attempt, never for each QR detection frame.
  Future<void> _join(String code) async {
    if (_offline || _busy || _joining) return;
    if (_qrBlockedUntil != null && DateTime.now().isBefore(_qrBlockedUntil!)) {
      _notify('Too many invitation checks. Please try again in about a minute.');
      return;
    }
    setState(() => _joining = true);
    try {
      final preview = await _repo.previewCode(code);
      if (!mounted) return;
      final name = preview['circle_name'];
      if (name is! String || name.isEmpty) {
        throw const FormatException('This Circle invitation could not be verified.');
      }
      final answer = await showOrbitCircleConfirmation(
        context: context,
        title: 'Join Circle?',
        description: 'Join $name? You will not share your '
          'location, presence or Moments by joining.',
        confirmLabel: 'Join Circle',
      );
      if (answer != true || !mounted) return;
      await _repo.redeemCode(code);
      if (!mounted) return;
      _notify('You joined the Circle.');
      await _load();
    } catch (e) {
      if (e is OrbitIdentityException && e.statusCode == 429) {
        _qrBlockedUntil = DateTime.now().add(const Duration(seconds: 65));
        _notify('Too many invitation checks. Please try again in about a minute.');
      } else {
        _notify(e is OrbitIdentityException ? e.message :
          e is FormatException ? e.message : 'Unable to join this Circle.');
      }
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _scan() async {
    if (_offline || _busy || _joining) return;
    if (_qrBlockedUntil != null && DateTime.now().isBefore(_qrBlockedUntil!)) {
      _notify('Too many invitation checks. Please try again in about a minute.');
      return;
    }
    // Prevent opening stacked scanner routes from rapid taps.
    setState(() => _joining = true);
    String? code;
    try {
      code = await Navigator.of(context).push<String>(
        AppFadeSlidePageRoute<String>(
          builder: (_) => OrbitCircleQrScanScreen(repository: _repo),
        ),
      );
    } finally {
      if (mounted) setState(() => _joining = false);
    }
    if (mounted && code != null) await _join(code);
  }

  Future<void> _archived() async {
    if(_offline || _busy)return;
    await Navigator.of(context).push<void>(
      AppFadeSlidePageRoute<void>(
        builder:(_)=>OrbitLiveArchivedCirclesScreen(repository:_repo),
      ),
    );
    if(mounted) await _load();
  }

  Future<void> _incoming() async {
    if (_offline || _busy) return;
    try {
      final invitations=<OrbitCircleInvite>[];
      for (var page=1;page<=20;page++) {
        final result=await _repo.incoming(page:page);
        invitations.addAll(result.items);
        if(!result.hasMore) break;
      }
      if (!mounted) return;
      if (invitations.isEmpty) {
        _notify('You have no pending Circle invitations.');
        return;
      }
      await showOrbitCircleSheet<void>(
        context: context,
        title: 'Circle invitations',
        builder: (sheet) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final invite in invitations) ...<Widget>[
              AppActionRow(
                leadingIcon: Icons.mail_outline_rounded,
                iconBackgroundColor: const Color(0xFFF2EAFE),
                leadingIconColor: AppColors.primaryEnd,
                title: invite.circleName ?? 'Circle',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppCircularIconButton(
                      semanticLabel: 'Decline invitation',
                      icon: Icons.close_rounded,
                      iconSize: 20,
                      onPressed: () async {
                        try {
                          await _repo.answer(invite.id, accept: false);
                          if (sheet.mounted) Navigator.of(sheet).pop();
                          if (mounted) await _load();
                        } catch (error) {
                          if (mounted) _notify(error is OrbitIdentityException
                              ? error.message : 'Unable to decline invitation.');
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    AppCircularIconButton(
                      semanticLabel: 'Accept invitation',
                      icon: Icons.check_rounded,
                      iconSize: 20,
                      iconColor: AppColors.primaryEnd,
                      onPressed: () async {
                        final confirm = await showOrbitCircleConfirmation(
                          context: sheet,
                          title: 'Accept Circle invitation?',
                          description: 'Join "${invite.circleName ?? 'Circle'}"? '
                              'Location, presence, Moments and messages remain private.',
                          confirmLabel: 'Accept',
                        );
                        if (!confirm) return;
                        try {
                          await _repo.answer(invite.id, accept: true);
                          if (sheet.mounted) Navigator.of(sheet).pop();
                          if (mounted) await _load();
                        } catch (error) {
                          if (mounted) _notify(error is OrbitIdentityException
                              ? error.message : 'Unable to accept invitation.');
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      );
    } catch (e) {
      _notify(e is OrbitIdentityException ? e.message : 'Unable to load invitations.');
    }
  }

  Future<void> _saveFavorite(CircleGroupData circle) async {
    if(_savingFavorite||_offline||_favorites==null)return;
    setState(()=>_savingFavorite=true);
    try{
      await _favoriteRepo.save('circle',circle.id,circle.isFavorite);
      if(mounted)setState(()=>_favorites=orbitUpdatedFavorites(_favorites,'circle',circle.id,circle.isFavorite));
    }catch(_){_notify('Favorite could not be saved. Please retry.');}
    finally{if(mounted)setState(()=>_savingFavorite=false);}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    body: SafeArea(child: Column(children: [
    if (_offline)
      Container(
        color: const Color(0xFFFFF0E7),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        child: const Text('OFFLINE — READ ONLY. Cached Circle names may be stale. '
          'Reconnect to view members or make changes.',
          style: TextStyle(fontFamily: AppTypography.fontFamily,fontSize:12)),
      ),
    Expanded(child: CircleListScreen(
      circles: orbitFavoritesFirst(_circles,(c)=>_favorites?.contains('circle:${c.id}')==true).map((circle) => CircleGroupData(
        id: circle.id, name: circle.name,
        memberCount: _offline ? 0 : circle.memberCount,
        memberAvatars: const <String?>[],
         memberAvatarMediaIds:_offline?const []:circle.avatarMembers.map((p)=>p.avatarMediaId).toList(),
         memberAvatarNames:_offline?const []:circle.avatarMembers.map((p)=>p.name).toList(),
        isFavorite:!_offline&&_favorites?.contains('circle:${circle.id}')==true,
      )).toList(growable: false),
      viewState: _busy ? CircleListViewState.loading
        : _error != null ? CircleListViewState.error : CircleListViewState.loaded,
      errorMessage: _error ?? 'Circles are unavailable.',
      onRetry: _load,
      onRefresh: _load,
      onBack: () => Navigator.of(context).maybePop(),
      // Server does not support favorites; do not fabricate persistent favorite.
      enableFavoriteControls: !_offline&&_favorites!=null&&!_savingFavorite,
      onFavoriteChanged:(c)=>unawaited(_saveFavorite(c)),
      showMemberCounts: !_offline,
      onCreatePressed: _offline || _busy ? () => _notify('Reconnect to create a Circle.') : _create,
      onJoinRequested: _offline || _busy ? (_) => _notify('Reconnect to join a Circle.') : _join,
      onScanQrPressed: _offline || _busy || _joining ? null : _scan,
      onInvitationsPressed: _offline || _busy ? null : _incoming,
      onArchivedPressed: _offline || _busy || !_hasArchivedCircles ? null : _archived,
      onCirclePressed: _offline ? (_) => _notify('Reconnect to view Circle members.')
        : (c) => _open(_circles.firstWhere((x) => x.id == c.id)),
    )),
  ])),
  );
}
