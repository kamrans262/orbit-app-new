import 'package:flutter/material.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/widgets/app_primary_button.dart';
import '../../../core/widgets/app_screen_header.dart';
import '../../auth/data/orbit_identity_client.dart';
import '../data/orbit_chat_history_transfer.dart';

class OrbitChatHistoryTransferScreen extends StatefulWidget {
  const OrbitChatHistoryTransferScreen({super.key});
  @override
  State<OrbitChatHistoryTransferScreen> createState()=>_OrbitChatHistoryTransferScreenState();
}

class _OrbitChatHistoryTransferScreenState extends State<OrbitChatHistoryTransferScreen>{
  final _service=OrbitChatHistoryTransfer();
  final _identity=OrbitIdentityClient.instance;
  List<Map<String,dynamic>> _targets=[];
  bool _loading=true,_ready=false,_busy=false,_cancel=false;
  String? _target,_notice;
  int _pending=0;
  @override
  void initState(){super.initState();_load();}

  Future<void> _load()async{
    if(mounted)setState((){_loading=true;_ready=false;});
    try{
      final status=await _service.status();
      final devices=await _identity.devices();
      final targets=devices.where((d)=>d['is_current']!=true&&d['trust_state']=='trusted'
        &&d['revoked_at']==null&&d['key_registered']==true).toList();
      if(!mounted)return;
      setState((){_targets=targets;_pending=status['pending'] as int;
        if(!targets.any((d)=>d['id']==_target))_target=null;
        _ready=status['available']==true;_loading=false;});
    }catch(_){
      if(mounted)setState((){_ready=false;_loading=false;
        _notice='Chat transfer is unavailable. Check your trusted-device status and connection.';});
    }
  }

  Future<void> _run(bool sending)async{
    if(_busy||!_ready||(sending&&_target==null))return;
    final target=_target;
    if(sending){
      final name=_targets.singleWhere((d)=>d['id']==target)['name']??'Other device';
      final yes=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
        title:const Text('Transfer private history?'),
        content:Text('Send eligible encrypted text history to $name? Only approve your own device.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('Cancel')),
          TextButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Transfer'))]));
      if(yes!=true||!mounted)return;
    }
    setState((){_busy=true;_cancel=false;_notice=sending?'Preparing encrypted history…':'Restoring history…';});
    bool active()=>mounted&&!_cancel;
    void progress(int count,int skipped){
      if(mounted)setState(()=>_notice=sending?'Queued $count · $skipped unavailable':'Restored $count messages');
    }
    try{
      if(sending){
        final result=await _service.sendTo(target!,active:active,progress:progress);
        if(mounted)setState(()=>_notice='Queued ${result.accepted} eligible text messages. Open Restore on your other phone. ${result.skipped} could not be transferred.');
      }else{
        final count=await _service.receive(active:active,progress:progress);
        if(mounted)setState(()=>_notice='Restored $count new text messages. Reopen your chats to view them.');
      }
    }catch(_){
      if(mounted)setState(()=>_notice=_cancel?
        'Stopped. Already queued or restored history is preserved.':
        'Transfer interrupted. Already completed history is preserved; retry while both devices are trusted.');
    }finally{
      if(mounted){
        setState(()=>_busy=false);
        await _load();
      }
    }
  }

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:Scaffold(
    backgroundColor:AppColors.background,
    body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:600),
      child:ListView(padding:const EdgeInsets.all(20),children:[
        AppScreenHeader(title:'Chat history',onBack:()=>Navigator.of(context).maybePop()),
        const SizedBox(height:20),
        Text('Move history to another phone',style:AppTypography.smallHeading),
        const SizedBox(height:8),
        Text('Transfer eligible direct and Circle text messages from your previous trusted device. Both phones must remain approved. No private keys are copied.',style:AppTypography.bodyMuted),
        const SizedBox(height:12),
        Text('Only messages still verifiable on the server (up to 30 days). Media, expired or deleted messages and pending unsent messages are excluded. Temporary encrypted transfers expire after 24 hours.',style:AppTypography.bodyMuted),
        const SizedBox(height:20),
        if(_loading||_busy)const LinearProgressIndicator(),
        if(_notice!=null)...[const SizedBox(height:12),Text(_notice!,style:AppTypography.body)],
        const SizedBox(height:20),
        if(_ready)...[
          if(_targets.isNotEmpty)...[
            DropdownButtonFormField<String>(initialValue:_target,isExpanded:true,
              decoration:const InputDecoration(labelText:'Destination device'),
              items:_targets.map((d)=>DropdownMenuItem<String>(value:d['id'] as String,
                child:Text('${d['name']??'Device'} · ${d['platform']??''}',overflow:TextOverflow.ellipsis))).toList(),
              onChanged:_busy?null:(id)=>setState(()=>_target=id)),
            const SizedBox(height:12),
            AppPrimaryButton(label:'Transfer from this phone',enabled:!_busy&&_target!=null,onPressed:()=>_run(true)),
            const SizedBox(height:18),
          ],
          Text('Pending on this phone: $_pending',style:AppTypography.body),
          const SizedBox(height:10),
          AppPrimaryButton(label:'Restore on this phone',enabled:!_busy,onPressed:()=>_run(false)),
          if(_busy)TextButton(onPressed:()=>setState(()=>_cancel=true),child:const Text('Stop after current step')),
        ]else if(!_loading)TextButton(onPressed:_load,child:const Text('Try again')),
      ]))))));
}
