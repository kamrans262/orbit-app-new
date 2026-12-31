import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:image/image.dart' as img;
import '../../media/data/orbit_bounded_image.dart';

/// M7 image editing happens locally, before M6 ciphertext staging. Decoding
/// and JPEG re-encoding discard source EXIF/GPS and other metadata.
enum MomentFilter {
  natural('Natural'), warm('Warm'), cool('Cool'), portrait('Portrait'),
  film('Film'), night('Night'), soft('Soft'), vibrant('Vibrant'),
  blackAndWhite('Black & White');
  const MomentFilter(this.label);
  final String label;
}

extension MomentFilterPreview on MomentFilter {
  List<double> get previewColorMatrix => switch (this) {
    MomentFilter.natural => <double>[
      1,0,0,0,0, 0,1,0,0,0, 0,0,1,0,0, 0,0,0,1,0],
    MomentFilter.warm => <double>[
      1,0,0,0,15, 0,1,0,0,4, 0,0,1,0,-13, 0,0,0,1,0],
    MomentFilter.cool => <double>[
      1,0,0,0,-10, 0,1,0,0,1, 0,0,1,0,16, 0,0,0,1,0],
    MomentFilter.portrait => <double>[
      1.03,0,0,0,7, 0,1.01,0,0,5, 0,0,1,0,5, 0,0,0,1,0],
    MomentFilter.film => <double>[
      .85,.1,.05,0,13, .07,.86,.07,0,7, .05,.13,.82,0,2,
      0,0,0,1,0],
    MomentFilter.night => <double>[
      .68,0,0,0,0, 0,.76,0,0,0, 0,0,.95,0,9, 0,0,0,1,0],
    MomentFilter.soft => <double>[
      .84,.12,.04,0,6, .07,.86,.07,0,6, .06,.15,.79,0,6,
      0,0,0,1,0],
    MomentFilter.vibrant => <double>[
      1.21,-.15,-.06,0,0, -.09,1.18,-.09,0,0,
      -.08,-.13,1.21,0,0, 0,0,0,1,0],
    MomentFilter.blackAndWhite => <double>[
      .299,.587,.114,0,0, .299,.587,.114,0,0,
      .299,.587,.114,0,0, 0,0,0,1,0],
  };
}


class MomentDrawStroke {
  const MomentDrawStroke(this.points);
  /// Normalized points so preview and exported pixels use identical strokes.
  final List<Offset> points;
}

class MomentPhotoEdit {
  const MomentPhotoEdit({
    this.filter=MomentFilter.natural,
    this.beautyStrength=0,
    this.maxLongSide=1440,
    this.jpegQuality=80,
    this.text='',
    this.strokes=const [],
  });
  final MomentFilter filter;
  /// Optional bounded, subtle local smoothing. Strictly off by default.
  final double beautyStrength;
  final int maxLongSide,jpegQuality;
  final String text;
  final List<MomentDrawStroke> strokes;
}

abstract final class MomentPhotoProcessor {
  /// Android front preview is mirrored; still capture pixels are not.
  /// Normalize EXIF orientation before mirroring and strip metadata once.
  /// The normalized result is used for preview, draft and final upload.
  static Uint8List mirrorAndroidSelfie(Uint8List source){
    final oriented=img.bakeOrientation(OrbitBoundedImage.decode(source));
    final mirrored=img.flipHorizontal(oriented);
    final clean=img.Image(width:mirrored.width,height:mirrored.height);
    img.compositeImage(clean,mirrored);
    return Uint8List.fromList(img.encodeJpg(clean,quality:95));
  }
  static Uint8List render(Uint8List source,MomentPhotoEdit edit){
    if(source.isEmpty || source.length>26*1024*1024){
      throw const FormatException('Photo exceeds the secure editor size limit.');
    }
    if(edit.maxLongSide<480 || edit.maxLongSide>1440 || edit.jpegQuality<60 || edit.jpegQuality>80){
      throw const FormatException('Unsupported photo bandwidth profile.');
    }
    if(!edit.beautyStrength.isFinite || edit.beautyStrength<0 ||
        edit.beautyStrength>0.25){
      throw const FormatException('Beauty adjustment outside safe range.');
    }
    final decoded=OrbitBoundedImage.decode(source);
    var image=img.bakeOrientation(decoded);
    final edge=image.width>image.height?image.width:image.height;
    if(edge>edit.maxLongSide){
      image=img.copyResize(image,
        width:(image.width*edit.maxLongSide~/edge).clamp(1,1440).toInt(),
        height:(image.height*edit.maxLongSide~/edge).clamp(1,1440).toInt(),
        interpolation:img.Interpolation.linear);
    }
    final w=image.width, h=image.height;
    final originalPixels=image;
    image=img.Image(width:w,height:h);
    for(var y=0;y<h;y++){
      for(var x=0;x<w;x++){
        final p=originalPixels.getPixel(x,y);
        final r=p.r.toInt(),g=p.g.toInt(),b=p.b.toInt();
        final l=(r*0.299+g*0.587+b*0.114).round();
        int rr=r,gg=g,bb=b;
        switch(edit.filter){
          case MomentFilter.natural:break;
          case MomentFilter.warm:rr=r+15;gg=g+4;bb=b-13;break;
          case MomentFilter.cool:rr=r-10;gg=g+1;bb=b+16;break;
          case MomentFilter.portrait:
            rr=(r*.95+l*.05+9).round();
            gg=(g*.95+l*.05+7).round();
            bb=(b*.95+l*.05+5).round();
            break;
          case MomentFilter.film:
            rr=(r*.86+l*.14+13).round();
            gg=(g*.83+l*.17+7).round();
            bb=(b*.82+l*.18+2).round();
            break;
          case MomentFilter.night:rr=(r*.68).round();gg=(g*.76).round();bb=(b*.95+9).round();break;
          case MomentFilter.soft:rr=(r*.78+l*.22+6).round();gg=(g*.78+l*.22+6).round();bb=(b*.78+l*.22+6).round();break;
          case MomentFilter.vibrant:rr=(l+(r-l)*1.30).round();gg=(l+(g-l)*1.30).round();bb=(l+(b-l)*1.30).round();break;
          case MomentFilter.blackAndWhite:rr=l;gg=l;bb=l;break;
        }
        if(edit.beautyStrength>0 && x>0 && y>0 && x<w-1 && y<h-1){
          // Small neighborhood blend, never alter the face shape or identity.
          // The source is already baked/oriented and is never written to disk.
          final a=originalPixels.getPixel(x-1,y);
          final b=originalPixels.getPixel(x+1,y);
          final c=originalPixels.getPixel(x,y-1);
          final d=originalPixels.getPixel(x,y+1);
          final blend=edit.beautyStrength;
          rr=(rr*(1-blend)+(a.r+b.r+c.r+d.r)*blend/4).round();
          gg=(gg*(1-blend)+(a.g+b.g+c.g+d.g)*blend/4).round();
          bb=(bb*(1-blend)+(a.b+b.b+c.b+d.b)*blend/4).round();
        }
        image.setPixelRgb(x,y,rr.clamp(0,255).toInt(),
          gg.clamp(0,255).toInt(),bb.clamp(0,255).toInt());
      }
    }
    if(edit.strokes.length>48)throw const FormatException('Too many drawn strokes.');
    for(final stroke in edit.strokes){
      if(stroke.points.length>2000){
        throw const FormatException('Drawing is too detailed.');
      }
      if(stroke.points.length<2)continue;
      for(var i=1;i<stroke.points.length;i++){
        final a=stroke.points[i-1],b=stroke.points[i];
        img.drawLine(image,
          x1:(a.dx.clamp(0.0,1.0)*(w-1)).round(),
          y1:(a.dy.clamp(0.0,1.0)*(h-1)).round(),
          x2:(b.dx.clamp(0.0,1.0)*(w-1)).round(),
          y2:(b.dy.clamp(0.0,1.0)*(h-1)).round(),
          color:img.ColorRgb8(255,255,255),thickness:3);
      }
    }
    final text=edit.text.trim();
    if(text.isNotEmpty){
      if(text.runes.length>80)throw const FormatException('Overlay text too long.');
      img.drawString(image,text,font:img.arial24,
        x:(w*.08).round(),y:(h*.75).round(),
        color:img.ColorRgb8(255,255,255));
    }
    // Encoded output has only rendered pixels: no GPS/EXIF or metadata.
    return Uint8List.fromList(img.encodeJpg(image,quality:edit.jpegQuality));
  }
}
