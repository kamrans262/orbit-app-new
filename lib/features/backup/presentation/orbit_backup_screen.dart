import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart' as picker;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/app_screen_header.dart';
import '../../../core/widgets/app_primary_button.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/app_two_option_segmented_control.dart';
import '../../../core/widgets/app_otp_input.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../data/orbit_backup_crypto.dart';
import '../data/orbit_backup_service.dart';

class OrbitBackupScreen extends StatefulWidget {
  const OrbitBackupScreen({super.key,this.service});
  final OrbitBackupService? service;
  @override State<OrbitBackupScreen> createState()=>_OrbitBackupScreenState();
}
class _OrbitBackupScreenState extends State<OrbitBackupScreen>{
  late final _service=widget.service??OrbitBackupService();
  final _password=TextEditingController();
  bool _busy=false,_restoring=false,_showPassword=false;
  String? _notice,_challenge,_maskedEmail;
  String _code='';
  picker.XFile? _file;
  Map<String,dynamic>? _payload;
  @override void dispose(){
    _payload?.clear();_password.dispose();super.dispose();
  }
  Future<void> _run(Future<void> Function() work)async{
    if(_busy)return;
    FocusScope.of(context).unfocus();
    setState((){_busy=true;_notice=null;});
    try{await work();}
    on OrbitIdentityException catch(e){if(mounted)setState(()=>_notice=e.message);}
    on FormatException{if(mounted)setState(()=>_notice='Check your backup file and recovery password.');}
    catch(_){if(mounted)setState(()=>_notice='Could not finish. Check your backup password and connection, then try again.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  bool _validPassword(){
    try{OrbitBackupCrypto.validatePassword(_password.text);return true;}
    on FormatException{setState(()=>_notice='Use a recovery password of 16–256 characters.');return false;}
  }
  Future<void> _create()async{
    if(!_validPassword())return;
    await _run(()async{
      final result=await _service.create(_password.text);
      if(!mounted)return;
      _password.clear();_showPassword=false;
      final dir=await getTemporaryDirectory();
      final file=File('${dir.path}/Orbit_Backup_${DateTime.now().millisecondsSinceEpoch}.orbit');
      await file.writeAsBytes(result.bytes,flush:true);
      if(!mounted)return;
      final render=context.findRenderObject();
      final origin=render is RenderBox?render.localToGlobal(Offset.zero)&render.size:null;
      await Share.shareXFiles([XFile(file.path,mimeType:'application/octet-stream')],
        subject:'Encrypted Orbit backup',text:'Keep your backup recovery password separate from this file.',
        sharePositionOrigin:origin);
      if(mounted)setState(()=>_notice='Backup ready. ${result.messages} messages · ${result.keys} media keys.'
        + (result.skipped>0?' ${result.skipped} keys unavailable.':''));
    });
  }
  Future<void> _pick()async{
    await _run(()async{
      final file=await picker.openFile();
      if(file==null||!mounted)return;
      if(await file.length()>OrbitBackupCrypto.maxFileBytes)throw const FormatException('Backup size exceeded.');
      if(!mounted)return;
      setState((){_file=file;_password.clear();_showPassword=false;_payload?.clear();
        _payload=null;_challenge=null;_maskedEmail=null;_code='';});
    });
  }
  Future<void> _sendOtp(Map<String,dynamic> payload)async{
    final result=await _service.requestOtp(payload);
    if(!mounted)return;
    setState((){_challenge=result.challenge;_maskedEmail=result.maskedEmail;_code='';});
  }
  Future<void> _unlock()async{
    if(_file==null||!_validPassword())return;
    await _run(()async{
      final file=_file!;
      if(await file.length()>OrbitBackupCrypto.maxFileBytes)throw const FormatException('Backup size exceeded.');
      final payload=await _service.unlock(await file.readAsBytes(),_password.text);
      if(!mounted){payload.clear();return;}
      _password.clear();
      setState((){_showPassword=false;_payload=payload;_challenge=null;_code='';});
      // No email field or separate Send OTP step on the normal restore path.
      await _sendOtp(payload);
    });
  }
  Future<void> _resend()async{
    await _run(()async{final payload=_payload;if(payload!=null)await _sendOtp(payload);});
  }
  Future<void> _restore()async{
    if(_code.length!=6)return;
    await _run(()async{
      final payload=_payload,challenge=_challenge;
      if(payload==null||challenge==null)return;
      final ticket=await _service.verifyOtp(payload,challenge,_code);
      try{
        final result=await _service.restore(payload,ticket);
        if(mounted)setState((){_payload?.clear();_payload=null;_file=null;
          _notice='Restored ${result.messages} new messages and ${result.keys} media keys.'
            +(result.skipped>0?' ${result.skipped} records unavailable.':'');});
      }finally{if(mounted)setState((){_code='';_challenge=null;});}
    });
  }
  void _switch(bool restore){
    if(_busy||restore==_restoring)return;
    FocusScope.of(context).unfocus();
    setState((){_restoring=restore;_password.clear();_showPassword=false;
      _file=null;_payload?.clear();_payload=null;_challenge=null;
      _maskedEmail=null;_code='';_notice=null;});
  }
  Widget _passwordField()=>AppTextField(
    label:'Recovery password',hintText:'Enter recovery password',controller:_password,
    fieldKey:const Key('backup_recovery_password'),enabled:!_busy,
    obscureText:!_showPassword,keyboardType:TextInputType.visiblePassword,
    suffixIcon:IconButton(tooltip:_showPassword?'Hide password':'Show password',
      onPressed:_busy?null:()=>setState(()=>_showPassword=!_showPassword),
      icon:Icon(_showPassword?Icons.visibility_off_outlined:Icons.visibility_outlined,
        color:AppColors.textMuted,size:20)));
  Widget _link(String label,VoidCallback action)=>TextButton(
    onPressed:_busy?null:action,
    child:Text(label,style:AppTypography.body.copyWith(color:AppColors.primaryEnd,fontWeight:FontWeight.w600)));
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:Scaffold(
    backgroundColor:AppColors.background,
    body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:430),
      child:ListView(padding:const EdgeInsets.symmetric(horizontal:20,vertical:16),children:[
        AppScreenHeader(title:'Backup & Restore',onBack:()=>Navigator.of(context).maybePop()),
        const SizedBox(height:24),
        Container(padding:const EdgeInsets.all(16),
          decoration:BoxDecoration(color:AppColors.white,borderRadius:BorderRadius.circular(20)),
          child:Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
            Container(width:54,height:54,decoration:BoxDecoration(
              color:AppColors.primaryEnd.withValues(alpha:0.10),shape:BoxShape.circle),
              child:Icon(Icons.shield_outlined,color:AppColors.primaryEnd,size:29)),
            const SizedBox(width:14),
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('Encrypted backup',style:AppTypography.body.copyWith(
                color:AppColors.textPrimary,fontSize:16,fontWeight:FontWeight.w600)),
              const SizedBox(height:4),
              Text('Keep your chats and available media keys safe.',style:AppTypography.body),
            ])),
          ])),
        const SizedBox(height:20),
        AppTwoOptionSegmentedControl(firstLabel:'Create backup',secondLabel:'Restore backup',
          firstSelected:!_restoring,onChanged:(first)=>_switch(!first)),
        const SizedBox(height:24),
        if(!_restoring)...[
          _passwordField(),
          const SizedBox(height:8),
          Text('Use at least 16 characters. Keep this password separate from your backup.',
            style:AppTypography.body.copyWith(fontSize:12)),
          const SizedBox(height:20),
          AppPrimaryButton(label:'Create & share backup',enabled:!_busy,onPressed:_create),
        ]else if(_file==null)...[
          Text('Choose your saved Orbit backup.',style:AppTypography.body),
          const SizedBox(height:16),
          AppPrimaryButton(label:'Choose backup file',enabled:!_busy,onPressed:_pick),
        ]else if(_payload==null)...[
          Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(
            color:AppColors.white,borderRadius:BorderRadius.circular(16)),
            child:Row(children:[
              Icon(Icons.insert_drive_file_outlined,color:AppColors.primaryEnd),
              const SizedBox(width:10),
              Expanded(child:Text(_file!.name,overflow:TextOverflow.ellipsis,style:AppTypography.body)),
              _link('Change',_pick),
            ])),
          const SizedBox(height:16),
          _passwordField(),
          const SizedBox(height:20),
          AppPrimaryButton(label:'Continue',enabled:!_busy,onPressed:_unlock),
        ]else if(_challenge==null)...[
          Text('Verify your registered email to restore.',style:AppTypography.body),
          const SizedBox(height:16),
          AppPrimaryButton(label:'Send verification code',enabled:!_busy,onPressed:_resend),
        ]else...[
          Text('Verify your email',style:AppTypography.smallHeading.copyWith(fontSize:20)),
          const SizedBox(height:8),
          Text('Enter the code sent to $_maskedEmail.',style:AppTypography.body),
          const SizedBox(height:18),
          AppOtpInput(key:ValueKey(_challenge),enabled:!_busy,onChanged:(code)=>setState(()=>_code=code)),
          const SizedBox(height:20),
          AppPrimaryButton(label:'Verify & restore',enabled:!_busy&&_code.length==6,onPressed:_restore),
          _link('Resend code',_resend),
        ],
        if(_busy)...[const SizedBox(height:16),const LinearProgressIndicator()],
        if(_notice!=null)...[const SizedBox(height:12),Text(_notice!,style:AppTypography.body)],
        const SizedBox(height:20),
        Text('Includes eligible chat text and available media keys, not photo or video files.',
          style:AppTypography.body.copyWith(fontSize:12,color:AppColors.textMuted)),
      ]))))));
}
