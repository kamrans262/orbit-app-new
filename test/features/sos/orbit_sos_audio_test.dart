import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/sos/data/orbit_sos_audio.dart';

void main(){
  test('SOS audio uses bounded mono PCM WAV with a valid header',(){
    final pcm=Uint8List(OrbitSosAudioCapture.maxBytes);
    pcm[0]=33;pcm[1]=12;
    final wav=OrbitSosAudioCapture.wav(pcm);
    final header=ByteData.sublistView(wav);
    expect(ascii.decode(wav.sublist(0,4)),'RIFF');
    expect(ascii.decode(wav.sublist(8,12)),'WAVE');
    expect(header.getUint32(4,Endian.little),wav.length-8);
    expect(header.getUint16(22,Endian.little),1);
    expect(header.getUint32(24,Endian.little),16000);
    expect(header.getUint16(34,Endian.little),16);
    expect(header.getUint32(40,Endian.little),pcm.length);
    expect(wav.sublist(44,46),[33,12]);
    expect(()=>OrbitSosAudioCapture.wav(Uint8List(pcm.length+2)),throwsArgumentError);
  });
}
