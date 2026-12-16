import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/backup/data/orbit_backup_crypto.dart';

void main(){
  test('Encrypted archive round trips and rejects wrong password and tampering',()async{
    const password='different recovery phrase 2026';
    final payload=<String,dynamic>{'owner':'private owner','messages':[{'id':'one','text':'private chat'}],
      'keys':[{'key':'private media key'}]};
    final file=await OrbitBackupCrypto.seal(payload,password);
    expect(utf8.decode(file),isNot(contains('private chat')));
    expect(utf8.decode(file),isNot(contains('private media key')));
    expect(await OrbitBackupCrypto.open(file,password),payload);
    await expectLater(OrbitBackupCrypto.open(file,'another recovery phrase'),throwsA(anything));
    final outer=jsonDecode(utf8.decode(file)) as Map;
    final cipher=base64Decode(outer['ciphertext'] as String);
    cipher[0]^=1;outer['ciphertext']=base64Encode(cipher);
    await expectLater(OrbitBackupCrypto.open(Uint8List.fromList(utf8.encode(jsonEncode(outer))),password),throwsA(anything));
  },timeout:const Timeout(Duration(minutes:3)));
}
