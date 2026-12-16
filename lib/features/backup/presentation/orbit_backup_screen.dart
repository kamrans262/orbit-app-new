import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart' as picker;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/app_screen_header.dart';
import '../../../core/widgets/app_primary_button.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../data/orbit_backup_crypto.dart';
import '../data/orbit_backup_service.dart';

class OrbitBackupScreen extends StatefulWidget{
  const OrbitBackupScreen({super.key});
  @override State<OrbitBackupScreen> createState()=>_OrbitBackupScreenState();
}
class _OrbitBackupScreenState extends State<OrbitBackupScreen>{
  final _service=OrbitBackupService();
  final _password=TextEditingController(),_confirm=TextEditingController();
  final _email=TextEditingController(),_code=TextEditingController();
  bool _busy=false,_restoring=false;
  String? _notice,_challenge;
  Map<String,dynamic>? _payload;
  @override void dispose(){
    _payload?.clear();_password.dispose();_confirm.dispose();_email.dispose();_code.dispose();super.dispose();
  }
  Future<void> _run(Future<void> Function() work)async{
    if(_busy)return;
    setState((){_busy=true;_notice=null;});
    try{await work();}
    on OrbitIdentityException catch(e){if(mounted)setState(()=>_notice=e.message);}
    on FormatException{if(mounted)setState(()=>_notice='Invalid backup, recovery password or file size.');}
    catch(_){if(mounted)setState(()=>_notice='Backup operation could not finish. Check your account, file and connection.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _create()async{
    if(_password.text!=_confirm.text||_password.text.length<16){
      setState(()=>_notice='Enter and confirm a separate recovery password of at least 16 characters.');return;
    }
    await _run(()async{
      final result=await _service.create(_password.text);
      if(!mounted)return;
      _password.clear();_confirm.clear();
      final dir=await getTemporaryDirectory();
      final file=File('${dir.path}/Orbit_Backup_${DateTime.now().millisecondsSinceEpoch}.orbit');
      await file.writeAsBytes(result.bytes,flush:true);
      if(!mounted)return;
      final render=context.findRenderObject();
      final origin=render is RenderBox?render.localToGlobal(Offset.zero)&render.size:null;
      await Share.shareXFiles([XFile(file.path,mimeType:'application/octet-stream')],
        subject:'Encrypted Orbit backup',text:'Keep this encrypted file and its recovery password separately.',
        sharePositionOrigin:origin);
      if(mounted)setState(()=>_notice='Backup prepared: ${result.messages} text messages, ${result.keys} media keys. ${result.skipped} unavailable keys. Use your share sheet to save or email the file.');
    });
  }
  Future<void> _pick()async{
    await _run(()async{
      final file=await picker.openFile();
      if(file==null)return;
      if(await file.length()>OrbitBackupCrypto.maxFileBytes)throw const FormatException('Backup size exceeded.');
      final payload=await _service.unlock(await file.readAsBytes(),_password.text);
      if(!mounted){payload.clear();return;}
      _password.clear();_payload?.clear();
      setState((){_payload=payload;_challenge=null;_code.clear();
        _notice='Backup unlocked. Verify your registered email to restore.';});
    });
  }
  Future<void> _otp()async{
    await _run(()async{
      final payload=_payload;if(payload==null)return;
      final challenge=await _service.requestOtp(payload,_email.text);
      if(mounted)setState((){_challenge=challenge;_notice='Restore code sent to your verified email.';});
    });
  }
  Future<void> _restore()async{
    if(_code.text.length!=6)return;
    await _run(()async{
      final payload=_payload,challenge=_challenge;
      if(payload==null||challenge==null)return;
      // A mistyped OTP should not force a new email. Only consume the
      // UI challenge after successful server verification.
      final ticket=await _service.verifyOtp(payload,challenge,_code.text);
      try{
        final result=await _service.restore(payload,ticket);
        if(mounted)setState((){_payload?.clear();_payload=null;_challenge=null;
          _notice='Restored ${result.messages} new text messages and ${result.keys} media keys. ${result.skipped} records could not be restored. Reopen chats and refresh Moments.';});
      }finally{_code.clear();if(mounted)setState(()=>_challenge=null);}
    });
  }
  void _switch(bool restore){
    setState((){_restoring=restore;_password.clear();_confirm.clear();_code.clear();
      _payload?.clear();_payload=null;_challenge=null;_notice=null;});
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:Scaffold(
    backgroundColor:AppColors.background,
    body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:430),
      child:ListView(padding:const EdgeInsets.all(20),children:[
        AppScreenHeader(title:'Backup & Restore',onBack:()=>Navigator.of(context).maybePop()),
        const SizedBox(height:24),
        Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(16)),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Icon(Icons.shield_outlined,color:Color(0xFF7C3AED),size:32),
            const SizedBox(height:8),
            Text('Encrypted backup',style:AppTypography.smallHeading),
            const SizedBox(height:8),
            Text('Save completed chat text and available Moment/profile photo keys. Your separate recovery password protects the file. Never send the password with the backup.',style:AppTypography.bodyMuted),
          ])),
        const SizedBox(height:16),
        Row(children:[Expanded(child:TextButton(onPressed:_busy?null:()=>_switch(false),child:Text('Create backup',style:TextStyle(fontWeight:!_restoring?FontWeight.bold:FontWeight.normal)))),
          Expanded(child:TextButton(onPressed:_busy?null:()=>_switch(true),child:Text('Restore backup',style:TextStyle(fontWeight:_restoring?FontWeight.bold:FontWeight.normal))))]),
        const SizedBox(height:12),
        if(_payload==null)...[
          TextField(controller:_password,enabled:!_busy,obscureText:true,autocorrect:false,
            decoration:const InputDecoration(labelText:'Backup recovery password',helperText:'At least 16 characters')),
          if(!_restoring)...[
            const SizedBox(height:10),
            TextField(controller:_confirm,enabled:!_busy,obscureText:true,autocorrect:false,
              decoration:const InputDecoration(labelText:'Confirm recovery password')),
            const SizedBox(height:16),
            AppPrimaryButton(label:'Create & share backup',enabled:!_busy,onPressed:_create),
          ]else...[
            const SizedBox(height:16),
            AppPrimaryButton(label:'Select encrypted backup',enabled:!_busy,onPressed:_pick),
          ],
        ]else...[
          TextField(controller:_email,enabled:!_busy&&_challenge==null,keyboardType:TextInputType.emailAddress,
            decoration:const InputDecoration(labelText:'Registered email')),
          const SizedBox(height:12),
          AppPrimaryButton(label:_challenge==null?'Send restore OTP':'Resend restore OTP',enabled:!_busy,onPressed:_otp),
          if(_challenge!=null)...[
            const SizedBox(height:12),
            TextField(controller:_code,enabled:!_busy,keyboardType:TextInputType.number,
              inputFormatters:[FilteringTextInputFormatter.digitsOnly,LengthLimitingTextInputFormatter(6)],
              decoration:const InputDecoration(labelText:'6-digit OTP')),
            const SizedBox(height:12),
            AppPrimaryButton(label:'Verify OTP & restore',enabled:!_busy,onPressed:_restore),
          ],
        ],
        if(_busy)...[const SizedBox(height:16),const LinearProgressIndicator()],
        if(_notice!=null)...[const SizedBox(height:12),Text(_notice!,style:AppTypography.body)],
        const SizedBox(height:20),
        Text('Restore requires an approved device and current server authorization. Expired or deleted content, unavailable keys, old unverified messages and chat attachments cannot be restored. This version backs up keys, not photo/video files.',style:AppTypography.bodyMuted),
      ]))))));
}
