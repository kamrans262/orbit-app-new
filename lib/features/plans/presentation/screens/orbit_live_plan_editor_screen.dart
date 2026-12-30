import '../../../../core/widgets/app_two_option_segmented_control.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:uuid/uuid.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/widgets/app_screen_header.dart';
import '../../../../core/widgets/app_primary_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../circles/data/orbit_circle_repository.dart';
import '../../../friends/data/orbit_social_repository.dart';
import '../../data/orbit_plan_repository.dart';
import '../../data/orbit_plan_pending_vault.dart';
import '../../domain/orbit_plan_models.dart';
import '../widgets/orbit_plan_place_field.dart';

/// Uses the approved Orbit field/button vocabulary. Client id is retained
/// across explicit retries of the same submission; no duplicate creation.
class OrbitLivePlanEditorScreen extends StatefulWidget {
  const OrbitLivePlanEditorScreen({super.key,this.planId,this.repository,this.initialPlace});
  final String? initialPlace;
  final String? planId;
  final OrbitPlanRepository? repository;
  @override
  State<OrbitLivePlanEditorScreen> createState()=>_OrbitLivePlanEditorScreenState();
}
class _OrbitLivePlanEditorScreenState extends State<OrbitLivePlanEditorScreen> with WidgetsBindingObserver {
  late final OrbitPlanRepository _repo=widget.repository??OrbitPlanRepository();
  final OrbitPlanPendingVault _vault=OrbitPlanPendingVault();
  final _form=GlobalKey<FormState>();
  final _title=TextEditingController();
  final _description=TextEditingController();
  final _location=TextEditingController();
  final _friends=<OrbitPerson>[];
  final _circles=<OrbitCircle>[];
  final _selectedPeople=<String>{};
  final _selectedCircles=<String>{};
  final OrbitSocialRepository _social=OrbitSocialRepository();
  final OrbitCircleRepository _circleRepo=OrbitCircleRepository();
  int _friendsPage=1,_circlesPage=1;
  bool _hasMoreFriends=false,_hasMoreCircles=false,_paging=false;
  String _clientId=const Uuid().v4();
  bool _public=false,_hasSchedule=false;
  bool get _unscheduled=>_public && !_hasSchedule;
  String? _error,_owner;
  OrbitPlan? _original;
  late DateTime _start=DateTime.now().add(const Duration(days:1));
  DateTime? _end;
  bool _loading=true,_saving=false,_frozen=false;
  int _epoch=0;
  bool get _editing=>widget.planId!=null;
  @override
  void initState(){
    super.initState();WidgetsBinding.instance.addObserver(this);unawaited(_load());
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed)unawaited(_checkOwner());
  }
  Future<void> _checkOwner() async {
    final current=await OrbitIdentityClient.instance.currentLocalSocialOwner();
    if(!mounted || _owner==null || current==_owner)return;
    ++_epoch;
    setState((){
      _title.clear();_description.clear();_location.clear();
      _selectedPeople.clear();_selectedCircles.clear();
      _original=null;_owner=null;_loading=false;_frozen=false;
      _error='Account changed. Close this page and reopen Plans.';
    });
  }
  @override
  void dispose(){
    ++_epoch;
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();_description.dispose();_location.dispose();
    _selectedPeople.clear();_selectedCircles.clear();
    super.dispose();
  }
  Future<void> _load() async {
    final serial=++_epoch;
    setState((){_loading=true;_error=null;});
    try {
      final owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(owner==null)throw StateError('Sign in required');
      // Recover an encrypted pending create even if this device is offline.
      final pending=_editing?null:await _vault.readFor(owner);
      OrbitFriendPage<OrbitPerson>? friends;
      OrbitCirclePage<OrbitCircle>? circles;
      try{friends=await _social.friends();}catch(_){}
      try{circles=await _circleRepo.list();}catch(_){}
      final plan=_editing?await _repo.detail(widget.planId!):null;
      if(!mounted||serial!=_epoch||
         await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      if(_editing && (plan==null||!plan.canEdit))throw StateError('Read only');
      setState((){
        _owner=owner;
        _friends..clear()..addAll(friends?.items??const <OrbitPerson>[]);
        _circles..clear()..addAll((circles?.items??const <OrbitCircle>[])
          .where((c)=>c.lifecycleState=='active' || c.lifecycleState=='permanent'));
        _original=plan;
        _friendsPage=friends?.page??1;
        _circlesPage=circles?.page??1;
        _hasMoreFriends=friends?.hasMore??false;
        _hasMoreCircles=circles?.hasMore??false;
        if(plan==null&&pending==null&&widget.initialPlace!=null){
          // Sponsor's PUBLIC venue only. No viewer GPS or friend address.
          _location.text=widget.initialPlace!;
        }
        if(plan!=null){
          _title.text=plan.title;_description.text=plan.description;
          _location.text=plan.placeLabel??'';
          _start=plan.startsAt;_end=plan.endsAt;_public=plan.visibility=='public';
          _hasSchedule=!plan.unscheduled;
        }
        if(pending!=null){
          _clientId=pending.clientId;_public=pending.visibility=='public';
          _title.text=pending.title;
          _description.text=pending.description;
          _location.text=pending.placeLabel;
          _start=pending.startsAt;_end=pending.endsAt;_hasSchedule=!pending.unscheduled;
          _selectedPeople..clear()..addAll(pending.inviteeIds);
          _selectedCircles..clear()..addAll(pending.circleIds);
          _frozen=true;
          _error='Plan not confirmed. Retry to avoid duplicates.';
        }
        _loading=false;
      });
    }catch(_){
      if(mounted&&serial==_epoch)setState((){
        _loading=false;
        _error='Could not load plan. Reconnect and try again.';
      });
    }
  }

  Future<void> _moreFriends() async {
    if(_paging||!_hasMoreFriends||_owner==null||_frozen)return;
    _paging=true;final owner=_owner!,epoch=_epoch;
    try{
      final page=await _social.friends(page:_friendsPage+1);
      if(!mounted||epoch!=_epoch||
          await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      final known=_friends.map((e)=>e.id).toSet();
      setState((){
        _friends.addAll(page.items.where((e)=>known.add(e.id)));
        _friendsPage=page.page;_hasMoreFriends=page.hasMore;
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('More friends could not be loaded. Retry.')));
    }finally{_paging=false;}
  }

  Future<void> _moreCircles() async {
    if(_paging||!_hasMoreCircles||_owner==null||_frozen)return;
    _paging=true;final owner=_owner!,epoch=_epoch;
    try{
      final page=await _circleRepo.list(page:_circlesPage+1);
      if(!mounted||epoch!=_epoch||
          await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      final known=_circles.map((e)=>e.id).toSet();
      setState((){
        _circles.addAll(page.items.where((e)=>
          (e.lifecycleState=='active'||e.lifecycleState=='permanent')
          && known.add(e.id)));
        _circlesPage=page.page;_hasMoreCircles=page.hasMore;
      });
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('More Circles could not be loaded. Retry.')));
    }finally{_paging=false;}
  }

  Future<void> _pickStart() async {
    final now=DateTime.now();
    final initial=_unscheduled || _start.isBefore(now)?now:_start;
    final date=await showDatePicker(context:context,
      initialDate:initial,firstDate:DateTime(now.year,now.month,now.day),
      lastDate:DateTime(now.year+5),builder:_pickerTheme);
    if(date==null||!mounted)return;
    final time=await showTimePicker(context:context,
      initialTime:TimeOfDay.fromDateTime(initial),builder:_pickerTheme);
    if(time==null||!mounted)return;
    setState((){
      _start=DateTime(date.year,date.month,date.day,time.hour,time.minute);
      _hasSchedule=true;
      if(_end!=null && !_end!.isAfter(_start))_end=null;
    });
  }
  Future<void> _pickEnd() async {
    final date=await showDatePicker(context:context,
      initialDate:_end??_start,firstDate:_start,
      lastDate:DateTime(_start.year+5),builder:_pickerTheme);
    if(date==null||!mounted)return;
    final time=await showTimePicker(context:context,
      initialTime:TimeOfDay.fromDateTime(_end??_start.add(const Duration(hours:1))),builder:_pickerTheme);
    if(time==null||!mounted)return;
    final selected=DateTime(date.year,date.month,date.day,time.hour,time.minute);
    if(!selected.isAfter(_start)){
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('End must be after start.')));
      return;
    }
    setState(()=>_end=selected);
  }
  String _label(DateTime value)=>
    MaterialLocalizations.of(context).formatMediumDate(value)+' · '+
    MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(value));

  Future<bool> _review() async {
    final result=await showOrbitCircleSheet<bool>(context:context,
      title:_editing?'Review changes':'Review Plan',
      builder:(sheet)=>Column(mainAxisSize:MainAxisSize.min,
        crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(_title.text.trim(),style:AppTypography.body),
          Text(_public?'Public · Anyone can discover and join':'Private · Invited participants only',style:AppTypography.bodyMuted),
          if(_public)Text('Your title, description, schedule and meeting-place label will be visible to other Orbit users.',style:AppTypography.bodyMuted),
          const SizedBox(height:8),
          Text(_unscheduled?'No schedule · Open until cancelled':_label(_start),style:AppTypography.bodyMuted),
          if(_end!=null)Text('Ends '+_label(_end!),style:AppTypography.bodyMuted),
          if(_location.text.trim().isNotEmpty)
            Text(_location.text.trim(),style:AppTypography.bodyMuted),
          const SizedBox(height:8),
          Text('Additional people: '+_selectedPeople.length.toString()+
            ' · Circles: '+_selectedCircles.length.toString(),
            style:AppTypography.bodyMuted),
          const SizedBox(height:8),
          Text('Invites respect privacy settings.',
            style:AppTypography.bodyMuted),
          const SizedBox(height:20),
          AppPrimaryButton(label:_editing?'Save changes':'Create Plan',
            onPressed:()=>Navigator.of(sheet).pop(true)),
        ]));
    return result==true;
  }
  Future<void> _submit() async {
    if(_saving||_loading||_owner==null)return;
    if(!_frozen && !(_form.currentState?.validate()??false))return;
    final ongoing=_original?.isOngoing==true && _start.isAtSameMomentAs(_original!.startsAt)
        && _end!=null && _end!.isAfter(DateTime.now());
    if(!_frozen && !_unscheduled && ((!_start.isAfter(DateTime.now()) && !ongoing)||
        (_end!=null && !_end!.isAfter(_start)))){
      setState(()=>_error='Choose a future start, and an end after the start.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if(!_frozen && !await _review())return;
    if(!mounted)return;
    setState((){_saving=true;_frozen=true;_error=null;});
    try{
      final owner=_owner!;
      if(!_editing){
        // Storage failure prevents submission: uncertain requests must be
        // recoverable under the same idempotency key after app restart.
        await _vault.store(OrbitPlanPendingDraft(
          owner:owner,clientId:_clientId,
          title:_title.text.trim(),description:_description.text.trim(),
          placeLabel:_location.text.trim(),startsAt:_start,endsAt:_end,
          inviteeIds:_selectedPeople.toList(),circleIds:_selectedCircles.toList(),
          savedAt:DateTime.now().toUtc(),visibility:_public?'public':'private',unscheduled:_unscheduled));
      }
      final plan=_editing
        ?await _repo.update(widget.planId!,revision:_original!.revision,
          title:_title.text,description:_description.text,
          startsAt:_start,endsAt:_end,placeLabel:_location.text,unscheduled:_public?_unscheduled:null,
          inviteeIds:_selectedPeople.toList(),circleIds:_selectedCircles.toList())
        :await _repo.create(clientId:_clientId,title:_title.text,
          description:_description.text,startsAt:_start,endsAt:_end,
          placeLabel:_location.text,inviteeIds:_selectedPeople.toList(),
          circleIds:_selectedCircles.toList(),visibility:_public?'public':'private',unscheduled:_unscheduled);
      if(!mounted||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner)return;
      if(!_editing)await _vault.clearIfMatches(owner,_clientId);
      if(mounted)Navigator.of(context).pop(plan.id);
    }catch(e){
      final status=e is OrbitIdentityException?e.statusCode:null;
      // 422/403/404 are confirmed server denials, not lost acknowledgements.
      // A rejected create can be edited with a NEW intent key. Timeouts and
      // 5xx remain frozen under the old key, preventing duplicate creation.
      final rejected=const {400,401,403,404,409,422}.contains(status);
      if(rejected && !_editing){
        try{await _vault.clearIfMatches(_owner??'',_clientId);}catch(_){}
      }
      if(mounted)setState((){
        if(rejected && !_editing)_clientId=const Uuid().v4();
        if(rejected)_frozen=false;
        _error=status==409
          ?'The Plan changed or a submission key conflicted. Review before retrying.'
          :rejected
            ?'The server did not accept the Plan. Check people, Circles and fields.'
            :'Submission not confirmed. Your encrypted pending Plan remains available for retry.';
      });
    }finally{if(mounted)setState(()=>_saving=false);}
  }

  Future<void> _discardPending() async {
    final confirm=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Discard pending Plan?'),
      content:const Text('A previous submission may have succeeded. Review your Plans before starting another.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const AppGradientActionLabel('Keep')),
        TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const AppGradientActionLabel('Discard')),
      ]));
    if(confirm!=true || !mounted)return;
    await _vault.clearIfMatches(_owner??'',_clientId);
    if(mounted)Navigator.of(context).pop();
  }

  Widget _field(String label,TextEditingController controller,{
      int lines=1,int max=160,bool required=false})=>Padding(
    padding:const EdgeInsets.only(bottom:14),
    child:AppTextField(label:label,controller:controller,maxLines:lines,
      showOutline:true,inputFormatters:[LengthLimitingTextInputFormatter(max)],
      validator:required?(v)=>(v??'').trim().isEmpty?'Required':null:null));

  Widget _selectionSurface(Widget child)=>Padding(
    padding:const EdgeInsets.only(bottom:10),
    child:Material(color:AppColors.white,
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(AppTextField.radius),
        side:BorderSide(color:AppColors.primaryEnd.withValues(alpha:0.16))),
      clipBehavior:Clip.antiAlias,child:child));

  Widget _pickerTheme(BuildContext context,Widget? child)=>Theme(
    data:Theme.of(context).copyWith(colorScheme:Theme.of(context).colorScheme.copyWith(
      primary:AppColors.primaryEnd,onPrimary:AppColors.white,
      primaryContainer:AppColors.primaryEnd.withValues(alpha:0.12),
      onPrimaryContainer:AppColors.primaryEnd,surface:AppColors.white,
      onSurface:AppColors.textPrimary)),
    child:child??const SizedBox.shrink());

  @override
  Widget build(BuildContext context) {
    final ready=!_loading && _owner!=null;
    return Scaffold(backgroundColor:AppColors.background,
      body:SafeArea(child:Center(child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:650),
        child:Padding(padding:const EdgeInsets.fromLTRB(20,20,20,30),child:Column(
          crossAxisAlignment:CrossAxisAlignment.start,children:[
          AppScreenHeader(title:_editing?'Edit Plan':'Create Plan'),
          const SizedBox(height:16),
          Expanded(child:_loading?const Center(child:CircularProgressIndicator(
              color:AppColors.primaryEnd))
          :!ready?Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
              Text(_error??'Plan unavailable.',style:AppTypography.bodyMuted),
              TextButton(onPressed:()=>unawaited(_load()),child:const AppGradientActionLabel('Retry')),
            ]))
          :Form(key:_form,child:AbsorbPointer(absorbing:_saving||_frozen,
            child:ListView(children:[
              Text('Plan visibility',style:AppTypography.smallHeading),
              const SizedBox(height:8),
              if(!_editing)AppTwoOptionSegmentedControl(firstLabel:'Public',secondLabel:'Private',firstSelected:_public,onChanged:(value)=>setState((){_public=value;if(_unscheduled)_end=null;}))
              else Text(_public?'Public':'Private',style:AppTypography.body),
              const SizedBox(height:8),
              Text(_public?'Anyone can discover and join. Use a public meeting place.':'Only invited or approved participants can access this Plan.',style:AppTypography.bodyMuted),
              const SizedBox(height:14),
              _field('Title',_title,required:true,max:120),
              _field('Description',_description,max:4000,lines:3),
              Padding(padding:const EdgeInsets.only(bottom:14),
                child:OrbitPlanPlaceField(key:ValueKey(_owner),controller:_location,
                  enabled:!_saving&&!_frozen)),
              _selectionSurface(ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:16),
                leading:const Icon(Icons.event_outlined,color:AppColors.primaryEnd),
                title:Text(_public?'Starts (optional)':'Starts',style:AppTypography.bodyMuted),
                subtitle:Text(_unscheduled?'Not set · Open until cancelled':_label(_start),style:AppTypography.body),
                trailing:_public&&!_unscheduled?IconButton(icon:const Icon(Icons.close_rounded),
                  onPressed:()=>setState((){_hasSchedule=false;_end=null;})):const Icon(Icons.chevron_right_rounded),
                onTap:()=>unawaited(_pickStart()))),
              if(!_unscheduled)_selectionSurface(ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:16),
                leading:const Icon(Icons.event_available_outlined,
                    color:AppColors.primaryEnd),
                title:Text('Ends (optional)',style:AppTypography.bodyMuted),
                subtitle:Text(_end==null?'Not set':_label(_end!),
                    style:AppTypography.body),
                trailing:IconButton(icon:Icon(_end==null
                  ?Icons.chevron_right_rounded:Icons.close_rounded),
                  onPressed:()=>_end==null?unawaited(_pickEnd()):setState(()=>_end=null)),
                onTap:()=>unawaited(_pickEnd()))),
              const SizedBox(height:12),
              Text(_editing?'Invite more friends':'Invite friends',
                style:AppTypography.smallHeading),
              const SizedBox(height:6),
              if(_friends.isEmpty)
                Text('No friends available.',style:AppTypography.bodyMuted),
              for(final person in _friends)
                _selectionSurface(CheckboxListTile(
                  title:Text(person.name,style:AppTypography.body),
                  value:_selectedPeople.contains(person.id),
                  activeColor:AppColors.primaryEnd,
                  onChanged:(on){
                    if(on==true && _selectedPeople.length>=100){
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content:Text('Choose up to 100 friends.')));
                      return;
                    }
                    setState((){
                      if(on==true){_selectedPeople.add(person.id);}
                      else{_selectedPeople.remove(person.id);}
                    });
                  })),
              if(_hasMoreFriends)TextButton(
                onPressed:_paging?null:()=>unawaited(_moreFriends()),
                child:const AppGradientActionLabel('Load more friends')),
              const SizedBox(height:12),
              Text('Invite Circles',style:AppTypography.smallHeading),
              Text('Invites respect Circle privacy settings.',
                style:AppTypography.bodyMuted),
              for(final circle in _circles)
                _selectionSurface(CheckboxListTile(title:Text(circle.name,style:AppTypography.body),
                  value:_selectedCircles.contains(circle.id),
                  activeColor:AppColors.primaryEnd,
                  onChanged:(on){
                    if(on==true && _selectedCircles.length>=5){
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content:Text('Choose up to five Circles.')));
                      return;
                    }
                    setState((){
                      if(on==true){_selectedCircles.add(circle.id);}
                      else{_selectedCircles.remove(circle.id);}
                    });
                  })),
              if(_hasMoreCircles)TextButton(
                onPressed:_paging?null:()=>unawaited(_moreCircles()),
                child:const AppGradientActionLabel('Load more Circles')),
              const SizedBox(height:20),
            ]))),
          ),
          if(_error!=null&&ready)Padding(
            padding:const EdgeInsets.only(top:10),
            child:Text(_error!,style:AppTypography.body.copyWith(color:Colors.red))),
          const SizedBox(height:10),
          if(ready)AppPrimaryButton(
            label:_saving?'Submitting…':_frozen?'Retry':
              _editing?'Review changes':'Review & Create',
            enabled:!_saving,onPressed:()=>unawaited(_submit())),
          if(_frozen && !_saving) ...[
            TextButton(onPressed:()=>Navigator.of(context).pop(),
              child:const AppGradientActionLabel('Close — keep pending Plan for later')),
            if(!_editing)TextButton(
              onPressed:()=>unawaited(_discardPending()),
              child:const AppGradientActionLabel('Discard pending Plan')),
          ],
        ]))),
      ))
    );
  }
}
