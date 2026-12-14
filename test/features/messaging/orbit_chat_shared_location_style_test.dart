import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/location/data/orbit_location_models.dart';
import 'package:orbit_ui/features/direct_chat/domain/models/direct_chat_models.dart';
import 'package:orbit_ui/features/direct_chat/presentation/screens/direct_chat_screen.dart';
import 'package:orbit_ui/features/direct_chat/presentation/widgets/live_location_card.dart';
import 'package:orbit_ui/features/group_chat/domain/models/group_chat_models.dart';
import 'package:orbit_ui/features/group_chat/presentation/screens/group_chat_screen.dart';

void main() {
  const marker = 'orbit:location-share:v1';

  test('Chat preview rejects unscoped, precise, or mismatched location data',(){
    final now=DateTime.now().toUtc();
    final point=<String,dynamic>{
      'user_id':'friend','latitude':30.19,'longitude':71.47,
      'precision':'approximate','observed_at':now.toIso8601String(),
      'age_seconds':1,'state':'updated',
    };
    final response=<String,dynamic>{
      'markers':[point],'server_time':now.toIso8601String(),
      'realtime_available':false,'preview_ttl_seconds':20,
    };
    expect(OrbitChatLocationPreview.parse(response,'friend'),isNotNull);
    expect(OrbitChatLocationPreview.parse(response,'other'),isNull);
    expect(OrbitChatLocationPreview.parse({...response}..remove('preview_ttl_seconds'),'friend'),isNull);
    expect(OrbitChatLocationPreview.parse({...response,'markers':[{...point,'precision':'precise'}]},'friend'),isNull);
  });

  testWidgets('Original live location card removes authorization data on refresh',
      (tester) async {
    var allowed=true;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:LiveLocationCard(
      title:'Shared location',subtitle:'Location available when authorized',
      onViewMap:(){},
      previewLoader:()async=>allowed?OrbitChatLocationPreview(
        OrbitLocationMarker(userId:'friend',latitude:30.19,longitude:71.47,
          precision:'approximate',observedAt:DateTime.now(),ageSeconds:1,state:'updated'),
        DateTime.now().add(const Duration(seconds:20))):null,
    ))));
    await tester.pump();
    await tester.pump();
    expect(find.text('Sharing live location'),findsOneWidget);
    allowed=false;
    await tester.pump(const Duration(seconds:10));
    await tester.pump();
    expect(find.text('Sharing live location'),findsNothing);
    expect(find.text('Shared location'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Direct chat uses the original location card with honest send state',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var opened = false;
    await tester.pumpWidget(MaterialApp(home: DirectChatScreen(
      person: const DirectChatPerson(id: 'friend', name: 'Friend'),
      conversationId: 'thread',
      currentUserId: 'me',
      liveMode: true,
      encryptedTransportReady: true,
      onOpenSharedLocation: (_) => opened = true,
      messages: [
        DirectChatMessage(id: 'local-location-test', conversationId: 'thread',
          type: DirectChatMessageType.sentText, senderId: 'me',
          senderName: 'You', isMine: true, text: marker,
          timestamp: '2:37 PM', createdAt: DateTime(2026, 12, 14),
          showDeliveryStatus: true,
          deliveryStatus: DirectChatDeliveryStatus.failed),
      ],
    )));
    await tester.pumpAndSettle();
    expect(find.byType(LiveLocationCard), findsOneWidget);
    expect(tester.widget<LiveLocationCard>(find.byType(LiveLocationCard)).mapImagePath, isNull);
    expect(find.textContaining('Chat send failed'), findsOneWidget);
    expect(find.text(marker), findsNothing);
    await tester.tap(find.text('View map'));
    await tester.pump();
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Circle chat uses the same location card for a received message',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? opened;
    await tester.pumpWidget(MaterialApp(home: GroupChatScreen(
      title: 'Circle', participants: const [], memberCount: 2,
      onBack: () {}, onVideoCall: () {},
      currentUserId: 'me', liveMode: true, encryptedTransportReady: true,
      onOpenSharedLocation: (message) => opened = message.senderId,
      messages: [
        GroupChatMessage(id: 'received-location',
          type: GroupChatMessageType.receivedText, senderId: 'friend',
          senderName: 'Friend', isMine: false, text: marker,
          timestamp: '2:37 PM', createdAt: DateTime(2026, 12, 14)),
      ],
    )));
    await tester.pumpAndSettle();
    expect(find.byType(LiveLocationCard), findsOneWidget);
    expect(find.text('Shared location'), findsOneWidget);
    expect(find.text(marker), findsNothing);
    await tester.tap(find.text('View map'));
    await tester.pump();
    expect(opened, 'friend');
    expect(tester.takeException(), isNull);
  });
}
