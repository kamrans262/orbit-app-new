import 'package:flutter/material.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';

import '../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../core/widgets/app_primary_button.dart';
import '../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../data/orbit_messaging_api.dart';
import '../../auth/data/orbit_identity_client.dart';
import 'orbit_live_direct_chat_screen.dart';
import 'orbit_live_group_chat_screen.dart';
import 'orbit_live_messages_screen.dart';

/// Uses Orbit transitions, sheets and the three existing approved screens.
abstract final class OrbitMessagingNavigation {
  static void _notice(BuildContext context,String message){
    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content:Text(message)));
  }

  static Future<void> openList(BuildContext context) async {
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder:(_)=>const OrbitLiveMessagesScreen()));
  }

  static Future<void> openDirect(BuildContext context,{
    required String peerId,required String peerName,String? initialDraft,String? initialOwner,
    VoidCallback? onInitialSubmitted}) async {
    if(peerId.isEmpty)return;
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder:(_)=>OrbitLiveDirectChatScreen(
        peerId:peerId,peerName:peerName,initialDraft:initialDraft,
        initialOwner:initialOwner,onInitialSubmitted:onInitialSubmitted)));
  }

  static Future<void> openCircle(BuildContext context,{
    required String circleId,required String circleName,
    OrbitMessagingApi? messaging,bool existingConversation=false}) async {
    // The listing is already server-authorized. The chat route checks access
    // again, so an existing thread need not block on another consent GET.
    if(existingConversation){
      await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
        builder:(_)=>OrbitLiveGroupChatScreen(circleId:circleId,circleName:circleName)));
      return;
    }
    final api=messaging??OrbitMessagingApi();
    try{
      final status=await api.consent(circleId);
      if(!context.mounted)return;
      if(status['consent_available']==false){_notice(context,'Circle messaging is disabled or your membership does not allow it.');return;}
      if(status['enabled']!=true){
        final eligibility=status['global_eligibility'];
        final needsGlobal=eligibility!='My Circle'&&eligibility!='Everyone';
        final accepted=await showOrbitCircleSheet<bool>(
          context:context,title:'Circle Messaging Permission',
          builder:(sheet)=>Column(
            mainAxisSize:MainAxisSize.min,
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text('Allow encrypted messages with this Circle? '
                '${needsGlobal?'This also changes your global messaging privacy to My Circle. ':''}'
                'Current membership and each other member’s consent still apply. '
                'You can revoke this permission later.'),
              const SizedBox(height:18),
              AppPrimaryButton(label:'Allow Circle Messaging',
                onPressed:()=>Navigator.of(sheet).pop(true)),
              const SizedBox(height:8),
              TextButton(onPressed:()=>Navigator.of(sheet).pop(false),
                child:const AppGradientActionLabel('Not now')),
            ]),
        );
        if(accepted!=true||!context.mounted)return;
        await api.enableReviewedCircleConsent(circleId,allowGlobalChange:needsGlobal);
      }
      if(!context.mounted)return;
      await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
        builder:(_)=>OrbitLiveGroupChatScreen(
          circleId:circleId,circleName:circleName)));
    }on OrbitIdentityException catch(e){
      _notice(context,e.message);
    }catch(_){
      _notice(context,'Circle messaging is unavailable. '
        'Check membership, individual consent and global Privacy Settings.');
    }
  }
}
