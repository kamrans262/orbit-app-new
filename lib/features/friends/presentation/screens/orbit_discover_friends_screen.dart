import 'dart:async';

import 'package:flutter/material.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:share_plus/share_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../../core/widgets/orbit_searchable_header.dart';
import '../../../../core/widgets/app_circular_icon_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../../core/popups/orbit_popup_modal.dart';
import '../widgets/orbit_social_confirmation.dart';
import '../../../../core/widgets/app_action_row.dart';
import '../../../home/domain/models/home_models.dart';
import '../../../welcome/domain/models/nearby_person.dart';
import '../../../welcome/presentation/widgets/nearby_person_tile.dart';
import '../../../home/presentation/widgets/favorite_person_tile.dart';
import '../../data/orbit_social_repository.dart';
import '../../data/orbit_contact_picker.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../location/data/orbit_location_permission_service.dart';
import '../../../location/data/orbit_location_repository.dart';
import 'orbit_person_screen.dart';
import 'orbit_friend_qr_scan_screen.dart';
import 'orbit_discovery_preferences_screen.dart';

class OrbitDiscoverFriendsScreen extends StatefulWidget {
  const OrbitDiscoverFriendsScreen({
    super.key,
    this.repository,
    this.initialInviteCode,
    this.nearbyPeople = const <NearbyPerson>[],
  });
  final OrbitSocialRepository? repository;
  final String? initialInviteCode;
  /// Only verified, consented discovery records with stable IDs and real
  /// proximity measurements may be supplied by callers. Production loads
  /// authorized nearby people from the authenticated discovery API.
  final List<NearbyPerson> nearbyPeople;
  @override
  State<OrbitDiscoverFriendsScreen> createState() => _OrbitDiscoverFriendsScreenState();
}

class _OrbitDiscoverFriendsScreenState extends State<OrbitDiscoverFriendsScreen> with WidgetsBindingObserver {
  late final OrbitSocialRepository _repo = widget.repository ?? OrbitSocialRepository();
  final OrbitSearchController _search = OrbitSearchController();
  Timer? _debounce,_nearbyTimer;
  final _gps=const OrbitLocationPermissionService();
  final _location=OrbitLocationRepository();
  List<NearbyPerson> _nearby=const [];
  final Set<String> _nearbySending=<String>{};
  final Set<String> _nearbySent=<String>{};
  bool _nearbyEnabled=false,_nearbyBusy=false,_nearbyLimited=false;
  int _nearbyGeneration=0;
  String? _nearbyMessage;
  List<OrbitPerson> _results = const [];
  String _query = '';
  String? _error;
  bool _loading = false;
  bool _hasMore = false;
  int _page = 0;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _nearbyTimer=Timer.periodic(const Duration(seconds:30),(_){
      if(_nearbyEnabled&&_query.isEmpty&&mounted&&
          ModalRoute.of(context)?.isCurrent==true&&
          WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed){
        unawaited(_loadNearby());
      }
    });
    final initial = widget.initialInviteCode;
    if (initial != null && initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _previewAndRedeem(initial);
      });
    }
  }

  @override
  void dispose() {
    _generation++;
    _nearbyGeneration++;
    _nearbyTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.paused||state==AppLifecycleState.detached){
      ++_nearbyGeneration;
      if(mounted)setState((){_nearby=const [];_nearbyBusy=false;});
    }else if(state==AppLifecycleState.resumed&&_nearbyEnabled){
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(mounted&&_query.isEmpty&&ModalRoute.of(context)?.isCurrent==true)
          unawaited(_loadNearby());
      });
    }
  }

  Future<void> _loadNearby({bool userInitiated=false}) async {
    if(!mounted||_nearbyBusy||_nearbySending.isNotEmpty||_query.isNotEmpty||
        (!_nearbyEnabled&&!userInitiated))return;
    final serial=++_nearbyGeneration;
    setState((){_nearbyBusy=true;_nearby=const [];_nearbyMessage=null;_nearbyLimited=false;});
    bool valid()=>mounted&&serial==_nearbyGeneration&&_query.isEmpty&&
      ModalRoute.of(context)?.isCurrent==true;
    try{
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(owner==null)throw const FormatException('Sign in required.');
      if(!await _gps.granted(request:userInitiated)){
        if(valid())setState((){
          _nearbyEnabled=false;
          _nearbyMessage='Allow device location to find nearby people.';
        });
        return;
      }
      if(!valid())return;
      _nearbyEnabled=true;
      final position=await _gps.current();
      if(!valid()||WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed||
          await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      // Maintain an already-confirmed Everyone share while this screen is in use.
      // Searching alone must NEVER create a grant or enable public sharing.
      try{
        final cap=await _location.capabilities();
        if(cap.global.allowsAudience('everyone')){
          final shares=await _location.shares();
          final now=DateTime.now();
          if(valid()&&WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed&&
              await OrbitIdentityClient.instance.currentLocalSocialOwner()==owner&&
              shares.any((s)=>s.active&&s.audienceType=='everyone')&&
              position.accuracy.isFinite&&position.accuracy>=0&&position.accuracy<=500&&
              now.difference(position.timestamp)<=const Duration(seconds:90)&&
              !position.timestamp.isAfter(now.add(const Duration(seconds:15)))&&
              (cap.global.activity!='While moving'||(position.speed.isFinite&&position.speed>=1))){
            if(valid()&&await _gps.granted()&&valid()){
              await _location.sample(latitude:position.latitude,longitude:position.longitude,
                accuracy:position.accuracy,observedAt:position.timestamp,speed:position.speed);
            }
          }
        }
      }catch(_){/* Existing share remains governed by its server expiry and consent. */}
      if(!valid()||WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed||
          await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      final result=await _repo.nearby(latitude:position.latitude,longitude:position.longitude);
      if(!valid()||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      if(valid())setState((){
        // A fresh server result can reintroduce a person after a request is cancelled.
        _nearbySent.removeWhere((id)=>result.people.any((p)=>p.id==id));
        _nearby=result.people;_nearbyLimited=result.limited;
        _nearbyMessage=result.people.isEmpty
          ?(result.limited?'No matches in this limited search. Try again.':
            'No discoverable people within approximately 10 km right now.')
          :null;
      });
    }catch(_){
      if(valid())setState(()=>_nearbyMessage='Nearby search could not be verified. Please try again.');
    }finally{
      if(mounted&&serial==_nearbyGeneration)setState(()=>_nearbyBusy=false);
    }
  }

  Future<void> _openDiscoverySettings() async {
    await Navigator.of(context).push<void>(
      AppFadeSlidePageRoute<void>(builder: (_) =>
        OrbitDiscoveryPreferencesScreen(repository: _repo)));
    if(mounted&&_nearbyEnabled)await _loadNearby();
  }

  void _onQuery(String value) {
    _debounce?.cancel();
    final next = value.trim();
    ++_nearbyGeneration;
    setState(() { _query = next; _results = const []; _hasMore = false; _error = null;
      _nearby=const [];_nearbyBusy=false; });
    if(next.isEmpty&&_nearbyEnabled)unawaited(_loadNearby());
    final serial = ++_generation;
    if (next.length >= 2) {
      _debounce = Timer(const Duration(milliseconds: 350),
        () => _load(serial, reset: true));
    }
  }

  Future<void> _load(int serial, {bool reset = false}) async {
    if (!mounted || serial != _generation || _query.length < 2 ||
        (_loading && !reset)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final result = await _repo.search(_query, page: reset ? 1 : _page + 1);
      if (!mounted || serial != _generation) return;
      setState(() {
        final next = reset ? <OrbitPerson>[] : List<OrbitPerson>.of(_results);
        final known = next.map((e) => e.id).toSet();
        next.addAll(result.items.where((e) => known.add(e.id)));
        _results = next;
        _page = result.page;
        _hasMore = result.hasMore;
      });
    } catch (_) {
      if (mounted && serial == _generation) {
        setState(() => _error = 'Search is unavailable. Please reconnect and retry.');
      }
    } finally {
      if (mounted && serial == _generation) { setState(() => _loading = false); }
    }
  }

  Future<void> _person(OrbitPerson person) async {
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder: (_) => OrbitPersonScreen(person: person, repository: _repo)));
    if (mounted && _query.length >= 2) _load(++_generation, reset: true);
    else if(mounted&&_nearbyEnabled)await _loadNearby();
  }

  Future<void> _openNearbyPerson(NearbyPerson nearby) async {
    final id = nearby.id;
    if (id == null || id.isEmpty) return;
    try {
      // Revalidate relationship/discoverability on the server before opening.
      final person = await _repo.preview(id);
      if (!mounted) return;
      await _person(person);
    } catch (_) {
      if (mounted) _notice('This person is no longer discoverable.');
    }
  }

  Future<void> _sendNearbyRequest(NearbyPerson nearby) async {
    final id=nearby.id;
    if(!mounted || id==null || id.isEmpty ||
        _nearbySending.contains(id) || _nearbySent.contains(id))return;
    setState(()=>_nearbySending.add(id));
    try {
      // The authenticated request endpoint rechecks current recipient
      // permissions, blocks, pending requests and rate limits.
      await _repo.sendRequest(id);
      if(!mounted)return;
      setState(()=>_nearbySent.add(id));
      _notice('Friend request sent.');
    } on OrbitIdentityException catch(e) {
      if(!mounted)return;
      final message=switch(e.statusCode){
        404 || 403 => 'This person is not accepting friend requests or is unavailable.',
        409 => 'A friendship or pending request already exists. Check Friend Requests.',
        429 => 'Friend request limit reached. Please try again later.',
        401 => 'Please sign in again to send a friend request.',
        _ => 'Could not confirm the friend request. Check Friend Requests or retry.',
      };
      _notice(message);
    } catch (_) {
      if(mounted)_notice('Could not confirm the friend request. Check Friend Requests or retry.');
    } finally {
      if(mounted)setState(()=>_nearbySending.remove(id));
    }
  }

  List<NearbyPerson> get _verifiedNearbyPeople =>
      (_nearbyEnabled?_nearby:widget.nearbyPeople).where((person) =>
          person.id != null && person.id!.isNotEmpty &&
          !_nearbySent.contains(person.id) && person.distance.trim().isNotEmpty).toList(growable: false);

  Future<String?> _ask(String title, String hint) =>
      showOrbitPopupModal<String>(
        context: context,
        barrierDismissible: true,
        builder: (_) => _OrbitInviteEntryPopup(title: title, hint: hint),
      );

  void _notice(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _link() async {
    try {
      final data = await _repo.createInvite();
      final url = data['invite_url'] as String?;
      if (url == null || !mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.white,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Friend Invitation', style: TextStyle(
                fontSize: 20, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              const Text('Scan this QR code or share the private link. It can only be redeemed once and expires in seven days.'),
              const SizedBox(height: 20),
              Center(child: QrImageView(data: url, version: QrVersions.auto,
                size: 220, backgroundColor: Colors.white)),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () async => Share.share(url, subject: 'Orbit friend invitation'),
                icon: const Icon(Icons.ios_share), label: const AppGradientActionLabel('Share invitation')),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      );
    } catch (_) {
      if (mounted) _notice('Could not create an invitation. Try again.');
    }
  }


  Future<void> _previewAndRedeem(String tokenOrLink) async {
    try {
      final code = _repo.invitationCode(tokenOrLink);
      final data = await _repo.previewInvite(code);
      if (!mounted) return;
      final who = data['display_name'] as String? ??
          data['username'] as String? ?? 'this person';
      final accepted = await confirmOrbitSocialAction(
        context,
        title: 'Friend invitation',
        description: 'Send a friend request to $who? This does not grant location or Circle access.',
        confirmation: 'Send request',
      barrierDismissible: true,
      );
      if (accepted != true) return;
      await _repo.redeemInvite(code);
      if (mounted) _notice('Friend request sent.');
    } catch (_) {
      if (mounted) _notice('Invitation unavailable, expired or already used.');
    }
  }

  Future<void> _redeem() async {
    final code = await _ask('Enter invitation code', 'Paste code or Orbit link');
    if (code == null || code.isEmpty) return;
    await _previewAndRedeem(code);
  }

  Future<void> _scanQr() async {
    final code = await Navigator.of(context).push<String>(
      AppFadeSlidePageRoute<String>(builder: (_) =>
        OrbitFriendQrScanScreen(repository: _repo)),
    );
    if (!mounted || code == null) return;
    await _previewAndRedeem(code);
  }

  Future<void> _matchSelected(String type, String value) async {
    if (!mounted) return;
    final accepted = await confirmOrbitSocialAction(
      context,
      title: 'Match this contact?',
      description: 'Only the one selected address or number will be checked against people who opted in. Orbit will not upload your address book.',
      confirmation: 'Find friend',
      barrierDismissible: true,
    );
    if (accepted != true) return;
    try {
      final matches = await _repo.matchContacts([
        {'type': type, 'value': value},
      ]);
      if (!mounted) return;
      if (matches.isEmpty) {
        _notice('No opted-in contact matched. Search by name instead.');
      } else {
        await _person(matches.first);
      }
    } catch (_) {
      if (mounted) _notice('Contact matching failed. You can search by name.');
    }
  }

  Future<void> _pickContact() async {
    try {
      final choice = await OrbitContactPicker().pick();
      if (!mounted) return;
      if (choice == null) {
        _notice('No eligible contact selected. You can search by name or enter a contact manually.');
        return;
      }
      await _matchSelected(choice.type, choice.value);
    } catch (_) {
      if (mounted) _notice('Contacts permission unavailable. Manual search still works.');
    }
  }

  Future<void> _matchContact() async {
    final contact = await _ask('Find a contact', 'Email or +country-code phone');
    if (contact == null || contact.isEmpty) return;
    final validEmail = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(contact);
    final phone = contact.replaceAll(RegExp(r'[\s().-]'), '');
    final validPhone = RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(phone);
    if (!validEmail && !validPhone) {
      if (mounted) _notice('Enter a valid email or international phone number.');
      return;
    }
    await _matchSelected(validEmail ? 'email' : 'phone',
        validEmail ? contact.trim().toLowerCase() : phone);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20,20,20,12),
          child: OrbitSearchableHeader(
                  compactTitle: true,
            title: 'Find Friends',
            placeholder: 'Search by name or username',
            controller: _search,
            onQueryChanged: _onQuery,
            onBack: () => Navigator.of(context).maybePop(),
            trailingActions: <Widget>[
              AppCircularIconButton(
                semanticLabel: 'Friend discovery settings',
                icon: Icons.manage_accounts_outlined,
                iconSize: 24,
                iconColor: AppColors.primaryEnd,
                iconGradient: AppColors.primaryGradient,
                size: 40,
                onPressed: _openDiscoverySettings,
              ),
            ],
          )),
        Expanded(child: ListView(
          padding: const EdgeInsets.symmetric(horizontal:20,vertical:8),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            if (_query.isEmpty) ...[
              AppActionRow(
                leadingIcon: Icons.link_outlined,
                iconBackgroundColor: const Color(0xFFF2EAFE),
                leadingIconColor: const Color(0xFF7C3AED),
                title: 'Invite by Link', onTap: _link),
              const SizedBox(height:10),
              AppActionRow(
                leadingIcon: Icons.qr_code_scanner_outlined,
                iconBackgroundColor: const Color(0xFFF2EAFE),
                leadingIconColor: const Color(0xFF7C3AED),
                title: 'Enter Invite Code', onTap: _redeem),
              const SizedBox(height:10),
              AppActionRow(
                leadingIcon: Icons.qr_code_scanner_outlined,
                iconBackgroundColor: const Color(0xFFF2EAFE),
                leadingIconColor: const Color(0xFF7C3AED),
                title: 'Scan Invite QR', onTap: _scanQr),
              const SizedBox(height:10),
              AppActionRow(
                leadingIcon: Icons.contact_page_outlined,
                iconBackgroundColor: const Color(0xFFF2EAFE),
                leadingIconColor: const Color(0xFF7C3AED),
                title: 'Select Contact (optional)', onTap: _pickContact),
              const SizedBox(height:10),
              AppActionRow(
                leadingIcon: Icons.contacts_outlined,
                iconBackgroundColor: const Color(0xFFF2EAFE),
                leadingIconColor: const Color(0xFF7C3AED),
                title: 'Find by Contact (optional)', onTap: _matchContact),
              const SizedBox(height: 20),
              // Original Invite People screen's Nearby People section:
              // same typography, spacing, image rows, divider and add icon.
              const Text(
                'Near By People',
                key: Key('find_friends_nearby_heading'),
                style: TextStyle(
                  fontFamily: AppTypography.fontFamily,
                  fontFamilyFallback: <String>[
                    'Noto Color Emoji',
                    'Apple Color Emoji',
                    'Segoe UI Emoji',
                  ],
                  fontSize: 18,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F1724),
                ),
              ),
              const SizedBox(height: 8),
              if (_nearbyBusy)
                const Center(child: Padding(padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator()))
              else if (_verifiedNearbyPeople.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    _nearbyMessage ?? 'Find opted-in Orbit users near you using approximate location. Searching does not start location sharing.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: AppTypography.fontFamily,
                      fontSize: 13,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                )
              else
                ListView.separated(
                  key: const Key('find_friends_nearby_list'),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemCount: _verifiedNearbyPeople.length,
                  itemBuilder: (context, index) {
                    final nearby = _verifiedNearbyPeople[index];
                    return NearbyPersonTile(
                      tileKey: Key('find_friends_nearby_person_${nearby.id}'),
                      person: nearby,
                      addButtonKey: Key('find_friends_nearby_add_${nearby.id}'),
                      enabled: !_nearbySending.contains(nearby.id),
                      sending: _nearbySending.contains(nearby.id),
                      onPersonTap: () => _openNearbyPerson(nearby),
                      onAdd: () => unawaited(_sendNearbyRequest(nearby)),
                    );
                  },
                  separatorBuilder: (context, index) => const Padding(
                    padding: EdgeInsets.only(left: 60),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: Color(0xFFD8D8D8),
                    ),
                  ),
                ),
              if(!_nearbyBusy)TextButton(onPressed:()=>_loadNearby(userInitiated:true),
                child:AppGradientActionLabel(_nearbyEnabled?'Refresh nearby people':'Find nearby people')),
              if(_nearbyLimited&&_verifiedNearbyPeople.isNotEmpty)
                const Text('Showing a limited set of nearby matches.',textAlign:TextAlign.center,
                  style:TextStyle(fontFamily:AppTypography.fontFamily,fontSize:12,color:Color(0xFF94A3B8))),
            ] else if (_query.length < 2)
              const Padding(padding:EdgeInsets.all(16),
                child: Text('Enter at least two characters.')),
            if (_loading) const Center(child: Padding(
              padding: EdgeInsets.all(18), child: CircularProgressIndicator())),
            if (_error != null) ...[
              Text(_error!,textAlign:TextAlign.center),
              TextButton(onPressed: () => _load(_generation,reset:true),
                child: const AppGradientActionLabel('Try again')),
            ],
            if (!_loading && _error == null && _query.length >= 2 && _results.isEmpty)
              const Padding(padding: EdgeInsets.all(18),
                child: Text('No matching people found.',textAlign:TextAlign.center)),
            for (final person in _results) ...[
              FavoritePersonTile(
                data: FavoritePersonData(
                  id: person.id, name: person.name,
                  status: person.username.isEmpty ? 'Orbit user' : '@${person.username}',
                  imagePath: '',avatarMediaId:person.avatarMediaId,isFavorite:false),
                onTap: () => _person(person),onFavoritePressed: () {},
                showFavoriteAction: false),
              const SizedBox(height:10),
            ],
            if (_hasMore) Center(child: TextButton(
              onPressed: _loading ? null : () => _load(_generation),
              child: const AppGradientActionLabel('Load more'))),
          ],
        )),
      ])),
    );
  }
}

 
/// Owns the text controller for the full lifetime of the popup's outgoing
/// transition. Disposing in _ask() after pop() is too early for showGeneralDialog.
class _OrbitInviteEntryPopup extends StatefulWidget {
  const _OrbitInviteEntryPopup({required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  State<_OrbitInviteEntryPopup> createState() => _OrbitInviteEntryPopupState();
}

class _OrbitInviteEntryPopupState extends State<_OrbitInviteEntryPopup> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OrbitPopupModal(
        title: widget.title,
        showCloseButton: true,
        content: AppTextField(
          controller: _controller,
          hintText: widget.hint,
          textInputAction: TextInputAction.done,
        ),
        primaryAction: OrbitPopupPrimaryButton(
          label: 'Continue',
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
        ),
        secondaryAction: OrbitPopupTextButton(
          label: 'Cancel',
          onPressed: () => Navigator.of(context).pop(),
        ),
      );
}
