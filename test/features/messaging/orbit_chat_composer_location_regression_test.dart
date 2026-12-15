import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/direct_chat/domain/models/direct_chat_models.dart';
import 'package:orbit_ui/features/direct_chat/presentation/screens/direct_chat_screen.dart';
import 'package:orbit_ui/features/direct_chat/presentation/widgets/direct_chat_input_bar.dart';
import 'package:orbit_ui/features/group_chat/domain/models/group_chat_models.dart';
import 'package:orbit_ui/features/group_chat/presentation/screens/group_chat_screen.dart';
import 'package:orbit_ui/features/group_chat/presentation/widgets/chat_input_bar.dart';

void main() {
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
