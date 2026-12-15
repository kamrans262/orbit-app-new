import 'package:flutter/material.dart';
import '../navigation/orbit_moment_link.dart';
import '../navigation/orbit_invite_link_runtime.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../app/theme/app_typography.dart';

/// Uses the same licensed offline artwork as the Orbit gift grid. Payloads
/// remain ordinary Unicode, so existing encrypted history needs no migration.
class OrbitEmojiArtwork extends StatelessWidget {
  const OrbitEmojiArtwork(this.emoji,{required this.size,super.key});
  final String emoji;
  final double size;
  static const codes=<int>{
    0x1f45f,0x1f4b8,0x1f91f,0x1f369,0x1f436,0x1f355,0x1f34d,0x1f60e,
    0x1f60a,0x1f389,0x1f431,0x1f343,0x1f600,0x1f601,0x1f602,0x1f970,
    0x1f60d,0x1f618,0x1f929,0x1f973,0x1f62e,0x1f622,0x1f62d,0x1f621,
    0x1f914,0x1f64c,0x1f44f,0x1f44d,0x1f44e,0x1f64f,0x2764,0x1f495,
    0x1f49c,0x1f4af,0x1f382,0x1f525,0x2728,0x1f31f,0x1f308,0x2615,
    0x1f338,0x1f33b,0x1f4aa,0x1f91d,0x1f44b,0x1f48c,0x1faf6,0x1f634,
    0x1f30a,0x1f3d6,0x1f919,
  };
  static int? assetCode(String value){
    final runes=value.runes.where((r)=>r!=0xfe0f).toList();
    return runes.length==1&&codes.contains(runes.first)?runes.first:null;
  }
  @override
  Widget build(BuildContext context){
    final code=assetCode(emoji);
    return code==null?Text(emoji,style:TextStyle(inherit:false,fontSize:size,
      height:1,fontFamily:AppTypography.emojiFontFamily(context),
      fontFamilyFallback:AppTypography.emojiFontFallback))
      :SvgPicture.asset('assets/gifts/${code.toRadixString(16)}.svg',
        width:size,height:size,semanticsLabel:emoji);
  }
}

class ChatRichText extends StatelessWidget {
  const ChatRichText(this.text,{required this.style,this.textAlign=TextAlign.start,
    this.maxLines,this.overflow=TextOverflow.clip,super.key});
  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final int? maxLines;
  final TextOverflow overflow;
  static const List<String> emojiFontFallback=AppTypography.emojiFontFallback;
  static final _emoji=RegExp(
    r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}](?:\uFE0F)?(?:[\u{1F3FB}-\u{1F3FF}])?(?:\u200D[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}](?:\uFE0F)?(?:[\u{1F3FB}-\u{1F3FF}])?)*',
    unicode:true);
  @override
  Widget build(BuildContext context){
    final uri=Uri.tryParse(text.trim());
    final id=uri==null?null:OrbitMomentLink.parse(uri);
    if(id!=null){
      return Semantics(button:true,label:'Watch shared Moment',
        child:GestureDetector(
          behavior:HitTestBehavior.opaque,
          onTap:()=>OrbitInviteLinkRuntime.instance.openMomentFromChat(context,id),
          child:Text('Watch Moment',style:style.copyWith(
            decoration:TextDecoration.underline,fontWeight:FontWeight.w600),
            textAlign:textAlign,maxLines:maxLines,overflow:overflow)));
    }
    final spans=<InlineSpan>[];
    var cursor=0;
    for(final match in _emoji.allMatches(text)){
      if(match.start>cursor)spans.add(TextSpan(text:text.substring(cursor,match.start)));
      final glyph=match.group(0)!;
      spans.add(WidgetSpan(alignment:PlaceholderAlignment.middle,
        child:OrbitEmojiArtwork(glyph,size:(style.fontSize??14)*1.2)));
      cursor=match.end;
    }
    if(cursor<text.length)spans.add(TextSpan(text:text.substring(cursor)));
    return Text.rich(TextSpan(children:spans,style:style.copyWith(
      fontFamilyFallback:style.fontFamilyFallback??emojiFontFallback)),
      textAlign:textAlign,maxLines:maxLines,overflow:overflow);
  }
}
