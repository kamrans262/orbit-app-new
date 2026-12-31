import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import '../../data/moment_photo_processor.dart';
import '../../data/orbit_camera_policy.dart';
import '../../data/orbit_capture_inspection.dart';
import '../../data/orbit_camera_tool_catalog.dart';
import '../../../config/data/orbit_public_config_runtime.dart';
import '../../data/orbit_moment_audience_memory.dart';
import '../../../auth/data/orbit_identity_client.dart';
import 'orbit_moment_draft_player.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../plans/presentation/widgets/orbit_plan_place_field.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:uuid/uuid.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/widgets/app_primary_button.dart';
import '../../../../core/widgets/app_secondary_button.dart';
import '../../domain/models/moment_publish_models.dart';

typedef OrbitPrivatePhotoSaver = Future<void> Function(
  Uint8List photoBytes, void Function(double fraction) onProgress,
);

abstract final class MomentPublishKeys {
  static const sheet = Key('moment_publish_sheet');
  static const review = Key('moment_publish_review');
  static const photoFilter = Key('moment_publish_photo_filter');
  static const overlayText = Key('moment_publish_overlay_text');
  static const photoDrawing = Key('moment_publish_photo_draw');
  static const caption = Key('moment_publish_caption');
  static const chooseAudience = Key('moment_publish_choose_audience');
  static const audience = Key('moment_publish_audience');
  static const submit = Key('moment_publish_submit');
  static const previewSubmit = Key('moment_publish_preview_submit');
  static const progress = Key('moment_publish_progress');
  static const retry = Key('moment_publish_retry');
  static const success = Key('moment_publish_success');
  static const unavailable = Key('moment_publish_unavailable');
  static Key circle(String id) => Key('moment_publish_circle_$id');
}

enum _PublishStep { review, audience, uploading, failed, finished }

/// Opens above the *existing* camera; closing/retaking returns to the captured
/// preview without destroying the camera route or replacing the camera UI.
Future<void> showMomentPublishingSheet(
  BuildContext context, {
  required Uint8List photoBytes,
  File? mediaFile,
  String mediaKind='image',
  int? durationMs,
  List<double> waveformLevels=const [],
  bool enableNativePreview=true,
  String initialOverlayText='',
  MomentFilter initialFilter=MomentFilter.natural,
  bool Function()? captureToolsAllowed,
  required List<MomentAudienceCircle> circles,
  List<MomentAudienceCircle> friends = const [],
  String privacyAudience = 'Nobody',
  bool publicEnabled=false,
  MomentPublisher? publisher,
  OrbitPrivatePhotoSaver? privateSaver,
  Future<void> Function()? onCommitted,
  String? clientId,
  Map<String,dynamic> recoveredEdits=const {},
  Future<void> Function(Map<String,Object?>)? onSaveEdits,
}) async {
  if(mediaKind=='image' && photoBytes.isEmpty)return;
  if(mediaKind!='image' && (mediaFile==null || !['video','audio'].contains(mediaKind)))return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    isDismissible: false,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.97,
      child: MomentPublishSheet(
        photoBytes: photoBytes,
        mediaFile:mediaFile,
        mediaKind:mediaKind,
        durationMs:durationMs,
        waveformLevels:waveformLevels,
        enableNativePreview:enableNativePreview,
        initialOverlayText:initialOverlayText,
        initialFilter: initialFilter,
        captureToolsAllowed:captureToolsAllowed,
        circles: circles,
        friends: friends,
        privacyAudience: privacyAudience,
        publicEnabled:publicEnabled,
        publisher: publisher,
        privateSaver: privateSaver,
        onCommitted:onCommitted,
        clientId:clientId,recoveredEdits:recoveredEdits,onSaveEdits:onSaveEdits,
      ),
    ),
  );
}

class MomentPublishSheet extends StatefulWidget {
  const MomentPublishSheet({
    required this.photoBytes,
    required this.circles,
    this.mediaFile,
    this.mediaKind='image',
    this.durationMs,
    this.waveformLevels=const [],
    this.enableNativePreview=true,
    this.initialOverlayText='',
    this.initialFilter=MomentFilter.natural,
    this.captureToolsAllowed,
    this.friends = const [],
    this.privacyAudience = 'Nobody',
    this.publicEnabled=false,
    this.publisher,
    this.privateSaver,
    this.onCommitted,
    this.clientId,
    this.recoveredEdits=const {},this.onSaveEdits,
    super.key,
  });

  final Uint8List photoBytes;
  final File? mediaFile;
  final String mediaKind;
  final int? durationMs;
  final List<double> waveformLevels;
  final bool enableNativePreview;
  final String initialOverlayText;
  final MomentFilter initialFilter;
  final bool Function()? captureToolsAllowed;
  final List<MomentAudienceCircle> circles;
  final List<MomentAudienceCircle> friends;
  final String privacyAudience;
  final bool publicEnabled;
  final MomentPublisher? publisher;
  final OrbitPrivatePhotoSaver? privateSaver;
  final Future<void> Function()? onCommitted;
  final String? clientId;
  final Map<String,dynamic> recoveredEdits;
  final Future<void> Function(Map<String,Object?>)? onSaveEdits;

  @override
  State<MomentPublishSheet> createState() => _MomentPublishSheetState();
}

class _MomentPublishSheetState extends State<MomentPublishSheet> {
  final TextEditingController _caption = TextEditingController();
  final TextEditingController _overlayText=TextEditingController();
  final TextEditingController _placeLabel=TextEditingController();
  bool _locationConsent=false;
  bool _muteVideo=false;
  bool _dataSaver=false;
  final Set<String> _taggedPeople={};
  final OrbitMomentAudienceMemory _audienceMemory=OrbitMomentAudienceMemory();
  OrbitMomentAudiencePreference? _previousAudience;

  late MomentFilter _filter;
  double _beautyStrength=0;
  bool _openingDrawing=false;
  final List<MomentDrawStroke> _strokes=[];
  Uint8List? _editedPreview;
  Size? _photoSize;

  Future<void> _resolvePhotoSize() async {
    if(widget.mediaKind!='image')return;
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec=await ui.instantiateImageCodec(widget.photoBytes);
      final decoded=(await codec.getNextFrame()).image;
      image=decoded;
      if(mounted)setState(()=>_photoSize=Size(decoded.width.toDouble(),decoded.height.toDouble()));
    }catch(_){ /* Image.memory displays the existing error state. */ }
    finally {image?.dispose();codec?.dispose();}
  }
  Timer? _previewDebounce;
  int _previewGeneration=0;
  bool _previewBusy=false;
  Future<void>? _previewWork;
  Future<void>? _checkpointInFlight;
  Map<String,Object?> _recipe()=>{'sheet_filter':_filter.name,'beauty':_beautyStrength,
    'text':_overlayText.text,'mute':_muteVideo,'saver':_dataSaver,
    'caption':_caption.text,'place':_placeLabel.text,'location_consent':_locationConsent,
    'sheet_strokes':_strokes.map((s)=>s.points.map((p)=>[p.dx,p.dy]).toList()).toList()};
  void _checkpoint(){
    final save=widget.onSaveEdits;
    if(save!=null)_checkpointInFlight=save(_recipe()).catchError((Object _){});
  }

  Future<Uint8List> _encodeImage({bool includeStrokes=true}) async {
    if(widget.mediaKind!='image')return widget.photoBytes;
    // The M6 stager always re-encodes/strips EXIF before upload. For an
    // unedited photo, avoid a second isolate render so confirmation can
    // begin immediately and the user's original preview stays unchanged.
    if(_filter==MomentFilter.natural && _beautyStrength==0 &&
       _overlayText.text.trim().isEmpty && (!includeStrokes||_strokes.isEmpty) && !_dataSaver){
      return widget.photoBytes;
    }
    final policy=OrbitCameraPolicy.current;
    final edit=MomentPhotoEdit(filter:_filter,
      beautyStrength:_beautyStrength,maxLongSide:policy.photoLimit(_dataSaver),jpegQuality:policy.jpegQuality,
      text:_overlayText.text,
      strokes:includeStrokes?List<MomentDrawStroke>.unmodifiable(_strokes):const []);
    // CPU-heavy image transformations stay off the UI isolate.
    return compute(_renderMomentEdits,(widget.photoBytes,edit));
  }
  void _queuePreview(){
    _checkpoint();
    if(widget.mediaKind!='image'||_busy)return;
    _previewDebounce?.cancel();
    ++_previewGeneration;
    _previewDebounce=Timer(const Duration(milliseconds:260),(){
      if(!mounted||_busy||_previewWork!=null)return;
      _previewWork=_renderLatestPreview();
    });
  }
  Future<void> _renderLatestPreview() async {
    if(!mounted||_busy)return;
    setState(()=>_previewBusy=true);
    try {
      while(mounted&&!_busy){
        final generation=_previewGeneration;
        try{
          final encoded=await _encodeImage();
          if(mounted&&!_busy&&generation==_previewGeneration){
            setState(()=>_editedPreview=encoded);
          }
        }catch(_){
          if(mounted&&!_busy&&generation==_previewGeneration){
            setState(()=>_editedPreview=null);
          }
        }
        if(generation==_previewGeneration)break;
        // Coalesce arbitrary intervening edits into only the newest recipe.
        _previewDebounce?.cancel();
      }
    }finally{
      // The first await also prevents a synchronous completion from
      // assigning a stale completed Future back into _previewWork.
      await Future<void>.value();
      _previewWork=null;
      if(mounted)setState(()=>_previewBusy=false);
    }
  }

  Future<void> _openDrawing() async {
    if(_openingDrawing||_busy||widget.mediaKind!='image')return;
    FocusScope.of(context).unfocus();
    setState(()=>_openingDrawing=true);
    try{
      final photo=await _encodeImage(includeStrokes:false);
      if(!mounted)return;
      final codec=await ui.instantiateImageCodec(photo);
      late final Size photoSize;
      try{
        final image=(await codec.getNextFrame()).image;
        try{photoSize=Size(image.width.toDouble(),image.height.toDouble());}
        finally{image.dispose();}
      }finally{codec.dispose();}
      if(!mounted)return;
      final strokes=List<MomentDrawStroke>.of(_strokes);
      List<Offset> active=[];
      Offset normalized(Offset p,Size size)=>Offset(
        (p.dx/size.width).clamp(0.0,1.0).toDouble(),
        (p.dy/size.height).clamp(0.0,1.0).toDouble());
      final result=await Navigator.of(context).push<List<MomentDrawStroke>>(
        AppFadeSlidePageRoute<List<MomentDrawStroke>>(builder:(route)=>
          StatefulBuilder(builder:(context,update)=>Scaffold(
            backgroundColor:AppColors.background,
            appBar:AppBar(
              backgroundColor:AppColors.background,
              foregroundColor:AppColors.textPrimary,
              title:Text('Draw on photo',style:AppTypography.smallHeading),
              actions:[TextButton(
                onPressed:strokes.isEmpty?null:()=>update(()=>strokes.removeLast()),
                child:const AppGradientActionLabel('Undo'))]),
            body:SafeArea(child:Column(children:[
              Expanded(child:LayoutBuilder(builder:(context,bounds){
                final size=applyBoxFit(BoxFit.contain,photoSize,bounds.biggest).destination;
                return Center(child:SizedBox.fromSize(size:size,
                  child:ClipRect(child:GestureDetector(
                    key:const Key('moment_review_drawing_canvas'),
                    behavior:HitTestBehavior.opaque,
                    onPanStart:(d){
                      if(strokes.length>=48)return;
                      update(()=>active=[normalized(d.localPosition,size)]);
                    },
                    onPanUpdate:(d){
                      if(active.isEmpty||active.length>=2000)return;
                      update(()=>active.add(normalized(d.localPosition,size)));
                    },
                    onPanEnd:(_)=>update((){
                      if(active.length>1&&strokes.length<48){
                        strokes.add(MomentDrawStroke(List<Offset>.unmodifiable(active)));
                      }
                      active=[];
                    }),
                    onPanCancel:()=>update(()=>active=[]),
                    child:Stack(fit:StackFit.expand,children:[
                      Image.memory(photo,fit:BoxFit.contain),
                      CustomPaint(painter:_MomentStrokePainter([
                        ...strokes,if(active.isNotEmpty)MomentDrawStroke(active),
                      ])),
                    ]),
                  )),
                ));
              })),
              Padding(padding:const EdgeInsets.all(20),child:AppPrimaryButton(
                label:'Done',onPressed:()=>Navigator.of(context).pop(
                  List<MomentDrawStroke>.of(strokes)))),
            ])),
          )),
        ));
      if(!mounted||result==null)return;
      setState(()=>_strokes..clear()..addAll(result));
      _queuePreview();
    }catch(_){
      if(mounted)ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content:Text('Unable to open the photo editor. Try again.')));
    }finally{
      if(mounted)setState(()=>_openingDrawing=false);
    }
  }

  Widget _selectionSurface(Widget child,{bool selected=false})=>Material(
    color:selected?AppColors.primaryEnd.withValues(alpha:0.07):AppColors.white,
    shape:RoundedRectangleBorder(
      borderRadius:BorderRadius.circular(AppTextField.radius),
      side:BorderSide(color:AppColors.primaryEnd.withValues(alpha:selected?0.65:0.16))),
    clipBehavior:Clip.antiAlias,child:child);

  BorderSide _selectionBorder(bool selected)=>BorderSide(
    color:AppColors.primaryEnd.withValues(alpha:selected?0.65:0.16));

  final Set<String> _selectedIds = <String>{};
  _PublishStep _step = _PublishStep.review;
  double _progress = 0;
  String? _error;
  bool _busy = false;
  Timer? _retryCooldown;
  bool get _waitingToRetry => _retryCooldown?.isActive ?? false;
  bool _simulated = false;
  bool _savedPrivate = false;
  String _audienceKind = 'only_me';

  @override
  void initState() {
    super.initState();
    unawaited(_resolvePhotoSize());
    OrbitPublicConfigRuntime.instance.addListener(_onToolPolicyChanged);
    final recovered=widget.recoveredEdits;
    _filter=MomentFilter.values.where((f)=>f.name==recovered['sheet_filter']).firstOrNull??widget.initialFilter;
    _muteVideo=recovered['mute']==true;_dataSaver=recovered['saver']==true;
    final beauty=recovered['beauty'];if(beauty is num&&beauty.isFinite)_beautyStrength=beauty.clamp(0,0.25).toDouble();
    final text=recovered['text'];if(text is String&&text.runes.length<=80)_overlayText.text=text;
    final caption=recovered['caption'];if(caption is String&&caption.length<=200)_caption.text=caption;
    final place=recovered['place'];if(place is String&&place.length<=90)_placeLabel.text=place;
    _locationConsent=recovered['location_consent']==true&&_placeLabel.text.isNotEmpty;
    final strokes=recovered['sheet_strokes'];
    if(strokes is List&&strokes.length<=48){for(final s in strokes){
      if(s is! List||s.length>2000)continue;
      final points=<Offset>[];
      for(final p in s){if(p is List&&p.length==2&&p[0] is num&&p[1] is num){
        final x=(p[0] as num).toDouble(),y=(p[1] as num).toDouble();
        if(x.isFinite&&y.isFinite&&x>=0&&x<=1&&y>=0&&y<=1)points.add(Offset(x,y));}}
      if(points.length>1)_strokes.add(MomentDrawStroke(points));
    }}
    _caption.addListener(_checkpoint);_placeLabel.addListener(_checkpoint);
    if(_overlayText.text.isNotEmpty||_beautyStrength>0||_strokes.isNotEmpty||_dataSaver){WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_queuePreview();});}
    if(_filter!=MomentFilter.natural){
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(mounted)_queuePreview();
      });
    }
    if(widget.publisher!=null)unawaited(_loadLastAudience());
    if(widget.initialOverlayText.isNotEmpty){
      _overlayText.text=widget.initialOverlayText.length>80
        ? widget.initialOverlayText.substring(0,80)
        : widget.initialOverlayText;
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(mounted)_queuePreview();
      });
    }
    // Legacy injected publisher tests and preview flows started with Circles.
    // Authenticated M7 always gets the explicit privacyAudience from server.
    if (widget.publisher != null && widget.privacyAudience == 'All Friends' &&
        widget.friends.isNotEmpty) _audienceKind = 'accepted_friends';
    if(widget.publisher!=null && widget.circles.isNotEmpty &&
       widget.privacyAudience=='Nobody')_audienceKind='selected_circles';
  }
  Future<void> _loadLastAudience() async {
    try {
      final previous=await _audienceMemory.read();
      if(mounted)setState(()=>_previousAudience=previous);
    }catch(_){
      // Missing secure-storage/session state must never block composition.
    }
  }

  bool get _previousAudienceEligible {
    final previous=_previousAudience;
    if(previous==null || widget.publisher==null)return false;
    switch(previous.kind){
      case 'only_me':return true;
      case 'accepted_friends':
        return const ['Selected People','All Friends'].contains(widget.privacyAudience) &&
          widget.friends.isNotEmpty;
      case 'selected_friends':
        final active=widget.friends.map((f)=>f.id).toSet();
        return const ['Selected People','All Friends'].contains(widget.privacyAudience) &&
          previous.targetIds.isNotEmpty &&
          active.containsAll(previous.targetIds);
      case 'selected_circles':
        final active=widget.circles.map((c)=>c.id).toSet();
        return widget.privacyAudience=='My Circle' &&
          previous.targetIds.isNotEmpty &&
          active.containsAll(previous.targetIds);
    }
    return false;
  }

  void _selectPreviousAudience() {
    if(!_previousAudienceEligible)return;
    final previous=_previousAudience!;
    setState((){
      _audienceKind=previous.kind;
      _selectedIds
        ..clear()
        ..addAll(previous.targetIds);
      _taggedPeople.clear();
    });
  }

  String get _previousAudienceLabel {
    switch(_previousAudience?.kind){
      case 'only_me':return 'Only Me';
      case 'accepted_friends':return 'All Friends';
      case 'selected_friends':return 'Selected Friends';
      case 'selected_circles':return 'Selected Circles';
    }
    return '';
  }

  late final String _clientId=widget.clientId??const Uuid().v4();

  // A live repository must inject circles and a publisher together. A missing
  // publisher deliberately never claims a post was published.
  bool get _canPublish => widget.publisher != null;
  bool get _canSavePrivate => widget.privateSaver != null &&
      widget.mediaKind=='image';
  bool get _hasAudience => _canPublish
      ? (_audienceKind=='only_me' || (_audienceKind=='everyone'&&widget.publicEnabled) ||
        (_audienceKind=='accepted_friends' && widget.friends.isNotEmpty) ||
        _selectedIds.isNotEmpty)
      : _selectedIds.isNotEmpty;
  String get _audienceLabel {
    if(!_canPublish) return _selectedIds.length.toString()+
      (_selectedIds.length==1?' circle':' circles');
    switch(_audienceKind){
      case 'only_me': return 'Only Me';
      case 'everyone': return 'Everyone';
      case 'accepted_friends': return 'All Friends';
      case 'selected_friends': return _selectedIds.length.toString()+' friends';
      default: return _selectedIds.length.toString()+
        (_selectedIds.length==1?' circle':' circles');
    }
  }

  @override
  void dispose() {
    OrbitPublicConfigRuntime.instance.removeListener(_onToolPolicyChanged);
    _previewDebounce?.cancel();
    _retryCooldown?.cancel();
    ++_previewGeneration;
    _caption.removeListener(_checkpoint);_placeLabel.removeListener(_checkpoint);
    _overlayText.dispose();
    _placeLabel.dispose();
    _caption.dispose();
    super.dispose();
  }

  String _explainPrivateSaveFailure(Object error) {
    if(error is OrbitIdentityException) {
      final message=error.message.toLowerCase();
      if(message.contains('media module disabled') ||
         message.contains('m6 media disabled') ||
         message.contains('media feature disabled') ||
         message.contains('media service unavailable')) {
        return 'M6 Media is disabled or unavailable on this Orbit server. '
          'Enable the private-media service before retrying. '
          'The photo has not been confirmed as saved.';
      }
      if(error.statusCode==401) {
        return 'Your Orbit session expired. Sign in again before saving '
          'encrypted private media. Your capture remains in this review.';
      }
      if(error.statusCode==403) {
        return 'This device is not approved for encrypted media, or Media '
          'access is disabled. Check device approval and M6 Media settings.';
      }
      if(error.statusCode==404 || error.statusCode==405 ||
         error.statusCode==503) {
        return 'The Orbit private-media service is unavailable on the '
          'server. Check that M6 Media is enabled and deployed on Hostinger. '
          'Your capture has not been confirmed as saved.';
      }
      if(error.statusCode==413) {
        return 'This image exceeds the private-media upload limit. '
          'Go back to review and reduce its size.';
      }
      if(error.statusCode==429) {
        return 'Too many media requests were sent. Wait before retrying.';
      }
      if(error.statusCode==null) {
        return 'Could not contact Orbit. Check your internet connection '
          'and retry when the server is reachable.';
      }
      return 'Orbit rejected this private save (HTTP ${error.statusCode}). '
        'Check device trust, account access and M6 Media configuration.';
    }
    if(error is FileSystemException) {
      return 'Private encrypted storage could not be read or written. '
        'Check available device storage before retrying.';
    }
    if(error is FormatException) {
      return 'This photo could not be prepared for encrypted storage. '
        'Return to review and try another image.';
    }
    if(error is StateError) {
      final reason=error.message.toString();
      if(reason.contains('still pending') ||
         reason.contains('still verifying')) {
        return 'The encrypted upload is still waiting for verification. '
          'Your private save is not confirmed. Retry when M6 is available.';
      }
      if(reason.contains('no longer queued')) {
        return 'The previous encrypted upload is no longer in the retry '
          'queue. Return to review before starting another save.';
      }
      if(reason.contains('transport is not configured')) {
        return 'Private media transport is not configured on the server. '
          'Check M6 Media storage settings on Hostinger.';
      }
      if(reason.contains('grant')) {
        return 'Encrypted media was uploaded, but device-only access '
          'could not be confirmed. The save is not complete.';
      }
    }
    return 'Private save could not be confirmed. Return to review to '
      'keep your photo, or retry after checking the M6 Media service.';
  }

  String _explainPublishFailure(Object error) {
    if(error is OrbitIdentityException){
      switch(error.statusCode){
        case 401:return 'Your session expired. Sign in again and retry.';
        case 403:return 'Check device approval and Moment sharing permissions.';
        case 404:return 'The requested media or Moment service is unavailable.';
        case 409:return 'Orbit could not confirm the encrypted media or audience. Retry the same draft.';
        case 413:return 'This Moment exceeds the storage or audience limit.';
        case 422:return 'The media or selected audience did not pass Orbit validation.';
        case 429:return error.message.contains('next retry')?'Your encrypted draft is safely queued. Wait before retrying.':'Too many requests. Please wait before retrying.';
        default:return 'Orbit could not confirm publishing (${error.statusCode==null?"connection":"HTTP "+error.statusCode.toString()}). Retry the same draft.';
      }
    }
    if(error is StateError){
      final reason=error.message.toString().toLowerCase();
      if(reason.contains('no eligible')||reason.contains('recipient')||reason.contains('audience')){
        return 'The selected audience does not have the required trusted device keys or permissions.';
      }
      if(reason.contains('verification was rejected'))return 'Encrypted media failed its integrity check. Your draft is retained.';
      if(reason.contains('verifying')||reason.contains('verification pending')){
        return 'Your encrypted upload is still awaiting verification. Retry the same draft.';
      }
      if(reason.contains('finalization has not completed'))return 'Upload finalization was interrupted. Retry the same encrypted draft.';
      if(reason.contains('draft expired')||reason.contains('draft is incomplete'))return 'This encrypted draft cannot be resumed. Return to review and capture a new Moment.';
      if(reason.contains('publication')||reason.contains('pending'))return 'Moment publication is not yet confirmed. Your encrypted draft is retained.';
      if(reason.contains('grant'))return 'Encrypted media access could not be confirmed.';
      if(reason.contains('account')||reason.contains('sign in'))return 'Sign in to the original capture account and retry.';
    }
    if(error is FileSystemException)return 'The captured media could not be read. Your draft has not been confirmed.';
    if(error is OrbitVideoPreparationFailure){
      return switch(error.stage){
        'poster'=>'Orbit could not create the video preview. Your draft is retained. Retry.',
        'validate'||'source'=>'The video did not meet the current capture format or size settings. Your draft is retained.',
        _=>'Orbit could not prepare the video safely. Your draft is retained. Retry.',
      };
    }
    if(error is FormatException)return 'Orbit could not prepare or verify the media format.';
    if(error is TimeoutException || error is SocketException)return 'The connection was interrupted. Retry the same draft.';
    return 'Your Moment could not be confirmed. Retry the same draft.';
  }

  void _onToolPolicyChanged(){if(mounted)setState((){});}
  bool get _toolsAllowed=>!['image','video'].contains(widget.mediaKind)||
    (OrbitCameraToolCatalog.current.allowsFilter(_filter.name)&&(widget.captureToolsAllowed?.call()??true));
  Future<void> _submit({bool previewOnly = false, bool privateOnly = false}) async {
    if (_busy || _openingDrawing || _waitingToRetry || !mounted) return;
    if (privateOnly && !_canSavePrivate) return;
    if (!privateOnly && !_hasAudience) return;
    if (!previewOnly && !privateOnly && !_canPublish) return;
    if(_locationConsent && _placeLabel.text.trim().isEmpty)return;
    if(_taggedPeople.length>20)return;
    if(!_toolsAllowed){setState((){_error='Camera tools changed. Return to review; your draft is retained.';_step=_PublishStep.failed;});return;}
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _simulated = previewOnly;
      _savedPrivate = privateOnly;
      _step = _PublishStep.uploading;
      _progress = 0;
      _error = null;
    });
    try {
      if(widget.mediaKind=='video'&&widget.enableNativePreview){
        // Replacing the review with the existing progress screen releases its
        // video player. Give that frame a chance to dispose before encoding.
        await WidgetsBinding.instance.endOfFrame;
        await OrbitMomentDraftPlayer.waitForNativeVideoDisposal();
        if(!mounted)return;
      }
      _previewDebounce?.cancel();
      ++_previewGeneration;
      await _previewWork;
      if(!mounted)return;
      _checkpoint();await _checkpointInFlight;
      if(!_toolsAllowed)throw const FormatException('Camera tools changed.');
      if (privateOnly) {
        // Explicit user action. M6 encrypts and saves to the creator's own
        // trusted device, but does not publish or notify a Circle.
        final edited=widget.mediaKind=='image'?
          await _encodeImage():widget.photoBytes;
        if(!mounted)return;
        if(!_toolsAllowed)throw const FormatException('Camera tools changed.');
        await widget.privateSaver!(edited, (fraction) {
          if (!mounted) return;
          setState(() => _progress = fraction.clamp(0.0, 1.0).toDouble());
        });
      } else if (previewOnly) {
        // A clearly labelled *visual preview*: no network request, no post.
        for (final progress in <double>[0.25, 0.55, 0.8, 1]) {
          await Future<void>.delayed(const Duration(milliseconds: 220));
          if (!mounted) return;
          setState(() => _progress = progress);
        }
      } else {
        final edited=widget.mediaKind=='image'?
          await _encodeImage():widget.photoBytes;
        if(!mounted)return;
        if(!_toolsAllowed)throw const FormatException('Camera tools changed.');
        final request = MomentPublishRequest(
          photoBytes: edited,
          mediaFile:widget.mediaFile,
          mediaKind:widget.mediaKind,
          durationMs:widget.durationMs,
          muteVideo:_muteVideo,
          dataSaver:_dataSaver,
          waveformLevels:widget.waveformLevels,
          placeLabel:_locationConsent?_placeLabel.text.trim():'',
          locationConsent:_locationConsent && _placeLabel.text.trim().isNotEmpty,
          taggedUserIds:_taggedPeople,
          circleIds: _audienceKind=='selected_circles' ? _selectedIds : const <String>{},
          caption: _caption.text.trim(),
          audienceKind:_audienceKind,
          targetIds:_selectedIds,
          clientId:_clientId,
        );
        final receipt = await widget.publisher!(request, (fraction) {
          if (!mounted) return;
          setState(() => _progress = fraction.clamp(0.0, 1.0).toDouble());
        });
        if (receipt.momentId.trim().isEmpty) {
          throw StateError('The server did not confirm the Moment.');
        }
        // A confirmed server receipt is the success boundary. Writing the
        // optional previous-audience suggestion to OS secure storage must
        // never stall or roll back that successful publish.
        if(_audienceKind!='everyone')unawaited(_audienceMemory.save(_audienceKind,_selectedIds)
          .catchError((Object _) {}));
      }
      // Publishing receipt or verified private media save is authoritative.
      // Clearing the local capture after success must not invalidate it.
      if(!previewOnly){
        try { await widget.onCommitted?.call(); }catch(_){}
      }
      if (!mounted) return;
      setState(() {
        _step = _PublishStep.finished;
        _progress = 1;
      });
    } catch (error) {
      if (!mounted) return;
      if(error is OrbitIdentityException && error.statusCode==429){
        _retryCooldown?.cancel();
        _retryCooldown=Timer(error.retryAfter??const Duration(seconds:60),(){
          if(mounted)setState(()=>_retryCooldown=null);
        });
      }
      setState(() {
        _error = !_toolsAllowed
            ? 'Camera tools changed. Return to review; your draft is retained.'
            : privateOnly
            ? _explainPrivateSaveFailure(error)
            : _explainPublishFailure(error);
        _step = _PublishStep.failed;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() {
    if (_busy) return;
    if (_step == _PublishStep.audience || _step == _PublishStep.failed) {
      setState(() => _step = _PublishStep.review);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final isCompact = MediaQuery.sizeOf(context).height < 650;
    return PopScope(
      canPop: !_busy,
      child: Material(
        key: MomentPublishKeys.sheet,
        color: AppColors.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: Column(
            children: <Widget>[
              _header(),
              Expanded(
                child: switch (_step) {
                  _PublishStep.review => _review(isCompact),
                  _PublishStep.audience => _audience(),
                  _PublishStep.uploading => _status(isCompact),
                  _PublishStep.failed => _status(isCompact),
                  _PublishStep.finished => _status(isCompact),
                },
              ),
              if (keyboard == 0)
                SizedBox(height: MediaQuery.paddingOf(context).bottom),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final title = switch (_step) {
      _PublishStep.review => 'Review Moment',
      _PublishStep.audience => 'Choose Circles',
      _PublishStep.uploading =>
        _savedPrivate ? 'Saving privately' : 'Publishing Moment',
      _PublishStep.failed => 'Try Again',
      _PublishStep.finished =>
        _savedPrivate ? 'Saved Privately' :
        (_simulated ? 'Preview Complete' : 'Moment Published'),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: _step == _PublishStep.review ? 'Return to camera' : 'Back',
            onPressed: _busy ? null : _back,
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              title,
              style: AppTypography.smallHeading.copyWith(fontSize: 21),
            ),
          ),
          if (!_busy)
            IconButton(
              tooltip: 'Close publishing flow',
              onPressed: () {_checkpoint();Navigator.of(context).maybePop();},
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
    );
  }

  Widget _review(bool compact) {
    return ListView(
      key: MomentPublishKeys.review,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: SizedBox(
            height: widget.mediaKind=='video'?(compact?240:360):(compact?160:255),
            child: widget.mediaKind!='image'
              ? (widget.enableNativePreview
                  ? (widget.mediaKind=='video'
                      ? ColorFiltered(
                          colorFilter:ColorFilter.matrix(_filter.previewColorMatrix),
                          child:OrbitMomentDraftPlayer(
                            file:widget.mediaFile!,kind:widget.mediaKind,
                            muted:_muteVideo))
                      : OrbitMomentDraftPlayer(
                          file:widget.mediaFile!,kind:widget.mediaKind,
                          muted:_muteVideo))
                  : Center(child:Text(
                      widget.mediaKind=='video'
                        ? 'Video preview':'Voice preview',
                      style:AppTypography.body)))
              : LayoutBuilder(builder:(context,constraints){
                final photoSize=_photoSize;
                final fitted=photoSize==null?constraints.biggest:
                  applyBoxFit(BoxFit.contain,photoSize,constraints.biggest).destination;
                return Center(child:SizedBox.fromSize(size:fitted,child:LayoutBuilder(builder:(context,size)=>Stack(
                fit:StackFit.expand,
                children:[
                  Image.memory(_editedPreview??widget.photoBytes,
                    fit:BoxFit.contain,
                    errorBuilder:(_,error,stack)=>const Center(
                      child:Text('Unable to preview this photo'))),
                  if(_previewBusy)const Align(
                    alignment:Alignment.topRight,
                    child:Padding(padding:EdgeInsets.all(8),
                      child:SizedBox(width:14,height:14,
                        child:CircularProgressIndicator(strokeWidth:2))),
                  ),
                ],
              ))));
              }),
          ),
        ),
        if(widget.mediaKind=='image'||widget.mediaKind=='video')
          Padding(padding:const EdgeInsets.only(top:12),child:_selectionSurface(SwitchListTile(
            value:_dataSaver,
            activeColor:AppColors.primaryEnd,
            title:Text('Save mobile data',style:AppTypography.body),
            subtitle:Text(
              widget.mediaKind=='video'?'Lower video bitrate (${OrbitCameraPolicy.current.saverVideoBps/1000000} Mbps)':
                'Smaller photo (${OrbitCameraPolicy.current.saverEdge} px)',
              style:AppTypography.bodyMuted),
            onChanged:(value){
              setState(()=>_dataSaver=value);
              _queuePreview();
            },
          ),selected:_dataSaver)),
        if(widget.mediaKind=='video')Padding(padding:const EdgeInsets.only(top:10),child:_selectionSurface(SwitchListTile(
          value:_muteVideo,
          activeColor:AppColors.primaryEnd,
          title:Text('Mute video audio',style:AppTypography.body),
          subtitle:Text('Remove sound from your video',
            style:AppTypography.bodyMuted),
          onChanged:(value){setState(()=>_muteVideo=value);_checkpoint();},
        ),selected:_muteVideo)),
        if(widget.mediaKind=='video')Padding(
          padding:const EdgeInsets.only(top:10),
          child:SizedBox(height:43,child:ListView(
            key:MomentPublishKeys.photoFilter,
            scrollDirection:Axis.horizontal,
            children:MomentFilter.values.where((f)=>OrbitCameraToolCatalog.current.allowsFilter(f.name)).map((filter)=>Padding(
              padding:const EdgeInsets.only(right:8),
              child:ChoiceChip(
                label:Text(filter.label,style:AppTypography.body),
                selected:_filter==filter,
                backgroundColor:AppColors.white,
                selectedColor:AppColors.primaryEnd.withValues(alpha:0.09),
                checkmarkColor:AppColors.primaryEnd,
                side:_selectionBorder(_filter==filter),
                shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(AppTextField.radius)),
                onSelected:(_){
                  if(!OrbitCameraToolCatalog.current.allowsFilter(filter.name))return;
                  setState(()=>_filter=filter);
                  _checkpoint();
                }),
            )).toList(),
          )),
        ),
        if(widget.mediaKind=='image') ...[
          const SizedBox(height:10),
          SizedBox(height:43,child:ListView(
            key:MomentPublishKeys.photoFilter,
            scrollDirection:Axis.horizontal,
            children:MomentFilter.values.where((f)=>OrbitCameraToolCatalog.current.allowsFilter(f.name)).map((filter)=>Padding(
              padding:const EdgeInsets.only(right:8),
              child:ChoiceChip(
                label:Text(filter.label,style:AppTypography.body),
                selected:_filter==filter,
                backgroundColor:AppColors.white,
                selectedColor:AppColors.primaryEnd.withValues(alpha:0.09),
                checkmarkColor:AppColors.primaryEnd,
                side:_selectionBorder(_filter==filter),
                shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(AppTextField.radius)),
                onSelected:(_){
                  if(!OrbitCameraToolCatalog.current.allowsFilter(filter.name))return;
                   setState(()=>_filter=filter);
                  _queuePreview();
                }),
            )).toList(),
          )),
          const SizedBox(height:8),
          Row(children:[
            Expanded(child:Text('Subtle smoothing (optional)',
              style:AppTypography.body)),
            Text(_beautyStrength==0?'Off':'On',style:AppTypography.bodyMuted),
          ]),
          Slider(value:_beautyStrength,min:0,max:0.25,divisions:5,
            activeColor:AppColors.primaryEnd,
            onChanged:(value){
              setState(()=>_beautyStrength=value);
              _queuePreview();
            }),
          const SizedBox(height:8),
          AppTextField(
            key:MomentPublishKeys.overlayText,
            label:'Text on photo',controller:_overlayText,
            hintText:'Text on photo (optional)',showOutline:true,
            inputFormatters:[LengthLimitingTextInputFormatter(80)],
            onChanged:(_)=>_queuePreview(),
          ),
          const SizedBox(height:10),
          Row(children:[
            OutlinedButton.icon(
              key:MomentPublishKeys.photoDrawing,
              onPressed:_openingDrawing?null:()=>unawaited(_openDrawing()),
              icon:const Icon(Icons.draw_outlined),
              label:const Text('Draw on photo'),
              style:OutlinedButton.styleFrom(foregroundColor:AppColors.primaryEnd,
                side:_selectionBorder(true),shape:RoundedRectangleBorder(
                  borderRadius:BorderRadius.circular(AppTextField.radius)))),
            const SizedBox(width:8),
            if(_strokes.isNotEmpty)TextButton(
              onPressed:(){
                setState(()=>_strokes.removeLast());
                _queuePreview();
              },
              child:const AppGradientActionLabel('Undo')),
          ]),
        ],
        const SizedBox(height: 16),
        AppTextField(
          key:MomentPublishKeys.caption,
          label:'Caption',controller:_caption,
          hintText:'Add a caption (optional)',showOutline:true,maxLines:2,
          textCapitalization:TextCapitalization.sentences,
          inputFormatters:[LengthLimitingTextInputFormatter(200)],
        ),
        if(_canPublish&&_audienceKind=='everyone') ...[
          const SizedBox(height:8),
          Text('All Orbit users, including future members, can view this Moment. Orbit can access public media. Avoid sensitive content.',style:AppTypography.bodyMuted),
        ],
        if(_canPublish&&_audienceKind!='everyone') ...[
           const SizedBox(height:8),
           OrbitPlanPlaceField(controller:_placeLabel,label:'Place',
             hintText:'Add a place (optional)',maxLength:90,
             onChanged:(_){if(!mounted)return;
               setState(()=>_locationConsent=false);_checkpoint();}),
           const SizedBox(height:10),
          _selectionSurface(CheckboxListTile(
              value:_locationConsent,
              title:Text('Share this place',
                style:AppTypography.body),
              subtitle:Text('Only your chosen audience can see it.',
                style:AppTypography.bodyMuted),
              activeColor:AppColors.primaryEnd,
              contentPadding:const EdgeInsets.symmetric(horizontal:16),
              onChanged:_placeLabel.text.trim().isEmpty?null:
                (value){setState(()=>_locationConsent=value==true);_checkpoint();},
            ),selected:_locationConsent),
          const SizedBox(height:12),
          if(widget.friends.isNotEmpty && _audienceKind!='only_me') ...[
            Text('Tag friends (optional)',style:AppTypography.body),
            const SizedBox(height:8),
            Wrap(spacing:6,runSpacing:6,
              children:widget.friends.map((friend)=>FilterChip(
                label:Text(friend.name,style:AppTypography.body),
                selected:_taggedPeople.contains(friend.id),
                backgroundColor:AppColors.white,
                selectedColor:AppColors.primaryEnd.withValues(alpha:0.09),
                checkmarkColor:AppColors.primaryEnd,
                side:_selectionBorder(_taggedPeople.contains(friend.id)),
                shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(AppTextField.radius)),
                onSelected:(selected)=>setState((){
                  if(selected)_taggedPeople.add(friend.id);
                  else _taggedPeople.remove(friend.id);
                }),
              )).toList(),
            ),
          ],
        ],
        const SizedBox(height:20),
        _reviewFooter(),
      ],
    );
  }

  /// The existing publishing actions scroll with the reviewed content.
  Widget _reviewFooter(){
    return Padding(
      padding:const EdgeInsets.symmetric(vertical:8),
      child:Column(mainAxisSize:MainAxisSize.min,children:[
        if(!_canPublish && !_canSavePrivate)
          Text('UI preview only. No upload or notification is sent.',
            key:MomentPublishKeys.unavailable,style:AppTypography.bodyMuted),
        AppPrimaryButton(
          label:_canPublish?'Publish Moment':
            (_canSavePrivate?'Save privately':'Preview publishing flow'),
          enabled:!_openingDrawing&&!_waitingToRetry&&(_canPublish?_hasAudience:(_canSavePrivate||_hasAudience)),
          onPressed:()=>unawaited(_submit(
            privateOnly:!_canPublish&&_canSavePrivate,
            previewOnly:!_canPublish&&!_canSavePrivate)),
        ),
        if (_canPublish || !_canSavePrivate)...[
          const SizedBox(height:10),
          OutlinedButton.icon(
            key:MomentPublishKeys.chooseAudience,
            onPressed:()=>setState(()=>_step=_PublishStep.audience),
            icon:const Icon(Icons.people_outline_rounded,size:20),
            label:Text(_hasAudience?'$_audienceLabel selected':'Choose audience'),
            style:OutlinedButton.styleFrom(
              minimumSize:Size(double.infinity,AppPrimaryButton.heightFor(context)),
              foregroundColor:AppColors.primaryEnd,
              side:const BorderSide(color:AppColors.primaryEnd),
              shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(AppPrimaryButton.radius)),
            ),
          ),
        ],
        if(_canPublish && _canSavePrivate && widget.mediaKind=='image')
          TextButton(onPressed:()=>unawaited(_submit(privateOnly:true)),
            child:const AppGradientActionLabel('Save privately without publishing')),
        const SizedBox(height:10),
        AppPrimaryButton(label:'Retake',onPressed:_back),
      ]),
    );
  }

  Widget _audience() {
    final live=_canPublish;
    final choices=live
        ? (_audienceKind=='selected_circles'?widget.circles:widget.friends)
        : widget.circles;
    final types=live
        ? <(String,String)>[
            ('only_me','Only Me'),
             if(widget.publicEnabled)('everyone','Everyone'),
            if(const ['Selected People','All Friends'].contains(widget.privacyAudience)) ...[
              ('accepted_friends','All Friends'),
              ('selected_friends','Selected Friends'),
            ],
            if(widget.privacyAudience=='My Circle')
              ('selected_circles','Selected Circles'),
          ] : const <(String,String)>[];
    return Column(
      key:MomentPublishKeys.audience,
      children:<Widget>[
        Padding(
          padding:const EdgeInsets.fromLTRB(20,0,20,12),
          child:Text(live
            ? 'Sharing follows your existing Orbit privacy settings.'
            : 'Sample circles for UI preview only. Nothing is shared.',
            style:AppTypography.bodyMuted),
        ),
        Expanded(child:ListView(
          padding:const EdgeInsets.symmetric(horizontal:20),
          children:<Widget>[
            if(_previousAudienceEligible)Padding(
              padding:const EdgeInsets.only(bottom:12),
              child:TextButton.icon(
                onPressed:_selectPreviousAudience,
                icon:const Icon(Icons.history_rounded),
                label:AppGradientActionLabel('Last audience: $_previousAudienceLabel'),
              ),
            ),
            for(final type in types)
              Padding(padding:const EdgeInsets.only(bottom:8),
                child:_selectionSurface(RadioListTile<String>(
                    value:type.$1,groupValue:_audienceKind,
                    title:Text(type.$2,style:AppTypography.body),
                     subtitle:type.$1=='everyone'?const Text('All signed-in Orbit users. Public media is service-readable.'):null,
                    activeColor:AppColors.primaryEnd,
                    onChanged:(v){
                      if(v!=null)setState((){
                        _audienceKind=v;_selectedIds.clear();
                         _taggedPeople.clear();
                         if(v=='everyone'){_locationConsent=false;_placeLabel.clear();}
                      });
                    },
                  ),selected:_audienceKind==type.$1)),
            if(!live || _audienceKind=='selected_circles' ||
                _audienceKind=='selected_friends')
              if(choices.isEmpty)
                Padding(padding:const EdgeInsets.all(20),child:Text(
                  'No eligible members available. Check your existing privacy and Circle settings.',
                  textAlign:TextAlign.center,style:AppTypography.bodyMuted))
              else
                for(final item in choices)Padding(
                  padding:const EdgeInsets.only(bottom:8),
                  child:KeyedSubtree(key:MomentPublishKeys.circle(item.id),
                    child:_selectionSurface(CheckboxListTile(
                      title:Text(item.name,style:AppTypography.body),
                      value:_selectedIds.contains(item.id),
                      activeColor:AppColors.primaryEnd,
                      shape:RoundedRectangleBorder(
                        borderRadius:BorderRadius.circular(20)),
                      onChanged:(v)=>setState((){
                        if(v==true)_selectedIds.add(item.id);
                        else _selectedIds.remove(item.id);
                      }),
                    ),selected:_selectedIds.contains(item.id)),
                  ),
                ),
            const SizedBox(height:12),
            AppPrimaryButton(
              label:_hasAudience ? 'Continue with '+_audienceLabel : (live?'Choose audience':'Select a circle'),
              enabled:_hasAudience,
              onPressed:()=>setState(()=>_step=_PublishStep.review),
            ),
            const SizedBox(height:20),
          ],
        )),
      ],
    );
  }

  Widget _status(bool compact) {
    final failed = _step == _PublishStep.failed;
    final finished = _step == _PublishStep.finished;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, compact ? 15 : 40, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            finished
                ? Icons.check_circle_outline_rounded
                : failed
                ? Icons.error_outline_rounded
                : Icons.cloud_upload_outlined,
            color: failed ? const Color(0xFFC43C62) : AppColors.primaryEnd,
            size: 48,
          ),
          const SizedBox(height: 16),
          Text(
            failed
                ? (_savedPrivate ? 'Private save interrupted' : 'Publishing interrupted')
                : finished
                ? (_savedPrivate ? 'Photo saved privately' :
                    (_simulated ? 'Preview completed' : 'Your Moment is live'))
                : (_savedPrivate ? 'Encrypting and saving…'
                    : (_simulated ? 'Previewing upload…'
                      : 'Uploading your Moment…')),
            textAlign: TextAlign.center,
            style: AppTypography.smallHeading.copyWith(fontSize: 21),
          ),
          const SizedBox(height: 12),
          if (_step == _PublishStep.uploading)
            Column(
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    key: MomentPublishKeys.progress,
                    value: _progress,
                    color: AppColors.primaryEnd,
                    minHeight: 6,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '${(_progress * 100).round()}%',
                  style: AppTypography.body,
                ),
              ],
            ),
          if (failed)
            Text(
              _error ?? 'Please try again.',
              textAlign: TextAlign.center,
              style: AppTypography.body,
            ),
          if (finished)
            Text(
              _savedPrivate
                  ? 'Your encrypted photo is stored for your trusted device. Nothing was shared with a Circle.'
                  : (_simulated
                      ? 'Nothing was uploaded or sent. Connect a publishing service to enable real sharing.'
                      : 'The publishing service confirmed this Moment for $_audienceLabel.'),
              textAlign: TextAlign.center,
              style: AppTypography.bodyMuted,
            ),
          const SizedBox(height: 26),
          if (failed)
            AppPrimaryButton(
              key: MomentPublishKeys.retry,
              label: _waitingToRetry ? 'Try again shortly' : (_savedPrivate ? 'Retry Private Save' : 'Retry Publishing'),
               enabled:!_waitingToRetry,
              onPressed: () => unawaited(_submit(privateOnly: _savedPrivate)),
            ),
          if (finished)
            AppPrimaryButton(
              key: MomentPublishKeys.success,
              label: 'Done',
              onPressed: () => Navigator.of(context).pop(),
            ),
          if (failed)...[
            const SizedBox(height:10),
            AppSecondaryButton(label:'Back to Review',onPressed:_back),
          ],
          if (!finished && _simulated)
            Text(
              'Demo only — no upload or notification is sent.',
              style: AppTypography.bodyMuted,
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }
}


Uint8List _renderMomentEdits((Uint8List,MomentPhotoEdit) args)=>
  MomentPhotoProcessor.render(args.$1,args.$2);

class _MomentStrokePainter extends CustomPainter{
  const _MomentStrokePainter(this.strokes);
  final List<MomentDrawStroke> strokes;
  @override
  void paint(Canvas canvas,Size size){
    final paint=Paint()
      ..color=Colors.white
      ..strokeWidth=3
      ..style=PaintingStyle.stroke
      ..strokeCap=StrokeCap.round;
    for(final stroke in strokes){
      if(stroke.points.length<2)continue;
      final path=Path();
      final first=stroke.points.first;
      path.moveTo(first.dx*size.width,first.dy*size.height);
      for(final p in stroke.points.skip(1)){
        path.lineTo(p.dx*size.width,p.dy*size.height);
      }
      canvas.drawPath(path,paint);
    }
  }
  @override
  bool shouldRepaint(covariant _MomentStrokePainter old)=>true;
}
