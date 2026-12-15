import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orbit_ui/core/chat/chat_rich_text.dart';
import 'package:orbit_ui/core/navigation/orbit_moment_link.dart';

void main(){
  const id='12345678-1234-4234-8234-123456789abc';
  final official=OrbitMomentLink.create(id).toString();
  test('Official Moment links contain a reference but no access token',(){
    expect(OrbitMomentLink.parse(Uri.parse(official)),id);
    expect(Uri.parse(official).query,isEmpty);
    expect(OrbitMomentLink.parse(Uri.parse('$official?token=x')),isNull);
    expect(OrbitMomentLink.parse(Uri.parse('https://example.org/moment/$id')),isNull);
  });
  testWidgets('Official Moment reference renders a watch action',(tester)async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ChatRichText(
      official,style:const TextStyle(fontSize:14)))));
    expect(find.text('Watch Moment'),findsOneWidget);
    expect(find.bySemanticsLabel('Watch shared Moment'),findsOneWidget);
  });
  testWidgets('Untrusted URLs remain ordinary chat text',(tester)async{
    const text='https://example.org/moment/$id';
    await tester.pumpWidget(const MaterialApp(home:Scaffold(body:ChatRichText(
      text,style:TextStyle(fontSize:14)))));
    expect(find.text('Watch Moment'),findsNothing);
    expect(find.text(text,findRichText:true),findsOneWidget);
  });
}
