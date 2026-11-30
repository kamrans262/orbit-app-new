import 'package:flutter/material.dart';

import '../../auth/data/orbit_identity_client.dart';
import '../../circles/presentation/widgets/orbit_circle_confirmation.dart';
import '../../location/data/orbit_location_permission_service.dart';
import '../../location/data/orbit_location_repository.dart';
import '../../ping/data/orbit_ping_repository.dart';

/// Each row invokes its real server consumer. No local toggle is a grant.
class OrbitCircleOnboardingPermissions {
  OrbitCircleOnboardingPermissions(this.circleId,{OrbitIdentityClient? identity})
      : _identity=identity??OrbitIdentityClient.instance;
  final String circleId;
  final OrbitIdentityClient _identity;
  String? _boundOwner;
  late final _location=OrbitLocationRepository(identity:_identity);
  late final _ping=OrbitPingRepository(identity:_identity);
  String get _path=>'/circles/${Uri.encodeComponent(circleId)}/onboarding-permissions';

  Future<Map<String,dynamic>> _server(String method,{Map<String,Object?>? body}) async {
    final raw=await _identity.socialRequest(method,_path,body:body);
    return Map<String,dynamic>.from(raw['data'] as Map);
  }
  Future<String> _owner() async {
    final owner=await _identity.currentLocalSocialOwner();
    if(owner==null)throw OrbitIdentityException('Sign in before changing Circle permissions.',401);
    if(_boundOwner!=null&&_boundOwner!=owner)throw OrbitIdentityException('Account changed. Reopen Circle permissions.',401);
    _boundOwner??=owner;
    return owner;
  }
  Future<void> _check(String owner)async{
    if(await _owner()!=owner)throw OrbitIdentityException('Account changed. Reopen Circle permissions.',401);
  }
  Future<bool> _locationEnabled()async{
    final capabilities=await _location.capabilities();
    return capabilities.global.canShare&&capabilities.global.visibility=='My Circle'&&
      (await _location.shares()).any((s)=>s.audienceType=='circle'&&s.audienceId==circleId&&s.active);
  }
  Future<List<bool?>> load()async{
    final owner=await _owner();
    final result=<bool?>[null,null,null,null,null];
    // Independent modules: failure of one service must not hide the others.
    await Future.wait<void>([
      ()async{try{result[0]=await _locationEnabled();}catch(_){}}(),
      ()async{try{result[2]=await _ping.circleConsent(circleId);}catch(_){}}(),
      ()async{try{
        final server=await _server('GET');
        if(server['moments_available']==true)result[1]=server['moments_enabled']==true;
        if(server['sos_available']==true)result[3]=server['sos_enabled']==true;
      }catch(_){}}(),
    ]);
    await _check(owner);
    return result;
  }

  Future<bool?> set(BuildContext context,int index,bool enabled)async{
    final owner=await _owner();
    if(index==4)throw OrbitIdentityException('Emoji & Gifting is not available yet.');
    if(index==0){
      // Location privacy and Ghost Mode can change only with explicit consent.
      // Default to the least precise bounded sharing duration.
      if(!enabled){
        final shares=await _location.shares();
        for(final share in shares.where((s)=>s.audienceType=='circle'&&s.audienceId==circleId&&s.active)){
          await _check(owner);await _location.revoke(share.id);
        }
        await _check(owner);return await _locationEnabled();
      }
      final capabilities=await _location.capabilities();
      final global=capabilities.global;
      final needsGlobal=!global.canShare||global.visibility!='My Circle';
      if(!context.mounted)return null;
      final confirmed=await showOrbitCircleConfirmation(context:context,
        title:'Share location with this Circle?',
        description:'Share approximate location for one hour, while using Orbit. '
          '${needsGlobal?'This also changes global location privacy to My Circle, enables location sharing and turns Ghost Mode off if necessary. Changing location privacy can stop previous shares. ':''}'
          'You can stop sharing at any time.',
        confirmLabel:'Allow location');
      if(!confirmed||!context.mounted)return null;
      if(!await const OrbitLocationPermissionService().granted(request:true)){
        throw OrbitIdentityException('Device location permission was not granted.');
      }
      await _check(owner);
      if(!context.mounted)return null;
      if(needsGlobal){
        await _identity.savePrivacyPreferences({
          'location_visibility':'My Circle','ghost_mode_enabled':false,
          'location_sharing_enabled':true,
          if(global.activity=='Off')'location_activity':'Active',
        });
      }
      await _check(owner);
      final share=await _location.create(audienceType:'circle',audienceId:circleId,
        precision:'approximate',duration:'one_hour');
      await _check(owner);return share.active;
    }
    if(index==1||index==2){
      final key=index==1?'moment_default_audience':'ping_eligibility';
      final name=index==1?'Moment sharing':'Pings';
      if(index==1){
        final status=await _server('GET');
        if(status['moments_available']!=true&&enabled){
          throw OrbitIdentityException('Circle Moment sharing is not enabled.');
        }
      }
      if(enabled){
        final privacy=await _identity.privacyPreferences();
        final needsGlobal=privacy[key]!='My Circle';
        if(!context.mounted)return null;
        final confirmed=await showOrbitCircleConfirmation(context:context,
          title:'Allow $name in this Circle?',
          description:'${needsGlobal?'This also changes your global $name privacy to My Circle. ':''}'
            '${index==1?'You must still explicitly choose the Circle and publish each encrypted Moment.':'Allow members of this Circle to send you Pings.'}'
            ' You can revoke your permission at any time.',
          confirmLabel:'Allow');
        if(!confirmed||!context.mounted)return null;
        await _check(owner);
        if(needsGlobal)await _identity.savePrivacyPreferences({key:'My Circle'});
      }
      await _check(owner);
      if(index==2){final saved=await _ping.setCircleConsent(circleId,enabled);await _check(owner);return saved;}
      final result=await _server('PUT',body:{'permission':'moments','enabled':enabled,'confirm':true});
      await _check(owner);return result['moments_enabled']==true;
    }
    if(index==3){
      final status=await _server('GET');
      if(status['sos_available']!=true)throw OrbitIdentityException('SOS alerts are unavailable.');
      if(!context.mounted)return null;
      final confirmed=await showOrbitCircleConfirmation(context:context,
        title:enabled?'Enable Circle SOS push alerts?':'Disable Circle SOS push alerts?',
        description:enabled?'Receive emergency push alerts from this Circle. Delivery depends on device and push availability.':
          'You may miss an emergency push alert from this Circle. SOS incidents remain available in Orbit, and trusted-contact emergency routing is unchanged.',
        confirmLabel:enabled?'Enable alerts':'Disable alerts',destructive:!enabled);
      if(!confirmed||!context.mounted)return null;
      await _check(owner);
      final result=await _server('PUT',body:{'permission':'sos_push','enabled':enabled,'confirm':true});
      await _check(owner);return result['sos_enabled']==true;
    }
    throw OrbitIdentityException('Permission is unavailable.');
  }
}
