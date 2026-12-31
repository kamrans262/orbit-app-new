import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:image_picker/image_picker.dart';
import 'package:compress_video/compress_video.dart';
import 'package:record/record.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBox;
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../app/theme/app_typography.dart';
import '../../../../app/theme/app_colors.dart';
import '../../domain/models/moment_publish_models.dart';
import '../../data/orbit_moment_capture_vault.dart';
import '../../data/orbit_moment_repository.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../data/moment_photo_processor.dart';
import '../../data/orbit_camera_policy.dart';
import '../../data/orbit_camera_tool_catalog.dart';
import '../../../config/data/orbit_public_config_runtime.dart';
import '../../data/orbit_capture_temp_files.dart';
import '../../data/orbit_capture_inspection.dart';
import '../../../media/data/orbit_bounded_image.dart';
import 'package:flutter/foundation.dart' show compute;
import '../widgets/moment_publish_sheet.dart';
import '../widgets/orbit_moment_draft_player.dart';
import '../../../connectivity/presentation/orbit_connectivity_runtime.dart';
import '../../../../core/widgets/app_bottom_navigation_bar.dart';
import '../../../../core/popups/orbit_popup_variants.dart';
import '../../../../core/popups/orbit_popup_modal.dart';
import '../orbit_camera_permission_memory.dart';

abstract final class MomentCameraKeys {
  static const closeButton = Key('moment_camera_close_button');
  static const filterButton = Key('moment_camera_filter_button');
  static const toolsColumn = Key('moment_camera_tools_column');
  static const flashButton = Key('moment_camera_flash_button');
  static const flipButton = Key('moment_camera_flip_button');
  static const timerButton = Key('moment_camera_timer_button');
  static const stickersButton = Key('moment_camera_stickers_button');
  static const textButton = Key('moment_camera_text_button');
  static const captureButton = Key('moment_camera_capture_button');
  static const galleryButton = Key('moment_camera_gallery_button');
  static const videoMode = Key('moment_camera_video_mode');
  static const voiceMode = Key('moment_camera_voice_mode');
  static const sendButton = Key('moment_camera_send_button');
  static const countdown = Key('moment_camera_countdown');
  static const capturedPreview = Key('moment_camera_captured_preview');
  static const cameraError = Key('moment_camera_error');
  static const filterTray = Key('moment_camera_filter_tray');
  static const toolHint = Key('moment_camera_tool_hint');
  static const savedDraftBanner = Key('moment_camera_saved_draft_banner');
  static const resumeDraft = Key('moment_camera_resume_draft');
  static const discardDraft = Key('moment_camera_discard_draft');
  static const retakeButton = Key('moment_camera_retake_button');
  static const stickerTray = Key('moment_camera_sticker_tray');
  static const drawButton = Key('moment_camera_draw_button');
  static const drawPalette = Key('moment_camera_draw_palette');
  static const photoInk = Key('moment_camera_photo_ink');
  static const voiceConsent = Key('moment_camera_voice_consent');
  static Key sticker(String id) => Key('moment_camera_sticker_$id');
  static Key filter(String name) => Key('moment_camera_filter_${name}');
}

enum _OrbitCaptureMode { photo, video, voice }

class _CameraSticker {
  _CameraSticker(this.id, this.emoji, this.position);
  final int id;
  final String emoji;
  Offset position;
}

class _CameraInkStroke {
  _CameraInkStroke(this.color, this.points);
  final Color color;
  final List<Offset> points;
}

class MomentCameraScreen extends StatefulWidget {
  const MomentCameraScreen({
    this.onClose,
    this.onFilterPressed,
    this.onTextPressed,
    this.onStickersPressed,
    this.onCaptured,
    this.onSendPressed,
    this.galleryPicker,
    this.momentAudienceCircles = const <MomentAudienceCircle>[],
    this.momentAudienceFriends = const <MomentAudienceCircle>[],
    this.momentPrivacyAudience = 'Nobody',
    this.publishMoment,
    this.audienceLoader,
    this.privateSaver,
    this.enableCamera = true,
    this.captureOwner,
    this.initialCameraDirection = CameraLensDirection.front,
    this.resolutionPreset = ResolutionPreset.high,
    super.key,
  });

  final VoidCallback? onClose;
  final VoidCallback? onFilterPressed;
  final VoidCallback? onTextPressed;
  final VoidCallback? onStickersPressed;
  final ValueChanged<Uint8List>? onCaptured;
  final ValueChanged<Uint8List>? onSendPressed;
  /// Testable native photo-picker adapter; actual device picker is the default.
  final Future<Uint8List?> Function()? galleryPicker;

  /// Inject real memberships and a confirmed publisher with the backend.
  /// Without a publisher the photo flow is explicitly UI-preview only.
  final List<MomentAudienceCircle> momentAudienceCircles;
  final List<MomentAudienceCircle> momentAudienceFriends;
  final String momentPrivacyAudience;
  final MomentPublisher? publishMoment;
  final Future<OrbitMomentAudienceOptions> Function()? audienceLoader;
  final OrbitPrivatePhotoSaver? privateSaver;

  /// Defaults to true in the real app. Tests can turn this off so widget tests
  /// never invoke a platform camera channel.
  final bool enableCamera;
  final String? captureOwner;
  final CameraLensDirection initialCameraDirection;
  final ResolutionPreset resolutionPreset;

  @override
  State<MomentCameraScreen> createState() => _MomentCameraScreenState();
}

class _MomentCameraScreenState extends State<MomentCameraScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  Future<void>? _cameraDisposalInFlight;
  bool _cameraBackgrounded=false;
  bool _cameraWasOpened=false;
  CameraDescription? _activeCamera;
  List<CameraDescription> _cameras = const <CameraDescription>[];

  bool _isInitializing = true;
  bool _isCapturing = false;
  bool _isRetaking = false;
  String? _cameraError;
  Uint8List? _capturedBytes;
  bool _publishSheetOpen = false;
  bool _reviewVisible=false;
  _OrbitCaptureMode _mode=_OrbitCaptureMode.photo;
  final AudioRecorder _audioRecorder=AudioRecorder();
  late final Future<String?> _routeOwner;
  late final OrbitMomentCaptureVault _captureVault=OrbitMomentCaptureVault(owner:_checkedOwner);
  Future<String?> _checkedOwner() async{
    final bound=await _routeOwner;
    final active=await OrbitIdentityClient.instance.currentLocalSocialOwner();
    return bound!=null&&active==bound?bound:null;
  }
  final OrbitCaptureTempFiles _tempFiles=OrbitCaptureTempFiles();
  bool _hasSavedDraft=false;
  bool _restoringSavedDraft=false;
  String? _captureClientId;
  File? _capturedClip;
  int? _capturedDurationMs;
  DateTime? _recordStart;
  Timer? _recordLimit;
  Timer? _recordTicker;
  StreamSubscription<Amplitude>? _amplitudeSubscription;
  final List<double> _waveform=[];
  int _elapsedSeconds=0;
  bool _stopWhenStarted=false;
  bool _recording=false;
  bool _recordStarting=false,_recordStopping=false;
  int _captureEpoch=0;
  Map<String,dynamic> _recoveredEdits={};
  int get _recordMaxMs=>_mode==_OrbitCaptureMode.voice?OrbitCameraPolicy.current.voiceDuration:OrbitCameraPolicy.current.videoDuration;
  void _saveCameraEdits(){
    final id=_captureClientId;if(id==null||!widget.enableCamera)return;
    final values=<String,Object?>{'camera_filter':_selectedFilter.name,
      'stickers':_photoStickers.map((s)=>{'emoji':s.emoji,'x':s.position.dx,'y':s.position.dy}).toList(),
      'ink':_photoStrokes.map((s)=>{'color':s.color.toARGB32(),'points':s.points.map((p)=>[p.dx,p.dy]).toList()}).toList(),
      'waveform':List<double>.of(_waveform)};
    _recoveredEdits.addAll(values);
    unawaited(_captureVault.saveEdits(id,values).catchError((Object _){}));
  }
  double _zoomStart=1,_currentZoom=1,_minZoom=1,_maxZoom=1;

  FlashMode _flashMode = FlashMode.off;
  bool _flashChanging=false,_screenFlash=false;
  Duration _captureDelay = Duration.zero;
  MomentFilter _selectedFilter = MomentFilter.natural;
  bool _filterTrayOpen = false;
  final GlobalKey _photoCompositionKey=GlobalKey();
  final List<_CameraSticker> _photoStickers=[];
  final List<_CameraInkStroke> _photoStrokes=[];
  _CameraInkStroke? _activePhotoStroke;
  bool _stickerTrayOpen=false;
  bool _drawMode=false;
  bool _exportingPhoto=false;
  int _stickerCounter=0;
  Color _inkColor=Colors.white;
  static const List<String> _stickerChoices=<String>[
    '❤️','😂','😍','🔥','🎉','⭐','🌸','💖','👍','👑','🌈','✨',
  ];
  static const List<Color> _inkColors=<Color>[
    Colors.white,Color(0xFF111827),Color(0xFFF44336),Color(0xFFFFC107),
    Color(0xFF4CAF50),Color(0xFF2196F3),Color(0xFF9C27B0),
  ];
  String? _toolHint;
  Timer? _toolHintTimer;
  int? _countdownValue;
  bool _orbitLoadingPopupVisible = false;
  ModalRoute<dynamic>? _cameraLoadingRoute;
  bool _orbitErrorPopupVisible = false;
  bool _cameraInitializationInProgress = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    OrbitPublicConfigRuntime.instance.addListener(_onToolPolicyChanged);

    _routeOwner=widget.enableCamera?(widget.captureOwner!=null?Future.value(widget.captureOwner):OrbitIdentityClient.instance.currentLocalSocialOwner()):Future.value(null);
    if (widget.enableCamera) {
      OrbitConnectivityNavigatorObserver.enterLocalCapture();
      unawaited(_initializeCamera());
      unawaited(_checkSavedDraft());
    } else {
      _isInitializing = false;
    }
  }

  Future<void> _checkSavedDraft() async {
    try {
      final available=await _captureVault.hasRecoverableDraft();
      if(mounted)setState(()=>_hasSavedDraft=available);
    } catch (_) {
      // Signed-out or revoked accounts must not surface old captures.
      if(mounted)setState(()=>_hasSavedDraft=false);
    }
  }

  Future<void> _discardSavedDraft() async {
    if(_restoringSavedDraft)return;
    try {
      await _captureVault.clear();
      if(mounted)setState(()=>_hasSavedDraft=false);
    } catch (_) {
      _showToolHint('Could not discard saved draft. Try again.');
    }
  }

  Future<void> _restoreEncryptedCapture() async {
    if(_restoringSavedDraft || _isCapturing || _recording ||
       _capturedBytes!=null || _capturedClip!=null)return;
    setState(()=>_restoringSavedDraft=true);
    try {
      final recovered=await _captureVault.restore();
      if(recovered==null){
        if(mounted)setState(()=>_hasSavedDraft=false);
        return;
      }
      if(!mounted || _isCapturing || _recording ||
          _capturedBytes!=null || _capturedClip!=null){
        final clip=recovered.clip;
        if(clip!=null)await _deleteClip(clip);
        return;
      }
      try{await _controller?.pausePreview();}catch(_){}
      if(!mounted){
        final clip=recovered.clip;
        if(clip!=null)await _deleteClip(clip);
        return;
      }
      setState((){
        _mode=recovered.kind=='video' ? _OrbitCaptureMode.video :
          recovered.kind=='audio' ? _OrbitCaptureMode.voice :
          _OrbitCaptureMode.photo;
        _capturedBytes=recovered.photo;
        _capturedClip=recovered.clip;
        _capturedDurationMs=recovered.durationMs;
        _captureClientId=recovered.clientId;
        _recoveredEdits=Map<String,dynamic>.from(recovered.edits);
        _restoreCameraEdits();
        _hasSavedDraft=false;
        _filterTrayOpen=false;
      });
    }catch(_){
      // Corrupt/cross-account drafts never become a public-media fallback.
      _showToolHint('Saved Moment could not be resumed.');
    }finally{
      if(mounted)setState(()=>_restoringSavedDraft=false);
    }
  }

  void _restoreCameraEdits(){
    _selectedFilter=MomentFilter.values.where((f)=>f.name==_recoveredEdits['camera_filter']).firstOrNull??MomentFilter.natural;
    _photoStickers.clear();_photoStrokes.clear();_waveform.clear();
    final stickers=_recoveredEdits['stickers'];
    if(stickers is List&&stickers.length<=20){for(final s in stickers){
      if(s is Map&&_stickerChoices.contains(s['emoji'])&&s['x'] is num&&s['y'] is num){
        final x=(s['x'] as num).toDouble(),y=(s['y'] as num).toDouble();
        if(x.isFinite&&y.isFinite)_photoStickers.add(_CameraSticker(++_stickerCounter,s['emoji'] as String,Offset(x.clamp(0.06,0.94).toDouble(),y.clamp(0.06,0.94).toDouble())));
      }
    }}
    final ink=_recoveredEdits['ink'];
    if(ink is List&&ink.length<=48){for(final s in ink){
      if(s is! Map||s['color'] is! int||s['points'] is! List||(s['points'] as List).length>2000)continue;
      final color=Color(s['color'] as int);if(!_inkColors.contains(color))continue;
      final pts=<Offset>[];for(final p in s['points'] as List){
        if(p is List&&p.length==2&&p[0] is num&&p[1] is num){final x=(p[0] as num).toDouble(),y=(p[1] as num).toDouble();if(x.isFinite&&y.isFinite&&x>=0&&x<=1&&y>=0&&y<=1)pts.add(Offset(x,y));}}
      if(pts.isNotEmpty)_photoStrokes.add(_CameraInkStroke(color,pts));
    }}
    final wave=_recoveredEdits['waveform'];if(wave is List&&wave.length<=36){for(final p in wave){if(p is num&&p.isFinite)_waveform.add(p.clamp(0,1).toDouble());}}
  }
  Future<void> _savePhotoDraft(Uint8List bytes) async {
    if(!widget.enableCamera)return;
    try{
      _captureClientId=await _captureVault.savePhoto(bytes);
      _recoveredEdits={};_saveCameraEdits();
      if(mounted)setState(()=>_hasSavedDraft=false);
    }
    catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text(
          'Capture preview is available, but encrypted draft recovery failed.')));
    }
  }

  Future<void> _saveClipDraft(File clip,String kind,int duration) async {
    if(!widget.enableCamera)return;
    try{
      _captureClientId=await _captureVault.saveClip(
        clip,kind:kind,durationMs:duration);
      _recoveredEdits={};_saveCameraEdits();
      if(mounted)setState(()=>_hasSavedDraft=false);
    }
    catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text(
          'Recording is available now, but encrypted draft recovery failed.')));
    }
  }

  @override
  void dispose() {
    if(widget.enableCamera)OrbitConnectivityNavigatorObserver.leaveLocalCapture();
    OrbitPublicConfigRuntime.instance.removeListener(_onToolPolicyChanged);
    WidgetsBinding.instance.removeObserver(this);
    _recordLimit?.cancel();
    _recordTicker?.cancel();
    _toolHintTimer?.cancel();
    unawaited(_amplitudeSubscription?.cancel());
    if(_recording && _mode==_OrbitCaptureMode.voice)unawaited(_audioRecorder.stop());
    unawaited(_audioRecorder.dispose());
    final captured=_capturedClip;
    if(captured!=null)unawaited(_deleteClip(captured));
    final controller = _controller;
    _controller = null;
    unawaited(controller?.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(!widget.enableCamera)return;
    // Inactive can be a permission dialog or transient system overlay.
    if(state==AppLifecycleState.hidden||state==AppLifecycleState.paused){
      if(_cameraBackgrounded)return;
      _cameraBackgrounded=true;++_captureEpoch;
      if(_recordStarting){_stopWhenStarted=true;return;}
      if(_recording){unawaited(_finishRecording());return;}
      if(_recordStopping||_cameraInitializationInProgress||_isCapturing)return;
      unawaited(_releaseCamera());
    }else if(state==AppLifecycleState.resumed){
      _cameraBackgrounded=false;
      _restoreCameraIfNeeded();
    }
  }

  Future<void> _releaseCamera()async{
    final old=_controller;_controller=null;
    if(old==null)return;
    final closing=old.dispose();_cameraDisposalInFlight=closing;
    try{await closing;}catch(_){}
  }

  void _restoreCameraIfNeeded(){
    if(!mounted||_cameraBackgrounded||_cameraInitializationInProgress||
       _recordStarting||_recordStopping||_recording||_isCapturing||
       _capturedBytes!=null||_capturedClip!=null||_publishSheetOpen)return;
    if(_controller==null||!_controller!.value.isInitialized){
      unawaited(_initializeCamera(preferredCamera:_activeCamera));
    }
  }

  Future<void> _showOrbitCameraLoadingPopup() async {
    if (_orbitLoadingPopupVisible || !mounted || !_isInitializing) return;
    final frameReady = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!frameReady.isCompleted) frameReady.complete();
    });
    await frameReady.future;
    if (!mounted || !_isInitializing || _orbitLoadingPopupVisible) return;
    _orbitLoadingPopupVisible = true;
    await showLoadingPopup(context, showCloseButton: false,onRoute:(route){
      _cameraLoadingRoute=route;
      if(!_orbitLoadingPopupVisible||!mounted){
        WidgetsBinding.instance.addPostFrameCallback((_){
          if(route.isActive)route.navigator?.removeRoute(route);
        });
      }
    });
    _cameraLoadingRoute=null;
    _orbitLoadingPopupVisible = false;
  }

  Future<void> _dismissOrbitCameraLoadingPopup() async {
    if (!_orbitLoadingPopupVisible || !mounted) {
      return;
    }

    _orbitLoadingPopupVisible = false;
    final route=_cameraLoadingRoute;
    if(route!=null&&route.isActive)route.navigator?.removeRoute(route);
  }

  void _showOrbitMomentErrorPopup() {
    if (_orbitErrorPopupVisible ||
        !mounted ||
        _controller?.value.isInitialized == true) {
      return;
    }
    _orbitErrorPopupVisible = true;
    unawaited(
      showMomentErrorPopup(
        context,
        onRetry: () {
          if (mounted) unawaited(_initializeCamera());
        },
      ).whenComplete(() => _orbitErrorPopupVisible = false),
    );
  }

  Future<void> _initializeCamera({CameraDescription? preferredCamera}) async {
    if (!widget.enableCamera || !mounted || _cameraBackgrounded || _cameraInitializationInProgress) {
      return;
    }

    _cameraInitializationInProgress = true;
    // An Orbit permission/loading popup is useful on first entry, but opening
    // it for every camera flip or Photo/Video switch blocks live camera tools.
    final firstOpen = !_cameraWasOpened;
    CameraController? initializing;

    try {
      if (mounted) {
        setState(() {
          _isInitializing = true;
          _cameraError = null;
        });
      }

      // The camera plugin owns the first system permission prompt. Avoid
      // stacking the custom loading popup underneath that native permission UI.
      if (firstOpen && await OrbitCameraPermissionMemory.hasConfirmedCameraAccess()) {
        if(mounted)unawaited(_showOrbitCameraLoadingPopup());
      }

      final disposing = _cameraDisposalInFlight;
      _cameraDisposalInFlight = null;
      if (disposing != null) {
        try { await disposing; } catch (_) {}
      }
      if (!mounted) return;
      final oldController = _controller;
      _controller = null;
      if (oldController != null) {
        await oldController.dispose();
      }

      final cameras = _cameras.isEmpty ? await availableCameras() : _cameras;
      if (cameras.isEmpty) {
        throw CameraException(
          'NoCamera',
          'No camera is available on this device.',
        );
      }

      _cameras = cameras;
      final camera = preferredCamera ?? _pickInitialCamera(cameras);
      final controller = CameraController(
        camera,
        widget.resolutionPreset,
        enableAudio: _mode==_OrbitCaptureMode.video,
      );

      initializing=controller;
      await controller.initialize();
      try{
        _minZoom=await controller.getMinZoomLevel();
        _maxZoom=await controller.getMaxZoomLevel();
        _currentZoom=_minZoom.clamp(_minZoom,_maxZoom).toDouble();
      }catch(_){
        _minZoom=1;_maxZoom=1;_currentZoom=1;
      }

      if (!mounted||_cameraBackgrounded) {
        await controller.dispose();initializing=null;
        return;
      }

      _activeCamera = camera;
      _controller = controller;initializing=null;_cameraWasOpened=true;
      _flashMode = FlashMode.off;

      unawaited(OrbitCameraPermissionMemory.markCameraAccessConfirmed());

      await _trySetFlashMode(FlashMode.off, updateState: false);

      if (!mounted) {
        return;
      }

      await _dismissOrbitCameraLoadingPopup();

      if (!mounted) {
        return;
      }

      setState(() {
        _isInitializing = false;
        _cameraError = null;
      });
    } on CameraException catch (error) {
      if (!mounted) {
        return;
      }

      await _dismissOrbitCameraLoadingPopup();

      if (!mounted) {
        return;
      }

      setState(() {
        _isInitializing = false;
        _cameraError = _friendlyCameraError(error);
      });

      if(!_cameraBackgrounded&&WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed)_showOrbitMomentErrorPopup();
    } catch (_) {
      if (!mounted) {
        return;
      }

      await _dismissOrbitCameraLoadingPopup();

      if (!mounted) {
        return;
      }

      setState(() {
        _isInitializing = false;
        _cameraError = 'Camera could not be started. Please try again.';
      });

      _showOrbitMomentErrorPopup();
    } finally {
      if(initializing!=null){try{await initializing.dispose();}catch(_){}}
      _cameraInitializationInProgress = false;
      if(_cameraBackgrounded)await _releaseCamera();
      if(mounted&&_cameraBackgrounded)await _dismissOrbitCameraLoadingPopup();
    }
  }

  CameraDescription _pickInitialCamera(List<CameraDescription> cameras) {
    for (final camera in cameras) {
      if (camera.lensDirection == widget.initialCameraDirection) {
        return camera;
      }
    }
    return cameras.first;
  }

  String _friendlyCameraError(CameraException error) {
    switch (error.code) {
      case 'CameraAccessDenied':
      case 'CameraAccessDeniedWithoutPrompt':
      case 'CameraAccessRestricted':
        return 'Camera access is required to create a Moment.';
      default:
        return error.description?.trim().isNotEmpty == true
            ? error.description!.trim()
            : 'Camera could not be started. Please try again.';
    }
  }

  Future<void> _focusAt(Offset point,Size size) async {
    final c=_controller;
    if(c==null || !c.value.isInitialized ||
       size.width<=0 || size.height<=0 || _recording)return;
    final normalized=Offset(
      (point.dx/size.width).clamp(0.0,1.0).toDouble(),
      (point.dy/size.height).clamp(0.0,1.0).toDouble());
    try{await c.setFocusPoint(normalized);}catch(_){}
    try{await c.setExposurePoint(normalized);}catch(_){}
  }

  void _startZoom(ScaleStartDetails details){_zoomStart=_currentZoom;}
  void _zoomCamera(ScaleUpdateDetails details) {
    final c=_controller;
    if(c==null || !c.value.isInitialized ||
       _capturedClip!=null || _capturedBytes!=null || _maxZoom<=_minZoom)return;
    final value=(_zoomStart*details.scale).clamp(_minZoom,_maxZoom).toDouble();
    if((value-_currentZoom).abs()<0.05)return;
    _currentZoom=value;
    unawaited(c.setZoomLevel(value).catchError((_){ }));
  }

  void _showToolHint(String message) {
    if(!mounted)return;
    _toolHintTimer?.cancel();
    setState(() => _toolHint = message);
    _toolHintTimer=Timer(const Duration(seconds:3),(){
      if(mounted)setState(()=>_toolHint=null);
    });
  }

  void _toggleFilterTray() {
    if(_recording || _isCapturing || _publishSheetOpen) return;
    setState(() {
      _filterTrayOpen = !_filterTrayOpen;
      _toolHint = null;
    });
  }

  void _onToolPolicyChanged(){if(mounted)setState((){});}
  bool get _cameraToolsAllowed{
    final catalog=OrbitCameraToolCatalog.current;
    return catalog.allowsFilter(_selectedFilter.name)&&_photoStickers.every((s)=>catalog.allowsSticker(s.emoji));
  }
  void _selectFilter(MomentFilter filter) {
    if(!OrbitCameraToolCatalog.current.allowsFilter(filter.name))return;
    if(_recording || _isCapturing)return;
    setState(() => _selectedFilter = filter);
    _recoveredEdits['sheet_filter']=filter.name;
    final draftId=_captureClientId;
    if(draftId!=null&&widget.enableCamera)unawaited(_captureVault.saveEdits(draftId,{'sheet_filter':filter.name}).catchError((Object _){}));
    _saveCameraEdits();
  }

  Widget _filteredPreview(Widget preview) {
    if(_selectedFilter==MomentFilter.natural)return preview;
    // Live GPU preview approximates the selected local photo processor look.
    // The actual encrypted Moment applies the canonical processor in the
    // publish sheet (not by saving a screen capture of this preview).
    final matrix=switch(_selectedFilter){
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
    return ColorFiltered(colorFilter:ColorFilter.matrix(matrix),child:preview);
  }

  Widget _buildFilterTray() {
    return Container(
      key: MomentCameraKeys.filterTray,
      decoration:BoxDecoration(
        color:const Color(0xD9000000),
        border:Border.all(color:const Color(0x2EFFFFFF)),
        borderRadius:BorderRadius.circular(22)),
      padding:const EdgeInsets.fromLTRB(12,12,12,10),
      child:Column(mainAxisSize:MainAxisSize.min,children:[
        Row(children:[
          Text('Filters',style:AppTypography.body.copyWith(
            color:Colors.white,fontWeight:FontWeight.w600)),
          const Spacer(),
          Semantics(button:true,label:'Close filters',
            child:IconButton(
              key:const Key('moment_camera_close_filters'),
              icon:const Icon(Icons.close_rounded,color:Colors.white,size:20),
              onPressed:()=>setState(()=>_filterTrayOpen=false))),
        ]),
        SizedBox(height:48,child:ListView(
          scrollDirection:Axis.horizontal,
          children:[
            for(final filter in MomentFilter.values.where((f)=>OrbitCameraToolCatalog.current.allowsFilter(f.name)))
              Padding(
                padding:const EdgeInsets.only(right:8),
                child:Material(
                  color:Colors.transparent,
                  child:InkWell(
                    key:MomentCameraKeys.filter(filter.name),
                    borderRadius:BorderRadius.circular(22),
                    onTap:()=>_selectFilter(filter),
                    child:Container(
                      constraints:const BoxConstraints(minWidth:72),
                      alignment:Alignment.center,
                      padding:const EdgeInsets.symmetric(horizontal:14),
                      decoration:BoxDecoration(
                        gradient:_selectedFilter==filter
                            ? AppColors.primaryGradient:null,
                        color:_selectedFilter==filter
                            ? null:const Color(0xB3000000),
                        borderRadius:BorderRadius.circular(22),
                        border:Border.all(color:_selectedFilter==filter
                            ? Colors.white:const Color(0x85FFFFFF)),
                      ),
                      child:Text(filter.label,maxLines:1,
                        style:AppTypography.body.copyWith(
                          fontSize:12,color:Colors.white,
                          fontWeight:_selectedFilter==filter
                              ?FontWeight.w600:FontWeight.w500)),
                    ),
                  ),
                ),
              ),
          ],
        )),
      ]),
    );
  }

  Future<void> _toggleFlash() async {
    final controller = _controller;
    if (_recording || _recordStarting || _recordStopping || _capturedClip != null || _isCapturing ||
        _isInitializing) return;
    if (controller == null || !controller.value.isInitialized) {
      _showToolHint('Camera is not ready. Please try again.');
      return;
    }
    if (_capturedBytes != null) {
      _showToolHint('Retake the photo to change flash.');
      return;
    }

    if(_flashChanging)return;
    _flashChanging=true;
    try{
      if(controller.description.lensDirection==CameraLensDirection.front){
        if(_mode!=_OrbitCaptureMode.photo){
          _showToolHint('Front flash is available for photos only.');
          return;
        }
        setState(()=>_flashMode=_flashMode==FlashMode.off?FlashMode.always:FlashMode.off);
        _showToolHint(_flashMode==FlashMode.off?'Flash off':'Screen flash on');
        return;
      }
      // Torch gives immediate visible feedback on rear cameras; photo flash
      // is supported as a fallback on devices without continuous torch.
      final modes=_mode==_OrbitCaptureMode.video
        ?const [FlashMode.off,FlashMode.torch]
        :const [FlashMode.off,FlashMode.torch,FlashMode.always,FlashMode.auto];
      final current=modes.indexOf(_flashMode);
      for(var offset=1;offset<modes.length;offset++){
        final candidate=modes[(current+offset)%modes.length];
        if(candidate==_flashMode)continue;
        if(await _trySetFlashMode(candidate)){
          if(mounted)_showToolHint(switch(candidate){
            FlashMode.off=>'Flash off',FlashMode.torch=>'Torch on',
            FlashMode.always=>'Flash on for capture',FlashMode.auto=>'Auto flash'});
          return;
        }
      }
      if(mounted)_showToolHint('Flash is not supported by this camera.');
    }finally{_flashChanging=false;}
  }

  Future<bool> _trySetFlashMode(
    FlashMode mode, {
    bool updateState = true,
  }) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return false;
    }

    try {
      await controller.setFlashMode(mode);
      if(!mounted||!identical(controller,_controller))return false;
      if (updateState && mounted) {
        setState(() => _flashMode = mode);
      } else {
        _flashMode = mode;
      }
      return true;
    } on CameraException {
      return false;
    }
  }

  Future<void> _flipCamera() async {
    if (_capturedBytes != null || _capturedClip != null || _recording || _recordStarting || _recordStopping ||
        _isCapturing || _isInitializing) return;
    if (_cameras.length < 2) {
      _showToolHint('No second camera is available.');
      return;
    }

    final active = _activeCamera;
    if (active == null) {
      return;
    }

    CameraDescription? nextCamera;
    final currentIndex = _cameras.indexWhere(
      (camera) => camera.name == active.name,
    );
    for (var offset = 1; offset <= _cameras.length; offset++) {
      final candidate = _cameras[(currentIndex + offset) % _cameras.length];
      if (candidate.lensDirection != active.lensDirection) {
        nextCamera = candidate;
        break;
      }
    }

    if (nextCamera != null) {
      await _initializeCamera(preferredCamera: nextCamera);
    }
  }

  void _cycleTimer() {
    if (_capturedBytes != null || _capturedClip != null ||
        _isCapturing || _recording) return;
    if(_mode!=_OrbitCaptureMode.photo){
      _showToolHint('The photo timer is available in Photo mode.');
      return;
    }

    setState(() {
      if (_captureDelay == Duration.zero) {
        _captureDelay = const Duration(seconds: 3);
      } else if (_captureDelay == const Duration(seconds: 3)) {
        _captureDelay = const Duration(seconds: 10);
      } else {
        _captureDelay = Duration.zero;
      }
    });
    _showToolHint(_captureDelay == Duration.zero
        ? 'Timer off'
        : 'Timer set to ${_captureDelay.inSeconds} seconds.');
  }

  Future<void> _handleCapturePressed() async {
    if(_recording){
      await _finishRecording();
      return;
    }
    if (_capturedBytes != null || _capturedClip != null) {
      await _retake();
      return;
    }
    if(_mode!=_OrbitCaptureMode.photo){
      _stopWhenStarted=false;
      await _beginRecording();
      return;
    }
    await _captureMoment();
  }

  Future<void> _deleteClip(File file) async {
    try{await _tempFiles.deleteCacheFile(file);}catch(_){}
  }


  Future<void> _confirmVoiceRecording() async {
    if(!mounted || _recording || _capturedBytes!=null ||
       _capturedClip!=null || _isCapturing ||
       _mode==_OrbitCaptureMode.voice)return;
    await showOrbitPopupModal<void>(
      context:context,
      popupId:'m7_voice_recording_confirmation',
      builder:(dialog)=>OrbitPopupModal(
        key:MomentCameraKeys.voiceConsent,
        title:'Record a Voice Moment?',
        description:'A Voice Moment records audio for up to 60 seconds. '
          'Orbit will request microphone permission when you begin. '
          'Hold the capture button to record and release to stop. '
          'You can review your recording before choosing who sees it.',
        icon:const Icon(Icons.mic_none_rounded,
          size:52,color:AppColors.primaryEnd),
        primaryAction:OrbitPopupPrimaryButton(
          label:'Continue to Voice',
          onPressed:(){
            Navigator.of(dialog).pop();
            if(mounted)unawaited(
              _selectCaptureMode(_OrbitCaptureMode.voice));
          }),
        secondaryAction:OrbitPopupSecondaryButton(
          label:'Not Now',
          onPressed:()=>Navigator.of(dialog).pop(),
        ),
      ),
    );
  }

  Future<void> _selectCaptureMode(_OrbitCaptureMode next) async {
    if(_isCapturing || _recording || _recordStarting || _recordStopping || _publishSheetOpen ||
       _capturedBytes!=null || _capturedClip!=null || _mode==next)return;
    if(_cameraInitializationInProgress) {
      _showToolHint('Camera is starting. Please try again.');
      return;
    }
    setState((){
      _mode=next;
      _filterTrayOpen=false;
      _toolHint=null;
    });
    if(widget.enableCamera){
      // Video requires microphone access, requested only on explicit selection.
      await _initializeCamera(preferredCamera:_activeCamera);
    }
  }

  Future<void> _beginRecording() async {
    if(_isCapturing || _recording || _recordStarting || _recordStopping || _capturedClip!=null || !mounted)return;
    if(_cameraBackgrounded)return;
    _recordStarting=true;
    try {
      if(_mode==_OrbitCaptureMode.video){
        final camera=_controller;
        if(camera==null || !camera.value.isInitialized)return;
        await camera.startVideoRecording();
      }else {
        if(!await _audioRecorder.hasPermission()){
          throw StateError('Microphone permission is required.');
        }
        final path=(await _tempFiles.allocate('m4a')).path;
        _capturedClip=File(path);
        await _audioRecorder.start(const RecordConfig(
          encoder:AudioEncoder.aacLc,bitRate:64000,
          sampleRate:44100,numChannels:1),path:path);
        _capturedClip=File(path);
        await _amplitudeSubscription?.cancel();
        _amplitudeSubscription=_audioRecorder.onAmplitudeChanged(
          const Duration(milliseconds:150)).listen((amplitude){
          if(!mounted || !_recording)return;
          final value=((amplitude.current+52)/52).clamp(0.04,1.0).toDouble();
          setState((){
            _waveform.add(value);
            if(_waveform.length>36)_waveform.removeAt(0);
          });
        });
      }
      if(!mounted){
        if(_mode==_OrbitCaptureMode.voice){final path=await _audioRecorder.stop();if(path!=null)await _deleteClip(File(path));}
        else{try{final file=await _controller?.stopVideoRecording();if(file!=null)await _deleteClip(File(file.path));}catch(_){}}
        return;
      }
      _recordStart=DateTime.now();
      if(mounted)setState((){
        _recording=true;
        _elapsedSeconds=0;
      });
      _recordTicker?.cancel();
      _waveform.clear();
      _recordTicker=Timer.periodic(const Duration(seconds:1),(_){
        if(!mounted || !_recording)return;
        setState(()=>_elapsedSeconds=
            DateTime.now().difference(_recordStart!).inSeconds.clamp(0,60));
      });
      if(_stopWhenStarted){
        _stopWhenStarted=false;
        unawaited(_finishRecording());
        return;
      }
      _recordLimit?.cancel();
      _recordLimit=Timer(Duration(milliseconds:math.max(1,_recordMaxMs-350)),(){
        if(mounted && _recording)unawaited(_finishRecording());
      });
    }catch(_){
      _stopWhenStarted=false;
      final temp=_capturedClip;
      if(temp!=null && _mode==_OrbitCaptureMode.voice){
        await _deleteClip(temp);
        _capturedClip=null;
      }
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Unable to start recording. Check camera and microphone permissions.')));
    }finally{_recordStarting=false;if(mounted&&!_recording&&!_recordStopping)_restoreCameraIfNeeded();}
  }

  Future<void> _finishRecording() async {
    if(!_recording||_recordStopping)return;
    _recordStopping=true;
    _recordLimit?.cancel();
    _recordTicker?.cancel();
    await _amplitudeSubscription?.cancel();
    _amplitudeSubscription=null;
    if(mounted)setState(()=>_recording=false);else _recording=false;
    File? clip;
    try{
      if(_mode==_OrbitCaptureMode.video){
        final camera=_controller;
        if(camera==null)return;
        final recorded=await camera.stopVideoRecording();
        final original=File(recorded.path);
        try{clip=await _tempFiles.copyClip(original,extension:'mp4',maxBytes:250*1024*1024);}
        finally{await _deleteClip(original);}
        // Release the camera encoder before starting the local video decoder.
        await _releaseCamera();
      }else{
        final path=await _audioRecorder.stop();
        clip=path==null?null:File(path);
      }
      if(clip==null || !await clip.exists() || await clip.length()<1){
        throw const FormatException('Recorded clip is empty.');
      }
      final actual=_mode==_OrbitCaptureMode.voice
        ?await OrbitCaptureInspection.validate(clip,kind:'audio',policy:OrbitCameraPolicy.current)
        :(await CompressVideo().getMediaInfo(clip.path)).durationMs;
      OrbitCameraPolicy.current.requireDuration(_mode==_OrbitCaptureMode.video?'video':'audio',actual);
      await _saveClipDraft(clip,
        _mode==_OrbitCaptureMode.video?'video':'audio',actual);
      if(!mounted){await _deleteClip(clip);return;}
      setState((){
        _capturedClip=clip;
        _capturedDurationMs=actual;
      });
    }catch(_){
      // A failed stop/empty-file validation can leave a plaintext native
      // recording behind before it was assigned to the preview state.
      if(clip!=null)await _deleteClip(clip);
      if(_mode==_OrbitCaptureMode.voice){final original=_capturedClip;if(original!=null)await _deleteClip(original);_capturedClip=null;}
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Recording could not be completed.')));
    }finally{
      _stopWhenStarted=false;_recordStopping=false;
      if(mounted)setState(()=>_recording=false);
      if(_cameraBackgrounded){await _releaseCamera();}
      else{_restoreCameraIfNeeded();}
    }
  }

  Future<void> _pickPhotoFromGallery() async {
    if(_isCapturing || _recording || _recordStarting || _recordStopping || _publishSheetOpen ||
       _capturedBytes!=null || _capturedClip!=null) return;
    if(_mode==_OrbitCaptureMode.voice)return;
    setState(()=>_isCapturing=true);
    File? imported;
    try {
      // Pause the camera surface before handing control to the OS media picker.
      try{await _controller?.pausePreview();}catch(_){}
      if(_mode==_OrbitCaptureMode.video && widget.galleryPicker==null){
        final clip=await ImagePicker().pickVideo(
          source:ImageSource.gallery,
          maxDuration:Duration(milliseconds:OrbitCameraPolicy.current.videoDuration));
        if(clip==null)return;
        final source=File(clip.path);
        try{imported=await _tempFiles.copyClip(source,extension:'mp4',maxBytes:250*1024*1024);}
        finally{await _deleteClip(source);}
        if(await imported.length()>250*1024*1024 ||
           await imported.length()==0) {
          throw const FormatException('Video exceeds capture size limits.');
        }
        final info=await CompressVideo().getMediaInfo(imported.path);
        if(info.durationMs<1 || info.durationMs>OrbitCameraPolicy.current.videoDuration){
          throw const FormatException('Video must be 60 seconds or shorter.');
        }
        if(!mounted)return;
        await _saveClipDraft(imported,'video',info.durationMs);
        // A selected video needs the same exclusive native resources as a
        // recorded video; do not leave an idle camera codec allocated.
        await _releaseCamera();
        if(!mounted)return;
        setState((){
          _capturedClip=imported;
          _capturedDurationMs=info.durationMs;
        });
        return;
      }
      final picker=widget.galleryPicker;
      Uint8List? bytes;
      if(picker!=null){
        bytes=await picker();
      }else{
        // System gallery selection does not request whole-library access.
        final selected=await ImagePicker().pickImage(
          source:ImageSource.gallery,maxWidth:1440,imageQuality:80);
        if(selected==null)return;
        try{
          if(await selected.length()>25*1024*1024)throw const FormatException('Image is too large for an encrypted Moment.');
          bytes=await selected.readAsBytes();
        }finally{await _deleteClip(File(selected.path));}
      }
      if(bytes==null || bytes.isEmpty)return;
      if(bytes.length>26*1024*1024)throw const FormatException('Photo exceeds 26 MB.');
      if(widget.galleryPicker!=null){_validateCapturePhoto(bytes);}else{await compute(_validateCapturePhoto,bytes);}
      if(!mounted)return;
      final controller=_controller;
      try {await controller?.pausePreview();}catch(_){}
      await _savePhotoDraft(bytes);
      if(!mounted)return;
      setState(()=>_capturedBytes=bytes);
      widget.onCaptured?.call(bytes);
    }catch(_){
      if(mounted){
        // The app-wide ScaffoldMessenger already renders Orbit's approved
        // gradient snackbar: no additional color or popup design is used.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content:Text('Unable to open this gallery media.')));
      }
    }finally{
      if(imported!=null&&!identical(imported,_capturedClip))await _deleteClip(imported);
      if(mounted){
        setState(()=>_isCapturing=false);
        // The picker can pause/dispose CameraController. Restart only when
        // selection was cancelled or failed; never while processing a photo.
        if(widget.enableCamera && _capturedBytes==null && _capturedClip==null){
          final controller=_controller;
          if(controller!=null&&controller.value.isInitialized){
            try{await controller.resumePreview();}catch(_){
              unawaited(_initializeCamera(preferredCamera:_activeCamera));
            }
          }else if(!_cameraInitializationInProgress){
            unawaited(_initializeCamera(preferredCamera:_activeCamera));
          }
        }
      }
    }
  }

  Future<void> _captureMoment() async {
    final controller = _controller;
    if (_isCapturing)return;
    if (controller==null || !controller.value.isInitialized) {
      _showToolHint('Camera is not ready. Please try again.');
      return;
    }
    if (controller.value.isTakingPicture)return;

    setState(() => _isCapturing = true);
    final epoch=_captureEpoch;

    try {
      final delaySeconds = _captureDelay.inSeconds;
      for (var second = delaySeconds; second > 0; second--) {
        if (!mounted||epoch!=_captureEpoch) {
          return;
        }
        setState(() => _countdownValue = second);
        await Future<void>.delayed(const Duration(seconds: 1));
      }

      if (!mounted||epoch!=_captureEpoch) {
        return;
      }
      setState(() => _countdownValue = null);

      final front=controller.description.lensDirection==CameraLensDirection.front;
      if(front&&_flashMode!=FlashMode.off){
        setState(()=>_screenFlash=true);
        await Future<void>.delayed(const Duration(milliseconds:250));
        if(!mounted||epoch!=_captureEpoch)return;
      }
      final file = await controller.takePicture();
      if(mounted)setState(()=>_screenFlash=false);
      late Uint8List bytes;
      try {
        if(await file.length()>25*1024*1024)throw const FormatException('Capture exceeds photo limit.');
        bytes = await file.readAsBytes();
      } finally {
        // The camera plugin stages an unencrypted temporary original.
        // Never retain that file after moving the photo into memory.
        await _deleteClip(File(file.path));
      }

      if(!mounted||epoch!=_captureEpoch)return;
      if(front&&Platform.isAndroid){
        bytes=await compute(MomentPhotoProcessor.mirrorAndroidSelfie,bytes);
      }else{
        await compute(_validateCapturePhoto,bytes);
      }
      if(!mounted||epoch!=_captureEpoch)return;
      try {
        await controller.pausePreview();
      } on CameraException {
        // Some camera implementations do not support pausing the preview.
      }

      if (!mounted) {
        return;
      }
      await _savePhotoDraft(bytes);
      if(!mounted)return;
      setState(() => _capturedBytes = bytes);
      widget.onCaptured?.call(bytes);
    } on CameraException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _cameraError = _friendlyCameraError(error));
    } catch (_) {
      if(mounted)_showToolHint('Photo could not be safely processed.');
    } finally {
      if (mounted) {
        setState(() {
          _isCapturing = false;
          _screenFlash=false;
          _countdownValue = null;
        });
        if(_cameraBackgrounded){await _releaseCamera();}else{_restoreCameraIfNeeded();}
      }
    }
  }

  Future<void> _retake() async {
    if (!mounted || _isRetaking || _isCapturing || _recording || _recordStarting || _recordStopping || _publishSheetOpen) return;
    _isRetaking=true;
    try {
      _stopWhenStarted=false;
      _filterTrayOpen=false;
      _stickerTrayOpen=false;
      _drawMode=false;
      final old=_capturedClip;
      if(old!=null)await _deleteClip(old);
      // A preview-only test has no encrypted draft to clear. Never access
      // platform storage when the native camera/recovery layer is disabled.
      if(widget.enableCamera) {
        try { await _captureVault.clear(); } catch (_) {}
      }
      if(!mounted)return;
      setState(() {
        _capturedBytes=null;
        _capturedClip=null;
        _capturedDurationMs=null;
        _captureClientId=null;
        _recoveredEdits={};
        _hasSavedDraft=false;
        _photoStickers.clear();
        _photoStrokes.clear();
        _activePhotoStroke=null;
        _stickerTrayOpen=false;
        _drawMode=false;
      });
      // A resumed video/voice capture needs a correctly configured camera;
      // a photo only needs its paused preview resumed.
      final controller=_controller;
      if(_mode!=_OrbitCaptureMode.photo && widget.enableCamera) {
        await _initializeCamera(preferredCamera:_activeCamera);
      } else if(controller!=null && controller.value.isInitialized) {
        try {
          await controller.resumePreview();
        } catch (_) {
          if(mounted)await _initializeCamera(preferredCamera:_activeCamera);
        }
      } else if(widget.enableCamera) {
        await _initializeCamera(preferredCamera:_activeCamera);
      }
    } finally {
      _isRetaking=false;
    }
  }
  Future<void> _openEditorTool(String tool) async {
    if(_publishSheetOpen || !mounted)return;
    if(_capturedBytes==null || _mode!=_OrbitCaptureMode.photo){
      _showToolHint('Take a photo first to add stickers or text.');
      return;
    }
    if(tool=='sticker'){
      if(OrbitCameraToolCatalog.current.stickers.isEmpty){_showToolHint('Stickers are currently unavailable.');return;}
      setState((){
        _drawMode=false;
        _filterTrayOpen=false;
        _stickerTrayOpen=!_stickerTrayOpen;
      });
      return;
    }
    // Keep the existing text editor and secure publishing flow unchanged.
    await _handleSendPressed();
  }

  void _addSticker(String emoji) {
    if(!OrbitCameraToolCatalog.current.allowsSticker(emoji))return;
    if(_capturedBytes==null || _photoStickers.length>=20){
      _showToolHint('You can add up to 20 stickers.');
      return;
    }
    setState((){
      final index=_photoStickers.length;
      _photoStickers.add(_CameraSticker(
        ++_stickerCounter,emoji,
        Offset((0.50+(index%4)*0.05).clamp(0.06,0.94).toDouble(),
               (0.42+(index%4)*0.04).clamp(0.06,0.94).toDouble()),
      ));
      _stickerTrayOpen=false;
    });
    _saveCameraEdits();
  }

  void _moveSticker(_CameraSticker sticker,Offset delta,Size canvas) {
    if(canvas.width<=0 || canvas.height<=0 || _exportingPhoto)return;
    setState((){
      sticker.position=Offset(
        (sticker.position.dx+delta.dx/canvas.width).clamp(0.06,0.94).toDouble(),
        (sticker.position.dy+delta.dy/canvas.height).clamp(0.06,0.94).toDouble(),
      );
    });
  }

  void _beginInk(Offset position,Size size){
    if(!_drawMode || _photoStrokes.length>=48 ||
        size.width<=0||size.height<=0)return;
    setState((){
      _activePhotoStroke=_CameraInkStroke(
        _inkColor,[Offset((position.dx/size.width).clamp(0.0,1.0).toDouble(),
                          (position.dy/size.height).clamp(0.0,1.0).toDouble())]);
    });
  }
  void _extendInk(Offset position,Size size){
    if(!_drawMode || _activePhotoStroke==null ||
       _activePhotoStroke!.points.length>=2000 ||
       size.width<=0||size.height<=0)return;
    setState(()=>_activePhotoStroke!.points.add(
      Offset((position.dx/size.width).clamp(0.0,1.0).toDouble(),
             (position.dy/size.height).clamp(0.0,1.0).toDouble())));
  }
  void _endInk(){
    if(_activePhotoStroke==null)return;
    setState((){
      if(_activePhotoStroke!.points.isNotEmpty){
        _photoStrokes.add(_activePhotoStroke!);
      }
      _activePhotoStroke=null;
    });
    _saveCameraEdits();
  }

  Widget _buildStickerTray() => Container(
    key:MomentCameraKeys.stickerTray,
    padding:const EdgeInsets.fromLTRB(12,8,12,12),
    decoration:BoxDecoration(
      color:const Color(0xEE000000),
      border:Border.all(color:const Color(0x55FFFFFF)),
      borderRadius:BorderRadius.circular(24)),
    child:Column(mainAxisSize:MainAxisSize.min,children:[
      Row(children:[
        Text('Stickers',style:AppTypography.body.copyWith(
          color:Colors.white,fontWeight:FontWeight.w600)),
        const Spacer(),
        IconButton(
          key:const Key('moment_camera_sticker_close'),
          onPressed:()=>setState(()=>_stickerTrayOpen=false),
          icon:const Icon(Icons.close_rounded,color:Colors.white)),
      ]),
      SizedBox(height:66,child:ListView(
        scrollDirection:Axis.horizontal,
        children:[
          for(final emoji in _stickerChoices.where(OrbitCameraToolCatalog.current.allowsSticker))
            Padding(padding:const EdgeInsets.only(right:8),
              child:InkWell(
                key:Key('moment_camera_sticker_choice_${emoji.runes.first}'),
                onTap:()=>_addSticker(emoji),
                borderRadius:BorderRadius.circular(18),
                child:Container(width:58,alignment:Alignment.center,
                  decoration:BoxDecoration(
                    color:const Color(0x33FFFFFF),
                    borderRadius:BorderRadius.circular(18)),
                  child:Text(emoji,style:const TextStyle(fontSize:32))),
              ),
            ),
        ],
      )),
      const SizedBox(height:6),
      Text('Tap a sticker, then drag it anywhere on your photo.',
        style:AppTypography.body.copyWith(
          fontSize:12,color:Colors.white)),
    ]),
  );

  Widget _buildDrawingPalette() => Container(
    key:MomentCameraKeys.drawPalette,
    padding:const EdgeInsets.fromLTRB(12,8,12,12),
    decoration:BoxDecoration(
      color:const Color(0xEE000000),
      borderRadius:BorderRadius.circular(24)),
    child:Column(mainAxisSize:MainAxisSize.min,children:[
      Row(children:[
        Text('Draw on photo',style:AppTypography.body.copyWith(
          color:Colors.white,fontWeight:FontWeight.w600)),
        const Spacer(),
        TextButton(
          key:const Key('moment_camera_draw_undo'),
          onPressed:_photoStrokes.isEmpty ? null :
            ()=>setState(()=>_photoStrokes.removeLast()),
          child:const Text('Undo',style:TextStyle(color:Colors.white))),
        IconButton(
          key:const Key('moment_camera_draw_done'),
          onPressed:()=>setState((){
            _drawMode=false;
            _endInk();
          }),
          icon:const Icon(Icons.check_rounded,color:Colors.white)),
      ]),
      SizedBox(height:46,child:ListView(
        scrollDirection:Axis.horizontal,
        children:[
          for(var index=0;index<_inkColors.length;index++)
            Padding(padding:const EdgeInsets.only(right:12),
              child:InkWell(
                key:Key('moment_camera_ink_color_$index'),
                customBorder:const CircleBorder(),
                onTap:()=>setState(()=>_inkColor=_inkColors[index]),
                child:Container(width:40,height:40,
                  decoration:BoxDecoration(shape:BoxShape.circle,
                    color:_inkColors[index],
                    border:Border.all(
                      color:_inkColor==_inkColors[index]
                        ? AppColors.primaryEnd:Colors.white,
                      width:_inkColor==_inkColors[index]?3:1)),
                ),
              ),
            ),
        ],
      )),
    ]),
  );

  Future<Uint8List> _photoForPublishing() async {
    final original=_capturedBytes;
    if(original==null)throw StateError('No captured photo.');
    if(_photoStickers.isEmpty && _photoStrokes.isEmpty)return original;
    // Map the existing cover preview overlays onto the full oriented source.
    setState(()=>_exportingPhoto=true);
    ui.Codec? codec;
    ui.Image? source,output;
    ui.Picture? picture;
    try {
      final boundary=_photoCompositionKey.currentContext?.findRenderObject() as RenderBox?;
      if(boundary==null||!boundary.hasSize||boundary.size.isEmpty)throw StateError('Photo editor not ready.');
      final viewport=boundary.size;
      final cleaned=widget.enableCamera
        ?await compute(_prepareCaptureComposition,(original,OrbitCameraPolicy.current.photoEdge))
        :_prepareCaptureComposition((original,OrbitCameraPolicy.current.photoEdge));
      if(!mounted)throw StateError('Capture closed.');
      codec=await ui.instantiateImageCodec(cleaned);
      source=(await codec.getNextFrame()).image;
      final full=Size(source.width.toDouble(),source.height.toDouble());
      final fit=applyBoxFit(BoxFit.cover,full,viewport);
      final visible=Alignment.center.inscribe(fit.source,Offset.zero&full);
      final recorder=ui.PictureRecorder();
      final canvas=Canvas(recorder);
      canvas.drawImage(source,Offset.zero,Paint());
      canvas.save();
      canvas.translate(visible.left,visible.top);
      canvas.scale(visible.width/viewport.width,visible.height/viewport.height);
      canvas.clipRect(Offset.zero&viewport);
      _CameraInkPainter(_photoStrokes).paint(canvas,viewport);
      for(final sticker in _photoStickers){
        final text=TextPainter(text:TextSpan(text:sticker.emoji,style:const TextStyle(fontSize:48,
          fontFamilyFallback:['Noto Color Emoji','Apple Color Emoji','Segoe UI Emoji'])),
          textDirection:TextDirection.ltr)..layout();
        final left=(sticker.position.dx*viewport.width-32).clamp(0.0,math.max(0.0,viewport.width-64)).toDouble();
        final top=(sticker.position.dy*viewport.height-32).clamp(0.0,math.max(0.0,viewport.height-64)).toDouble();
        text.paint(canvas,Offset(left+(64-text.width)/2,top+(64-text.height)/2));
        text.dispose();
      }
      canvas.restore();
      picture=recorder.endRecording();
      output=await picture.toImage(source.width,source.height);
      final data=await output.toByteData(format:ui.ImageByteFormat.png);
      if(data==null)throw StateError('Unable to render edited Moment.');
      return data.buffer.asUint8List();
    }finally{
      output?.dispose();picture?.dispose();source?.dispose();codec?.dispose();
      if(mounted)setState(()=>_exportingPhoto=false);
    }
  }

  Future<void> _handleSendPressed({String initialOverlayText=''}) async {
    if(_recordStarting||_recordStopping)return;
    final captured = _capturedBytes;
    if(_recording){await _finishRecording();return;}
    if (captured == null && _capturedClip==null) {
      if(_mode==_OrbitCaptureMode.photo) {
        await _captureMoment();
      } else {
        _stopWhenStarted=false;
        await _beginRecording();
      }
      return;
    }
    if (_publishSheetOpen || _exportingPhoto || !mounted) return;
    if(captured!=null&&!_cameraToolsAllowed){_showToolHint('Choose an available filter or remove unavailable stickers before continuing.');return;}
    setState(()=>_publishSheetOpen=true);
    if(widget.enableCamera&&await _checkedOwner()==null){if(mounted){setState(()=>_publishSheetOpen=false);_showToolHint('Sign in again before using this capture.');}return;}
    if(!mounted)return;
    _endInk();_saveCameraEdits();
    Uint8List editedPhoto=captured??Uint8List(0);
    if(captured!=null){
      try {
        editedPhoto=await _photoForPublishing();
      } catch (error) {
        // Debug builds identify a rendering failure without exposing photo bytes.
        assert(() { debugPrint('Orbit photo editor export: ${error.runtimeType}: $error'); return true; }());
        if(mounted)setState(()=>_publishSheetOpen=false);
        _showToolHint('Could not save photo edits. Please try again.');
        return;
      }
    }
    if(!mounted)return;
    if(captured!=null&&!_cameraToolsAllowed){setState(()=>_publishSheetOpen=false);_showToolHint('Camera tools changed. Review your edits before continuing.');return;}
    // Explicit integrations receive the final photo with graphic edits.
    final legacySend=widget.onSendPressed;
    if(legacySend!=null && captured!=null){
      legacySend(editedPhoto);
      if(mounted)setState(()=>_publishSheetOpen=false);
      return;
    }
    // Step7:photo-publishing-flow â€” the camera and its permission lifecycle
    // stay mounted under this sheet; no additional camera instance is created.
    var committed=false;
    try {
      final loadAudience=widget.audienceLoader;
      // The camera preview is local; fetching live recipients is the first
      // network-dependent step. A failed request keeps the encrypted draft.
      final options=loadAudience==null?null:await loadAudience();
      if(!mounted)return;
      if(widget.enableCamera&&await _checkedOwner()==null){
        if(mounted)_showToolHint('Sign in again before publishing.');
        return;
      }
      if(!mounted)return;
      setState(()=>_reviewVisible=true);
      if(widget.enableCamera&&_capturedClip!=null&&_mode==_OrbitCaptureMode.video){
        await WidgetsBinding.instance.endOfFrame;
        await OrbitMomentDraftPlayer.waitForNativeVideoDisposal();
        if(!mounted)return;
      }
      await showMomentPublishingSheet(
        context,
        photoBytes: editedPhoto,
        mediaFile:_capturedClip,
        mediaKind:_capturedClip==null?'image':
          (_mode==_OrbitCaptureMode.video?'video':'audio'),
        durationMs:_capturedDurationMs,
        waveformLevels:List<double>.unmodifiable(_waveform),
        initialOverlayText:initialOverlayText,
        initialFilter:_selectedFilter,
        captureToolsAllowed:()=>captured==null||_cameraToolsAllowed,
        // An authenticated account must never show fabricated Circle names.
        circles: options?.circles??widget.momentAudienceCircles,
        friends: options?.friends??widget.momentAudienceFriends,
        privacyAudience: options?.privacy??widget.momentPrivacyAudience,
         publicEnabled:options?.publicEnabled??false,
        publisher: widget.publishMoment,
        privateSaver: widget.privateSaver,
        clientId:_captureClientId,
        recoveredEdits:_recoveredEdits,
        onSaveEdits:widget.enableCamera&&_captureClientId!=null?(edits) async {
          final id=_captureClientId;if(id==null)return;
          _recoveredEdits.addAll(edits);
          await _captureVault.saveEdits(id,edits);
        }:null,
        onCommitted:widget.enableCamera ? () async {
          committed=true;
          final id=_captureClientId;
          if(id!=null)await _captureVault.clearIfCurrent(id);
          _captureClientId=null;
        } : null,
      );
    } catch (_) {
      if(mounted)_showToolHint('Unable to prepare your Moment. Try again.');
    } finally {
      if(mounted){
        setState((){_publishSheetOpen=false;_reviewVisible=committed;});
        if(committed){
          try{await _retake();}finally{if(mounted)setState(()=>_reviewVisible=false);}
        }
      }
    }
  }

  void _close() {
    final callback = widget.onClose;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            _buildCameraBackground(),
            if(_screenFlash)const Positioned.fill(child:IgnorePointer(child:ColoredBox(color:Colors.white))),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final edgePadding = constraints.maxWidth <= 340 ? 12.0 : 20.0;
                  return Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      Positioned(
                        top: 8,
                        left: edgePadding,
                        child: _CameraTopButton(
                          key: MomentCameraKeys.closeButton,
                          semanticLabel: 'Close camera',
                          assetPath: 'assets/icons/close.svg',
                          onTap: _close,
                        ),
                      ),
                      Positioned(
                        top: 8,
                        right: edgePadding + 14,
                        child: _CameraTopButton(
                          key: MomentCameraKeys.filterButton,
                          semanticLabel: 'Camera filters and settings',
                          assetPath: 'assets/icons/filter.svg',
                          brandAccent:true,
                          onTap: widget.onFilterPressed ?? _toggleFilterTray,
                        ),
                      ),
                      if(!_filterTrayOpen)
                        Positioned(
                          top: 70,
                          right: edgePadding,
                          bottom: 114,
                          width: 68,
                          child: _buildToolColumn(),
                        ),
                      if(_hasSavedDraft && _capturedBytes==null &&
                          _capturedClip==null)
                        Positioned(
                          top:70,
                          left:edgePadding,
                          right:edgePadding+76,
                          child:_buildSavedDraftBanner(),
                        ),
                      if(_filterTrayOpen)
                        Positioned(
                          left:edgePadding,
                          right:edgePadding,
                          bottom:108,
                          child:_buildFilterTray(),
                        ),
                      if(_stickerTrayOpen && _capturedBytes!=null)
                        Positioned(
                          left:edgePadding,right:edgePadding,
                          bottom:108,child:_buildStickerTray(),
                        ),
                      if(_drawMode && _capturedBytes!=null)
                        Positioned(
                          left:edgePadding,right:edgePadding,
                          bottom:108,child:_buildDrawingPalette(),
                        ),
                      if(_toolHint!=null)
                        Positioned(
                          top:72,
                          left:edgePadding,
                          right:edgePadding+80,
                          child:Container(
                            key:MomentCameraKeys.toolHint,
                            padding:const EdgeInsets.all(12),
                            decoration:BoxDecoration(
                              color:const Color(0xD9000000),
                              borderRadius:BorderRadius.circular(18)),
                            child:Text(_toolHint!,
                              textAlign:TextAlign.center,
                              style:AppTypography.body.copyWith(
                                color:Colors.white,fontSize:12)),
                          ),
                        ),
                      Positioned(
                        left: edgePadding,
                        right: edgePadding,
                        bottom: 10,
                        height: 78,
                        child: _buildBottomControls(
                          compact: constraints.maxWidth <= 440,
                        ),
                      ),
                      if(_mode==_OrbitCaptureMode.voice &&
                          (_recording || _capturedClip!=null) &&
                          _waveform.isNotEmpty)
                         Positioned(
                           left:edgePadding+14,right:edgePadding+14,
                           bottom:194,
                           child:Row(
                             mainAxisAlignment:MainAxisAlignment.center,
                             children:_waveform.map((value)=>Container(
                               width:4,height:5+value*38,
                               margin:const EdgeInsets.symmetric(horizontal:2),
                               decoration:BoxDecoration(
                                 color:Colors.white,
                                 borderRadius:BorderRadius.circular(2)),
                             )).toList(),
                           ),
                         ),
                       if (_recording)
                         Positioned(
                           bottom:100,left:edgePadding,right:edgePadding,
                           child:Center(child:Semantics(
                             liveRegion:true,
                             label:'Recording ${_elapsedSeconds} of 60 seconds',
                             child:Text(
                               'REC  ${(_elapsedSeconds ~/ 60).toString().padLeft(2,'0')}:${(_elapsedSeconds % 60).toString().padLeft(2,'0')} / 01:00',
                               key:const Key('moment_camera_recording_elapsed'),
                               style:AppTypography.body.copyWith(
                                 color:Colors.white,
                                 fontWeight:FontWeight.w600),
                             ),
                           )),
                         ),
                       if (_countdownValue != null)
                        Center(
                          child: Text(
                            '${_countdownValue!}',
                            key: MomentCameraKeys.countdown,
                            style: const TextStyle(
                              fontFamily: AppTypography.fontFamily,
                              fontFamilyFallback: const <String>[
                                'Noto Color Emoji',
                                'Apple Color Emoji',
                                'Segoe UI Emoji',
                              ],
                              fontSize: 56,
                              height: 1,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              shadows: <Shadow>[
                                Shadow(
                                  color: Color(0x80000000),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedDraftBanner() => Container(
    key:MomentCameraKeys.savedDraftBanner,
    padding:const EdgeInsets.all(12),
    decoration:BoxDecoration(
      color:const Color(0xDE000000),
      borderRadius:BorderRadius.circular(18),
      border:Border.all(color:const Color(0x42FFFFFF))),
    child:Column(
      mainAxisSize:MainAxisSize.min,
      crossAxisAlignment:CrossAxisAlignment.start,
      children:[
        Text('Saved Moment',style:AppTypography.body.copyWith(
          color:Colors.white,fontWeight:FontWeight.w600)),
        const SizedBox(height:4),
        Text('Start fresh or resume your encrypted draft.',
          style:AppTypography.body.copyWith(
            fontSize:12,color:Colors.white)),
        const SizedBox(height:8),
        Row(children:[
          Expanded(child:TextButton(
            key:MomentCameraKeys.resumeDraft,
            onPressed:_restoringSavedDraft ? null
                : ()=>unawaited(_restoreEncryptedCapture()),
            child:Text(_restoringSavedDraft ? 'Opening...' : 'Resume',
              style:AppTypography.body.copyWith(
                color:Colors.white,fontWeight:FontWeight.w600)),
          )),
          Expanded(child:TextButton(
            key:MomentCameraKeys.discardDraft,
            onPressed:_restoringSavedDraft ? null
                : ()=>unawaited(_discardSavedDraft()),
            child:Text('Discard',style:AppTypography.body.copyWith(
              color:Colors.white,fontWeight:FontWeight.w500)),
          )),
        ]),
      ],
    ),
  );

  Widget _buildCameraBackground() {
    final captured = _capturedBytes;
    if(_capturedClip!=null&&!_recording&&!_recordStarting){
      if(_reviewVisible)return const ColoredBox(color:Colors.black);
      final player=OrbitMomentDraftPlayer(
        key:ValueKey(_capturedClip!.path),
        file:_capturedClip!,kind:_mode==_OrbitCaptureMode.video?'video':'audio',
        muted:false,active:!_publishSheetOpen);
      return ColoredBox(color:Colors.black,
        child:_mode==_OrbitCaptureMode.video?_filteredPreview(player):player);
    }
    if (captured != null) {
      return RepaintBoundary(
        key:_photoCompositionKey,
        child:LayoutBuilder(builder:(context,viewport){
          final size=viewport.biggest;
          return Stack(fit:StackFit.expand,children:[
            _exportingPhoto
              ? Image.memory(captured,key:MomentCameraKeys.capturedPreview,
                  fit:BoxFit.cover,gaplessPlayback:true)
              : _filteredPreview(Image.memory(captured,
                  key:MomentCameraKeys.capturedPreview,
                  fit:BoxFit.cover,gaplessPlayback:true)),
            if(_photoStrokes.isNotEmpty || _activePhotoStroke!=null ||
               _drawMode)
              Positioned.fill(child:IgnorePointer(
                ignoring:!_drawMode,
                child:GestureDetector(
                  behavior:HitTestBehavior.opaque,
                  onPanStart:_drawMode
                    ? (d)=>_beginInk(d.localPosition,size):null,
                  onPanUpdate:_drawMode
                    ? (d)=>_extendInk(d.localPosition,size):null,
                  onPanEnd:_drawMode ? (_)=>_endInk():null,
                  child:CustomPaint(
                    key:MomentCameraKeys.photoInk,
                    painter:_CameraInkPainter([
                      ..._photoStrokes,
                      if(_activePhotoStroke!=null)_activePhotoStroke!,
                    ]),
                  ),
                ),
              )),
            for(final sticker in _photoStickers)
              Positioned(
                left:(sticker.position.dx*size.width-32)
                  .clamp(0.0,math.max(0.0,size.width-64)).toDouble(),
                top:(sticker.position.dy*size.height-32)
                  .clamp(0.0,math.max(0.0,size.height-64)).toDouble(),
                child:GestureDetector(
                  key:MomentCameraKeys.sticker(sticker.id.toString()),
                  behavior:HitTestBehavior.translucent,
                  onPanUpdate:_drawMode ? null
                    : (d)=>_moveSticker(sticker,d.delta,size),
                  onPanEnd:_drawMode?null:(_)=>_saveCameraEdits(),
                  onLongPress:_drawMode ? null
                    : (){setState(()=>_photoStickers.remove(sticker));_saveCameraEdits();},
                  child:SizedBox(width:64,height:64,
                    child:Center(child:Text(sticker.emoji,
                      style:const TextStyle(fontSize:48,
                        fontFamilyFallback:<String>[
                          'Noto Color Emoji','Apple Color Emoji',
                          'Segoe UI Emoji',
                        ])))),
                ),
              ),
          ]);
        }),
      );
    }

    if (!widget.enableCamera) {
      return const ColoredBox(color: Color(0xFF95C7D2));
    }

    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      return LayoutBuilder(builder:(context,constraints)=>GestureDetector(
        behavior:HitTestBehavior.translucent,
        onTapUp:(tap)=>unawaited(_focusAt(
          tap.localPosition,constraints.biggest)),
        onScaleStart:_startZoom,
        onScaleUpdate:_zoomCamera,
        child:_filteredPreview(_CoverCameraPreview(controller:controller)),
      ));
    }

    if (_cameraError != null) {
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 42),
            child: Column(
              key: MomentCameraKeys.cameraError,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.camera_alt_outlined,
                  size: 36,
                  color: Colors.white,
                ),
                const SizedBox(height: 12),
                Text(
                  _cameraError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: AppTypography.fontFamily,
                    fontFamilyFallback: const <String>[
                      'Noto Color Emoji',
                      'Apple Color Emoji',
                      'Segoe UI Emoji',
                    ],
                    fontSize: 14,
                    height: 1.4,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 14),
                TextButton(
                  onPressed: () => _initializeCamera(),
                  child: const Text(
                    'Try Again',
                    style: TextStyle(
                      fontFamily: AppTypography.fontFamily,
                      fontFamilyFallback: const <String>[
                        'Noto Color Emoji',
                        'Apple Color Emoji',
                        'Segoe UI Emoji',
                      ],
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_isInitializing) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: SizedBox.square(
            dimension: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Colors.white,
            ),
          ),
        ),
      );
    }

    return const ColoredBox(color: Colors.black);
  }

  Widget _buildToolColumn() {
    // After a capture, camera-only controls are not actionable. Keep only
    // available editing tools; Retake returns to the live camera.
    if (_capturedBytes!=null || _capturedClip!=null) {
      return SingleChildScrollView(
        key:MomentCameraKeys.toolsColumn,
        physics:const BouncingScrollPhysics(),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          if (_capturedBytes!=null) ...[
            _CameraToolItem(
              key:MomentCameraKeys.stickersButton,
              semanticLabel:'Open stickers',
              assetPath:'assets/icons/sticker.svg',
              label:'Stickers',
              onTap:widget.onStickersPressed ??
                  ()=>unawaited(_openEditorTool('sticker')),
            ),
            const SizedBox(height:10),
            _CameraToolItem(
              key:MomentCameraKeys.drawButton,
              semanticLabel:'Draw on photo',
              assetPath:'assets/icons/sticker.svg',
              icon:Icons.draw_outlined,
              label:'Draw',
              selected:_drawMode,
              onTap:(){
                setState((){
                  _stickerTrayOpen=false;
                  _filterTrayOpen=false;
                  _drawMode=!_drawMode;
                });
              },
            ),
            const SizedBox(height:10),
            _CameraToolItem(
              key:MomentCameraKeys.textButton,
              semanticLabel:'Add text',
              assetPath:'assets/icons/text.svg',
              label:'Text',
              onTap:widget.onTextPressed ??
                  ()=>unawaited(_openEditorTool('text')),
            ),
          ],
        ]),
      );
    }
    final timerSeconds = _captureDelay.inSeconds;
    final flashSemantic = switch (_flashMode) {
      FlashMode.off => 'Flash off',
      FlashMode.auto => 'Flash auto',
      FlashMode.always => 'Flash always on',
      FlashMode.torch => 'Flash torch on',
    };
    final timerSemantic = timerSeconds == 0
        ? 'Timer off'
        : 'Timer $timerSeconds seconds';

    return SingleChildScrollView(
      key: MomentCameraKeys.toolsColumn,
      physics: const BouncingScrollPhysics(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
        _CameraToolItem(
          semanticLabel:'Photo mode',
          selected:_mode==_OrbitCaptureMode.photo,
          assetPath:'assets/icons/flip.svg',
          icon:Icons.photo_camera_outlined,
          label:'Photo',
          onTap:()=>unawaited(_selectCaptureMode(_OrbitCaptureMode.photo)),
        ),
        const SizedBox(height:10),
        _CameraToolItem(
          key: MomentCameraKeys.flashButton,
          semanticLabel: flashSemantic,
          selected:_flashMode!=FlashMode.off,
          assetPath: 'assets/icons/flash.svg',
          label: 'Flash',
          onTap: _toggleFlash,
        ),
        const SizedBox(height: 10),
        _CameraToolItem(
          key:MomentCameraKeys.videoMode,
          semanticLabel:'Video recording mode (60 seconds maximum)',
          selected:_mode==_OrbitCaptureMode.video,
          assetPath:'assets/icons/video.svg',
          label:'Video',
          onTap:()=>unawaited(_selectCaptureMode(_OrbitCaptureMode.video)),
        ),
        const SizedBox(height:10),
        _CameraToolItem(
          key:MomentCameraKeys.voiceMode,
          semanticLabel:'Voice recording mode (60 seconds maximum)',
          selected:_mode==_OrbitCaptureMode.voice,
          assetPath:'assets/icons/flip.svg',
          icon:Icons.mic_none_outlined,
          label:'Voice',
          onTap:()=>unawaited(_confirmVoiceRecording()),
        ),
        const SizedBox(height:10),
        _CameraToolItem(
          key: MomentCameraKeys.galleryButton,
          semanticLabel: _mode==_OrbitCaptureMode.video
            ? 'Choose video up to 60 seconds from gallery'
            : 'Choose photo from gallery',
          assetPath: 'assets/icons/flip.svg',
          icon:Icons.photo_library_outlined,
          label: 'Gallery',
          onTap:_mode==_OrbitCaptureMode.voice?null:()=>unawaited(_pickPhotoFromGallery()),
        ),
        const SizedBox(height: 10),
        _CameraToolItem(
          key: MomentCameraKeys.flipButton,
          semanticLabel: 'Flip camera',
          assetPath: 'assets/icons/flip.svg',
          label: 'Flip',
          onTap: _flipCamera,
        ),
        const SizedBox(height: 10),
        _CameraToolItem(
          key: MomentCameraKeys.timerButton,
          semanticLabel: timerSemantic,
          selected:_captureDelay!=Duration.zero,
          assetPath: 'assets/icons/timer.svg',
          label: 'Timer',
          onTap: _cycleTimer,
        ),
        const SizedBox(height: 10),
        _CameraToolItem(
          key: MomentCameraKeys.stickersButton,
          semanticLabel: 'Open stickers',
          assetPath: 'assets/icons/sticker.svg',
          label: 'Stickers',
          onTap: widget.onStickersPressed ?? ()=>unawaited(_openEditorTool('sticker')), 
        ),
        ],
      ),
    );
  }

  Widget _buildBottomControls({required bool compact}) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Align(
          alignment: Alignment.centerLeft,
          child: _capturedBytes!=null || _capturedClip!=null
              ? Semantics(
                  button:true,
                  label:'Retake Moment',
                  child:InkWell(
                    key:MomentCameraKeys.retakeButton,
                    onTap:()=>unawaited(_retake()),
                    borderRadius:BorderRadius.circular(18),
                    child:Padding(
                      padding:const EdgeInsets.all(4),
                      child:Column(mainAxisSize:MainAxisSize.min,children:[
                        const Icon(Icons.refresh_rounded,
                          color:Colors.white,size:24),
                        Text('Retake',style:AppTypography.body.copyWith(
                          fontSize:12,color:Colors.white,
                          fontWeight:FontWeight.w600)),
                      ]),
                    ),
                  ),
                )
              : _CameraTextButton(
                  key:MomentCameraKeys.textButton,
                  onTap: widget.onTextPressed ??
                      ()=>unawaited(_openEditorTool('text')),
                ),
        ),
        Align(
          alignment: Alignment.center,
          child: _CaptureButton(
            key: MomentCameraKeys.captureButton,
            isBusy: _isCapturing||_recordStarting||_recordStopping,
            onTap: _handleCapturePressed,
            recordMode:_mode!=_OrbitCaptureMode.photo,
            isRecording:_recording,
            retake:_capturedBytes!=null || _capturedClip!=null,
            onHoldStart:(){
              _stopWhenStarted=false;
              if(!_recording)unawaited(_beginRecording());
            },
            onHoldEnd:(){
              _stopWhenStarted=true;
              if(_recording)unawaited(_finishRecording());
            },
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: _SendToButton(
            key: MomentCameraKeys.sendButton,
            compact: compact,
            onTap: _handleSendPressed,
          ),
        ),
      ],
    );
  }
}

class _CameraInkPainter extends CustomPainter {
  const _CameraInkPainter(this.strokes);
  final List<_CameraInkStroke> strokes;
  @override
  void paint(Canvas canvas,Size size) {
    for(final stroke in strokes){
      if(stroke.points.isEmpty)continue;
      final brush=Paint()
        ..color=stroke.color
        ..strokeWidth=4
        ..strokeCap=StrokeCap.round
        ..strokeJoin=StrokeJoin.round
        ..style=PaintingStyle.stroke;
      final first=stroke.points.first;
      if(stroke.points.length==1){
        canvas.drawCircle(
          Offset(first.dx*size.width,first.dy*size.height),2,
          brush..style=PaintingStyle.fill);
        continue;
      }
      final path=Path()..moveTo(first.dx*size.width,first.dy*size.height);
      for(final point in stroke.points.skip(1)){
        path.lineTo(point.dx*size.width,point.dy*size.height);
      }
      canvas.drawPath(path,brush);
    }
  }
  @override
  bool shouldRepaint(covariant _CameraInkPainter old) => true;
}

class _CoverCameraPreview extends StatelessWidget {
  const _CoverCameraPreview({required this.controller});

  final CameraController controller;

  @override
  Widget build(BuildContext context) {
    final previewSize = controller.value.previewSize;
    if (previewSize == null) {
      return CameraPreview(controller);
    }

    final isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;
    final childWidth = isPortrait ? previewSize.height : previewSize.width;
    final childHeight = isPortrait ? previewSize.width : previewSize.height;

    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: childWidth,
            height: childHeight,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }
}

class _CameraTopButton extends StatelessWidget {
  const _CameraTopButton({
    required this.semanticLabel,
    required this.assetPath,
    required this.onTap,
    this.brandAccent=false,
    super.key,
  });

  final String semanticLabel;
  final String assetPath;
  final VoidCallback? onTap;
  final bool brandAccent;

  @override
  Widget build(BuildContext context) {
    // Header actions use the same circular surface and drop shadow as
    // AppCircularIconButton, while retaining the approved custom SVG artwork.
    return Semantics(
      button: true,
      label: semanticLabel,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Color(0x0A000000),
              offset: Offset(0, 4),
              blurRadius: 12,
            ),
          ],
        ),
        child: Material(
          color: brandAccent?Colors.transparent:Colors.white,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Container(
              width:40,height:40,
              decoration:brandAccent?const BoxDecoration(
                shape:BoxShape.circle,gradient:AppColors.primaryGradient):null,
              child: Center(
                child: SvgPicture.asset(
                  assetPath,
                  width: 26,
                  height: 26,
                  colorFilter: ColorFilter.mode(
                    brandAccent?Colors.white:Colors.black,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CameraToolItem extends StatelessWidget {
  const _CameraToolItem({
    required this.semanticLabel,
    required this.assetPath,
    required this.label,
    required this.onTap,
    this.icon,
    this.selected=false,
    super.key,
  });

  final String semanticLabel;
  final String assetPath;
  final IconData? icon;
  final bool selected;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient:selected ? AppColors.primaryGradient:null,
                color:selected ? null:const Color(0x99000000),
                border: Border.all(width: 1, color: const Color(0x66FFFFFF)),
              ),
              child: Center(
                child: icon != null
                    ? Icon(icon,size:22,color:Colors.white)
                    : SvgPicture.asset(
                        assetPath,width:22,height:22,
                        colorFilter:const ColorFilter.mode(
                          Colors.white,BlendMode.srcIn),
                      ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              style: const TextStyle(
                fontFamily: AppTypography.fontFamily,
                fontFamilyFallback: const <String>[
                  'Noto Color Emoji',
                  'Apple Color Emoji',
                  'Segoe UI Emoji',
                ],
                fontSize: 10,
                height: 1.2,
                fontWeight: FontWeight.w500,
                color: Colors.white,
                shadows:<Shadow>[Shadow(
                  color:Color(0x99000000),blurRadius:6)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraTextButton extends StatelessWidget {
  const _CameraTextButton({required this.onTap, super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Add text',
      child: InkResponse(
        onTap: onTap,
        radius: 28,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: SvgPicture.asset(
              'assets/icons/text.svg',
              width: 26,
              height: 26,
              colorFilter: const ColorFilter.mode(
                Colors.white,
                BlendMode.srcIn,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptureButton extends StatelessWidget {
  const _CaptureButton({required this.isBusy, required this.onTap,
    this.recordMode=false,this.isRecording=false,this.retake=false,
    this.onHoldStart,this.onHoldEnd,super.key});

  final bool isBusy;
  final VoidCallback onTap;
  final bool recordMode,isRecording,retake;
  final VoidCallback? onHoldStart,onHoldEnd;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: retake ? 'Retake Moment' :
        isBusy?'Capturing moment':(isRecording?'Stop recording':
        (recordMode?'Hold to record moment':'Capture moment')),
      child: InkResponse(
        onTap: isBusy ? null : onTap,
        onLongPress:recordMode && !isBusy && !retake ? onHoldStart : null,
        onLongPressUp:recordMode && !isBusy && !retake ? onHoldEnd : null,
        customBorder: const CircleBorder(),
        radius: 42,
        child: Container(
          width: 78,
          height: 78,
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 4),
          ),
          child: DecoratedBox(
            decoration:BoxDecoration(
              shape: BoxShape.circle,
              color: isRecording?Colors.red:Colors.white,
            ),
            child:retake
              ? const Icon(Icons.refresh_rounded,
                  color:Color(0xFF7C3AED),size:36)
              : isRecording?const Icon(Icons.stop_rounded,color:Colors.white,size:30):null,
          ),
        ),
      ),
    );
  }
}

class _SendToButton extends StatelessWidget {
  const _SendToButton({required this.compact, required this.onTap, super.key});

  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Send To',
      child: DecoratedBox(
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.all(Radius.circular(24)),
          gradient: AppBottomNavigationBar.addButtonGradient,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 108, minHeight: 46),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 1 : 18,
                  vertical: 13,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Text(
                      'Send To',
                      style: TextStyle(
                        fontFamily: AppTypography.fontFamily,
                        fontFamilyFallback: const <String>[
                          'Noto Color Emoji',
                          'Apple Color Emoji',
                          'Segoe UI Emoji',
                        ],
                        fontSize: compact ? 12 : 15,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    SizedBox(width: compact ? 3 : 5),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: compact ? 16 : 18,
                      color: Colors.white,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

void _validateCapturePhoto(Uint8List bytes){OrbitBoundedImage.decode(bytes);}

Uint8List _prepareCaptureComposition((Uint8List,int) input)=>
  MomentPhotoProcessor.render(input.$1,MomentPhotoEdit(maxLongSide:input.$2));
