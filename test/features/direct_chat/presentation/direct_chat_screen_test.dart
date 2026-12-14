import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/features/direct_chat/presentation/screens/direct_chat_screen.dart';
import 'package:orbit_ui/core/chat/chat_rich_text.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:orbit_ui/features/direct_chat/domain/models/direct_chat_models.dart';

void main() {
  Future<void> pumpAtSize(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DirectChatScreen.demo()));
    await tester.pumpAndSettle();
  }

  testWidgets('direct chat is responsive on compact phone', (tester) async {
    await pumpAtSize(tester, const Size(320, 568));

    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Daisy'), findsOneWidget);
    expect(find.text('View map'), findsOneWidget);
    expect(find.byKey(DirectChatScreenKeys.scroll), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('encrypted gift history and picker emoji use offline graphics',(tester)async{
    await tester.pumpWidget(const MaterialApp(home:Scaffold(body:ChatRichText(
      'Hello \u{1F45F} \u{1F600} \u{2764}\u{FE0F}',style:TextStyle(fontSize:14)))));
    await tester.pumpAndSettle();
    expect(find.byType(OrbitEmojiArtwork),findsNWidgets(3));
    expect(find.byType(SvgPicture),findsNWidgets(3));
    expect(tester.takeException(),isNull);
  });

  testWidgets('live chat location opens reviewed callback, not demo coordinates',(tester)async{
    var calls=0;
    await tester.pumpWidget(MaterialApp(home:DirectChatScreen(
      person:const DirectChatPerson(id:'friend',name:'Friend'),
      messages:const [],liveMode:true,encryptedTransportReady:true,
      onShareLocation:()async{calls++;})));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('direct_chat_location_button')));
    await tester.pumpAndSettle();
    expect(calls,1);
    expect(tester.takeException(),isNull);
  });

  testWidgets('initial Orbit draft waits for verified chat and sends once',(tester)async{
    var sent=0;
    final ready=ValueNotifier(false);
    addTearDown(ready.dispose);
    await tester.pumpWidget(MaterialApp(home:ValueListenableBuilder<bool>(
      valueListenable:ready,builder:(context,verified,_)=>DirectChatScreen(
        person:const DirectChatPerson(id:'friend',name:'Friend'),
        messages:const [],liveMode:true,encryptedTransportReady:verified,
        initialDraft:'Hello from Orbit',onSendMessage:(message)async{
          expect(message.text,'Hello from Orbit');sent++;
        }))));
    await tester.pumpAndSettle();
    expect(sent,0);
    ready.value=true;
    await tester.pumpAndSettle();
    expect(sent,1);
    await tester.pumpAndSettle();
    expect(sent,1);
  });

  testWidgets('failed live text remains in chat after a mailbox refresh', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390,844));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final refresh=ValueNotifier(0);
    addTearDown(refresh.dispose);
    await tester.pumpWidget(MaterialApp(home:ValueListenableBuilder<int>(
      valueListenable:refresh,builder:(_,__,___)=>DirectChatScreen(
        person:const DirectChatPerson(id:'peer',name:'Friend',statusText:'Live · Lahore'),
        conversationId:'thread',currentUserId:'owner',messages:<DirectChatMessage>[],
        liveMode:true,encryptedTransportReady:true,
        onSendMessage:(_)async=>throw StateError('Recipient keys unavailable'),
      ))));
    await tester.pumpAndSettle();
    expect(find.text('Live · Lahore'),findsOneWidget);
    await tester.enterText(find.byKey(const Key('direct_chat_text_field')),'Keep this message');
    await tester.tap(find.byKey(const Key('direct_chat_send_button')));
    await tester.pumpAndSettle();
    expect(find.text('Keep this message'),findsOneWidget);
    expect(find.text('Failed'),findsOneWidget);
    refresh.value++;
    await tester.pumpAndSettle();
    expect(find.text('Keep this message'),findsOneWidget);
    expect(find.text('Edit unsent message'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('composer sends a dynamic text message', (tester) async {
    await pumpAtSize(tester, const Size(390, 844));

    final field = find.byKey(const Key('direct_chat_text_field'));
    await tester.enterText(field, 'Dynamic backend-ready message');
    await tester.pump();
    await tester.tap(find.byKey(const Key('direct_chat_send_button')));
    await tester.pumpAndSettle();

    expect(find.text('Dynamic backend-ready message'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
