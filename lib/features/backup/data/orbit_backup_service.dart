import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../../media/data/orbit_media_crypto.dart';
import '../../messaging/data/orbit_messaging_local_vault.dart';
import 'orbit_backup_crypto.dart';

class OrbitBackupService {
  OrbitBackupService({OrbitIdentityClient? identity}):_identity=identity??OrbitIdentityClient.instance;
  final OrbitIdentityClient _identity;
  late final _vault=OrbitMessagingLocalVault(identity:_identity);
  final _crypto=OrbitMediaCrypto();
  static const _path='/me/backup';
  static final _uuid=RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
  Future<String> _owner()async{
    final owner=await _identity.currentLocalSocialOwner();
    if(owner==null||!_uuid.hasMatch(owner))throw StateError('Sign in to Orbit.');
    return owner;
  }
  Future<void> _guard(String owner)async{
    if(await _owner()!=owner)throw StateError('Account changed.');
  }
  Future<Map<String,dynamic>> _request(String method,String route,{Map<String,Object?>? body})async{
    final result=await _identity.socialRequest(method,'$_path$route',body:body);
    return Map<String,dynamic>.from(result['data'] as Map);
  }
  Future<({Uint8List bytes,int messages,int keys,int skipped})> create(String password)async{
    final owner=await _owner(),device=await _identity.trustedMediaDevice();
    final messages=await _vault.backupText(owner);
    final keys=<Map<String,dynamic>>[];
    var skipped=0;
    String? next;
    do{
      await _guard(owner);
      final page=await _request('GET','/media-keys${next==null?'':'?after=${Uri.encodeComponent(next)}'}');
      final items=page['items'] as List;
      if(items.length>50)throw const FormatException('Invalid media key page.');
      for(final item in items){
        try{
          final e=Map<String,dynamic>.from(item as Map);
          final material=await _crypto.unwrapKey(e['wrapped_key_ciphertext'] as String,
            privateKey:device.privateKey,publicKey:device.publicKey);
          try{
            if(!['moment','avatar'].contains(material.purpose)||material.variant!=e['variant'])throw const FormatException('Invalid media key.');
            if(keys.length>=500)throw const FormatException('Media key backup limit reached.');
            keys.add({'envelope_id':e['envelope_id'],'key':base64Encode(material.key),
              'prefix':base64Encode(material.prefix),'owner':material.owner,'transfer':material.transfer,
              'purpose':material.purpose,'variant':material.variant,'length':material.length});
          }finally{material.key.fillRange(0,material.key.length,0);}
        }catch(_){skipped++;}
      }
      final cursor=page['next'] as String?;
      if(cursor!=null&&cursor==next)throw const FormatException('Invalid backup cursor.');
      next=cursor;
    }while(next!=null);
    await _guard(owner);
    final archive=await OrbitBackupCrypto.seal({'owner':owner,'source_device_id':device.id,
      'backup_id':const Uuid().v4(),'messages':messages,'keys':keys},password);
    await _guard(owner);
    return (bytes:archive,messages:messages.length,keys:keys.length,skipped:skipped);
  }
  Future<Map<String,dynamic>> unlock(Uint8List bytes,String password)async{
    final owner=await _owner();
    final payload=await OrbitBackupCrypto.open(bytes,password);
    await _guard(owner);
    if(payload['owner']!=owner)throw StateError('Backup belongs to another account.');
    for(final field in ['source_device_id','backup_id']){
      if(payload[field] is! String||!_uuid.hasMatch(payload[field] as String))throw const FormatException('Invalid backup identity.');
    }
    final messages=payload['messages'],keys=payload['keys'];
    if(messages is! List||messages.length>5000||keys is! List||keys.length>500){
      throw const FormatException('Invalid backup records.');
    }
    return payload;
  }
  Future<({String challenge,String maskedEmail})> requestOtp(Map<String,dynamic> payload)async{
    await _guard(payload['owner'] as String);
    final data=await _request('POST','/request',body:{'backup_id':payload['backup_id'],
      'source_device_id':payload['source_device_id']});
    await _guard(payload['owner'] as String);
    return (challenge:data['challenge_id'] as String,
      maskedEmail:data['masked_email'] as String? ?? 'your registered email');
  }
  Future<String> verifyOtp(Map<String,dynamic> payload,String challenge,String code)async{
    await _guard(payload['owner'] as String);
    final verified=await _request('POST','/verify',body:{'challenge_id':challenge,'code':code.trim()});
    return verified['restore_ticket'] as String;
  }
  Future<({int messages,int keys,int skipped})> restore(Map<String,dynamic> payload,
      String ticket)async{
    final owner=payload['owner'] as String;
    await _guard(owner);
    final device=await _identity.trustedMediaDevice();
    final auth=<String,Object?>{'backup_id':payload['backup_id'],'restore_ticket':ticket};
    var messages=0,keys=0,skipped=0;
    final rawMessages=payload['messages'] as List;
    final byId=<String,String>{};
    for(final raw in rawMessages){
      final row=Map<String,dynamic>.from(raw as Map),id=row['id'],text=row['text'];
      if(id is String&&_uuid.hasMatch(id)&&text is String&&utf8.encode(text).length<=32768)byId[id]=text;
      else {skipped++;}
    }
    final ids=byId.keys.toList();
    for(var i=0;i<ids.length;i+=100){
      await _guard(owner);
      final batch=ids.skip(i).take(100).toList();
      final response=await _request('POST','/restore-messages',body:{...auth,'message_ids':batch});
      final items=response['items'] as List;
      for(final raw in items){
        final row=Map<String,dynamic>.from(raw as Map),id=row['id'] as String;
        if(!batch.contains(id))throw const FormatException('Unexpected message receipt.');
        await _guard(owner);
        final inserted=await _vault.restoreBackupText(owner,OrbitLocalDecryptedMessage(id:id,conversationId:row['conversation_id'] as String,
          senderId:row['sender_id'] as String,kind:'text',text:byId[id]!,
          createdAt:DateTime.parse(row['created_at'] as String)));
        if(inserted)messages++;
      }
      skipped+=batch.length-items.length;
    }
    final rawKeys=payload['keys'] as List;
    final packets=<Map<String,Object?>>[];
    for(final raw in rawKeys){
      await _guard(owner);
      final row=Map<String,dynamic>.from(raw as Map);
      final key=base64Decode(row['key'] as String),prefix=base64Decode(row['prefix'] as String);
      try{
        if(key.length!=32||prefix.length!=8||!['moment','avatar'].contains(row['purpose'])){
          skipped++;continue;
        }
        final sealed=OrbitSealedMedia(file:File(''),key:key,noncePrefix:prefix,
          plainBytes:row['length'] as int,bytes:0,sha256:'',ownerId:row['owner'] as String,
          transferId:row['transfer'] as String,purpose:row['purpose'] as String,variant:row['variant'] as String);
        packets.add({'envelope_id':row['envelope_id'],'wrap':await _crypto.wrapKey(sealed,device.publicKey)});
      }finally{key.fillRange(0,key.length,0);}
    }
    for(var i=0;i<packets.length;i+=20){
      await _guard(owner);
      final batch=packets.skip(i).take(20).toList();
      final response=await _request('POST','/restore-media',body:{...auth,'items':batch});
      final count=response['accepted'] as int;
      keys+=count;skipped+=batch.length-count;
    }
    await _guard(owner);
    return (messages:messages,keys:keys,skipped:skipped);
  }
}
