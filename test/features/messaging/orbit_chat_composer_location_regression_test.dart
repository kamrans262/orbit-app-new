import 'dart:async';
import 'package:orbit_ui/features/location/data/orbit_location_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/direct_chat/domain/models/direct_chat_models.dart';
import 'package:orbit_ui/features/direct_chat/presentation/screens/direct_chat_screen.dart';
import 'package:orbit_ui/features/direct_chat/presentation/widgets/direct_chat_input_bar.dart';
import 'package:orbit_ui/features/group_chat/domain/models/group_chat_models.dart';
import 'package:orbit_ui/features/group_chat/presentation/screens/group_chat_screen.dart';
import 'package:orbit_ui/features/group_chat/presentation/widgets/chat_input_bar.dart';

void main() {
  test('Scoped snapshots never become automatic map markers',(){
    const id='dc2dca36-eb23-4a02-92bf-af94d7f58000';
    final reference=OrbitChatLocationReference.encode(id);
    expect(OrbitChatLocationReference.snapshotId(reference),id);
    expect(OrbitChatLocationReference.isLocation(reference),true);
    expect(OrbitChatLocationReference.snapshotId('orbit:location-share:v2:invalid'),isNull);
    final json=<String,dynamic>{
      'preview_ttl_seconds':20,'live_claimed':false,'server_time':DateTime.now().toIso8601String(),
      'markers':[{'user_id':'sender','latitude':31.59,'longitude':74.33,
        'precision':'approximate','observed_at':DateTime.now().toIso8601String(),
        'age_seconds':300,'state':'snapshot'}],
    };
    expect(OrbitChatLocationPreview.parse(json,'sender',snapshotOnly:true)?.marker.state,'snapshot');
    expect(OrbitChatLocationPreview.parse(json,'other',snapshotOnly:true),isNull);
    expect(OrbitChatLocationPreview.parse(json,'sender'),isNull);
    expect(OrbitLocationMapSnapshot.fromJson(json).markers,isEmpty);
  });
  testWidgets('Direct confirmed snapshot uses existing map card', (tester) async {
    const id='dc2dca36-eb23-4a02-92bf-af94d7f58000';
    var opened=false;
    await tester.pumpWidget(MaterialApp(home:DirectChatScreen(
      person:const DirectChatPerson(id:'peer',name:'Friend'),
      currentUserId:'owner',conversationId:'thread',liveMode:true,encryptedTransportReady:true,
      onOpenSharedLocation:(_){opened=true;},
      messages:[DirectChatMessage(id:'snapshot',conversationId:'thread',
        senderId:'owner',senderName:'You',isMine:true,timestamp:'10:00',
        createdAt:DateTime.now(),type:DirectChatMessageType.sentText,
        text:OrbitChatLocationReference.encode(id))],
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-location-owner-snapshot')),findsOneWidget);
    expect(find.text('View map'),findsOneWidget);
    await tester.tap(find.text('View map'));
    expect(opened,true);
  });

  for(final direct in [true,false]) {
    final label=direct?'Direct':'Circle';
    final field=direct?DirectChatInputKeys.field:ChatInputKeys.textField;
    final send=direct?DirectChatInputKeys.send:ChatInputKeys.sendButton;
    Widget chat({required Future<void> Function(String) onSend,
        String? locationId,bool sending=false}) {
      final now=DateTime.now();
      if(direct) {
        return MaterialApp(home:DirectChatScreen(
          person:const DirectChatPerson(id:'peer',name:'Friend'),
          currentUserId:'owner',conversationId:'thread',
          liveMode:true,encryptedTransportReady:true,
          onSendMessage:(m)=>onSend(m.text??''),
          onOpenSharedLocation:(_){},
          messages:locationId==null?[]:[DirectChatMessage(
            id:locationId,conversationId:'thread',senderId:'owner',
            senderName:'You',isMine:true,timestamp:'10:00',createdAt:now,
            type:DirectChatMessageType.sentText,text:'orbit:location-share:v1',
            deliveryStatus:sending?DirectChatDeliveryStatus.sending:DirectChatDeliveryStatus.sent,
          )],
        ));
      }
      return MaterialApp(home:GroupChatScreen(
        title:'Circle',participants:const [],memberCount:0,
        currentUserId:'owner',liveMode:true,encryptedTransportReady:true,
        onBack:(){},onVideoCall:(){},onSendMessage:onSend,
        onOpenSharedLocation:(_){},
        messages:locationId==null?[]:[GroupChatMessage(
          id:locationId,senderId:'owner',senderName:'You',isMine:true,
          timestamp:'10:00',createdAt:now,type:GroupChatMessageType.sentText,
          text:'orbit:location-share:v1',isSending:sending,
        )],
      ));
    }

    testWidgets('$label clears submitted text immediately and preserves next draft',
        (tester) async {
      final ack=Completer<void>();
      final sent=<String>[];
      await tester.pumpWidget(chat(onSend:(text){sent.add(text);return ack.future;}));
      await tester.pump();
      await tester.enterText(find.byKey(field),'Hi');
      await tester.pump();
      await tester.tap(find.byKey(send));
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(field)).controller!.text,isEmpty);
      expect(sent,['Hi']);
      await tester.enterText(find.byKey(field),'Next draft');
      ack.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(field)).controller!.text,'Next draft');
      expect(sent,['Hi']);
    });

    testWidgets('$label replaces pending location card with canonical card',
        (tester) async {
      Future<void> onSend(String _) async {}
      await tester.pumpWidget(chat(onSend:onSend,locationId:'local-location',sending:true));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-location-owner-local-location')),findsOneWidget);
      await tester.pumpWidget(chat(onSend:onSend,locationId:'canonical'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('live-location-owner-local-location')),findsNothing);
      expect(find.byKey(const ValueKey('live-location-owner-canonical')),findsOneWidget);
    });
  }
}
