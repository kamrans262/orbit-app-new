import '../../../realtime/data/orbit_realtime_runtime.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import '../../../config/data/orbit_operational_hints.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../../core/widgets/app_primary_button.dart';
import '../../../../core/widgets/app_secondary_button.dart';
import '../../../orbit/presentation/screens/orbit_screen.dart';
import '../../../circles/data/orbit_circle_repository.dart';
import '../../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../../../friends/data/orbit_social_repository.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../profile/presentation/widgets/orbit_dropdown_field.dart';
import '../../data/orbit_check_in_repository.dart';
import '../../domain/models/check_in_models.dart';
import '../screens/check_in_screen.dart';

/// Original CheckInScreen, Orbit sheets and native app navigation only.
/// HTTPS feeds are never cached: a tap always reauthorizes a record.
abstract final class OrbitCheckInNavigation {
  static void message(BuildContext context,String value){
    if(!context.mounted)return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content:Text(value)));
  }

  static Future<void> openComposer(BuildContext context,
      {OrbitCheckInRepository? repository}) async {
    final repo=repository??OrbitCheckInRepository();
    var sending=false;
    try {
      if(!await repo.available()){
        message(context,'Check-In is not available. No update was shared.');
        return;
      }
      // Foreground retries, not simulated push or background delivery.
      unawaited(repo.flushPending().catchError((Object _){ }));
    }on OrbitIdentityException catch(e){
      if(e.statusCode!=null){
        message(context,e.message);
        return;
      }
      // Network unavailable: only previously approved audience may be
      // reused for an offline draft, and the server reauthorizes on replay.
    }catch(_){
      message(context,'Unable to open Check-In right now.');
      return;
    }
    if(!context.mounted)return;
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder:(screen)=>CheckInScreen.demo(
        onCheckInSent:(submission) {
          if(sending)return;
          sending=true;
          unawaited(_submit(screen,repo,submission).whenComplete((){
            sending=false;
          }));
        },
        onViewHistory:()=>unawaited(showMine(screen,repository:repo)),
        onViewFeed:()=>unawaited(showFeed(screen,repository:repo)),
      ),
    ));
  }

  static Future<void> _submit(BuildContext context,OrbitCheckInRepository repo,
      CheckInSubmission submission) async {
    try{
      final scope=await chooseAudience(context,repo);
      if(scope==null||!context.mounted)return;
      final accepted=await showCheckInReview(context,
        submission:submission,audienceLabel:scope.$1);
      if(accepted!=true||!context.mounted)return;
      // Check-In is activity-only. Location sharing remains an independent
      // explicit action in Orbit; no M10 capability, GPS or grant lookup.
      final result=await repo.send(type:submission.activityId,
        text:submission.customText,audience:scope.$2);
      message(context,result==OrbitCheckInSendState.accepted
        ? 'Check-In published to your selected audience.'
        : 'Check-In saved securely. Retry when connected.');
    }catch(e){
      message(context,e is OrbitIdentityException?e.message:
        'Could not complete the Check-In. Please check your connection and retry.');
    }
  }

  /// Publish the reviewed activity and audience only; cancel sends nothing.
  static Future<bool?> showCheckInReview(BuildContext context,{
    required CheckInSubmission submission,required String audienceLabel,
  }){
    return showOrbitCircleSheet<bool>(
        context:context,title:'Review Check-In',
        builder:(sheet)=>Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(submission.customText??submission.activityName,
            style:const TextStyle(fontSize:16,fontWeight:FontWeight.w600)),
          const SizedBox(height:12),
          Text('Audience: '+audienceLabel,
            style:const TextStyle(color:AppColors.textMuted)),
          const SizedBox(height:8),
          const Text('Only currently authorized people can view this update.'),
          const SizedBox(height:18),
          AppPrimaryButton(label:'Publish Check-In',
            onPressed:()=>Navigator.of(sheet).pop(true)),
          const SizedBox(height:8),
          AppSecondaryButton(label:'Change or cancel',
            onPressed:()=>Navigator.of(sheet).pop()),
        ]),
      );
  }

  /// Returns label and verified choice, never an implicit broad audience.
  static Future<(String,List<OrbitCheckInScope>)?> chooseAudience(
      BuildContext context,OrbitCheckInRepository repo) async {
    final friendChoices=<(String,List<OrbitCheckInScope>)>[];
    final circleChoices=<(String,List<OrbitCheckInScope>)>[];
    List<OrbitCheckInScope> previousAudience=const [];
    String? note;
    try{
      final p=await repo.privacy();
      final visibility=p['activity_visibility'] as String? ?? 'Nobody';
      if(visibility=='Friends'||visibility=='Everyone'){
        friendChoices.add(('Send to all friends',const [OrbitCheckInScope.friends]));
        final social=OrbitSocialRepository();
        for(var page=1;page<=10;page++){
          final batch=await social.friends(page:page);
          for(final friend in batch.items){
            friendChoices.add((friend.name,[OrbitCheckInScope('selected_friend',friend.id)]));
          }
          if(!batch.hasMore)break;
        }
      }
      if(visibility=='My Circle'||visibility=='Everyone'){
        final circles=OrbitCircleRepository();
        for(var page=1;page<=10;page++){
          final batch=await circles.list(page:page);
          for(final circle in batch.items){
            if(circle.lifecycleState=='active'){
              circleChoices.add((circle.name,[OrbitCheckInScope('circle',circle.id)]));
            }
          }
          if(!batch.hasMore)break;
        }
      }
      if(!const ['Friends','My Circle','Everyone'].contains(visibility)){
        note='Activity sharing is set to Nobody. Change it to Friends '
          'My Circle or Everyone in Privacy Settings to share with others.';
      }
    }on OrbitIdentityException catch(e){
      if(e.statusCode!=null){
        message(context,e.message);
        return null;
      }
      note='Offline: only previously accepted audiences may be retried. '
        'Current permissions will be checked by the server.';
      previousAudience=await repo.lastAudience();
    }catch(_){
      note='Unable to load people and Circle choices. Only Me is available.';
    }
    final individualFriends=friendChoices.where((choice)=>
      choice.$2.first.type=='selected_friend').toList();
    final audienceTypes=<String>[
      'only_me',
      if(circleChoices.isNotEmpty)'circle',
      if(friendChoices.isNotEmpty)'friends',
      if(previousAudience.isNotEmpty)'previous',
    ];
    final circleById=<String,(String,List<OrbitCheckInScope>)>{
      for(final choice in circleChoices)choice.$2.first.id!:choice,
    };
    final friendById=<String,(String,List<OrbitCheckInScope>)>{
      for(final choice in individualFriends)choice.$2.first.id!:choice,
    };
    if(!context.mounted)return null;
    var kind='only_me';
    var recipient='';
    final selection=await showOrbitCircleSheet<(String,String)>(
      context:context,title:'Choose Check-In audience',
      builder:(sheet)=>StatefulBuilder(builder:(sheet,update)=>Column(
        mainAxisSize:MainAxisSize.min,
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          if(note!=null) ...[
            Text(note,style:const TextStyle(color:AppColors.textMuted)),
            const SizedBox(height:12),
          ],
          OrbitDropdownField(
            label:'Share with',value:kind,items:audienceTypes,
            itemLabel:(value)=>switch(value){
              'only_me'=>'Only Me','circle'=>'A Circle','friends'=>'Friends',
              'previous'=>'Previous audience (server will recheck)',_=>value,
            },
            onChanged:(value)=>update((){kind=value;recipient='';}),
          ),
          if(kind=='circle') ...[
            const SizedBox(height:14),
            OrbitDropdownField(
              label:'Choose Circle',value:recipient,
              items:['',
                if(circleChoices.length>1 &&
                  OrbitOperationalHints.current.checkInScopes>1)'multiple_circles',
                ...circleById.keys],
              itemLabel:(id)=>id.isEmpty?'Select a Circle':
                id=='multiple_circles'?'Choose multiple Circles':circleById[id]!.$1,
              onChanged:(value)=>update(()=>recipient=value),
            ),
          ],
          if(kind=='friends') ...[
            const SizedBox(height:14),
            OrbitDropdownField(
              label:'Choose friends',value:recipient,
              items:['','all_friends',
                if(individualFriends.length>1 &&
                  OrbitOperationalHints.current.checkInScopes>1)'multiple_friends',
                ...friendById.keys],
              itemLabel:(id)=>switch(id){
                ''=>'Select friends','all_friends'=>'Send to all friends',
                'multiple_friends'=>'Choose multiple friends',
                _=>friendById[id]!.$1,
              },
              onChanged:(value)=>update(()=>recipient=value),
            ),
          ],
          const SizedBox(height:18),
          AppPrimaryButton(label:'Continue',
            enabled:kind=='only_me'||kind=='previous'||recipient.isNotEmpty,
            onPressed:()=>Navigator.of(sheet).pop((kind,recipient))),
        ],
      )),
    );
    if(selection==null || !context.mounted)return null;
    (String,List<OrbitCheckInScope>)? scope;
    if(selection.$1=='only_me'){
      scope=('Only Me',const [OrbitCheckInScope.onlyMe]);
    }else if(selection.$1=='previous'){
      scope=('Previous audience (server will recheck)',previousAudience);
    }else if(selection.$1=='circle'){
      if(selection.$2=='multiple_circles'){
        final multi=await _chooseMultiple(context,circleChoices);
        if(multi==null||multi.isEmpty)return null;
        scope=('Selected Circles ('+multi.length.toString()+')',multi);
      }else{
        scope=circleById[selection.$2];
      }
    }else if(selection.$1=='friends'){
      if(selection.$2=='all_friends'){
        scope=friendChoices.first;
      }else if(selection.$2=='multiple_friends'){
        final multi=await _chooseMultiple(context,individualFriends);
        if(multi==null||multi.isEmpty)return null;
        scope=('Selected friends ('+multi.length.toString()+')',multi);
      }else{
        scope=friendById[selection.$2];
      }
    }
    if(scope==null)return null;
    if(scope.$2.length>OrbitOperationalHints.current.checkInScopes){
      message(context,'Choose fewer recipients under the current Check-In policy.');
      return null;
    }
    for(final entry in scope.$2.where((value)=>value.type=='circle')){
      try{
        if(!await repo.circleConsent(entry.id!)){
          if(!context.mounted)return null;
          final consent=await showOrbitCircleSheet<bool>(
            context:context,title:'Circle Check-In permission',
            builder:(sheet)=>Column(mainAxisSize:MainAxisSize.min,children:[
              const Text('Allow Check-In sharing with this Circle? '
                'You can revoke it any time. Your global privacy settings '
                'still control access.'),
              const SizedBox(height:16),
              AppPrimaryButton(label:'Allow Circle Check-In',
                onPressed:()=>Navigator.of(sheet).pop(true)),
            ]),
          );
          if(consent!=true)return null;
          await repo.setCircleConsent(entry.id!,true);
        }
      }catch(e){
        message(context,e is OrbitIdentityException?e.message:
          'Circle permission is unavailable.');
        return null;
      }
    }
    return scope;
  }

  static Future<List<OrbitCheckInScope>?> _chooseMultiple(
      BuildContext context,
      List<(String,List<OrbitCheckInScope>)> available) async {
    final selected=<int>{};
    final cap=OrbitOperationalHints.current.checkInScopes;
    return showOrbitCircleSheet<List<OrbitCheckInScope>>(
      context:context,title:'Select recipients',
      builder:(sheet)=>StatefulBuilder(builder:(sheet,update)=>Column(
        mainAxisSize:MainAxisSize.min,
        crossAxisAlignment:CrossAxisAlignment.stretch,
        children:[
          Text('Select up to $cap. Only eligible people or Circles '
            'can view your Check-In after the server verifies consent.'),
          const SizedBox(height:12),
          for(var i=0;i<available.length;i++)
            OrbitCircleSheetAction(
              title:(selected.contains(i)?'✓ ':'')+available[i].$1,
              icon:selected.contains(i)?Icons.check_circle_outline:
                Icons.person_outline,
              onTap:()=>update((){
                if(selected.contains(i)){selected.remove(i);}
                else if(selected.length<cap){selected.add(i);}
              })),
          const SizedBox(height:12),
          AppPrimaryButton(label:'Use selected ('+selected.length.toString()+')',
            enabled:selected.isNotEmpty,
            onPressed:(){
              final indexes=selected.toList()..sort();
              Navigator.of(sheet).pop(indexes.map(
                (index)=>available[index].$2.first).toList());
            }),
        ],
      )),
    );
  }

  static Future<void> showMine(BuildContext context,
      {OrbitCheckInRepository? repository,String? cursor}) async {
    final repo=repository??OrbitCheckInRepository();
    OrbitCheckInPage? page;
    List<OrbitPendingCheckIn> pending=const [];
    try {
      pending=await repo.pending();
      page=await repo.page('mine',cursor:cursor);
    }catch(e){
      if(e is OrbitIdentityException && e.statusCode!=null){
        message(context,e.message);
        return;
      }
      try{pending=await repo.pending();}catch(_){}
    }
    if(!context.mounted)return;
    await showOrbitCircleSheet<void>(context:context,title:'My Check-Ins',
      builder:(sheet)=>OrbitCheckInLiveSheet<(OrbitCheckInPage?,List<OrbitPendingCheckIn>)>(
        initial:(page,pending),load:() async {
          final queued=await repo.pending();
          try{return (await repo.page('mine',cursor:cursor),queued);}
          on OrbitIdentityException catch(e){if(e.statusCode!=null)rethrow;return (null,queued);}
        },content:(sheet,history){
        final (page,pending)=history;
        return Column(mainAxisSize:MainAxisSize.min,children:[
        if(pending.isNotEmpty)OrbitCircleSheetAction(
          title:'Retry pending Check-Ins ('+pending.length.toString()+')',
          icon:Icons.refresh_rounded,onTap:(){
            Navigator.of(sheet).pop();
            unawaited(() async{
              try{await repo.retryPending();}catch(_){}
              if(context.mounted)await showMine(context,repository:repo);
            }());
          }),
        for(final item in pending)OrbitCircleSheetAction(
          title:'Queued: '+(item.text??item.type),
          icon:Icons.schedule_rounded,onTap:()=>Navigator.of(sheet).pop()),
        if(page==null && pending.isEmpty)
          const Text('Reconnect to load your Check-Ins.'),
        if(page!=null && page.items.isEmpty && pending.isEmpty)
          const Text('No Check-Ins yet.'),
        if(page!=null)...page.items.map((record)=>OrbitCircleSheetAction(
          title:record.label+' · '+record.status,
          icon:record.status=='accepted'?Icons.favorite_outline:Icons.history,
          onTap:(){
            Navigator.of(sheet).pop();
            unawaited(_showMineActions(context,repo,record.id));
          },
        )),
        if(page?.nextCursor!=null)
          OrbitCircleSheetAction(title:'Load more',icon:Icons.expand_more,
            onTap:(){
              Navigator.of(sheet).pop();
              unawaited(showMine(context,repository:repo,
                cursor:page!.nextCursor));
            }),
      ]);}),
    );
  }

  static Future<void> _showMineActions(BuildContext context,
      OrbitCheckInRepository repo,String id) async {
    try {
      var fresh=await repo.detail(id);
      if(!context.mounted)return;
      final selection=await showOrbitCircleSheet<String>(
        context:context,title:'My Check-In',
        builder:(sheet)=>OrbitCheckInLiveSheet(initial:fresh,load:()=>repo.detail(id),
          content:(sheet,fresh)=>Column(mainAxisSize:MainAxisSize.min,children:[
          Text(fresh.label),
          const SizedBox(height:8),
          Text('Status: '+fresh.status),
          if(fresh.status=='accepted')
            OrbitCircleSheetAction(title:'Change audience',
              icon:Icons.people_outline,
              onTap:()=>Navigator.of(sheet).pop('audience')),
          if(fresh.status=='accepted')
            OrbitCircleSheetAction(title:'Set expiration',
              icon:Icons.event_outlined,
              onTap:()=>Navigator.of(sheet).pop('expiry')),
          OrbitCircleSheetAction(title:'Withdraw Check-In',
            icon:Icons.delete_outline,destructive:true,
            onTap:()=>Navigator.of(sheet).pop('withdraw')),
        ])),
      );
      if(!context.mounted||selection==null)return;
      fresh=await repo.detail(id);
      if(!context.mounted)return;
      if(selection=='audience'){
        final choice=await chooseAudience(context,repo);
        if(choice!=null){
          await repo.changeAudience(id,fresh.revision,choice.$2);
          message(context,'Audience updated. Previous access revoked.');
        }
      }else if(selection=='expiry'){
        await _setExpiration(context,repo,fresh.id);
      }else if(selection=='withdraw'){
        final yes=await showOrbitCircleSheet<bool>(
          context:context,title:'Withdraw Check-In?',
          builder:(sheet)=>Column(mainAxisSize:MainAxisSize.min,children:[
            const Text('This removes the update from recipient views.'),
            const SizedBox(height:16),
            AppPrimaryButton(label:'Withdraw',
              onPressed:()=>Navigator.of(sheet).pop(true)),
          ]),
        );
        if(yes==true){
          await repo.withdraw(id);
          message(context,'Check-In withdrawn.');
        }
      }
    }catch(e){
      message(context,e is OrbitIdentityException?e.message:
        'Check-In is no longer available.');
    }
  }

  /// Inline date and time selectors in the approved full-width Orbit sheet.
  /// No fixed expiry is assumed. Backend rejects any policy-violating date.
  static Future<void> _setExpiration(BuildContext context,
      OrbitCheckInRepository repo,String id) async {
    final now=DateTime.now();
    final today=DateTime(now.year,now.month,now.day);
    final expiryDays=OrbitOperationalHints.current.checkInExpiryDays;
    DateTime day=today.add(Duration(days:expiryDays>1?1:0));
    var hour=12;
    var minute=0;
    final selected=await showOrbitCircleSheet<DateTime>(
      context:context,title:'Set Check-In expiration',
      builder:(sheet)=>StatefulBuilder(builder:(sheet,refresh)=>Column(
        mainAxisSize:MainAxisSize.min,children:[
          const Text('Choose when this Check-In should stop being visible. '
            'No expiration is set unless you save one.'),
          CalendarDatePicker(
            initialDate:day,firstDate:today,
            lastDate:today.add(Duration(days:expiryDays-1)),
            onDateChanged:(value)=>refresh(()=>day=value)),
          Row(children:[
            const Text('Time  '),
            Expanded(child:DropdownButton<int>(
              isExpanded:true,value:hour,
              items:List.generate(24,(n)=>DropdownMenuItem<int>(
                value:n,child:Text(n.toString().padLeft(2,'0')))),
              onChanged:(value){if(value!=null)refresh(()=>hour=value);},
            )),
            const Text(' : '),
            Expanded(child:DropdownButton<int>(
              isExpanded:true,value:minute,
              items:List.generate(60,(n)=>DropdownMenuItem<int>(
                value:n,child:Text(n.toString().padLeft(2,'0')))),
              onChanged:(value){if(value!=null)refresh(()=>minute=value);},
            )),
          ]),
          const SizedBox(height:18),
          AppPrimaryButton(label:'Save expiration',onPressed:(){
            final chosen=DateTime(day.year,day.month,day.day,hour,minute);
            if(!chosen.isAfter(DateTime.now())||chosen.isAfter(DateTime.now().add(Duration(days:OrbitOperationalHints.current.checkInExpiryDays))))return;
            Navigator.of(sheet).pop(chosen);
          }),
          TextButton(onPressed:()=>Navigator.of(sheet).pop(
            DateTime.fromMillisecondsSinceEpoch(0)),
            child:const AppGradientActionLabel('No expiration')),
        ]),
      ),
    );
    if(!context.mounted || selected==null)return;
    try{
      await repo.changeExpiry(id,selected.millisecondsSinceEpoch==0?null:selected);
      message(context,'Check-In expiration updated.');
    }catch(e){
      message(context,e is OrbitIdentityException?e.message:
        'Could not update expiration.');
    }
  }

  /// Reuse exactly the approved Check-In detail sheet from Activity.
  static Future<void> openDetail(BuildContext context,String id,
      {OrbitCheckInRepository? repository}) =>
    _openFreshDetail(context,repository??OrbitCheckInRepository(),id);

  static Future<void> showFeed(BuildContext context,
      {OrbitCheckInRepository? repository,String? cursor}) async {
    final repo=repository??OrbitCheckInRepository();
    try{
      // Fresh server feed only. No local feed fallback after privacy changes.
      final page=await repo.page('feed',cursor:cursor);
      if(!context.mounted)return;
      await showOrbitCircleSheet<void>(context:context,
        title:'Friends’ Check-Ins',
        builder:(sheet)=>OrbitCheckInLiveSheet<OrbitCheckInPage>(initial:page,
          load:()=>repo.page('feed',cursor:cursor),
          content:(sheet,page)=>Column(mainAxisSize:MainAxisSize.min,children:[
          if(page.items.isEmpty)const Text('No Check-Ins available right now.'),
          for(final record in page.items)
            OrbitCircleSheetAction(
              title:record.creatorName+' · Check-In',
              icon:Icons.favorite_border_rounded,
              onTap:(){
                Navigator.of(sheet).pop();
                unawaited(_openFreshDetail(context,repo,record.id));
              }),
          if(page.nextCursor!=null)
            OrbitCircleSheetAction(title:'Load more',icon:Icons.expand_more,
              onTap:(){
                Navigator.of(sheet).pop();
                unawaited(showFeed(context,repository:repo,cursor:page.nextCursor));
              }),
        ])),
      );
    }catch(e){
      message(context,e is OrbitIdentityException?e.message:
        'Could not load Check-Ins. Reconnect to refresh.');
    }
  }

  static Future<void> _openFreshDetail(BuildContext context,
      OrbitCheckInRepository repo,String id) async {
    try {
      final current=await repo.detail(id);
      if(!context.mounted)return;
      await showOrbitCircleSheet<void>(context:context,title:'Check-In',
        builder:(sheet)=>OrbitCheckInLiveSheet(initial:current,load:()=>repo.detail(id),
          content:(sheet,current)=>Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(current.creatorName,style:const TextStyle(fontWeight:FontWeight.w600)),
          const SizedBox(height:12),
          Text(current.label),
          const SizedBox(height:12),
          const Text('Visible only while the creator’s current sharing '
            'permissions and your relationship allow it.'),
          if(current.hasSharedLocation) ...[
            const SizedBox(height:12),
            OrbitCircleSheetAction(title:'View shared location in Orbit',
              icon:Icons.location_on_outlined,
              onTap:(){
                Navigator.of(sheet).pop();
                unawaited(() async {
                  try{
                    final fresh=await repo.detail(id);
                    if(!context.mounted)return;
                    if(!fresh.hasSharedLocation){
                      message(context,'Shared location is no longer available.');
                      return;
                    }
                    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
                      builder:(_)=>OrbitScreen.live(focusUserId:fresh.creatorId)));
                  }catch(_){message(context,'Shared location is no longer available.');}
                }());
              }),
          ],
          const SizedBox(height:12),
          AppPrimaryButton(label:'Close',onPressed:()=>Navigator.of(sheet).pop()),
        ])),
      );
    }catch(e){
      message(context,'This Check-In is no longer available to you.');
    }
  }
}


/// Retains the existing approved sheet body. Revocation/expiry clears the
/// protected projection and re-fetches via Laravel, never from RTDB.
class OrbitCheckInLiveSheet<T extends Object> extends StatefulWidget{
  const OrbitCheckInLiveSheet({required this.initial,required this.load,required this.content,
    this.selected,this.owner,this.changes,super.key});
  final bool? selected;
  final Future<String?> Function()? owner;
  final Stream<Set<String>>? changes;
  final T initial;
  final Future<T> Function() load;
  final Widget Function(BuildContext,T) content;
  @override
  State<OrbitCheckInLiveSheet<T>> createState()=>_CheckInLiveSheetState<T>();
}
class _CheckInLiveSheetState<T extends Object> extends State<OrbitCheckInLiveSheet<T>> with WidgetsBindingObserver{
  T? _value;
  OrbitRealtimeRefresh? _refresh;
  int _epoch=0;
  String? _boundOwner;
  bool get _selected=>widget.selected??OrbitRealtimeRollout.selected;
  Future<String?> _owner()=>(widget.owner??OrbitIdentityClient.instance.currentLocalSocialOwner)();
  @override
  void initState(){
    super.initState();_value=widget.initial;
    if(!_selected)return;
    WidgetsBinding.instance.addObserver(this);
    _refresh=OrbitRealtimeRefresh(modules:const {'check_in','activity','social','circles','location'},
      visible:()=>OrbitRealtimeRefresh.current(this),refresh:_reload,fallback:true,
      enabled:_selected,changes:widget.changes)..start();
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_refresh?.request();});
  }
  Future<void> _reload() async{
    final epoch=++_epoch;
    try{
      final owner=await _owner();
      if(owner==null||(_boundOwner!=null&&owner!=_boundOwner))throw const FormatException('Sign in required.');
      _boundOwner=owner;
      final next=await widget.load();
      if(!mounted||epoch!=_epoch)return;
      final currentOwner=await _owner();
      if(!mounted||epoch!=_epoch)return;
      if(currentOwner!=owner){setState(()=>_value=null);return;}
      setState(()=>_value=next);
    }catch(_){if(mounted&&epoch==_epoch)setState(()=>_value=null);}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed){_refresh?.request();}
    else {++_epoch;if(mounted)setState(()=>_value=null);}
  }
  @override
  void dispose(){
    ++_epoch;_refresh?.dispose();
    if(_selected)WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  Widget build(BuildContext context){
    final value=_value;
    if(value!=null)return widget.content(context,value);
    return const Text('Check-In access could not be verified. Reconnect to refresh.');
  }
}
