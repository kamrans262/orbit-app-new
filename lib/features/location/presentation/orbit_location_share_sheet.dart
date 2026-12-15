import 'package:flutter/material.dart';
import '../../auth/data/orbit_identity_client.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import '../data/orbit_location_permission_service.dart';
import '../data/orbit_location_avatar_grant_service.dart';
import '../../circles/presentation/widgets/circle_setting_toggle.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/app_primary_button.dart';
import '../../circles/data/orbit_circle_repository.dart';
import '../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../../circles/presentation/widgets/orbit_circle_confirmation.dart';
import '../../friends/data/orbit_social_repository.dart';
import '../../profile/presentation/widgets/orbit_dropdown_field.dart';
import '../data/orbit_location_models.dart';
import '../../../core/formatting/orbit_display_labels.dart';
import '../data/orbit_location_repository.dart';

/// Uses the existing Orbit full-width Circle sheet and standard confirmation.
Future<bool?> showOrbitLocationShareSheet({
  required BuildContext context,
  required OrbitLocationRepository repository,
  required OrbitLocationCapabilities capabilities,
}) => showOrbitCircleSheet<bool>(context:context,title:'Share your location',
  builder:(sheet)=>OrbitLocationShareForm(
    repository:repository,capabilities:capabilities));

class OrbitLocationShareForm extends StatefulWidget {
  const OrbitLocationShareForm({super.key,required this.repository,required this.capabilities,
    this.social,this.circles});
  final OrbitLocationRepository repository;
  final OrbitLocationCapabilities capabilities;
  final OrbitSocialRepository? social;
  final OrbitCircleRepository? circles;
  @override
  State<OrbitLocationShareForm> createState()=>_OrbitLocationShareFormState();
}
class _OrbitLocationShareFormState extends State<OrbitLocationShareForm> {
  String _type='person',_target='',_precision='approximate',_duration='one_hour';
  Map<String,String> _friends={},_circles={};
  bool _busy=true,_creating=false,_sharePhoto=false,_photoAvailable=false;
  final OrbitLocationAvatarGrantService _avatar=OrbitLocationAvatarGrantService();
  String? _error;
  late final OrbitSocialRepository _social=widget.social??OrbitSocialRepository();
  late final OrbitCircleRepository _circlesRepo=widget.circles??OrbitCircleRepository();

  @override
  void initState(){super.initState();
    if(widget.capabilities.global.visibility=='My Circle')_type='circle';
    // Everyone permits narrower explicitly reviewed audiences; default
    // to one friend instead of silently selecting the public audience.
    _load();
  }
  Future<void> _load() async {
    if(mounted)setState((){_busy=true;_error=null;});
    if(_type=='everyone'){
      if(mounted)setState(()=>_busy=false);
      return;
    }
    try {
      final people=<String,String>{},circles=<String,String>{};
      for(var page=1;page<=20;page++){
        final result=await _social.friends(page:page);
        for(final p in result.items)people[p.id]=p.username.isEmpty?p.name:'${p.name} · @${p.username}';
        if(!result.hasMore)break;
      }
      try{
        for(var page=1;page<=20;page++){
          final result=await _circlesRepo.list(page:page);
          for(final c in result.items)circles[c.id]=c.name;
          if(!result.hasMore)break;
        }
      }catch(_){
        // A disabled M5 Circle route cannot block friend-only sharing.
      }
      var hasPhoto=false;
      try{hasPhoto=(await _avatar.currentPrivateAvatarId())!=null;}catch(_){}
      if(mounted)setState((){
        _friends=people;_circles=circles;_photoAvailable=hasPhoto;_busy=false;
      });
    }catch(_){
      if(mounted)setState((){
        _friends={};_circles={};_busy=false;
        _error='Could not load recipients. Try again.';
      });
    }
  }

  Map<String,String> get _eligible=>!widget.capabilities.global.allowsAudience(_type)
      ? const <String,String>{} : _type=='everyone'
      ? const {OrbitLocationPrivacy.everyoneAudienceId:'Everyone on Orbit'}
      : _type=='person'?_friends:_circles;
  String _label(String id){
    if(id.isEmpty)return 'Choose a recipient';
    final map=_eligible,name=map[id];
    if(name==null)return 'Choose a recipient';
    final matches=map.keys.where((key)=>map[key]==name).toList();
    return matches.length<2?name:'$name (${matches.indexOf(id)+1})';
  }

  Future<void> _submit() async {
    if(_creating||_busy||!_eligible.containsKey(_target)||!widget.capabilities.global.canShare)return;
    final who=_label(_target);
    final durationDescription=switch(_duration){
      'one_hour'=>'for one hour',
      'until_tonight'=>'until tonight (local time)',
      'until_leaving'=>'until leaving the 250 m area is detected',
      'always'=>'until you stop, including future sessions',
      _=>'until you stop'
    };
    OrbitLocationShare? created;
    String? owner;
    bool sampleAccepted=false;
    final confirmed=await showOrbitCircleConfirmation(context:context,
      title:'Confirm location sharing',
      description:(_type=='everyone'
        ?'All eligible Orbit users, including strangers, can see your approximate location '+durationDescription+'. Do not share if you want your whereabouts private. '
        :'Share your '+_precision+' location with '+who+' '+durationDescription+'? ')+
        (_sharePhoto?'Your profile photo will also be shared. ':'')+
        'You can stop sharing anytime. Updates run while Orbit is open.',
      confirmLabel:'Start sharing');
    if(!confirmed||!mounted)return;
    setState(()=>_creating=true);
    try{
      String? timezone;
      if(_duration=='until_tonight') {
        timezone=(await FlutterTimezone.getLocalTimezone()).identifier;
        if(timezone.trim().isEmpty)throw const FormatException('Timezone unavailable.');
      }
      final permission=const OrbitLocationPermissionService();
      if(!await permission.granted(request:true)){
        throw const FormatException('Device location permission denied.');
      }
      if(_precision=='precise'&&!await permission.precise()){
        throw const FormatException('Allow precise device location or choose approximate.');
      }
      owner=await OrbitIdentityClient.instance.currentLocalSocialOwner();
      if(owner==null)throw StateError('Sign in required.');
      final position=await permission.current();
      if(!mounted||await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner||!mounted)return;
      if(!position.latitude.isFinite||!position.longitude.isFinite||
          !position.accuracy.isFinite||position.accuracy<0||position.accuracy>500){
        throw const FormatException('Reliable location unavailable.');
      }
      if(widget.capabilities.global.activity=='While moving'&&
          (!position.speed.isFinite||position.speed<1)){
        setState(()=>_error='Start moving or choose Active in Location Privacy.');
        return;
      }
      created=await widget.repository.create(audienceType:_type,audienceId:_target,
        precision:_precision,duration:_duration,timezone:timezone,
        exitRadius:_duration=='until_leaving'?250:null);
      if(await OrbitIdentityClient.instance.currentLocalSocialOwner()!=owner||!mounted)
        throw StateError('Sharing interrupted.');
      sampleAccepted=await widget.repository.sample(latitude:position.latitude,
        longitude:position.longitude,accuracy:position.accuracy,
        observedAt:position.timestamp,speed:position.speed,heading:position.heading);
      if(!sampleAccepted)throw StateError('Location not accepted.');
      if(_sharePhoto&&_type=='person'){
        // Optional photo failure must not revoke a successfully published GPS share.
        try{await _avatar.shareWithFriend(created,_target);}
        catch(_){
          if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:Text('Location shared. Profile photo unavailable.')));
        }
      }
      if(mounted&&await OrbitIdentityClient.instance.currentLocalSocialOwner()==owner&&mounted)
        Navigator.of(context).pop(true);
    }catch(_){
      var rollbackConfirmed=created==null||sampleAccepted;
      if(created!=null&&!sampleAccepted&&owner!=null&&await OrbitIdentityClient.instance.currentLocalSocialOwner()==owner){
        try{await widget.repository.revoke(created.id);rollbackConfirmed=true;}
        catch(_){rollbackConfirmed=false;}
      }
      if(mounted)setState(()=>_error=rollbackConfirmed
          ?'Could not share location. Check permissions and retry.'
          :'Sharing may still be active. Open Sharing to stop it.');
    }finally{if(mounted)setState(()=>_creating=false);}
  }

  @override
  Widget build(BuildContext context) {
    final map=_eligible;
    final chosen=map.containsKey(_target)?_target:'';
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,
      children:[
        const Text('Your location is shared only after you confirm.',
          style:TextStyle(fontFamily:AppTypography.fontFamily,fontSize:13,color:AppColors.textMuted)),
        const SizedBox(height:14),
        if(!widget.capabilities.global.canShare)
          const Text('Enable location sharing and turn off Ghost Mode.',
            style:TextStyle(color:AppColors.textMuted)),
        if(_busy)const Padding(padding:EdgeInsets.all(22),
          child:Center(child:CircularProgressIndicator(color:AppColors.primaryEnd)))
        else ...[
          OrbitDropdownField(label:'Share with',value:_type=='everyone'?'Everyone':_type=='person'?'One friend':'A Circle',
            items:[if(widget.capabilities.global.allowsAudience('person'))'One friend',
              if(widget.capabilities.global.allowsAudience('circle'))'A Circle',
              if(widget.capabilities.global.allowsAudience('everyone'))'Everyone'],onChanged:(v)=>setState((){
              _type=v=='Everyone'?'everyone':v=='One friend'?'person':'circle';
              _target=_type=='everyone'?OrbitLocationPrivacy.everyoneAudienceId:'';
              if(_type=='everyone'){_precision='approximate';_duration='one_hour';}
              if(_type!='person')_sharePhoto=false;
              if(_duration=='always'&&_type=='circle')_duration='manual';
            })),
          const SizedBox(height:14),
          if(_type!='everyone')OrbitDropdownField(label:'Recipient',value:chosen,itemLabel:_label,
            items:['',...map.keys],onChanged:(value)=>setState(()=>_target=value)),
          const SizedBox(height:14),
          OrbitDropdownField(label:'Precision',value:_precision=='precise'?'Precise':'Approximate',
            items:['Approximate',if(_type!='everyone')'Precise'],onChanged:(v)=>
              setState(()=>_precision=v=='Precise'?'precise':'approximate')),
          const SizedBox(height:14),
          OrbitDropdownField(label:'Duration',value:_duration,itemLabel:OrbitDisplayLabels.duration,
            items:['one_hour','until_tonight',if(_type!='everyone')'manual',if(_type=='person')'always',
              if(_type!='everyone'&&widget.capabilities.untilLeaving)'until_leaving'],
            onChanged:(v)=>setState(()=>_duration=v)),
          const SizedBox(height:14),
          if(_type=='person' && _photoAvailable)...[
            Row(children:[
              const Expanded(child:Text('Share profile photo',
                style:TextStyle(fontFamily:AppTypography.fontFamily,
                  fontSize:13,color:AppColors.textMuted))),
              CircleSettingToggle(value:_sharePhoto,
                semanticLabel:'Allow selected friend to see my profile picture',
                onChanged:(v)=>setState(()=>_sharePhoto=v)),
            ]),
            const SizedBox(height:14),
          ],
          if(_duration=='until_leaving')
            const Text('Stops when leaving the 250 m area is detected.',
              style:TextStyle(color:AppColors.textMuted)),
          if(_error!=null)Padding(padding:const EdgeInsets.symmetric(vertical:10),
            child:Text(_error!,style:const TextStyle(color:AppColors.textMuted))),
          const SizedBox(height:14),
          AppPrimaryButton(label:_creating?'Sharing…':'Review & Share',
            enabled:!_creating&&widget.capabilities.global.canShare&&map.containsKey(_target),
            onPressed:()=>_submit()),
        ],
        if(_error!=null&&_busy==false)TextButton(onPressed:_load,child:const AppGradientActionLabel('Retry')),
      ]);
  }
}
