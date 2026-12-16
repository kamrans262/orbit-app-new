import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

/// Fixed, bounded v1 file format. All account identifiers and content keys
/// are inside the authenticated ciphertext; no plaintext temporary files.
class OrbitBackupCrypto {
  static const maxFileBytes=16*1024*1024;
  static const _format='orbit-backup-v1';
  static final _random=Random.secure();
  static List<int> randomBytes(int count)=>List.generate(count,(_)=>_random.nextInt(256));
  static Future<Uint8List> _key(String password,List<int> salt) =>
    compute(_derive,(password:password,salt:salt));
  static Future<Uint8List> _derive(({String password,List<int> salt}) args) async =>
    Uint8List.fromList(await (await Argon2id(parallelism:1,memory:19456,iterations:2,
      hashLength:32).deriveKey(secretKey:SecretKey(utf8.encode(args.password)),
      nonce:args.salt)).extractBytes());
  static void validatePassword(String password){
    if(password.length<16||password.length>256){
      throw const FormatException('Use a separate recovery password of 16–256 characters.');
    }
  }
  static Future<Uint8List> seal(Map<String,dynamic> payload,String password)async{
    validatePassword(password);
    final clear=Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    if(clear.length>10*1024*1024)throw const FormatException('Backup exceeds size limit.');
    final salt=randomBytes(16),nonce=randomBytes(12),key=await _key(password,salt);
    try{
      final box=await AesGcm.with256bits().encrypt(clear,secretKey:SecretKey(key),
        nonce:nonce,aad:utf8.encode(_format));
      return Uint8List.fromList(utf8.encode(jsonEncode({'format':_format,
        'salt':base64Encode(salt),'nonce':base64Encode(nonce),
        'mac':base64Encode(box.mac.bytes),'ciphertext':base64Encode(box.cipherText)})));
    }finally{key.fillRange(0,key.length,0);clear.fillRange(0,clear.length,0);}
  }
  static Future<Map<String,dynamic>> open(Uint8List file,String password)async{
    validatePassword(password);
    if(file.isEmpty||file.length>maxFileBytes)throw const FormatException('Invalid backup size.');
    final map=Map<String,dynamic>.from(jsonDecode(utf8.decode(file)) as Map);
    if(map['format']!=_format)throw const FormatException('Unsupported backup format.');
    final salt=base64Decode(map['salt'] as String),nonce=base64Decode(map['nonce'] as String);
    final mac=base64Decode(map['mac'] as String),cipher=base64Decode(map['ciphertext'] as String);
    if(salt.length!=16||nonce.length!=12||mac.length!=16||cipher.length>10*1024*1024){
      throw const FormatException('Malformed backup.');
    }
    final key=await _key(password,salt);
    Uint8List? clear;
    try{
      clear=Uint8List.fromList(await AesGcm.with256bits().decrypt(
        SecretBox(cipher,nonce:nonce,mac:Mac(mac)),secretKey:SecretKey(key),aad:utf8.encode(_format)));
      return Map<String,dynamic>.from(jsonDecode(utf8.decode(clear)) as Map);
    }finally{key.fillRange(0,key.length,0);clear?.fillRange(0,clear.length,0);}
  }
}
