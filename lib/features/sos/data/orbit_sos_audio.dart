import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Explicit foreground recording only; never uploads or records in background.
class OrbitSosAudioCapture {
  static const sampleRate=16000;
  static const maxBytes=sampleRate*2*10;
  final AudioRecorder _recorder=AudioRecorder();
  final Completer<void> _finish=Completer<void>();
  bool _cancelled=false;
  bool get cancelled=>_cancelled;
  void cancel(){
    _cancelled=true;
    if(!_finish.isCompleted)_finish.complete();
  }

  Future<Uint8List?> capture() async {
    final pcm=BytesBuilder(copy:true);
    StreamSubscription<Uint8List>? sub;
    Timer? timer;
    var started=false;
    try{
      if(_cancelled || !await _recorder.hasPermission() || _cancelled)return null;
      final stream=await _recorder.startStream(const RecordConfig(
        encoder:AudioEncoder.pcm16bits,sampleRate:sampleRate,numChannels:1));
      started=true;
      if(_cancelled)return null;
      sub=stream.listen((chunk){
        if(_cancelled)return;
        final remaining=maxBytes-pcm.length;
        if(remaining>0)pcm.add(chunk.length<=remaining?chunk:chunk.sublist(0,remaining));
        if(pcm.length>=maxBytes&&!_finish.isCompleted)_finish.complete();
      },onError:(Object error){cancel();},onDone:(){
        if(!_finish.isCompleted)_finish.complete();
      });
      timer=Timer(const Duration(seconds:10),(){
        if(!_finish.isCompleted)_finish.complete();
      });
      await _finish.future;
      await _recorder.stop();
      started=false;
      await sub.cancel();
      sub=null;
      if(_cancelled || pcm.length<sampleRate*2)return null;
      final bytes=pcm.takeBytes();
      try{return wav(bytes);}finally{bytes.fillRange(0,bytes.length,0);}
    }finally{
      timer?.cancel();
      if(started){try{await _recorder.stop();}catch(_){}}
      await sub?.cancel();
      try{await _recorder.dispose();}catch(_){}
      final rest=pcm.takeBytes();rest.fillRange(0,rest.length,0);
    }
  }

  static Uint8List wav(Uint8List pcm){
    final size=pcm.length-(pcm.length%2);
    if(size==0||size>maxBytes)throw ArgumentError('Invalid SOS audio length');
    final output=Uint8List(44+size);
    final header=ByteData.sublistView(output);
    output.setRange(0,4,ascii.encode('RIFF'));
    header.setUint32(4,36+size,Endian.little);
    output.setRange(8,16,ascii.encode('WAVEfmt '));
    header.setUint32(16,16,Endian.little);
    header.setUint16(20,1,Endian.little);
    header.setUint16(22,1,Endian.little);
    header.setUint32(24,sampleRate,Endian.little);
    header.setUint32(28,sampleRate*2,Endian.little);
    header.setUint16(32,2,Endian.little);
    header.setUint16(34,16,Endian.little);
    output.setRange(36,40,ascii.encode('data'));
    header.setUint32(40,size,Endian.little);
    output.setRange(44,44+size,pcm);
    return output;
  }
}

/// Device-only encrypted cache, separated by account and incident. Never
/// available to responders or Admin. Cleared on logout/account switch;
/// the OS may also evict this temporary cache.
class OrbitSosAudioVault {
  static final _cipher=AesGcm.with256bits();
  static const _storage=FlutterSecureStorage();
  static const _keyName='orbit.sos.local.audio.key.v1';
  static int _generation=0;
  static Future<void> _queue=Future<void>.value();
  static Future<T> _serial<T>(Future<T> Function() action){
    final result=_queue.then((_)=>action());
    _queue=result.then<void>((_){},onError:(Object _,StackTrace __){});
    return result;
  }
  static Future<Directory> _directory() async {
    final root=await getTemporaryDirectory();
    return Directory('${root.path}/orbit_sos_audio_v1');
  }
  static Future<File> _file(String owner,String incident) async {
    final digest=await Sha256().hash(utf8.encode('$owner|$incident'));
    final name=digest.bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
    final dir=await _directory();
    return File('${dir.path}/$name.enc');
  }
  static Future<void> save(String owner,String incident,Uint8List wav,
      {required bool Function() valid})=>_serial(()async{
    final generation=_generation;
    if(!valid())throw StateError('Recording no longer authorized');
    var encoded=await _storage.read(key:_keyName);
    if(encoded==null){
      encoded=base64Encode(await (await _cipher.newSecretKey()).extractBytes());
      await _storage.write(key:_keyName,value:encoded);
    }
    final box=await _cipher.encrypt(wav,secretKey:SecretKey(base64Decode(encoded)),
      aad:utf8.encode('$owner|$incident'));
    if(!valid()||generation!=_generation)throw StateError('Recording no longer authorized');
    final file=await _file(owner,incident);
    await file.parent.create(recursive:true);
    await file.writeAsBytes(box.concatenation(),flush:true);
    if(!valid()||generation!=_generation){await file.delete();throw StateError('Recording no longer authorized');}
  });
  static Future<bool> exists(String owner,String incident)=>_serial(()async{
    final file=await _file(owner,incident);
    return await file.exists() && await _storage.read(key:_keyName)!=null;
  });
  static Future<Uint8List?> read(String owner,String incident)=>_serial(()async{
    final file=await _file(owner,incident);
    final key=await _storage.read(key:_keyName);
    if(key==null||!await file.exists())return null;
    if(await file.length()>OrbitSosAudioCapture.maxBytes+100)return null;
    final box=SecretBox.fromConcatenation(await file.readAsBytes(),nonceLength:12,macLength:16);
    return Uint8List.fromList(await _cipher.decrypt(box,secretKey:SecretKey(base64Decode(key)),
      aad:utf8.encode('$owner|$incident')));
  });
  static Future<void> remove(String owner,String incident)=>_serial(()async{
    final file=await _file(owner,incident);
    if(await file.exists())await file.delete();
  });
  static Future<void> clear(){
    _generation++;
    return _serial(()async{
      await _storage.delete(key:_keyName);
      final dir=await _directory();
      if(await dir.exists())await dir.delete(recursive:true);
    });
  }
}
