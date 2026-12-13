import '../../../core/orbit_read_failure.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:flutter/semantics.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/app_screen_header.dart';
import '../../../core/widgets/app_primary_button.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../../auth/presentation/screens/orbit_sessions_screen.dart';
import '../../check_in/data/orbit_check_in_repository.dart';
import '../../circles/presentation/screens/orbit_live_circles_screen.dart';
import '../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../../friends/presentation/screens/orbit_friend_requests_screen.dart';
import '../../friends/presentation/screens/orbit_live_friends_screen.dart';
import '../../messaging/presentation/orbit_messaging_navigation.dart';
import '../../moments/data/orbit_moment_repository.dart';
import '../../moments/presentation/screens/orbit_live_moment_viewer.dart';
import '../../moments/presentation/screens/orbit_live_moment_notifications_screen.dart';
import '../../ping/data/orbit_ping_repository.dart';
import '../../ping/presentation/navigation/orbit_ping_navigation.dart';
import '../../plans/data/orbit_plan_repository.dart';
import '../../plans/presentation/screens/orbit_live_plan_detail_screen.dart';
import '../data/orbit_notification_repository.dart';
import '../../sos/data/orbit_sos_repository.dart';
import '../../sos/presentation/screens/orbit_live_sos_incident_screen.dart';
import '../../sos/presentation/screens/orbit_live_sos_contacts_screen.dart';
import '../../circles/data/orbit_circle_repository.dart';
import '../../circles/presentation/screens/orbit_live_circle_detail_screen.dart';

/// The existing Orbit white surface, header and notification ListTile style.
/// No fabricated content, persisted targets, automatic "delivered" receipt,
/// or notification-derived grant to a private feature.
class OrbitLiveNotificationsScreen extends StatefulWidget {
  const OrbitLiveNotificationsScreen({super.key,this.repository,this.identity});
  final OrbitIdentityClient? identity;
  final OrbitNotificationRepository? repository;
  @override
  State<OrbitLiveNotificationsScreen> createState()=>
      _OrbitLiveNotificationsScreenState();
}
class _OrbitLiveNotificationsScreenState
    extends State<OrbitLiveNotificationsScreen> with WidgetsBindingObserver {
  late final OrbitIdentityClient _identity=widget.identity??OrbitIdentityClient.instance;
  late final OrbitNotificationRepository _repo=
      widget.repository??OrbitNotificationRepository(identity:_identity);
  final OrbitMomentRepository _moments=OrbitMomentRepository();
  final OrbitPingRepository _pings=OrbitPingRepository();
  final OrbitCheckInRepository _checkins=OrbitCheckInRepository();
  final OrbitPlanRepository _plans=OrbitPlanRepository();
  final OrbitSosRepository _sos=OrbitSosRepository();
  final OrbitCircleRepository _circles=OrbitCircleRepository();
  final List<OrbitNotificationItem> _items=[];
  String? _cursor,_owner,_error;
  bool _loading=true,_more=false,_opening=false;
  int _epoch=0;

  @override
  void initState(){
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }
  @override
  void dispose(){

    ++_epoch;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed)unawaited(_verifyOwner());
    // Retain the mounted notification list. Refresh remains user initiated.
  }

  Future<void> _verifyOwner() async {
    final before=_owner;
    final current=await _identity.currentLocalSocialOwner();
    if(!mounted||_owner!=before)return;
    if(current!=before){
      ++_epoch;
      setState((){_items.clear();_cursor=null;_owner=null;_error=null;});
      await _load();
    }else if(before==null&&!_loading){await _load();}
  }

  Future<void> _load({bool pull=false}) async {
    final serial=++_epoch;
    if(mounted)setState((){_error=null;_more=false;
      if(!pull)_loading=_items.isEmpty;
    });
    try{
      final owner=await _identity.currentLocalSocialOwner();
      if(owner==null)throw OrbitIdentityException('Sign in to view notifications.',401);
      final page=await _repo.page();
      if(!mounted || serial!=_epoch)return;
      if(await _identity.currentLocalSocialOwner()!=owner) {
        throw OrbitIdentityException('Account changed.',401);
      }
      if(mounted&&serial==_epoch){
        setState((){
          _owner=owner;
          _items..clear()..addAll(page.items);
          _cursor=page.nextCursor;
          _loading=false;
        });
      }
    }catch(error){
      if(mounted&&serial==_epoch){
        if(orbitTemporaryReadFailure(error)&&_items.isNotEmpty){setState(()=>_loading=false);return;}
        setState((){
          _items.clear();_cursor=null;_owner=null;_loading=false;
          _error='Notifications are unavailable. Check your connection and retry.';
        });
      }
    }
  }
  Future<void> _loadMore() async {
    final cursor=_cursor,owner=_owner;
    if(cursor==null||_more||owner==null||_loading)return;
    final serial=_epoch;
    setState(()=>_more=true);
    try{
      final page=await _repo.page(cursor:cursor);
      final current=await _identity.currentLocalSocialOwner();
      if(!mounted||serial!=_epoch||_owner!=owner)return;
      if(current!=owner)throw OrbitIdentityException('Account changed.',401);
      final known=_items.map((e)=>e.id).toSet();
      setState((){
        _items.addAll(page.items.where((e)=>known.add(e.id)));
        _cursor=page.nextCursor;_error=null;
      });
    }catch(error){
      if(mounted&&serial==_epoch){
        if(error is OrbitIdentityException &&
          const {401,403,404,409,410,503}.contains(error.statusCode)){
          setState((){_items.clear();_cursor=null;_owner=null;
            _error='Notifications are unavailable. Check your connection and retry.';});
        }else{
          setState(()=>_error='Could not load older notifications.');
        }
      }
    }finally{
      if(mounted&&serial==_epoch)setState(()=>_more=false);
    }
  }

  Future<void> _markAll() async {
    if(_opening||_loading||_owner==null)return;
    _opening=true;
    try{
      if(await _identity.currentLocalSocialOwner()!=_owner)return;
      await _repo.markAllRead();
      if(mounted)await _load();
    }catch(_){
      _message('Could not mark notifications read. Please retry.');
    }finally{_opening=false;}
  }

  void _message(String message) {
    if(!mounted)return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content:Text(message)));
  }

  Future<void> _open(OrbitNotificationItem item) async {
    if(_opening)return;
    _opening=true;
    try{
      final owner=_owner,serial=_epoch;
      Future<bool> authorized() async {
        final current=await _identity.currentLocalSocialOwner();
        return mounted&&serial==_epoch&&_owner==owner&&current==owner&&owner!=null;
      }
      if(!await authorized()||!_items.any((n)=>n.id==item.id)){
        throw StateError('Session changed.');
      }
      if(item.category=='moments'){
        // The shared M14 notice intentionally omits the private audience
        // context. Obtain it from the existing M7 current-ACL inbox.
        final rows=await _moments.notifications();
        final matches=rows.where((row)=>row['moment_id']==item.targetId &&
            row['context_id'] is String).toList();
        if(matches.isEmpty)throw StateError('Moment no longer available.');
        final legacy=matches.first;
        final moment=await _moments.notificationMoment(
          item.targetId,legacy['context_id'] as String);
        final author=await _moments.name(moment.creatorId);
        await _repo.markRead(item.id);
        try {await _moments.markNotificationRead(legacy['id'] as String);}
        catch(_){} // Unified read receipt was already acknowledged.
        if(!await authorized())return;
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder:(_)=>OrbitLiveMomentViewer(
            moment:moment,repository:_moments,author:author)));
      }else if(item.category=='sos'&&['sos.contact_requested','sos.contact_accepted'].contains(item.type)){
        await _repo.markRead(item.id);
        if(!await authorized())return;
        await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>OrbitLiveSosContactsScreen(repository:_sos,initialContactId:item.targetId)));
      }else if(item.category=='sos'){
        await _sos.incident(item.targetId);
        await _repo.markRead(item.id);
        if(!await authorized())return;
        await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>OrbitLiveSosIncidentScreen(incidentId:item.targetId,repository:_sos)));
      }else if(item.category=='pings'){
        final ping=await _pings.detail(item.targetId);
        await _repo.markRead(item.id);
        if(!await authorized())return;
        await OrbitPingNavigation.showIncoming(context,ping,repository:_pings);
      }else if(item.category=='plans'){
        // A private notification is not a read grant. Verify the Plan on
        // the server before acknowledging or routing to its detail screen.
        await _plans.detail(item.targetId);
        await _repo.markRead(item.id);
        if(!await authorized())return;
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder:(_)=>OrbitLivePlanDetailScreen(planId:item.targetId)));
      }else if(item.category=='check_ins'){
        final checkin=await _checkins.detail(item.targetId);
        await _repo.markRead(item.id);
        if(!await authorized())return;
        await showOrbitCircleSheet<void>(
          context:context,title:'Check-In',
          builder:(sheet)=>Column(
            mainAxisSize:MainAxisSize.min,
            crossAxisAlignment:CrossAxisAlignment.start,
            children:[
              Text(checkin.creatorName,
                style:const TextStyle(fontWeight:FontWeight.w600)),
              const SizedBox(height:12),
              Text(checkin.label,style:AppTypography.body),
              const SizedBox(height:12),
              Text('Visible while current sharing permissions allow it.',
                style:AppTypography.bodyMuted),
              const SizedBox(height:14),
              AppPrimaryButton(label:'Close',
                onPressed:()=>Navigator.of(sheet).pop()),
            ]));
      }else {
        // Server read mutation rechecks the target's live ACL first; each
        // destination also obtains its own fresh authenticated data.
        await _repo.markRead(item.id);
        if(!await authorized())return;
        switch(item.category){
          case 'messages':
            final destination=item.destinationId;
            if(destination!=null&&item.destinationKind=='direct_chat'){
              String name='Orbit member';
              try{name=await _moments.name(destination);}catch(_){}
              if(!await authorized())return;
              await OrbitMessagingNavigation.openDirect(context,peerId:destination,peerName:name);
            }else if(destination!=null&&item.destinationKind=='circle_chat'){
              final circle=await _circles.detail(destination);
              if(!await authorized())return;
              await OrbitMessagingNavigation.openCircle(context,circleId:destination,circleName:circle.name);
            }else{
              await OrbitMessagingNavigation.openList(context);
            }
            break;
          case 'friends':
            await Navigator.of(context).push<void>(MaterialPageRoute(
              builder:(_)=>item.type=='friend.accepted'
                ?const OrbitLiveFriendsScreen()
                :const OrbitFriendRequestsScreen(initialDirection:'incoming')));
            break;
          case 'circles':
            await Navigator.of(context).push<void>(MaterialPageRoute(
              builder:(_)=>item.destinationKind=='circle'&&item.destinationId!=null
                ?OrbitLiveCircleDetailScreen(circleId:item.destinationId!)
                :OrbitLiveCirclesScreen(showIncomingOnOpen:item.type=='circle.invited')));
            break;
          case 'security':
            await Navigator.of(context).push<void>(MaterialPageRoute(
              builder:(_)=>const OrbitSessionsScreen()));
            break;
          default:throw StateError('Unsupported notification.');
        }
      }
      if(mounted)await _load();
    }catch(_){
      _message('This notification is no longer available or accessible.');
      if(mounted)await _load();
    }finally{_opening=false;}
  }

  /// Only display groups; canonical notices stay intact in _items.
  List<({OrbitNotificationItem item,int count,bool unread,List<OrbitNotificationItem> members})> _rows() {
    final result=<({OrbitNotificationItem item,int count,bool unread,List<OrbitNotificationItem> members})>[];
    final keys=<String,int>{};
    for(final item in _items){
      final key=item.groupKey;
      final existing=key==null?null:keys[key];
      if(existing!=null){
        final first=result[existing];
        final delta=first.item.createdAt.difference(item.createdAt).abs();
        if(delta<=const Duration(minutes:10)){
          result[existing]=(
            item:first.item,count:first.count+1,
            unread:first.unread||!item.read,
            members:[...first.members,item],
          );
          continue;
        }
      }
      if(key!=null)keys[key]=result.length;
      result.add((item:item,count:1,unread:!item.read,members:[item]));
    }
    return result;
  }

  Future<void> _openGrouped(
      List<OrbitNotificationItem> members) async {
    if(members.isEmpty||!mounted)return;
    if(members.length==1){
      await _open(members.first);
      return;
    }
    final selected=await showOrbitCircleSheet<OrbitNotificationItem>(
      context:context,
      title:'Notification updates',
      builder:(sheet)=>ConstrainedBox(
        constraints:const BoxConstraints(maxHeight:380),
        child:ListView.separated(
          shrinkWrap:true,
          itemCount:members.length,
          separatorBuilder:(_,_)=>const SizedBox(height:10),
          itemBuilder:(_,index){
            final item=members[index];
            return Semantics(
              button:true,enabled:true,
              label:"${item.category=='security'?'Account security. ':''}${item.title}. ${item.read?'Read. ':'Unread. '}${item.body}",
              onTap:()=>Navigator.of(sheet).pop(item),
              child:ExcludeSemantics(child:Material(
              color:AppColors.white,borderRadius:BorderRadius.circular(18),clipBehavior:Clip.antiAlias,
              child:ListTile(
              contentPadding:const EdgeInsets.symmetric(vertical:8,horizontal:12),
              leading:CircleAvatar(backgroundColor:_categoryColor(item.category).withValues(alpha:0.10),
                child:Icon(_icon(item.category),color:_categoryColor(item.category))),
              title:Text(item.title,style:AppTypography.body),
              subtitle:Text(item.body,style:AppTypography.bodyMuted),
              trailing:Icon(item.read?Icons.check_rounded:
                  Icons.circle,size:item.read?18:8,
                  color:AppColors.primaryEnd),
              onTap:()=>Navigator.of(sheet).pop(item),
            ))),
            );
          },
        ),
      ),
    );
    if(selected!=null && mounted)await _open(selected);
  }

  IconData _icon(String category)=>switch(category){
    'sos'=>Icons.health_and_safety_outlined,
    'moments'=>Icons.photo_camera_outlined,
    'pings'=>Icons.bolt_rounded,
    'check_ins'=>Icons.favorite_border_rounded,
    'messages'=>Icons.chat_bubble_outline_rounded,
    'friends'=>Icons.people_outline_rounded,
    'circles'=>Icons.groups_outlined,
    'plans'=>Icons.event_note_outlined,
    'security'=>Icons.shield_outlined,
    _=>Icons.notifications_none_rounded,
  };

  Color _categoryColor(String category)=>switch(category){
    'sos'=>const Color(0xFFE72E70),
    'moments'=>const Color(0xFF169B62),
    'friends'||'circles'=>const Color(0xFF3976E8),
    _=>AppColors.primaryEnd,
  };
  String _age(DateTime value){
    final elapsed=DateTime.now().difference(value);
    if(elapsed.inMinutes<1)return 'Just now';
    if(elapsed.inHours<1)return '${elapsed.inMinutes}m ago';
    if(elapsed.inDays<1)return '${elapsed.inHours}h ago';
    return '${elapsed.inDays}d ago';
  }

  @override
  Widget build(BuildContext context){
    final visible=_rows();
    return Scaffold(
    backgroundColor:AppColors.background,
    body:SafeArea(child:Padding(
      padding:const EdgeInsets.fromLTRB(20,20,20,12),
      child:Column(children:[
        const AppScreenHeader(title:'Notifications',prominent:true),
        if(_items.any((n)=>!n.read))
          Align(alignment:Alignment.centerRight,
            child:TextButton(onPressed:()=>unawaited(_markAll()),
              child:const AppGradientActionLabel('Mark all read'))),
        const SizedBox(height:18),
        Expanded(child:_loading
          ?const Center(child:CircularProgressIndicator(
              color:AppColors.primaryEnd))
          :_error!=null&&_items.isEmpty
            ?Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
              Text(_error!,textAlign:TextAlign.center,
                style:AppTypography.bodyMuted),
              TextButton(onPressed:()=>unawaited(_load()),
                child:const AppGradientActionLabel('Try again')),
              // An older server may still expose the original M7 inbox.
              // Keep it accessible until the additive M14 backend deploys.
              TextButton(
                onPressed:()=>Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder:(_)=>const OrbitLiveMomentNotificationsScreen())),
                child:const AppGradientActionLabel('Moment notifications')),
            ]))
          :_items.isEmpty && _cursor==null
            ?RefreshIndicator(onRefresh:()=>_load(pull:true),child:CustomScrollView(
              physics:const AlwaysScrollableScrollPhysics(),slivers:[SliverFillRemaining(hasScrollBody:false,
                child:Center(child:Text('No notifications',style:AppTypography.bodyMuted)))]))
            :RefreshIndicator(
              onRefresh:()=>_load(pull:true),
              child:ListView.separated(
                physics:const AlwaysScrollableScrollPhysics(),
                itemCount:visible.length+(_cursor==null?0:1),
                separatorBuilder:(_,_)=>const SizedBox(height:10),
                itemBuilder:(context,index){
                  if(index==visible.length){
                    return TextButton(
                      onPressed:_more?null:()=>unawaited(_loadMore()),
                      child:AppGradientActionLabel(_more?'Loading…':'Load more'));
                  }
                  final group=visible[index];
                  final item=group.item;
                  final enlarged=MediaQuery.textScalerOf(context).scale(1)>1.5;
                  final title=item.category=='security'
                    ?'Account security · ${item.title}'
                    :item.title;
                  final readLabel=group.unread?'Unread. ':'Read. ';
                  final updatesLabel=group.count>1?'${group.count} updates. ':'';
                  return Semantics(
                    button:true,enabled:true,
                    sortKey:OrdinalSortKey(index.toDouble()),
                    label:'$title. $readLabel$updatesLabel${item.body}',
                    onTap:()=>unawaited(_openGrouped(group.members)),
                    child:ExcludeSemantics(child:Material(
                    color:AppColors.white,borderRadius:BorderRadius.circular(18),clipBehavior:Clip.antiAlias,
                    child:ListTile(
                    contentPadding:const EdgeInsets.symmetric(vertical:8,horizontal:12),
                    leading:CircleAvatar(backgroundColor:_categoryColor(item.category).withValues(alpha:0.10),
                      child:Icon(_icon(item.category),color:_categoryColor(item.category))),
                    title:Text(group.count==1?title:
                      '$title · ${group.count} updates',
                      style:AppTypography.body,
                      maxLines:enlarged?null:2,
                      overflow:enlarged?TextOverflow.visible:TextOverflow.ellipsis),
                    subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
                      Text(item.body,style:AppTypography.bodyMuted,
                        maxLines:enlarged?null:3,
                        overflow:enlarged?TextOverflow.visible:TextOverflow.ellipsis),
                      const SizedBox(height:4),Text(_age(item.createdAt),style:AppTypography.bodyMuted.copyWith(fontSize:11)),
                    ]),
                    trailing:Row(mainAxisSize:MainAxisSize.min,children:[
                      if(group.unread)const Icon(Icons.circle,
                        size:8,color:AppColors.primaryEnd),
                      const SizedBox(width:6),
                      const Icon(Icons.chevron_right_rounded),
                    ]),
                    onTap:()=>unawaited(_openGrouped(group.members)),
                  ))),
                  );
                },
              ),
            )),
      ]),
    )),
  );
  }
}
