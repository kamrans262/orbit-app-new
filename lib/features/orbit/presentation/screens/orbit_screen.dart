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
import '../../../friends/data/orbit_social_repository.dart';
import '../../../friends/presentation/screens/orbit_person_screen.dart';
import '../../../moments/presentation/screens/orbit_live_moments_screen.dart';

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

  /// Uses the original Orbits draggable sheet and navigation; no demo people.
  factory OrbitScreen.live({ValueChanged<int>? onTabSelected,
    VoidCallback? onAddPressed,bool managedTabs=false,String? focusUserId})=>OrbitScreen(
    people:const [],gifts:const [],liveMode:true,managedTabs:managedTabs,focusUserId:focusUserId,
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
      gifts: const <OrbitGiftData>[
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
      ],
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

class _OrbitScreenState extends State<OrbitScreen> {
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  final TextEditingController _messageController = TextEditingController();

  OrbitPersonData? _selectedPerson;
  List<OrbitPersonData> _authorizedPeople=const [];
  List<OrbitLocationMarker> _authorizedMarkers=const [];
  Map<String,Uint8List> _authorizedAvatars=const {};
  final Set<String> _authorizedIds={};
  bool _expandedContent = false;
  double _collapsedFraction = 0.30;
  double _expandedTargetFraction = 0.56;
  double _maxExpandedFraction = 0.86;

  @override
  void initState() {
    super.initState();
    if(!widget.managedTabs)SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
    );
  }

  @override
  void dispose() {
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
            _expandedTargetFraction = (470 / constraints.maxHeight)
                .clamp(0.54, 0.78)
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
                    onMarkersChanged:_receiveAuthorizedMarkers,
                    onAvatarsChanged:_receiveAuthorizedAvatars,
                    onPersonPressed:(id)=>unawaited(_openLivePerson(id)),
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
                        people: widget.liveMode?_authorizedPeople:widget.people,
                        showCheckIn:true,
                        gifts: widget.gifts,
                        selectedPerson: _selectedPerson,
                        messageController: _messageController,
                        onPersonPressed: _selectPerson,
                        onCheckInPressed: _openCheckIn,
                        onCameraPressed: widget.onCameraPressed,
                        onSendPressed: _sendMessage,
                        onGiftPressed: widget.onGiftPressed,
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
      if(_selectedPerson!=null&&!ids.contains(_selectedPerson!.id)){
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
  void _rebuildAuthorizedPeople(){
    _authorizedPeople=_authorizedMarkers.map((m)=>OrbitPersonData(
      id:m.userId,name:m.displayName??'Orbit member',imagePath:null,
      imageBytes:_authorizedAvatars[m.userId],markerX:0,markerY:0,
    )).toList(growable:false);
  }

  Future<void> _openLivePerson(String userId) async {
    if(!widget.liveMode||!_authorizedIds.contains(userId))return;
    try{
      // Real identity is resolved only after an authorized M4 person preview.
      final person=await OrbitSocialRepository().preview(userId);
      if(!mounted||!_authorizedIds.contains(userId))return;
      await Navigator.of(context).push<void>(AppFadeSlidePageRoute(
        builder:(_)=>OrbitPersonScreen(person:person)));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('This member detail is unavailable or access was revoked.')));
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
    if (notification.extent <= collapseThreshold && _expandedContent) {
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
    if(widget.liveMode){unawaited(_openLivePerson(person.id));return;}
    setState(() {
      _selectedPerson = person;
      _expandedContent = true;
      _messageController.clear();
    });
    widget.onPersonSelected(person);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_sheetController.isAttached) {
        return;
      }
      _sheetController.animateTo(
        _expandedTargetFraction,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _sendMessage() {
    final person = _selectedPerson;
    if (person == null) {
      return;
    }

    final initialMessage = _messageController.text.trim();
    if(widget.liveMode){
      // Authenticated Orbits must never open a fictional demo conversation.
      // Any typed draft remains unsent until verified encryption is ready.
      unawaited(OrbitMessagingNavigation.openDirect(context,
        peerId:person.id,peerName:person.name));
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
    required this.people,
    required this.gifts,
    required this.selectedPerson,
    required this.messageController,
    required this.onPersonPressed,
    required this.onCheckInPressed,
    required this.onCameraPressed,
    required this.onSendPressed,
    required this.onGiftPressed,
  });

  final ScrollController scrollController;
  final bool expanded;
  final bool showCheckIn;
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
          child: expanded && selectedPerson != null
              ? _ExpandedPanelContent(
                  key: ValueKey<String>('expanded-${selectedPerson!.id}'),
                  scrollController: scrollController,
                  person: selectedPerson!,
                  gifts: gifts,
                  messageController: messageController,
                  onCameraPressed: onCameraPressed,
                  onSendPressed: onSendPressed,
                  onGiftPressed: onGiftPressed,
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
                'No people in this Orbit yet.',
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
                final visibleCount = math.min(people.length, 4);
                final distributedWidth = visibleCount == 0
                    ? 82.0
                    : (constraints.maxWidth - (gap * (visibleCount - 1))) /
                          visibleCount;
                final itemWidth = people.length <= 4
                    ? math.max(82.0, distributedWidth)
                    : 82.0;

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
                    'Check in',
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
    super.key,
  });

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
            OrbitPersonAvatar(person: person),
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
        OrbitMessageActionRow(
          personName: person.name,
          controller: messageController,
          onCameraPressed: onCameraPressed,
          onSendPressed: onSendPressed,
        ),
        const SizedBox(height: 10),
        KeyedSubtree(
          key: OrbitKeys.giftGrid,
          child: OrbitGiftGrid(items: gifts, onTap: onGiftPressed),
        ),
      ],
    );
  }
}
