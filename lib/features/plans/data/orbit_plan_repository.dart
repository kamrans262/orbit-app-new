import '../../auth/data/orbit_identity_client.dart';
import '../domain/orbit_plan_models.dart';
import 'orbit_plan_offline_cache.dart';

/// All M15 calls use existing bearer tokens, trusted-device checks,
/// centralized timeouts and refresh handling. The optional offline cache
/// uses encrypted secure storage for last-authorized read-only snapshots.
class OrbitPlanRepository {
  OrbitPlanRepository({OrbitIdentityClient? identity})
    : _identity=identity??OrbitIdentityClient.instance;
  final OrbitIdentityClient _identity;
  final OrbitPlanOfflineCache _cache=OrbitPlanOfflineCache();

  static bool temporaryOffline(Object error) =>
    error is OrbitIdentityException &&
    (error.statusCode==null || error.statusCode==502 || error.statusCode==504);

  /// Explicit server denial is not temporary connectivity loss. Invalidate
  /// previously authorized snapshots before any later offline fallback.
  static bool accessDenied(Object error) => error is OrbitIdentityException &&
      const {401,403,404,409,410,503}.contains(error.statusCode);

  Future<void> clearCachedPlans()=>_cache.clear();

  Future<OrbitPlanPage?> lastVerifiedList(String tab) async {
    final owner=await _owner();
    final records=await _cache.lastList(owner,tab);
    if(records==null)return null;
    try{
      return OrbitPlanPage(records.map(OrbitPlan.fromJson)
          .toList(growable:false),null);
    }catch(_){await _cache.clear();return null;}
  }

  Future<OrbitPlan?> lastVerifiedDetail(String id) async {
    final owner=await _owner();
    final value=await _cache.lastDetail(owner,id);
    if(value==null)return null;
    try{return OrbitPlan.fromJson(value);}
    catch(_){await _cache.clear();return null;}
  }

  Future<String> _owner() async {
    final owner=await _identity.currentLocalSocialOwner();
    if(owner==null||owner.isEmpty) {
      throw OrbitIdentityException('Sign in to access Plans.',401);
    }
    return owner;
  }

  Future<Map<String,dynamic>> _call(String method,String path,{
      Map<String,Object?>? body}) async {
    final owner=await _owner();
    try {
      final response=await _identity.socialRequest(method,path,body:body);
      if(await _identity.currentLocalSocialOwner()!=owner){
        throw OrbitIdentityException('Account changed. Reload Plans.',401);
      }
      return response;
    }catch(error){
      if(accessDenied(error) && await _identity.currentLocalSocialOwner()==owner){
        try{await _cache.clear();}catch(_){}
      }
      rethrow;
    }
  }

  Future<Map<String,dynamic>> _data(String method,String path,{
      Map<String,Object?>? body}) async {
    final raw=(await _call(method,path,body:body))['data'];
    if(raw is! Map)throw const FormatException('Invalid Plan payload.');
    return Map<String,dynamic>.from(raw);
  }

  Future<OrbitPlanPage> list({String tab='upcoming',int limit=20,String? cursor}) async {
    if(!const {'upcoming','past'}.contains(tab))throw ArgumentError.value(tab);
    final params=<String,String>{'tab':tab,'limit':'$limit'};
    if(cursor!=null && cursor.isNotEmpty)params['cursor']=cursor;
    final owner=await _owner();
    final result=await _call('GET',Uri(path:'/plans',queryParameters:params).toString());
    final data=result['data'],meta=result['meta'];
    if(data is! List)throw const FormatException('Invalid Plan list.');
    final next=meta is Map?meta['next_cursor']:null;
    if(next!=null && next is! String)throw const FormatException('Invalid Plan cursor.');
    final rows=data.map((e)=>Map<String,dynamic>.from(e as Map))
      .toList(growable:false);
    final items=rows.map(OrbitPlan.fromJson).toList(growable:false);
    if(cursor==null && await _identity.currentLocalSocialOwner()==owner){
      try{await _cache.rememberList(owner,tab,rows);}catch(_){}
    }
    return OrbitPlanPage(items,next as String?);
  }

  /// A live filter on plans already visible to this account. No offline cache.
  Future<OrbitPlanPage> profilePlaces(String profileId,{required String tab,String? cursor}) async {
    if(!const {'upcoming','past'}.contains(tab))throw ArgumentError.value(tab);
    final params=<String,String>{'tab':tab,'limit':'20','places_profile_id':profileId,
      if(cursor!=null)'cursor':cursor};
    final result=await _call('GET',Uri(path:'/plans',queryParameters:params).toString());
    final data=result['data'],meta=result['meta'];
    // Older servers do not apply the filter; never display their unfiltered list.
    if(data is! List||meta is! Map||meta['places_profile_id']!=profileId){
      throw const FormatException('Profile places filter unavailable.');
    }
    final next=meta['next_cursor'];
    if(next!=null&&next is! String)throw const FormatException('Invalid Plan cursor.');
    return OrbitPlanPage(data.map((e)=>OrbitPlan.fromJson(Map<String,dynamic>.from(e as Map))).toList(),next as String?);
  }

  Future<List<OrbitPlan>> discover({int limit=20}) async {
    final raw=(await _call('GET','/plans/discover?limit=$limit'))['data'];
    if(raw is! List)throw const FormatException('Invalid public Plans list.');
    return raw.map((e)=>OrbitPlan.fromJson(Map<String,dynamic>.from(e as Map))).toList(growable:false);
  }
  Future<OrbitPlan> joinPublic(String id) async=>OrbitPlan.fromJson(await _data('POST','/plans/'+Uri.encodeComponent(id)+'/join-public',body:{'confirmation':'JOIN'}));

  Future<OrbitPlan> detail(String id) async {
    final owner=await _owner();
    final response=await _data('GET','/plans/'+Uri.encodeComponent(id));
    final plan=OrbitPlan.fromJson(response);
    if(await _identity.currentLocalSocialOwner()==owner){
      try{
        // A confirmed Admin cancellation supersedes old list/detail snapshots.
        if(plan.status=='cancelled')await _cache.clear();
        await _cache.rememberDetail(owner,id,response);
      }catch(_){}
    }
    return plan;
  }

  Future<OrbitPlan> create({required String clientId,required String title,
    required DateTime startsAt,DateTime? endsAt,String description='',
    String? placeLabel,List<String> inviteeIds=const [],
    List<String> circleIds=const [],String visibility='private',bool unscheduled=false}) async=>OrbitPlan.fromJson(
    await _data('POST','/plans',body:{
      'client_id':clientId,'title':title.trim(),if(visibility=='public')'visibility':'public',
      if(visibility=='public' && unscheduled)'unscheduled':true,
      if(!unscheduled)'starts_at':startsAt.toUtc().toIso8601String(),
      if(endsAt!=null)'ends_at':endsAt.toUtc().toIso8601String(),
      'description':description.trim(),
      if(placeLabel!=null && placeLabel.trim().isNotEmpty)
        'place_label':placeLabel.trim(),
      'invitee_ids':inviteeIds,'circle_ids':circleIds,
    }));

  Future<OrbitPlan> update(String id,{required int revision,String? title,
    String? description,DateTime? startsAt,DateTime? endsAt,
    String? placeLabel,List<String>? inviteeIds,List<String>? circleIds,bool? unscheduled}) async=>
    OrbitPlan.fromJson(await _data('PATCH','/plans/'+Uri.encodeComponent(id),body:{
      'revision':revision,
      if(title!=null)'title':title.trim(),
      if(description!=null)'description':description.trim(),
      if(unscheduled!=null)'unscheduled':unscheduled,
      if(startsAt!=null && unscheduled!=true)'starts_at':startsAt.toUtc().toIso8601String(),
      'ends_at':endsAt?.toUtc().toIso8601String(),
      if(placeLabel!=null)'place_label':placeLabel.trim(),
      if(inviteeIds!=null)'invitee_ids':inviteeIds,
      if(circleIds!=null)'circle_ids':circleIds,
    }));

  Future<OrbitPlan> cancel(String id,int revision) async=>
    OrbitPlan.fromJson(await _data('POST',
      '/plans/'+Uri.encodeComponent(id)+'/cancel',body:{'revision':revision}));

  Future<OrbitPlan> rsvp(String id,String state) async {
    if(!const {'joined','declined'}.contains(state))throw ArgumentError.value(state);
    return OrbitPlan.fromJson(await _data('POST',
      '/plans/'+Uri.encodeComponent(id)+'/rsvp',body:{'state':state}));
  }

  Future<OrbitPlan> leave(String id) async=>OrbitPlan.fromJson(
    await _data('POST','/plans/'+Uri.encodeComponent(id)+'/leave'));

  Future<List<OrbitPlanPerson>> participants(String id) async {
    final data=(await _call('GET','/plans/'+Uri.encodeComponent(id)+'/participants'))['data'];
    if(data is! List)throw const FormatException('Invalid Plan participants.');
    return data.map((e)=>OrbitPlanPerson.fromJson(
      Map<String,dynamic>.from(e as Map))).toList(growable:false);
  }

  Future<OrbitPlanReminderPreferences> reminderPreferences() async=>
    OrbitPlanReminderPreferences.fromJson(
      await _data('GET','/me/plans/reminder-preferences'));

  Future<OrbitPlanReminderPreferences> saveReminderPreferences({
    required bool enabled,required List<int> offsets}) async=>
    OrbitPlanReminderPreferences.fromJson(
      await _data('PUT','/me/plans/reminder-preferences',
        body:{'enabled':enabled,'offsets_minutes':offsets}));
}
