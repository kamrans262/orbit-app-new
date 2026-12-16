import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../auth/data/orbit_identity_client.dart';
import 'orbit_messaging_models.dart';

/// A queued send is already encrypted separately for every eligible device.
/// Never persist unsent plaintext or pre-ratchet key state in the outbox.
class OrbitQueuedCiphertext {
  const OrbitQueuedCiphertext({required this.clientId,
    required this.conversationId,required this.kind,
    required this.protocol,required this.groupEpoch,
    required this.envelopes});
  final String clientId,conversationId,kind,protocol;
  final int groupEpoch;
  final List<OrbitCipherEnvelope> envelopes;
  Map<String,Object?> toJson()=>{
    'client_id':clientId,'conversation_id':conversationId,
    'kind':kind,'protocol':protocol,'group_epoch':groupEpoch,
    'envelopes':envelopes.map((e)=>e.toJson()).toList(),
  };
  factory OrbitQueuedCiphertext.fromJson(Map<String,dynamic> j) {
    final raw=j['envelopes'];
    if(raw is! List)throw const FormatException('Malformed encrypted outbox.');
    return OrbitQueuedCiphertext(
      clientId:j['client_id'] as String,
      conversationId:j['conversation_id'] as String,
      kind:j['kind'] as String,protocol:j['protocol'] as String,
      groupEpoch:(j['group_epoch'] as num).toInt(),
      envelopes:raw.map((v){
        final e=Map<String,dynamic>.from(v as Map);
        return OrbitCipherEnvelope(
          deviceId:e['device_id'] as String,
          ciphertextB64:e['ciphertext_b64'] as String,
          headerB64:e['protocol_header_b64'] as String);
      }).toList(growable:false));
  }
}
class OrbitLocalDecryptedMessage {
  const OrbitLocalDecryptedMessage({
    required this.id,required this.conversationId,
    required this.senderId,required this.kind,
    required this.text,required this.createdAt,this.envelopeId});
  final String id,conversationId,senderId,kind,text;
  final String? envelopeId;
  final DateTime createdAt;
}

/// Each record is AES-256-GCM encrypted with a random nonce + owner/record
/// associated data. The key stays in OS secure storage, not SQLite.
/// SQLite is durable transport/history storage, NOT a ratchet state store.
/// Ratchet persistence must be implemented by the vetted E2EE binding.
class OrbitMessagingLocalVault {
  OrbitMessagingLocalVault({OrbitIdentityClient? identity,
    FlutterSecureStorage? storage}):
      _identity=identity??OrbitIdentityClient.instance,
      _storage=storage??const FlutterSecureStorage();

  final OrbitIdentityClient _identity;
  final FlutterSecureStorage _storage;
  static const keyPrefix='orbit.m13.localkey.v1.';
  final AesGcm _cipher=AesGcm.with256bits();

  String _name(String owner) {
    final digest=crypto.sha256.convert(utf8.encode(owner)).toString();
    return 'orbit_m13_'+digest+'.db';
  }

  Future<String> _path(String owner) async {
    final folder=await getApplicationSupportDirectory();
    return folder.path+Platform.pathSeparator+_name(owner);
  }
  Future<String> _owner() async {
    final id=await _identity.currentLocalSocialOwner();
    if(id==null||id.isEmpty)throw OrbitIdentityException(
        'Sign in to access locally encrypted Messages.',401);
    return id;
  }
  Future<void> _sameOwner(String owner) async {
    if(await _owner()!=owner)throw OrbitIdentityException(
      'Account changed. Local messaging access denied.',401);
  }

  Future<SecretKey> _key(String owner,{bool create=false}) async {
    final id=keyPrefix+owner;
    var encoded=await _storage.read(key:id);
    if(encoded==null && create){
      await _sameOwner(owner);
      final secret=await _cipher.newSecretKey();
      final bytes=await secret.extractBytes();
      encoded=base64Encode(bytes);
      await _storage.write(key:id,value:encoded);
    }
    if(encoded==null)throw OrbitIdentityException(
        'Local encrypted Messages are unavailable on this device.',403);
    final raw=base64Decode(encoded);
    if(raw.length!=32)throw const FormatException('Invalid local vault key.');
    return SecretKey(raw);
  }

  /// Prevent conversation IDs, message IDs and client retry IDs from
  /// remaining readable in SQLite indexes or journal pages.
  Future<String> _index(String owner,String id) async {
    final raw=await (await _key(owner,create:true)).extractBytes();
    return crypto.Hmac(crypto.sha256,raw)
      .convert(utf8.encode(owner+'|'+id)).toString();
  }

  Future<String> _seal(String owner,String id,String source) async {
    final secret=await _key(owner,create:true);
    final nonce=_cipher.newNonce();
    final box=await _cipher.encrypt(utf8.encode(source),
      secretKey:secret,nonce:nonce,aad:utf8.encode(owner+'|'+id));
    return jsonEncode({
      'n':base64Encode(box.nonce),
      'c':base64Encode(box.cipherText),
      'm':base64Encode(box.mac.bytes),
    });
  }
  Future<String> _unseal(String owner,String id,String encoded) async {
    final key=await _key(owner);
    final obj=Map<String,dynamic>.from(jsonDecode(encoded) as Map);
    final box=SecretBox(base64Decode(obj['c'] as String),
      nonce:base64Decode(obj['n'] as String),
      mac:Mac(base64Decode(obj['m'] as String)));
    final bytes=await _cipher.decrypt(box,secretKey:key,
      aad:utf8.encode(owner+'|'+id));
    return utf8.decode(bytes);
  }

  Future<T> _db<T>(String owner,Future<T> Function(Database db) job) async {
    await _sameOwner(owner);
    final path=await _path(owner);
    final db=await openDatabase(path,version:2,
      onConfigure:(db) async {
        await db.execute('PRAGMA synchronous = FULL');
      },
      onCreate:(db,version) async {
        await db.execute('CREATE TABLE outbox('
          'client_id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL,'
          'blob_enc TEXT NOT NULL,created_at INTEGER NOT NULL,'
          'requires_review INTEGER NOT NULL DEFAULT 0)');
        await db.execute('CREATE INDEX outbox_created ON outbox(created_at)');
        await db.execute('CREATE TABLE history('
          'message_id TEXT PRIMARY KEY,conversation_id TEXT NOT NULL,'
          'sender_id TEXT NOT NULL,kind TEXT NOT NULL,'
          'blob_enc TEXT NOT NULL,created_at INTEGER NOT NULL)');
        await db.execute('CREATE INDEX history_by_conversation '
          'ON history(conversation_id,created_at DESC)');
      },
      onUpgrade:(db,oldVersion,newVersion) async{
        if(oldVersion<2){
          // Additive migration; preserve all pre-existing sealed envelopes
          // and their device-bound keys across app upgrades.
          await db.execute('ALTER TABLE outbox ADD COLUMN '
            'requires_review INTEGER NOT NULL DEFAULT 0');
        }
      },
    );
    try {
      await _sameOwner(owner);
      return await job(db);
    }finally{
      await db.close();
    }
  }

  /// Atomically store encrypted transport bytes and an optional encrypted
  /// local-only pending preview. No plaintext appears in SQLite indexes.
  Future<void> queue(OrbitQueuedCiphertext queued,{
      OrbitLocalDecryptedMessage? preview}) async {
    final owner=await _owner();
    final clientIndex=await _index(owner,queued.clientId);
    final conversationIndex=await _index(owner,queued.conversationId);
    final encrypted=await _seal(owner,clientIndex,
      jsonEncode(queued.toJson()));
    String? previewIndex;
    String? previewEncrypted;
    if(preview!=null){
      if(preview.id!='local-${queued.clientId}' ||
          preview.conversationId!=queued.conversationId ||
          preview.senderId!=owner){
        throw OrbitMessagingSecurityException(
          'Pending message owner or transport ID mismatch.',409);
      }
      previewIndex=await _index(owner,preview.id);
      previewEncrypted=await _seal(owner,previewIndex,jsonEncode({
        'message_id':preview.id,
        'conversation_id':preview.conversationId,
        'sender_id':preview.senderId,'kind':preview.kind,
        'text':preview.text,
        'created_at':preview.createdAt.toUtc().toIso8601String(),
      }));
    }
    await _db(owner,(db)=>db.transaction((txn) async{
      await _sameOwner(owner);
      await txn.insert('outbox',{
        'client_id':clientIndex,'conversation_id':conversationIndex,
        'blob_enc':encrypted,'created_at':0,
      },conflictAlgorithm:ConflictAlgorithm.ignore);
      if(previewIndex!=null&&previewEncrypted!=null){
        await txn.insert('history',{
          'message_id':previewIndex,'conversation_id':conversationIndex,
          'sender_id':'sealed','kind':'sealed',
          'blob_enc':previewEncrypted,'created_at':0,
        },conflictAlgorithm:ConflictAlgorithm.ignore);
      }
    }));
  }

  Future<List<OrbitQueuedCiphertext>> pending({int limit=40}) async {
    final owner=await _owner();
    return _db(owner,(db) async {
      final rows=await db.query('outbox',
        orderBy:'rowid ASC',limit:limit.clamp(1,40));
      final result=<OrbitQueuedCiphertext>[];
      for(final r in rows){
        final id=r['client_id'] as String;
        final clear=await _unseal(owner,id,r['blob_enc'] as String);
        result.add(OrbitQueuedCiphertext.fromJson(
          Map<String,dynamic>.from(jsonDecode(clear) as Map)));
      }
      await _sameOwner(owner);
      return result;
    });
  }

  /// Indexed existence check; unlike pending(), this finds any durable
  /// queued encrypted send, even after the first 40 pending entries.
  Future<bool> containsQueuedClientId(String clientId) async {
    final owner=await _owner();
    final index=await _index(owner,clientId);
    return _db(owner,(db) async {
      final rows=await db.query('outbox',columns:['client_id'],
        where:'client_id = ?',whereArgs:[index],limit:1);
      await _sameOwner(owner);
      return rows.isNotEmpty;
    });
  }

  /// Non-retryable 4xx/epoch/consent rejections remain encrypted locally,
  /// with a durable failure flag. Do not silently re-send old ciphertext
  /// after an identity, Circle roster or consent revocation.
  Future<void> markNeedsReview(String clientId) async{
    final owner=await _owner();
    final index=await _index(owner,clientId);
    await _db(owner,(db)=>db.update('outbox',
      {'requires_review':1},where:'client_id = ?',whereArgs:[index]));
  }

  Future<bool> requiresReview(String clientId) async{
    final owner=await _owner();
    final index=await _index(owner,clientId);
    return _db(owner,(db) async{
      final rows=await db.query('outbox',columns:['requires_review'],
        where:'client_id = ?',whereArgs:[index],limit:1);
      return rows.isNotEmpty && rows.first['requires_review']==1;
    });
  }

  Future<Set<String>> reviewRequiredMessageIds(String conversation) async{
    final owner=await _owner();
    final conversationIndex=await _index(owner,conversation);
    return _db(owner,(db) async{
      final rows=await db.query('outbox',
        columns:['client_id','blob_enc'],
        where:'conversation_id = ? AND requires_review = 1',
        whereArgs:[conversationIndex],limit:200);
      final ids=<String>{};
      for(final row in rows){
        final index=row['client_id'] as String;
        final decoded=await _unseal(owner,index,row['blob_enc'] as String);
        final queued=OrbitQueuedCiphertext.fromJson(
          Map<String,dynamic>.from(jsonDecode(decoded) as Map));
        if(queued.conversationId!=conversation){
          throw OrbitMessagingSecurityException(
            'Encrypted retry review scope mismatch.',409);
        }
        ids.add('local-${queued.clientId}');
      }
      return ids;
    });
  }

  /// Only explicitly rejected ciphertext can be discarded, and only
  /// after an Orbit confirmation popup. Waiting/offline ciphertext is never
  /// removed by this action. Preserve the owner's other conversations.
  Future<int> discardReviewRequired(String conversation) async{
    final owner=await _owner();
    final conversationIndex=await _index(owner,conversation);
    return _db(owner,(db) async {
      final rows=await db.query('outbox',
        columns:['client_id','blob_enc'],
        where:'conversation_id = ? AND requires_review = 1',
        whereArgs:[conversationIndex]);
      final pending=<({String packet,String preview})>[];
      for(final row in rows){
        final packetIndex=row['client_id'] as String;
        final decoded=await _unseal(owner,packetIndex,
          row['blob_enc'] as String);
        final record=OrbitQueuedCiphertext.fromJson(
          Map<String,dynamic>.from(jsonDecode(decoded) as Map));
        if(record.conversationId!=conversation){
          throw OrbitMessagingSecurityException(
            'Cannot discard another conversation ciphertext.',409);
        }
        pending.add((packet:packetIndex,
          preview:await _index(owner,'local-${record.clientId}')));
      }
      await _sameOwner(owner);
      await db.transaction((txn) async {
        for(final entry in pending){
          await txn.delete('outbox',
            where:'client_id = ? AND requires_review = 1',
            whereArgs:[entry.packet]);
          await txn.delete('history',
            where:'message_id = ? AND conversation_id = ?',
            whereArgs:[entry.preview,conversationIndex]);
        }
      });
      return pending.length;
    });
  }

  Future<void> acknowledge(String clientId) async {
    final owner=await _owner();
    final index=await _index(owner,clientId);
    final localIndex=await _index(owner,'local-$clientId');
    await _db(owner,(db)=>db.transaction((txn) async {
      await _sameOwner(owner);
      await txn.delete('outbox',where:'client_id = ?',whereArgs:[index]);
      await txn.delete('history',where:'message_id = ?',
        whereArgs:[localIndex]);
    }));
  }

  /// Skip already-committed messages before invoking an irreversible
  /// ratchet decrypt. Server HTTPS polling may replay the same envelope.
  Future<bool> hasMessage(String conversation,String messageId) async {
    final owner=await _owner();
    final messageIndex=await _index(owner,messageId);
    final conversationIndex=await _index(owner,conversation);
    return _db(owner,(db) async {
      final rows=await db.query('history',columns:['message_id'],
        where:'message_id = ? AND conversation_id = ?',
        whereArgs:[messageIndex,conversationIndex],limit:1);
      await _sameOwner(owner);
      return rows.isNotEmpty;
    });
  }

  Future<void> saveDecrypted(OrbitLocalDecryptedMessage message) async {
    final owner=await _owner();
    final index=await _index(owner,message.id);
    final conversationIndex=await _index(owner,message.conversationId);
    // Every private field is sealed, including sender ID, message kind,
    // exact creation time, text and raw conversation/message identifiers.
    final encrypted=await _seal(owner,index,jsonEncode({
      'message_id':message.id,
      'conversation_id':message.conversationId,
      'sender_id':message.senderId,'kind':message.kind,
      'text':message.text,
      if(message.envelopeId!=null)'envelope_id':message.envelopeId,
      'created_at':message.createdAt.toUtc().toIso8601String(),
    }));
    await _db(owner,(db)=>db.insert('history',{
      'message_id':index,'conversation_id':conversationIndex,
      'sender_id':'sealed','kind':'sealed',
      'blob_enc':encrypted,'created_at':0,
    },conflictAlgorithm:ConflictAlgorithm.ignore).then((_){}));
  }

  /// Bounded scan for an explicit same-account device transfer. The caller
  /// seals each eligible text record directly to the other trusted device.
  Future<({List<OrbitLocalDecryptedMessage> items,int? next})> transferPage(
      String expectedOwner,{int after=0}) async {
    await _sameOwner(expectedOwner);
    return _db(expectedOwner,(db)async{
      final rows=await db.rawQuery('SELECT rowid,message_id,blob_enc FROM history '
          'WHERE rowid > ? ORDER BY rowid ASC LIMIT 20',[after]);
      final items=<OrbitLocalDecryptedMessage>[];
      for(final row in rows){
        final value=Map<String,dynamic>.from(jsonDecode(await _unseal(expectedOwner,
          row['message_id'] as String,row['blob_enc'] as String)) as Map);
        final id=value['message_id'] as String;
        final date=DateTime.parse(value['created_at'] as String);
        if(value['kind']!='text'||id.startsWith('local-')||
           date.isBefore(DateTime.now().subtract(const Duration(days:30))))continue;
        final text=value['text'] as String;
        if(text.isEmpty||utf8.encode(text).length>32768)continue;
        items.add(OrbitLocalDecryptedMessage(id:id,
          conversationId:value['conversation_id'] as String,
          senderId:value['sender_id'] as String,kind:'text',text:text,createdAt:date));
      }
      await _sameOwner(expectedOwner);
      return (items:items,next:rows.length==20?rows.last['rowid'] as int:null);
    });
  }

  /// Imported history has no original device envelope or ratchet receipt.
  /// Insert only absent records; never replace a normal decrypted message.
  Future<bool> saveTransferredText(String owner,OrbitLocalDecryptedMessage message) async {
    await _sameOwner(owner);
    if(message.kind!='text'||message.envelopeId!=null||message.id.startsWith('local-')){
      throw const FormatException('Invalid transferred history.');
    }
    final index=await _index(owner,message.id);
    final conversationIndex=await _index(owner,message.conversationId);
    final encrypted=await _seal(owner,index,jsonEncode({
      'message_id':message.id,'conversation_id':message.conversationId,
      'sender_id':message.senderId,'kind':'text','text':message.text,
      'created_at':message.createdAt.toUtc().toIso8601String(),
    }));
    return _db(owner,(db)=>db.transaction((txn)async{
      await _sameOwner(owner);
      final rows=await txn.query('history',columns:['message_id'],
        where:'message_id = ?',whereArgs:[index],limit:1);
      if(rows.isNotEmpty)return false;
      await txn.insert('history',{'message_id':index,'conversation_id':conversationIndex,
        'sender_id':'sealed','kind':'sealed','blob_enc':encrypted,'created_at':0});
      return true;
    }));
  }

  /// Remove only an imported record, never an existing native mailbox record.
  Future<void> discardTransferredText(String owner,String conversation,String messageId) async {
    await _sameOwner(owner);
    final index=await _index(owner,messageId);
    final conversationIndex=await _index(owner,conversation);
    await _db(owner,(db)=>db.transaction((txn)async{
      final rows=await txn.query('history',columns:['blob_enc'],
        where:'message_id = ? AND conversation_id = ?',whereArgs:[index,conversationIndex],limit:1);
      if(rows.isEmpty)return;
      final value=jsonDecode(await _unseal(owner,index,rows.first['blob_enc'] as String)) as Map;
      if(value['envelope_id']!=null)return;
      await _sameOwner(owner);
      await txn.delete('history',where:'message_id = ? AND conversation_id = ?',
        whereArgs:[index,conversationIndex]);
    }));
  }

  /// Preserve complete local history independently of the server's bounded
  /// 30-day encrypted-envelope mailbox. Only the requested page of decrypted
  /// records is retained in memory. SQLite stores neither timestamps nor
  /// unencrypted message IDs; the sortable timestamp stays AEAD-sealed.
  Future<List<OrbitLocalDecryptedMessage>> history(String conversation,
      {int limit=50}) => historyBefore(conversation,limit:limit);

  Future<List<OrbitLocalDecryptedMessage>> historyBefore(
      String conversation,{
        DateTime? before,String? beforeId,int limit=50,
      }) async {
    final owner=await _owner();
    final conversationIndex=await _index(owner,conversation);
    final size=limit.clamp(1,201);
    return _db(owner,(db) async {
      final top=<OrbitLocalDecryptedMessage>[];
      var nextRow=0x7fffffffffffffff; // SQLite signed 64-bit rowid upper bound.
      while(true) {
        // Keyset-scanned encrypted rows keep memory bounded even when the
        // device has years of locally retained, encrypted chat messages.
        final rows=await db.rawQuery(
          'SELECT rowid, message_id, blob_enc FROM history '
          'WHERE conversation_id = ? AND rowid < ? '
          'ORDER BY rowid DESC LIMIT 128',
          [conversationIndex,nextRow]);
        if(rows.isEmpty)break;
        for(final row in rows){
          final hashedId=row['message_id'] as String;
          final clear=await _unseal(owner,hashedId,row['blob_enc'] as String);
          final value=Map<String,dynamic>.from(jsonDecode(clear) as Map);
          if(value['conversation_id']!=conversation) {
            throw const FormatException('Local encrypted chat index mismatch.');
          }
          final message=OrbitLocalDecryptedMessage(
            id:value['message_id'] as String,conversationId:conversation,
            senderId:value['sender_id'] as String,
            kind:value['kind'] as String,text:value['text'] as String,
            envelopeId:value['envelope_id'] as String?,
            createdAt:DateTime.parse(value['created_at'] as String));
          if(before!=null){
            final comparison=message.createdAt.compareTo(before);
            if(comparison>0 || (comparison==0 &&
                message.id.compareTo(beforeId??'')>=0))continue;
          }
          top.add(message);
          top.sort((a,b){
            final date=b.createdAt.compareTo(a.createdAt);
            return date!=0?date:b.id.compareTo(a.id);
          });
          if(top.length>size)top.removeLast();
        }
        nextRow=rows.last['rowid'] as int;
        if(rows.length<128)break;
      }
      await _sameOwner(owner);
      return top.reversed.toList(growable:false);
    });
  }

  /// Delete only the current owner's local encrypted message record once
  /// Laravel confirms redaction. This never asserts deletion from devices
  /// that have already decrypted their own copies.
  Future<void> deleteMessage(String conversation,String messageId) async {
    final owner=await _owner();
    final messageIndex=await _index(owner,messageId);
    final conversationIndex=await _index(owner,conversation);
    await _db(owner,(db) async {
      await db.delete('history',
        where:'message_id = ? AND conversation_id = ?',
        whereArgs:[messageIndex,conversationIndex]);
    });
  }

  /// Wipes the owner's encryption key AND disk DB on logout/account change.
  Future<void> purge(String owner) async {
    if(owner.isEmpty)return;
    await _storage.delete(key:keyPrefix+owner);
    final path=await _path(owner);
    await deleteDatabase(path);
  }
}
