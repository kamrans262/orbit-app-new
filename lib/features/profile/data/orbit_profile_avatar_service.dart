import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../../media/data/orbit_media_crypto.dart';
import '../../media/data/orbit_media_repository.dart';

/// Short-lived account-scoped avatar cache. New photos use authenticated HTTPS;
/// legacy encrypted photos remain readable through their original grants.
class OrbitProfileAvatarService with WidgetsBindingObserver {
  OrbitProfileAvatarService._();
  static final instance=OrbitProfileAvatarService._();
  final _identity=OrbitIdentityClient.instance;
  final _media=OrbitMediaRepository();
  final _crypto=OrbitMediaCrypto();
  final _cache=<String,({Uint8List bytes,DateTime verified})>{};
  final _pending=<String,Future<Uint8List>>{};
  final _personReferences=<String,({String? id,DateTime verified})>{};
  final _personPending=<String,Future<String?>>{};
  bool _observing=false,_syncing=false,_syncQueued=false;
  String? _owner;
  DateTime? _lastSync,_retryNotBefore;
  Future<OrbitMediaTrustedDevice>? _deviceRead;
  Future<OrbitMediaTrustedDevice> _trustedDevice() async {
    final pending=_deviceRead;
    if(pending!=null)return pending;
    final job=_identity.trustedMediaDevice();
    _deviceRead=job;
    try{return await job;}finally{if(identical(_deviceRead,job))_deviceRead=null;}
  }
  int _generation=0;
  bool get _foreground=>WidgetsBinding.instance.lifecycleState==null||
      WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed;
  void _observe(){if(!_observing){_observing=true;WidgetsBinding.instance.addObserver(this);}}
  void clear({bool lifecycle=false}){
    ++_generation;
    for(final entry in _cache.values){unawaited(MemoryImage(entry.bytes).evict());}
    _cache.clear();_pending.clear();_personReferences.clear();_personPending.clear();_deviceRead=null;
    if(!lifecycle){_lastSync=null;_retryNotBefore=null;_syncQueued=false;}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.paused||state==AppLifecycleState.hidden||state==AppLifecycleState.detached){
      clear(lifecycle:true);
    }else if(state==AppLifecycleState.resumed&&_owner!=null){
      // A permission sheet or Android background transition must not cause
      // a failed sharing attempt to permanently suppress reconciliation.
      if(_syncing)_syncQueued=true;else unawaited(syncOwn());
    }
  }
  Future<String> _account(String? expectedOwner) async{
    _observe();
    final owner=await _identity.currentLocalSocialOwner();
    if(owner!=_owner){clear();_owner=owner;}
    if(!_foreground||owner==null||(expectedOwner!=null&&expectedOwner!=owner)){
      throw StateError('Profile avatar account unavailable.');
    }
    return owner;
  }
  Future<void> _check(String owner,int generation) async{
    final current=await _identity.currentLocalSocialOwner();
    if(!_foreground||generation!=_generation||current!=owner){
      throw StateError('Profile avatar authorization changed.');
    }
  }
  /// Requery only the already-visible person; the preview API never grants access.
  Future<String?> referenceForPerson(String personId) async {
    if(!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(personId))return null;
    final owner=await _account(null),generation=_generation;
    final cacheKey='$owner|$personId';
    final cached=_personReferences[cacheKey];
    if(cached!=null&&DateTime.now().difference(cached.verified)<Duration(seconds:cached.id==null?2:15))return cached.id;
    final pending=_personPending[cacheKey];
    if(pending!=null)return pending;
    final job=()async{
      final Map<String,dynamic> profile;
      if(owner==personId){profile=await _identity.profile();}
      else {
        final response=await _identity.socialRequest('GET','/people/'+Uri.encodeComponent(personId)+'/preview');
        if(response['data'] is! Map)return null;
        profile=Map<String,dynamic>.from(response['data'] as Map);
      }
      await _check(owner,generation);
      if(profile['_offline_cached']==true||profile['id']!=personId)return null;
      final id=profile['avatar_media_id'];
      final result=id is String&&id.length==36?id:null;
      if(_personReferences.length>=128&&!_personReferences.containsKey(cacheKey))_personReferences.remove(_personReferences.keys.first);
      _personReferences[cacheKey]=(id:result,verified:DateTime.now());
      return result;
    }();
    _personPending[cacheKey]=job;
    try{return await job;}finally{if(identical(_personPending[cacheKey],job))_personPending.remove(cacheKey);}
  }
  /// Both new uploads and legacy photo repair use the same Friends audience.
  /// The owner envelope is retained separately for the profile save contract.
  static Future<void> shareWithFriends({
    required String mediaId,required OrbitSealedMedia sealed,
    required OrbitMediaRepository media,required OrbitMediaCrypto crypto,
    required Future<void> Function() guard,bool forUpload=false,
    Map<String,dynamic>? firstBatch,
  }) async {
    if(sealed.purpose!='avatar'||sealed.variant!='original')throw StateError('Invalid profile photo key.');
    final scope='/media/'+Uri.encodeComponent(mediaId);
    final recipientsPath=scope+'/avatar-recipients'+(forUpload?'?for_upload=1':'');
    Future<void> grant(String audience,List<String> recipients,List<Map<String,Object?>> envelopes)async{
      await guard();
      final data=await media.control('POST',scope+'/grants',idempotencyKey:const Uuid().v4(),
        body:{'audience_kind':audience,'target_ids':recipients,'key_envelopes':envelopes,
          if(!forUpload)'profile_avatar_sync':true});
      if(data['grant_ids'] is! List||(data['grant_ids'] as List).isEmpty)throw StateError('Avatar grant not confirmed.');
    }
    var batch=firstBatch??await media.control('GET',recipientsPath);
    for(var page=0;page<5;page++){
      await guard();
      final raw=batch['devices'];
      if(raw is! List)throw const FormatException('Invalid avatar recipients.');
      if(raw.isEmpty){
        if(batch['has_more']==true)throw StateError('Avatar recipient keys incomplete.');
        return;
      }
      final byUser=<String,List<Map<String,Object?>>>{};
      for(final row in raw){
        if(row is! Map||row['user_id'] is! String||row['device_id'] is! String||row['public_key'] is! String)throw const FormatException('Invalid avatar recipient.');
        final publicKey=base64Decode(row['public_key'] as String);
        if(publicKey.length!=32)throw const FormatException('Invalid avatar device key.');
        final user=row['user_id'] as String;
        (byUser[user]??=[]).add({'device_id':row['device_id'] as String,
          'variant':'original','key_version':'v1','algorithm':OrbitMediaFormat.envelopeAlgorithm,
          'wrapped_key_ciphertext':await crypto.wrapKey(sealed,publicKey)});
      }
      final own=byUser.remove(sealed.ownerId);
      if(own!=null&&own.isNotEmpty)await grant('only_me',const [],own);
      if(byUser.isNotEmpty)await grant('selected_friends',byUser.keys.toList(),byUser.values.expand((e)=>e).toList());
      if(batch['has_more']!=true)return;
      batch=await media.control('GET',recipientsPath);
    }
    throw StateError('Avatar recipient batch limit reached.');
  }

  /// Call only with a current server-projected avatar reference.
  Future<Uint8List> load(String mediaId,{String? expectedOwner}) async{
    if(!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(mediaId))throw const FormatException('Invalid avatar reference');
    final owner=await _account(expectedOwner),generation=_generation;
    await _check(owner,generation);
    final key='$owner|$mediaId';
    final cached=_cache[key];
    if(cached!=null&&DateTime.now().difference(cached.verified)<const Duration(seconds:15))return cached.bytes;
    final ongoing=_pending[key];
    if(ongoing!=null)return ongoing;
    final job=()async{
      try{
        Uint8List bytes;
        try{
          final response=await _identity.socialRequest('GET','/profile-photos/'+Uri.encodeComponent(mediaId));
          final data=response['data'];
          if(data is! Map||data['id']!=mediaId||data['mime']!='image/jpeg'||
            data['image_base64'] is! String||(data['image_base64'] as String).length>350000)throw const FormatException('Invalid profile photo response.');
          bytes=base64Decode(data['image_base64'] as String);
          if(bytes.length>262144)throw const FormatException('Profile photo too large.');
        }on OrbitIdentityException catch(e){
          if(e.statusCode!=404)rethrow;
          // A legacy ID still needs its original authenticated envelope.
          // A denied new ID cannot pass the separate encrypted media policy.
          final device=await _trustedDevice();
          await _check(owner,generation);
          bytes=await _media.downloadPhoto(mediaId,deviceId:device.id,
            privateKey:device.privateKey,publicKey:device.publicKey,maxPlainBytes:1024*1024);
        }
        await _check(owner,generation);
        if(bytes.isEmpty)throw const FormatException('Empty avatar');
        while(_cache.length>=64&&!_cache.containsKey(key)){
          final evicted=_cache.remove(_cache.keys.first);
          if(evicted!=null)unawaited(MemoryImage(evicted.bytes).evict());
        }
        _cache[key]=(bytes:bytes,verified:DateTime.now());
        return bytes;
      }catch(_){
        if(generation==_generation){
          final removed=_cache.remove(key);
          if(removed!=null)unawaited(MemoryImage(removed.bytes).evict());
        }
        rethrow;
      }
    }();
    _pending[key]=job;
    try{return await job;}finally{if(identical(_pending[key],job))_pending.remove(key);}
  }
  /// Rewrap existing avatar keys on an authorized owner device, never reupload
  /// plaintext. Laravel rechecks accepted friendship and trusted devices.
  Future<void> syncOwn({bool force=false}) async{
    if(!_foreground)return;
    if(_syncing){if(force)_syncQueued=true;return;}
    _syncing=true;
    String phase='account';
    int? startedGeneration;
    try{
      final owner=await _account(null),generation=_generation;
      startedGeneration=generation;
      final now=DateTime.now();
      if(_retryNotBefore!=null&&now.isBefore(_retryNotBefore!))return;
      if(!force&&_lastSync!=null&&now.difference(_lastSync!)<const Duration(seconds:30))return;
      _lastSync=now;
      phase='profile';
      final profile=await _identity.profile();
      if(profile['avatar_transport']=='https')return;
      final mediaId=profile['avatar_media_id'];
      if(profile['_offline_cached']==true||mediaId is! String||mediaId.length!=36)return;
      phase='trusted_device';
      final device=await _trustedDevice();
      await _check(owner,generation);
      final scope='/media/'+Uri.encodeComponent(mediaId);
      phase='recipient_discovery';
      final first=await _media.control('GET',scope+'/avatar-recipients');
      final rows=first['devices'];
      if(rows is! List)throw const FormatException('Invalid avatar recipients.');
      if(rows.isEmpty){_retryNotBefore=null;return;}
      phase='owner_envelope';
      final envelope=await _media.control('GET',scope+'/key-envelope?device_id='+Uri.encodeComponent(device.id)+'&variant=original');
      final wrapped=envelope['wrapped_key_ciphertext'];
      if(wrapped is! String)throw const FormatException('Owner envelope missing.');
      phase='owner_key_unwrap';
      final key=await _crypto.unwrapKey(wrapped,privateKey:device.privateKey,publicKey:device.publicKey);
      try{
        if(key.owner!=owner||key.purpose!='avatar'||key.variant!='original')throw const FormatException('Avatar key context mismatch.');
        final sealed=OrbitSealedMedia(file:File(''),key:key.key,
          noncePrefix:Uint8List.fromList(key.prefix),plainBytes:key.length,bytes:0,
          sha256:'',ownerId:owner,transferId:key.transfer,purpose:'avatar',variant:'original');
        phase='friend_grants';
        await shareWithFriends(mediaId:mediaId,sealed:sealed,media:_media,crypto:_crypto,
          guard:()=>_check(owner,generation),firstBatch:first);
        _retryNotBefore=null;
      }finally{key.key.fillRange(0,key.key.length,0);}
    }catch(error){
      // Lifecycle cancellation is not a sharing failure. All real failures
      // have a safe stage/status and a bounded backoff, never a retry storm.
      if(!_foreground||(startedGeneration!=null&&startedGeneration!=_generation)){
        _lastSync=null;
      }else{
        final status=error is OrbitIdentityException?error.statusCode:null;
        final delay=error is OrbitIdentityException&&error.statusCode==429
          ?error.retryAfter??const Duration(minutes:1):const Duration(seconds:45);
        _retryNotBefore=DateTime.now().add(delay);
        final missingOwnKey=error is OrbitIdentityException&&status==404&&
          error.message=='Current device has no avatar key.';
        debugPrint(missingOwnKey
          ?'Orbit avatar: current device lacks owner envelope; use an authorized owner device to restore photo access.'
          :'Orbit avatar friend sharing failed at $phase: ${error.runtimeType} HTTP ${status??"n/a"}');
      }
    }finally{
      _syncing=false;
      if(_syncQueued){_syncQueued=false;if(_foreground)unawaited(syncOwn(force:true));}
    }
  }
}
