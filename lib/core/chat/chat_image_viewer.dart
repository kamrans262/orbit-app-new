import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../navigation/app_fade_slide_page_route.dart';
import '../widgets/app_circular_icon_button.dart';
import 'chat_media_image.dart';

/// Read-only, in-app view. No public share URL or gallery export.
Future<void> openChatImage(BuildContext context,{required String source,Uint8List? bytes}) async {
  if(source.trim().isEmpty&&(bytes==null||bytes.isEmpty))return;
  await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
    builder:(_)=>Scaffold(
      backgroundColor:Colors.black,
      body:SafeArea(child:Stack(children:[
        Positioned.fill(child:InteractiveViewer(
          minScale:1,maxScale:4,
          child:Center(child:ChatMediaImage(source:source,bytes:bytes,fit:BoxFit.contain)),
        )),
        Positioned(top:10,left:12,child:Builder(builder:(context)=>AppCircularIconButton(
          semanticLabel:'Back',icon:Icons.chevron_left_rounded,
          onPressed:()=>Navigator.of(context).maybePop(),
        ))),
      ])),
    ),
  ));
}
