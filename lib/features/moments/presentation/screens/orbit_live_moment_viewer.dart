import '../../../realtime/data/orbit_realtime_contract.dart';
import '../../../realtime/presentation/orbit_realtime_refresh.dart';
import 'dart:async';
import 'dart:convert';
import '../../../friends/data/orbit_social_repository.dart';
import '../../../circles/presentation/widgets/orbit_circle_sheet.dart';
import '../../../circles/presentation/widgets/orbit_circle_confirmation.dart';
import '../../../messaging/data/orbit_messaging_coordinator.dart';
import '../../../profile/data/orbit_profile_avatar_service.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/navigation/orbit_moment_link.dart';
import 'package:orbit_ui/core/widgets/app_gradient_action_label.dart';
import 'package:image/image.dart' as img;
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/widgets/app_circular_icon_button.dart';
import '../../../../core/widgets/app_primary_button.dart';
import '../../../../core/widgets/app_screen_header.dart';
import '../../../../core/popups/orbit_popup_variants.dart';
import '../../data/orbit_moment_repository.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../widgets/orbit_private_moment_player.dart';
import '../widgets/orbit_moment_comment_components.dart';
import '../orbit_moment_author_navigation.dart';
import '../../../advertising/data/orbit_advertising_repository.dart';
import '../../../advertising/presentation/orbit_sponsored_story_interlude.dart';

/// Private viewer reuses the existing Orbit detail scaffold, action icons and
/// approved detail components. Shared HTTPS references never grant media access.
class OrbitLiveMomentViewer extends StatefulWidget {
  const OrbitLiveMomentViewer({required this.moment,required this.repository,
    required this.author,this.playlist=const [],this.initialIndex=0,
    this.authorNames=const {},this.openComments=false,this.onViewed,
    this.enableStoryAds=false,super.key});
  final OrbitLiveMoment moment;
  final OrbitMomentRepository repository;
  final String author;
  final List<OrbitLiveMoment> playlist;
  final int initialIndex;
  final Map<String,String> authorNames;
  final bool openComments;
  final ValueChanged<String>? onViewed;
  final bool enableStoryAds;
  @override
  State<OrbitLiveMomentViewer> createState()=>_OrbitLiveMomentViewerState();
}

class _OrbitLiveMomentViewerState extends State<OrbitLiveMomentViewer> with WidgetsBindingObserver,SingleTickerProviderStateMixin {
  Uint8List? _photo;
  double _photoAspectRatio=1;
  String? _caption;
  int? _ownerPublishVersion,_ownerAudienceRevision;
  String _ownerAudienceKind='only_me';
  Set<String> _ownerTargets=<String>{};
  Set<String> _ownerTags=<String>{};
  String? _error;
  bool _loading=true, _liked=false, _sending=false, _paused=false;
  OrbitMomentClipState _clipState=OrbitMomentClipState.loading;
  bool get _mediaReady=>!_loading&&_error==null&&!_allCaughtUp&&
    (_current.mediaKind=='image'?(_photo?.isNotEmpty??false):_clipState==OrbitMomentClipState.ready);
  bool get _mediaLoading=>!_allCaughtUp&&_error==null&&
    (_loading||(_current.mediaKind!='image'&&_clipState==OrbitMomentClipState.loading));
  bool _allCaughtUp=false;
  bool _isOwner=false;
  bool _reauthorizing=false;
  Timer? _advance;
  late final AnimationController _progress;
  final ValueNotifier<double> _clipProgress=ValueNotifier(0);
  bool _commentsOpen=false,_commentsLoading=false,_commentSending=false;
  final _commentInput=TextEditingController();
  List<({String id,String author,String body,String? parent})> _comments=[];
  final Map<String,String> _commentNames={};
  String? _commentError,_replyingTo;
  String? _commentViewer;
  OrbitLiveMoment? _commentMoment;
  String? _commentContext;
  bool _openedInitialComments=false;
  int _commentEpoch=0;
  Timer? _revalidation;
  int _loadEpoch=0;
  late int _index;
  final OrbitAdvertisingRepository _sponsorRepository=OrbitAdvertisingRepository();
  OrbitSponsoredDecision? _nextStoryAd,_activeStoryAd;
  bool _storyAdLoading=false,_showingStoryAd=false,_skipStoryAdGate=false;
  int _afterStoryAd=0,_storyAdEpoch=0,_storyAdsShown=0;
  OrbitLiveMoment get _current => widget.playlist.isEmpty
      ? widget.moment : widget.playlist[_index];
  String get _name => OrbitMomentRepository.firstName(
    _current.creatorDisplayName??widget.authorNames[_current.creatorId]??widget.author);
  OrbitRealtimeRefresh? _m25Refresh;
  @override
  void initState(){
    super.initState();
    _progress=AnimationController(vsync:this,duration:const Duration(seconds:5))
      ..addStatusListener((status){
        if(status==AnimationStatus.completed&&mounted&&!_paused&&!_loading&&_error==null){
          _move(1);
        }
      });
    _m25Refresh=OrbitRealtimeRefresh(modules:const {'moments','circles','social'},visible:()=>OrbitRealtimeRefresh.current(this),refresh:()=>_checkAuthorization(),fallback:false)..start();

    WidgetsBinding.instance.addObserver(this);
    _index=widget.playlist.isEmpty?0:widget.initialIndex.clamp(0,widget.playlist.length-1);
    _revalidation=Timer.periodic(const Duration(seconds:20),(_){
      if(!mounted || _loading || _error!=null ||
          (WidgetsBinding.instance.lifecycleState==AppLifecycleState.paused ||
           WidgetsBinding.instance.lifecycleState==AppLifecycleState.inactive ||
           WidgetsBinding.instance.lifecycleState==AppLifecycleState.hidden) ||
          ModalRoute.of(context)?.isCurrent!=true)return;
      if(OrbitRealtimeRollout.selected){_m25Refresh?.poll();}else{
      unawaited(_checkAuthorization());
      }
    });
    unawaited(_load());
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted && widget.enableStoryAds)unawaited(_prefetchStoryAd());
    });
  }

  Future<void> _prefetchStoryAd() async {
    if(!mounted||!widget.enableStoryAds||widget.playlist.length<3||
       _storyAdsShown>=8||_showingStoryAd||_nextStoryAd!=null||
       _storyAdLoading||_index>=widget.playlist.length-1)return;
    _storyAdLoading=true;
    final serial=++_storyAdEpoch;
    try{
      final next=await _sponsorRepository.load(OrbitAdvertisingRepository.storyPlacement);
      if(!mounted||serial!=_storyAdEpoch)return;
      if(next!=null&&!next.expired)setState(()=>_nextStoryAd=next);
    }catch(_){
      // Missing sponsor/provider approval never blocks genuine stories.
    }finally{
      if(serial==_storyAdEpoch)_storyAdLoading=false;
    }
  }

  void _finishStoryAd(){
    if(!mounted||!_showingStoryAd)return;
    final target=_afterStoryAd;
    setState((){
      _showingStoryAd=false;
      _activeStoryAd=null;
      _paused=false;
    });
    _skipStoryAdGate=true;
    _move(target-_index);
    _skipStoryAdGate=false;
  }

  // Read the already-authorized image header once per media replacement.
  // The actual frame—not an expanded, letterboxed container—determines
  // the position of the caption and engagement icons.
  static double _aspectRatio(Uint8List bytes){
    try{
      final info=img.findDecoderForData(bytes)?.startDecode(bytes);
      if(info!=null&&info.width>0&&info.height>0)return info.width/info.height;
    }catch(_){}
    return 1;
  }

  void _forgetPhoto(){
    final bytes=_photo;
    if(bytes!=null)unawaited(MemoryImage(bytes).evict());
    _photo=null;
    _photoAspectRatio=1;
    _clipState=OrbitMomentClipState.loading;
    _caption=null;
    _resetComments();
  }
  Future<void> _checkAuthorization() async {
    if(!mounted || _loading || _reauthorizing || _allCaughtUp)return;
    _reauthorizing=true;
    final moment=_current;
    final epoch=_loadEpoch;
    // Keep the existing native player mounted during a successful
    // authorization refresh. Recreating it every 20 seconds would restart
    // long video/audio playback and lose the viewer's progress.
    final valid=await widget.repository.remainsAuthorized(moment);
    _reauthorizing=false;
    if(!mounted || epoch!=_loadEpoch || _current.id!=moment.id)return;
    if(valid&&_commentsOpen&&_commentMoment!=null){
      final scoped=_commentMoment!;
      if(!await widget.repository.remainsAuthorized(scoped)){
        if(mounted&&epoch==_loadEpoch&&identical(_commentMoment,scoped)){
          setState(_resetComments);_pause(false);
        }
      }
      return;
    }
    if(!valid){
      _advance?.cancel();_progress.stop();
      setState((){
        ++_loadEpoch;
        _forgetPhoto();
        _loading=false;
        _error='This encrypted Moment is unavailable or access has changed.';
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state==AppLifecycleState.inactive || state==AppLifecycleState.paused || state==AppLifecycleState.hidden){
      _advance?.cancel();_progress.stop();
      ++_loadEpoch;
      if(mounted)setState((){
        _forgetPhoto();
        _loading=true;
        _error=null;
      });
    }else if(state==AppLifecycleState.resumed && mounted){
      unawaited(_load());
    }
  }

  @override
  void dispose(){
    _m25Refresh?.dispose();

    ++_loadEpoch;
    _advance?.cancel();
    _progress.dispose();
    _clipProgress.dispose();
    _revalidation?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    final bytes=_photo;
    if(bytes!=null)unawaited(MemoryImage(bytes).evict());
    _photo=null;_caption=null;++_commentEpoch;_comments.clear();_commentNames.clear();
    _commentInput.dispose();
    super.dispose();
  }
  void _schedule(){
    _advance?.cancel();
    if(widget.playlist.isEmpty||_paused||_loading||_error!=null ||
        _allCaughtUp ||
        (MediaQuery.maybeOf(context)?.disableAnimations??false))return;
    if(_current.mediaKind=='image')_progress.forward();
  }
  void _move(int amount){
    if(!mounted || widget.playlist.isEmpty||_commentsOpen)return;
    final to=_index+amount;
    if(to<0)return;
    if(amount>0&&!_skipStoryAdGate&&widget.enableStoryAds&&
       !_showingStoryAd&&_index.isOdd&&_storyAdsShown<8){
      final ad=_nextStoryAd;
      if(ad!=null&&!ad.expired){
        _advance?.cancel();_progress.stop();
        setState((){
          _paused=true;
          _activeStoryAd=ad;_nextStoryAd=null;
          _showingStoryAd=true;_afterStoryAd=to;
          _storyAdsShown++;
        });
        return;
      }
    }
    if(to>=widget.playlist.length){
      _advance?.cancel();_progress.stop();
      setState((){
        _forgetPhoto();
        _allCaughtUp=true;
      });
      return;
    }
    _advance?.cancel();
    _progress.reset();_clipProgress.value=0;_paused=false;
    setState(() {
      _forgetPhoto();
      _index=to;_loading=true;_liked=false;
      _allCaughtUp=false;
      _error=null;
    });
    unawaited(_load());
    if(widget.enableStoryAds)unawaited(_prefetchStoryAd());
  }
  void _pause(bool value){
    _paused=value||_commentsOpen;
    if(mounted)setState((){});
    if(_paused){_advance?.cancel();_progress.stop();}else _schedule();
  }
  void _navigationTap(TapUpDetails tap,BoxConstraints constraints){
    if(widget.playlist.isEmpty||_commentsOpen)return;
    _move(tap.localPosition.dx<constraints.maxWidth/2?-1:1);
  }
  Future<void> _load() async {
    final epoch=++_loadEpoch;
    if(!mounted)return;
    setState((){
      _advance?.cancel();
      _progress.reset();_clipProgress.value=0;
      _forgetPhoto();
      _loading=true;
      _error=null;
    });
    try{
      final current=_current;
      // A stale story response cannot retain access if the policy changed.
      if(!await widget.repository.remainsAuthorized(current)){
        throw StateError('Audience authorization expired');
      }
      // First display a separately authorized thumbnail; request the
      // original only after another live permission check.
      final viewer=await widget.repository.currentUserId();
      Uint8List photo=Uint8List(0);
      if(current.mediaKind=='image'||current.mediaKind=='audio'){
        try{
          photo=await widget.repository.photo(current,variant:'thumbnail');
        }on OrbitIdentityException catch(error){
          if(current.mediaKind!='image'||error.statusCode!=404||
             !await widget.repository.remainsAuthorized(current))rethrow;
          photo=await widget.repository.photo(current,variant:'original');
        }
      }
      String? caption;
      try{caption=await widget.repository.caption(current);}catch(_){}
      if(viewer!=await widget.repository.currentUserId()||
         !await widget.repository.remainsAuthorized(current)){
        unawaited(MemoryImage(photo).evict());
        throw StateError('Audience authorization expired');
      }
      if(mounted && epoch==_loadEpoch && _current.id==current.id){
        setState((){
          _photo=photo;
          _photoAspectRatio=current.mediaKind=='image'?_aspectRatio(photo):1;
          _caption=caption;
          _liked=current.myReaction=='like';
          _ownerPublishVersion=current.publishVersion;
          _ownerAudienceRevision=current.audienceRevision;
          _ownerAudienceKind=current.audienceKind;
          _ownerTargets=current.targetIds.toSet();
          _ownerTags=current.taggedUserIds.toSet();
          _isOwner=viewer!=null && viewer==current.creatorId;
          _loading=false;
        });
        unawaited(_recordView(current,epoch));
        if(current.mediaKind=='image'){
          _onMediaReady();
        }else{
          _paused=false;
        }
        if(current.mediaKind=='image'){
          unawaited(_upgradeOriginal(current,epoch));
        }
      }else{
        unawaited(MemoryImage(photo).evict());
      }
    }catch(e){
      debugPrint('[OrbitMomentSync] Viewer unavailable: ${e is OrbitIdentityException?e.statusCode:e.runtimeType}');
      if(mounted && epoch==_loadEpoch)setState((){
        _forgetPhoto();
        _error='This encrypted Moment is unavailable or access has changed.';
        _loading=false;
      });
    }
  }
  void _onMediaReady(){
    if(!_mediaReady)return;
    if(widget.openComments&&!_openedInitialComments){
      _openedInitialComments=true;
      unawaited(_commentSheet());
    }else{
      _paused=false;
      _schedule();
    }
  }

  void _clipStateChanged(OrbitMomentClipState state,int epoch,String id){
    if(!mounted||epoch!=_loadEpoch||_current.id!=id||_loading||
       _allCaughtUp||_error!=null||_clipState==state)return;
    setState(()=>_clipState=state);
    if(state==OrbitMomentClipState.ready){
      if(widget.openComments&&!_openedInitialComments)_onMediaReady();
    }else if(_commentsOpen){
      setState(_resetComments);
    }
  }

  // Receipt failures must not discard independently authorized media.
  Future<void> _recordView(OrbitLiveMoment current,int epoch) async{
    try{
      await widget.repository.view(current);
      if(mounted&&epoch==_loadEpoch&&_current.id==current.id){
        widget.onViewed?.call(current.id);
      }
    }on OrbitIdentityException catch(error){
      if(mounted&&epoch==_loadEpoch&&[401,403,404].contains(error.statusCode)){
        await _checkAuthorization();
      }
    }catch(_){}
  }
  Future<void> _upgradeOriginal(OrbitLiveMoment current,int epoch) async {
    Uint8List? original;
    try {
      if(!await widget.repository.remainsAuthorized(current))return;
      original=await widget.repository.photo(current,variant:'original');
      if(!await widget.repository.remainsAuthorized(current))return;
      if(!mounted || epoch!=_loadEpoch || _loading ||
         _error!=null || _current.id!=current.id)return;
      final thumbnail=_photo;
      final ratio=_aspectRatio(original);
      setState((){
        _photo=original;
        _photoAspectRatio=ratio;
      });
      original=null; // The active widget now owns these decrypted bytes.
      if(thumbnail!=null)unawaited(MemoryImage(thumbnail).evict());
    }catch(_){
      // A failed download never reveals a public original or hides the
      // thumbnail that was previously authorized.
    }finally{
      if(original!=null)unawaited(MemoryImage(original).evict());
    }
  }

  Future<void> _toggleLike() async {
    if(_sending)return;
    final liked=!_liked;setState(()=>_sending=true);
    try {
      await widget.repository.react(_current,liked:liked);
      if(mounted)setState(()=>_liked=liked);
    }catch(_){if(mounted)_notice('The reaction could not be saved.');}
    finally{if(mounted)setState(()=>_sending=false);}
  }
  void _notice(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));
  }
  void _resetComments(){
    ++_commentEpoch;
    _commentsOpen=false;_commentsLoading=false;_commentSending=false;
    _comments=[];_commentNames.clear();_commentError=null;_replyingTo=null;
    _commentViewer=null;_commentMoment=null;_commentContext=null;_commentInput.clear();
  }

  Future<void> _commentSheet() async {
    if(!mounted||!_mediaReady)return;
    if(_commentsOpen){
      setState(_resetComments);_pause(false);return;
    }
    _pause(true);
    setState(()=>_commentsOpen=true);
    await _loadComments();
  }

  List<String> get _commentContexts=>!_isOwner?[_current.contextId]:[
    if(_ownerAudienceKind=='everyone')'everyone',
    if(_ownerAudienceKind=='accepted_friends'||_ownerAudienceKind=='selected_friends')'friends',
    if(_ownerAudienceKind=='selected_circles')..._ownerTargets.map((id)=>'circle:$id'),
    'self',
  ];
  String _contextLabel(String value){
    if(value=='friends')return 'Friends';
    if(value=='self')return 'Only Me';
    return 'Circle ${_commentContexts.indexOf(value)+1}';
  }

  Future<void> _loadComments({String? contextId}) async{
    final current=_current;
    final scope=contextId??_commentContext??_commentContexts.first;
    final epoch=++_commentEpoch;
    setState((){_commentsLoading=true;_commentError=null;
      _comments=[];_commentNames.clear();_replyingTo=null;_commentContext=scope;
      _commentMoment=null;_commentViewer=null;});
    try{
      final item=scope==current.contextId?current:
        await widget.repository.notificationMoment(current.id,scope);
      final viewer=await widget.repository.currentUserId();
      if(viewer==null||!await widget.repository.remainsAuthorized(item))throw StateError('Not authorized');
      final lines=await widget.repository.allComments(item);
      final names=<String,String>{};
      for(final author in lines.map((e)=>e.author).toSet().take(30)){
        try{names[author]=author==viewer?'You':await widget.repository.name(author);}
        catch(_){names[author]='Orbit member';}
      }
      if(!mounted||epoch!=_commentEpoch||!_commentsOpen||_current.id!=item.id)return;
      if(!await widget.repository.remainsAuthorized(item)||await widget.repository.currentUserId()!=viewer)throw StateError('Not authorized');
      if(!mounted||epoch!=_commentEpoch||!_commentsOpen)return;
      setState((){
        _comments=List.of(lines);_commentNames.addAll(names);_commentViewer=viewer;_commentMoment=item;
        _commentsLoading=false;
      });
    }catch(_){
      if(mounted&&epoch==_commentEpoch&&_commentsOpen)setState((){
        _comments=[];_commentNames.clear();_commentsLoading=false;
        _commentError='Comments are unavailable. Please try again.';
      });
    }
  }

  Future<void> _sendComment() async{
    final text=_commentInput.text.trim();
    if(text.isEmpty||text.length>280||_commentSending||_commentsLoading||_commentViewer==null||_commentMoment==null)return;
    final item=_commentMoment!,epoch=_commentEpoch,viewer=_commentViewer!,parent=_replyingTo;
    setState(()=>_commentSending=true);
    try{
      if(await widget.repository.currentUserId()!=viewer||!await widget.repository.remainsAuthorized(item))throw StateError('Not authorized');
      final id=await widget.repository.commentWithReceipt(item,text,parent:parent);
      if(!mounted||epoch!=_commentEpoch||!_commentsOpen||_current.id!=item.id)return;
      if(!await widget.repository.remainsAuthorized(item)||await widget.repository.currentUserId()!=viewer)throw StateError('Not authorized');
      if(!mounted||epoch!=_commentEpoch||!_commentsOpen)return;
      setState((){
        if(!_comments.any((c)=>c.id==id))_comments.insert(0,(id:id,author:viewer,body:text,parent:parent));
        _commentNames[viewer]='You';_commentInput.clear();_replyingTo=null;_commentError=null;
      });
    }catch(_){
      if(mounted&&epoch==_commentEpoch)setState(()=>_commentError='Comment could not be sent.');
    }finally{
      if(mounted&&epoch==_commentEpoch)setState(()=>_commentSending=false);
    }
  }

  Future<void> _deleteViewerComment(String id,OrbitLiveMoment item) async {
    final epoch=_commentEpoch,viewer=_commentViewer;
    if(_commentSending||_commentsLoading||viewer==null||_commentMoment!=item)return;
    setState(()=>_commentSending=true);
    try{
      if(await widget.repository.currentUserId()!=viewer||
         !await widget.repository.remainsAuthorized(item))throw StateError('Not authorized');
      await widget.repository.deleteComment(item,id);
      if(!await widget.repository.remainsAuthorized(item)||
         await widget.repository.currentUserId()!=viewer)throw StateError('Not authorized');
      if(mounted&&epoch==_commentEpoch&&_commentsOpen)setState((){
        _comments.removeWhere((c)=>c.id==id);
        if(_replyingTo==id)_replyingTo=null;
      });
    }catch(_){if(mounted&&epoch==_commentEpoch)_notice('Comment could not be deleted.');}
    finally{if(mounted&&epoch==_commentEpoch)setState(()=>_commentSending=false);}
  }

  Widget _commentsPanel(){
    final item=_commentMoment??_current;
    return Padding(padding:const EdgeInsets.fromLTRB(12,0,12,12),
      child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        OrbitMomentCommentsHeader(onClose:()=>unawaited(_commentSheet())),
        if(_isOwner&&_commentContexts.length>1)DropdownButton<String>(
          value:_commentContexts.contains(_commentContext)?_commentContext:_commentContexts.first,
          isExpanded:true,
          items:[for(final scope in _commentContexts)DropdownMenuItem(
            value:scope,child:Text(_contextLabel(scope),style:AppTypography.body))],
          onChanged:_commentSending?null:(scope){if(scope!=null)unawaited(_loadComments(contextId:scope));}),
        if(_commentsLoading)const Padding(padding:EdgeInsets.all(12),
          child:Center(child:SizedBox.square(dimension:24,
            child:CircularProgressIndicator(strokeWidth:2,color:AppColors.primaryEnd))))
        else if(_commentError!=null)Row(children:[
          Expanded(child:Text(_commentError!,style:AppTypography.bodyMuted)),
          TextButton(onPressed:_commentSending?null:()=>unawaited(_loadComments()),
            child:const AppGradientActionLabel('Retry')),
        ]),
        if(!_commentsLoading&&_commentMoment!=null&&_comments.isEmpty)
          Padding(padding:const EdgeInsets.symmetric(vertical:8),
            child:Text('No comments yet',style:AppTypography.bodyMuted)),
        for(final line in _comments)OrbitMomentCommentRow(
          authorId:line.author,authorName:_commentNames[line.author]??'Orbit member',
          body:line.body,isReply:line.parent!=null,
          onReply:()=>setState(()=>_replyingTo=line.id),
          onDelete:line.author==_commentViewer||item.creatorId==_commentViewer
            ?()=>unawaited(_deleteViewerComment(line.id,item)):null,
          onReport:()=>unawaited(_reportSheet(commentId:line.id,commentMoment:item))),
        if(_replyingTo!=null)Row(children:[
          Expanded(child:Text('Replying to comment',style:AppTypography.bodyMuted)),
          TextButton(onPressed:()=>setState(()=>_replyingTo=null),
            child:const AppGradientActionLabel('Cancel')),
        ]),
        if(_commentMoment!=null)OrbitMomentCommentComposer(controller:_commentInput,
          enabled:!_commentSending&&!_commentsLoading,onSend:()=>unawaited(_sendComment())),
      ]));
  }

  bool _sharingMoment=false;

  Future<void> _share() async{
    if(_sharingMoment||!mounted)return;
    _sharingMoment=true;
    final item=_current,wasPaused=_paused;
    _pause(true);
    try{
      final owner=await widget.repository.currentUserId();
      if(owner==null||!await widget.repository.remainsAuthorized(item))throw StateError('Not authorized');
      final social=OrbitSocialRepository();
      final friends=<OrbitPerson>[];
      bool listFailed=false;
      try{
        for(var page=1;page<=50;page++){
          final batch=await social.friends(page:page);
          for(final friend in batch.items){
            if(friend.id!=owner&&!friends.any((p)=>p.id==friend.id))friends.add(friend);
          }
          if(!batch.hasMore)break;
        }
      }catch(_){listFailed=true;}
      if(!mounted||_current.id!=item.id||await widget.repository.currentUserId()!=owner)return;
      final avatars=<String,Future<Uint8List>>{};
      final selected=<String>{};
      final choice=await showOrbitCircleSheet<String>(
        context:context,title:'Share Moment',
        builder:(sheet)=>StatefulBuilder(builder:(context,update)=>Column(
          crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
            OrbitCircleSheetAction(title:'Share link to other apps',icon:Icons.share_outlined,
              onTap:()=>Navigator.of(sheet).pop('external')),
            const SizedBox(height:16),
            Text('Send to friends',style:AppTypography.smallHeading),
            const SizedBox(height:6),
            Text('Only people with current viewing permission can watch. You can add friends to your own eligible private Moments.',style:AppTypography.bodyMuted),
            if(listFailed)const Padding(padding:EdgeInsets.symmetric(vertical:8),
              child:Text('Could not load all friends. Reopen Share to refresh.')),
            if(friends.isEmpty&&!listFailed)const Padding(padding:EdgeInsets.symmetric(vertical:12),
              child:Text('No friends yet.')),
            for(final friend in friends)Padding(
              padding:const EdgeInsets.only(top:8),
              child:Material(
                color:selected.contains(friend.id)?AppColors.primaryEnd.withValues(alpha:0.07):AppColors.white,
                shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(30),
                  side:BorderSide(color:AppColors.primaryEnd.withValues(alpha:selected.contains(friend.id)?0.65:0.16))),
                clipBehavior:Clip.antiAlias,
                child:CheckboxListTile(
                  value:selected.contains(friend.id),
                  activeColor:AppColors.primaryEnd,
                  secondary:CircleAvatar(backgroundColor:AppColors.primaryEnd.withValues(alpha:0.10),
                    child:friend.avatarMediaId==null?const Icon(Icons.person_outline,color:AppColors.primaryEnd):
                      FutureBuilder<Uint8List>(
                        future:avatars.putIfAbsent(friend.id,()=>OrbitProfileAvatarService.instance.load(
                          friend.avatarMediaId!,expectedOwner:owner)),
                        builder:(_,snapshot)=>snapshot.hasData?
                          ClipOval(child:Image.memory(snapshot.data!,width:40,height:40,fit:BoxFit.cover)):
                          const Icon(Icons.person_outline,color:AppColors.primaryEnd))),
                  title:Text(friend.name,style:AppTypography.body),
                  subtitle:friend.canMessage==false?const Text('Messaging unavailable'):null,
                  onChanged:friend.canMessage==false?null:(value)=>update((){
                    if(value==true){if(selected.length<20)selected.add(friend.id);}
                    else{selected.remove(friend.id);}
                  }),
                ))),
            const SizedBox(height:16),
            AppPrimaryButton(label:selected.isEmpty?'Select friends':'Send to '+selected.length.toString()+' friend'+(selected.length==1?'':'s'),
              enabled:selected.isNotEmpty,onPressed:()=>Navigator.of(sheet).pop('friends')),
          ])),
      );
      if(choice==null||!mounted||_current.id!=item.id||await widget.repository.currentUserId()!=owner)return;
      final fresh=await widget.repository.authorizedMoment(item.id);
      if(!mounted||fresh.mediaId!=item.mediaId||await widget.repository.currentUserId()!=owner)return;
      final link=OrbitMomentLink.create(item.id).toString();
      if(choice=='external'){
        if(!mounted)return;
        final box=context.findRenderObject();
        await Share.share(link,sharePositionOrigin:box is RenderBox?(box.localToGlobal(Offset.zero)&box.size):null);
        return;
      }
      if(choice!='friends'||selected.isEmpty)return;
      if(fresh.creatorId==owner&&(fresh.audienceKind=='only_me'||fresh.audienceKind=='selected_friends')){
        final targets={...fresh.targetIds,...selected};
        if(fresh.audienceKind=='only_me'||!fresh.targetIds.toSet().containsAll(selected)){
          if(!mounted)return;
          final confirmed=await showOrbitCircleConfirmation(context:context,
            title:'Allow selected friends to watch?',
            description:'Add the selected friends to this Moment’s audience. Existing selected friends keep access. Your privacy settings still apply.',
            confirmLabel:'Allow and send');
          if(!confirmed||!mounted||await widget.repository.currentUserId()!=owner)return;
          final revision=await widget.repository.updateAudience(fresh,'selected_friends',targets.toList(),revision:fresh.audienceRevision);
          if(!mounted)return;
          setState((){_ownerAudienceKind='selected_friends';_ownerTargets=targets;_ownerAudienceRevision=revision;});
        }
      }
      final messenger=OrbitMessagingCoordinator();
      int sent=0,queued=0;
      for(final id in selected){
        if(!mounted||await widget.repository.currentUserId()!=owner)break;
        if(!await widget.repository.remainsAuthorized(item))break;
        try{
          final thread=await messenger.api.direct(id);
          final result=await messenger.sendEncrypted(thread,kind:'text',
            data:Uint8List.fromList(utf8.encode(link)),expectedOwner:owner);
          if(result.accepted){sent++;}else if(result.queued){queued++;}
        }catch(_){/* Report unconfirmed recipients below. */}
      }
      if(mounted)_notice('Moment link: $sent sent, $queued queued, ${selected.length-sent-queued} not sent. Viewing requires permission.');
    }catch(_){if(mounted)_notice('Could not share this Moment. Check its audience, privacy settings and connection.');}
    finally{_sharingMoment=false;if(mounted)_pause(wasPaused);}
  }

  Widget _storyProgress(){
    final group=widget.playlist.where((m)=>m.creatorId==_current.creatorId&&m.contextId==_current.contextId).toList();
    return AnimatedBuilder(animation:Listenable.merge([_progress,_clipProgress]),builder:(_,__)=>Row(children:[
      for(final m in group)Expanded(child:Padding(padding:const EdgeInsets.symmetric(horizontal:2),
        child:ClipRRect(borderRadius:BorderRadius.circular(3),
          child:LinearProgressIndicator(minHeight:3,
            value:m.id==_current.id?(_current.mediaKind=='image'?_progress.value:_clipProgress.value):
              widget.playlist.indexOf(m)<_index?1:0,
            color:AppColors.primaryEnd,backgroundColor:AppColors.primaryEnd.withValues(alpha:0.18))))),
    ]));
  }
  Future<void> _reportSheet({String? commentId,bool account=false,OrbitLiveMoment? commentMoment}) async {
    final reportMoment=commentMoment??_current;
    final wasPaused=_paused;_pause(true);
    try{await _reportSheetBody(reportMoment:reportMoment,commentId:commentId,account:account);}
    finally{if(mounted)_pause(wasPaused);}
  }
  Future<void> _reportSheetBody({required OrbitLiveMoment reportMoment,String? commentId,bool account=false}) async {
    const reasons=<String,String>{
      'spam':'Spam','harassment':'Harassment','threat':'Threats',
      'scam':'Scam','impersonation':'Impersonation',
      'nudity':'Nudity','violence':'Violence','privacy':'Privacy',
      'safety_concern':'Safety concern','other':'Other',
    };
    final code=await showModalBottomSheet<String>(
      context:context,useSafeArea:true,isScrollControlled:true,
      backgroundColor:AppColors.background,
      shape:const RoundedRectangleBorder(
        borderRadius:BorderRadius.vertical(top:Radius.circular(28))),
      builder:(sheet)=>SafeArea(child:Padding(
        padding:const EdgeInsets.fromLTRB(20,16,20,20),
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(account?'Report account':
            commentId!=null?'Report comment':'Report Moment',
            style:AppTypography.smallHeading),
          const SizedBox(height:10),
          ...reasons.entries.map((entry)=>ListTile(
            title:Text(entry.value,style:AppTypography.body),
            onTap:()=>Navigator.of(sheet).pop(entry.key),
          )),
        ]),
      )),
    );
    if(code==null)return;
    bool includePreview=false;
    try {
      final allowed=await widget.repository.volunteerEvidenceAllowed();
      if(allowed && mounted){
        final result=await showModalBottomSheet<bool>(
          context:context,useSafeArea:true,
          backgroundColor:AppColors.background,
          shape:const RoundedRectangleBorder(
            borderRadius:BorderRadius.vertical(top:Radius.circular(28))),
          builder:(sheet)=>StatefulBuilder(builder:(sheet,update)=>
            Padding(padding:const EdgeInsets.all(20),
              child:Column(mainAxisSize:MainAxisSize.min,
                crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                Text('Report evidence',style:AppTypography.smallHeading),
                const SizedBox(height:12),
                Text('Your report can be sent without a preview. Sharing a preview is optional and lets an approved moderator see only this volunteered image.',
                  style:AppTypography.bodyMuted),
                const SizedBox(height:12),
                CheckboxListTile(
                  value:includePreview,
                  title:Text('I consent to share this preview with moderators',
                    style:AppTypography.body),
                  onChanged:(value)=>update(()=>includePreview=value==true)),
                const SizedBox(height:12),
                AppPrimaryButton(label:'Send report',
                  onPressed:()=>Navigator.of(sheet).pop(includePreview)),
              ])),
          ),
        );
        if(result==null)return;
        includePreview=result;
      }
    }catch(_){includePreview=false;}
    Uint8List? evidence;
    if(includePreview){
      try{
        final source=img.decodeImage(await widget.repository.photo(_current));
        if(source==null)throw const FormatException('No safe preview.');
        var clean=img.copyResize(source,
          width:source.width>320?320:source.width);
        final reencoded=img.Image(width:clean.width,height:clean.height,
          numChannels:3);
        img.compositeImage(reencoded,clean);
        var jpeg=img.encodeJpg(reencoded,quality:55);
        if(jpeg.length>40960){
          clean=img.copyResize(reencoded,width:160);
          jpeg=img.encodeJpg(clean,quality:50);
        }
        if(jpeg.length>40960)throw const FormatException('Preview too large.');
        evidence=Uint8List.fromList(jpeg);
      }catch(_){
        includePreview=false;
        if(mounted)_notice('Preview unavailable. Report will be sent without it.');
      }
    }
    try{
      await widget.repository.report(reportMoment,code,
        commentId:commentId,account:account,
        volunteeredPreview:includePreview?evidence:null);
      if(mounted)_notice('Your report has been submitted.');
    }catch(_){if(mounted)_notice('Unable to submit this report.');}
  }
  Future<void> _ownerEditCaption() async {
    if(!_isOwner || !mounted)return;
    final item=_current;
    final controller=TextEditingController(text:_caption??'');
    final wasPaused=_paused;
    _pause(true);
    try {
      await showModalBottomSheet<void>(
        context:context,useSafeArea:true,isScrollControlled:true,
        backgroundColor:AppColors.background,
        shape:const RoundedRectangleBorder(
          borderRadius:BorderRadius.vertical(top:Radius.circular(28))),
        builder:(sheetContext)=>Padding(
          padding:EdgeInsets.fromLTRB(20,20,20,
            MediaQuery.viewInsetsOf(sheetContext).bottom+24),
          child:Column(mainAxisSize:MainAxisSize.min,
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text('Edit Moment caption',style:AppTypography.smallHeading),
              const SizedBox(height:12),
              TextField(controller:controller,maxLength:200,maxLines:3,
                decoration:const InputDecoration(hintText:'Your caption')),
              const SizedBox(height:16),
              AppPrimaryButton(label:'Save changes',onPressed:() async {
                try {
                  final newRevision=await widget.repository.updateCaption(
                    item,controller.text,version:_ownerPublishVersion);
                  if(!mounted || _current.id!=item.id)return;
                  setState((){
                    _caption=controller.text.trim();
                    _ownerPublishVersion=newRevision;
                  });
                  if(sheetContext.mounted)Navigator.of(sheetContext).pop();
                }catch(_){
                  if(mounted)_notice('Could not save this caption. Refresh if it changed elsewhere.');
                }
              }),
            ]),
        ),
      );
    } finally {
      controller.dispose();
      if(mounted)_pause(wasPaused);
    }
  }

  Future<void> _ownerActions() async {
    if(!_isOwner || !mounted)return;
    final wasPaused=_paused;_pause(true);
    try{await _ownerActionsBody();}finally{if(mounted)_pause(wasPaused);}
  }
  Future<void> _ownerActionsBody() async {
    final action=await showModalBottomSheet<String>(
      context:context,useSafeArea:true,
      backgroundColor:AppColors.background,
      shape:const RoundedRectangleBorder(
        borderRadius:BorderRadius.vertical(top:Radius.circular(28))),
      builder:(sheet)=>SingleChildScrollView(child:Padding(
        padding:const EdgeInsets.all(20),
        child:Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('Manage Moment',style:AppTypography.smallHeading),
          const SizedBox(height:12),
          ListTile(leading:const Icon(Icons.edit_outlined),
            title:Text('Edit caption',style:AppTypography.body),
            onTap:()=>Navigator.of(sheet).pop('caption')),
          ListTile(leading:const Icon(Icons.people_outline_rounded),
            title:Text('Change audience',style:AppTypography.body),
            onTap:()=>Navigator.of(sheet).pop('audience')),
          ListTile(leading:const Icon(Icons.person_add_alt_1_outlined),
            title:Text('Edit tagged people',style:AppTypography.body),
            onTap:()=>Navigator.of(sheet).pop('tags')),
          ListTile(leading:const Icon(Icons.visibility_outlined),
            title:Text('View readers',style:AppTypography.body),
            onTap:()=>Navigator.of(sheet).pop('viewers')),
          ListTile(leading:const Icon(Icons.delete_outline_rounded),
            title:Text('Delete Moment',style:AppTypography.body),
            onTap:()=>Navigator.of(sheet).pop('delete')),
        ]))),
    );
    if(!mounted)return;
    switch(action){
      case 'caption':await _ownerEditCaption();break;
      case 'audience':await _ownerChangeAudience();break;
      case 'tags':await _ownerEditTags();break;
      case 'viewers':await _ownerViewers();break;
      case 'delete':await _ownerDelete();break;
    }
  }

  Future<void> _ownerEditTags() async {
    if(!_isOwner||!mounted)return;
    final item=_current;
    final wasPaused=_paused;
    _pause(true);
    try{
      final eligible=await widget.repository.eligibleTagPeople(item);
      if(!mounted||_current.id!=item.id)return;
      final selected=<String>{..._ownerTags};
      bool saving=false;
      await showModalBottomSheet<void>(
        context:context,isScrollControlled:true,useSafeArea:true,
        backgroundColor:AppColors.background,
        shape:const RoundedRectangleBorder(
          borderRadius:BorderRadius.vertical(top:Radius.circular(28))),
        builder:(sheet)=>StatefulBuilder(builder:(sheet,setSheet)=>Padding(
          padding:const EdgeInsets.all(20),
          child:Column(mainAxisSize:MainAxisSize.min,
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('Tagged people',style:AppTypography.smallHeading),
            const SizedBox(height:8),
            Text('Tags are visible only within authorized audiences.',
              style:AppTypography.bodyMuted),
            const SizedBox(height:12),
            if(eligible.isEmpty)Text('No eligible friends to tag.',
              style:AppTypography.bodyMuted),
            if(eligible.isNotEmpty)ConstrainedBox(
              constraints:const BoxConstraints(maxHeight:280),
              child:ListView(shrinkWrap:true,children:[
                for(final person in eligible)CheckboxListTile(
                  title:Text(person.name,style:AppTypography.body),
                  value:selected.contains(person.id),
                  onChanged:saving?null:(value)=>setSheet((){
                    if(value==true && selected.length<20)selected.add(person.id);
                    else if(value!=true)selected.remove(person.id);
                  })),
              ])),
            const SizedBox(height:16),
            AppPrimaryButton(label:saving?'Saving…':'Save tags',
              onPressed:() async {
                if(saving)return;
                setSheet(()=>saving=true);
                try{
                  final revision=await widget.repository.updateTags(
                    item,selected,version:_ownerPublishVersion);
                  if(!mounted||_current.id!=item.id)return;
                  setState((){
                    _ownerPublishVersion=revision;
                    _ownerTags=selected;
                  });
                  if(sheet.mounted)Navigator.of(sheet).pop();
                }catch(_){
                  if(mounted)_notice('Tags could not be saved. Check permissions.');
                }finally{
                  if(sheet.mounted)setSheet(()=>saving=false);
                }
              }),
          ]),
        )),
      );
    }catch(_){if(mounted)_notice('Tagged people are unavailable.');}
    finally{if(mounted)_pause(wasPaused);}
  }

  Future<void> _ownerChangeAudience() async {
    if(!_isOwner || !mounted)return;
    if(_ownerAudienceKind=='everyone'){_notice('Delete and republish to change public visibility.');return;}
    final item=_current;
    final wasPaused=_paused;
    _pause(true);
    try{
      final options=await widget.repository.audienceOptions();
      if(!mounted || _current.id!=item.id)return;
      String kind=_ownerAudienceKind;
      final selected=<String>{..._ownerTargets};
      bool saving=false;
      final types=<({String kind,String label})>[
        (kind:'only_me',label:'Only Me'),
        if(options.friendsEnabled && options.friends.isNotEmpty)
          (kind:'accepted_friends',label:'All Friends'),
        if(options.friendsEnabled && options.friends.isNotEmpty)
          (kind:'selected_friends',label:'Selected Friends'),
        if(options.circlesEnabled && options.circles.isNotEmpty)
          (kind:'selected_circles',label:'Selected Circles'),
      ];
      if(!types.any((entry)=>entry.kind==kind)){
        kind='only_me';selected.clear();
      }
      await showModalBottomSheet<void>(
        context:context,isScrollControlled:true,useSafeArea:true,
        backgroundColor:AppColors.background,
        shape:const RoundedRectangleBorder(
          borderRadius:BorderRadius.vertical(top:Radius.circular(28))),
        builder:(sheet)=>StatefulBuilder(builder:(sheet,setSheet){
          final targets=kind=='selected_circles'?options.circles:options.friends;
          final valid=kind=='only_me'||kind=='accepted_friends'||selected.isNotEmpty;
          return Padding(padding:const EdgeInsets.fromLTRB(20,20,20,24),
            child:ConstrainedBox(constraints:BoxConstraints(
              maxHeight:MediaQuery.sizeOf(sheet).height*0.75),
              child:Column(mainAxisSize:MainAxisSize.min,
                crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                Text('Change Moment audience',style:AppTypography.smallHeading),
                const SizedBox(height:12),
                Flexible(child:ListView(shrinkWrap:true,children:[
                  for(final choice in types)ListTile(
                    title:Text(choice.label,style:AppTypography.body),
                    leading:Icon(kind==choice.kind
                      ?Icons.radio_button_checked:Icons.radio_button_unchecked,
                      color:AppColors.primaryEnd),
                    onTap:saving?null:()=>setSheet((){
                      kind=choice.kind;selected.clear();
                    })),
                  if(kind=='selected_circles'||kind=='selected_friends')
                    Wrap(spacing:8,runSpacing:6,children:[
                      for(final target in targets)FilterChip(
                        label:Text(target.name,style:AppTypography.body),
                        selected:selected.contains(target.id),
                        onSelected:saving?null:(value)=>setSheet((){
                          if(value)selected.add(target.id);
                          else selected.remove(target.id);
                        })),
                    ]),
                ])),
                const SizedBox(height:16),
                AppPrimaryButton(label:saving?'Saving…':'Save audience',
                  onPressed:() async {
                    if(saving || !valid)return;
                    setSheet(()=>saving=true);
                    try {
                      final revision=await widget.repository.updateAudience(
                        item,kind,selected.toList(),
                        revision:_ownerAudienceRevision);
                      if(!mounted||_current.id!=item.id)return;
                      setState((){
                        _ownerAudienceRevision=revision;
                        _ownerAudienceKind=kind;
                        _ownerTargets=selected.toSet();
                      });
                      if(sheet.mounted)Navigator.of(sheet).pop();
                    }catch(_){
                      if(mounted)_notice('Audience could not be updated. Refresh and try again.');
                    }finally{
                      if(sheet.mounted)setSheet(()=>saving=false);
                    }
                  }),
              ])),
          );
        }),
      );
    }catch(_){if(mounted)_notice('Audience options are unavailable.');}
    finally{if(mounted)_pause(wasPaused);}
  }

  Future<void> _ownerDelete() async {
    if(!_isOwner || !mounted)return;
    final item=_current;
    await showDeleteMomentPopup(context,onDelete:() async {
      try {
        await widget.repository.delete(item);
        if(mounted)Navigator.of(context).maybePop();
      }catch(_){
        if(mounted)_notice('Moment deletion could not be confirmed.');
      }
    });
  }

  Future<void> _ownerViewers() async {
    if(!_isOwner || !mounted)return;
    final item=_current;
    try {
      // M3 read-receipt privacy and M7 context authorization are enforced
      // by the server. No public viewer count or cross-Circle roster.
      final receipts=await widget.repository.authorizedViewers(item);
      if(!mounted || _current.id!=item.id)return;
      final labels=<String>[];
      for(final receipt in receipts.take(30)){
        final id=receipt['viewer_id'] as String?;
        if(id==null)continue;
        try {labels.add(await widget.repository.name(id));}
        catch(_){labels.add('Orbit member');}
      }
      if(!mounted || _current.id!=item.id)return;
      await showModalBottomSheet<void>(
        context:context,useSafeArea:true,isScrollControlled:true,
        backgroundColor:AppColors.background,
        shape:const RoundedRectangleBorder(
          borderRadius:BorderRadius.vertical(top:Radius.circular(28))),
        builder:(sheetContext)=>Padding(
          padding:const EdgeInsets.fromLTRB(20,20,20,24),
          child:Column(mainAxisSize:MainAxisSize.min,
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Text('Moment viewers',style:AppTypography.smallHeading),
              const SizedBox(height:8),
              Text('Only people who enabled read receipts appear here.',
                style:AppTypography.bodyMuted),
              const SizedBox(height:12),
              if(labels.isEmpty)
                Padding(padding:const EdgeInsets.symmetric(vertical:24),
                  child:Text('No eligible viewer receipts.',
                    style:AppTypography.bodyMuted)),
              if(labels.isNotEmpty)
                ConstrainedBox(constraints:const BoxConstraints(maxHeight:320),
                  child:ListView.builder(shrinkWrap:true,
                    itemCount:labels.length,itemBuilder:(_,index)=>ListTile(
                      leading:const Icon(Icons.person_outline_rounded,
                        color:AppColors.primaryEnd),
                      title:Text(labels[index],style:AppTypography.body)))),
            ]),
        ),
      );
    }catch(_){if(mounted)_notice('Viewer receipts are unavailable.');}
  }

  @override
  Widget build(BuildContext context){
    final epoch=_loadEpoch,momentId=_current.id;
    return Scaffold(backgroundColor:AppColors.background,
      body:Stack(children:[
      SafeArea(child:Padding(
        padding:const EdgeInsets.symmetric(horizontal:20,vertical:8),
        child:Column(children:[
          if(widget.playlist.isNotEmpty&&!_allCaughtUp)...[
            _storyProgress(),const SizedBox(height:8),
          ],
          Row(children:[Expanded(child:AppScreenHeader(title:_name,prominent:true,
            onTitlePressed:_loading||_error!=null||_allCaughtUp?null:()async{
              final wasPaused=_paused;_pause(true);
              try{await openMomentAuthor(context,widget.repository,_current);}
              finally{if(mounted)_pause(wasPaused);}
            })),
            if(_mediaReady)AppCircularIconButton(semanticLabel:'Share moment',
              onPressed:()=>unawaited(_share()),icon:Icons.share_outlined,iconSize:20,size:40),
          ]),
          const SizedBox(height:8),
          Flexible(child:LayoutBuilder(builder:(context,limits)=>
            GestureDetector(
              behavior:HitTestBehavior.opaque,
              onTapUp:(event){
                if(_mediaReady)_navigationTap(event,limits);
              },
              // Video taps now control playback. Retain story navigation
              // through horizontal swipes and the existing photo taps.
              onHorizontalDragEnd:widget.playlist.isEmpty?null:(event){
                if(!_mediaReady)return;
                final speed=event.primaryVelocity??0;
                if(speed.abs()>200)_move(speed<0?1:-1);
              },
              onLongPressStart:(_)=>_pause(true),
              onLongPressEnd:(_){if(!_commentsOpen)_pause(false);},
              onVerticalDragEnd:(details){
                final speed=details.primaryVelocity??0;
                if(speed>350)Navigator.of(context).maybePop();
              },
              child:Align(alignment:Alignment.topCenter,heightFactor:1,child:_allCaughtUp
                ? Column(mainAxisSize:MainAxisSize.min,children:[
                    const Icon(Icons.check_circle_outline_rounded,
                      color:AppColors.primaryEnd,size:54),
                    const SizedBox(height:10),
                    Text('All caught up',style:AppTypography.smallHeading),
                    const SizedBox(height:12),
                    AppPrimaryButton(label:'Back to Moments',
                      onPressed:()=>Navigator.of(context).maybePop()),
                  ])
                : _loading
                ? const SizedBox.shrink()
                : _error!=null
                  ? Column(mainAxisSize:MainAxisSize.min,children:[
                    Text(_error!,textAlign:TextAlign.center,style:AppTypography.bodyMuted),
                    TextButton(onPressed:()=>unawaited(_load()),child:const AppGradientActionLabel('Try again')),
                  ])
                  : ClipRRect(borderRadius:BorderRadius.circular(16),
                    child:_current.mediaKind=='image'
                      ? AspectRatio(aspectRatio:_photoAspectRatio,
                          child:Image.memory(_photo!,fit:BoxFit.contain,
                            filterQuality:FilterQuality.high))
                      : OrbitPrivateMomentPlayer(
                          key:ValueKey<String>('m7_clip_${_current.id}'),
                          item:_current,repository:widget.repository,
                          paused:_paused,
                          previewBytes:_photo,
                          onStateChanged:(state)=>_clipStateChanged(state,epoch,momentId),
                          onProgress:(value){if(mounted)_clipProgress.value=value;},
                          onFinished:()=>_move(1)))),
            ))),
          if(_mediaReady && _caption!=null&&_caption!.isNotEmpty &&
              WidgetsBinding.instance.lifecycleState!=AppLifecycleState.paused &&
              WidgetsBinding.instance.lifecycleState!=AppLifecycleState.inactive &&
              WidgetsBinding.instance.lifecycleState!=AppLifecycleState.hidden)
            ConstrainedBox(
              constraints:BoxConstraints(maxHeight:MediaQuery.sizeOf(context).height*0.16),
              child:SingleChildScrollView(
                padding:const EdgeInsets.symmetric(vertical:8),
                child:Text(_caption!,style:AppTypography.body))),
          if(_mediaReady&&(_caption==null||_caption!.isEmpty))
            const SizedBox(height:8),
          if(_mediaReady&&_commentsOpen)
            Flexible(flex:1,child:SingleChildScrollView(child:_commentsPanel())),
          if(_mediaReady)
            Row(children:[
              AppCircularIconButton(
                semanticLabel:_liked?'Unlike moment':'Like moment',
                onPressed:_toggleLike,
                icon:_liked?Icons.favorite_rounded:Icons.favorite_border_rounded,
                iconSize:20,size:40),
              const SizedBox(width:12),
              AppCircularIconButton(
                semanticLabel:'Comments',onPressed:()=>unawaited(_commentSheet()),
                icon:Icons.chat_bubble_outline_rounded,
                iconSize:20,size:40),
              const Spacer(),
              if(_isOwner) ...[
                Tooltip(message:'Manage Moment',child:AppCircularIconButton(
                  semanticLabel:'Manage Moment',
                  onPressed:()=>unawaited(_ownerActions()),
                  icon:Icons.more_horiz_rounded,iconSize:20,size:40)),
              ] else ...[
                AppCircularIconButton(
                  semanticLabel:'Report Moment',
                  onPressed:()=>unawaited(_reportSheet()),
                  icon:Icons.flag_outlined,iconSize:20,size:40),
                const SizedBox(width:8),
                Tooltip(message:'Report account',child:AppCircularIconButton(
                  semanticLabel:'Report account',
                  onPressed:()=>unawaited(_reportSheet(account:true)),
                  icon:Icons.person_off_outlined,iconSize:20,size:40)),
              ],
            ]),
        ]),
      )),
      if(_showingStoryAd&&_activeStoryAd!=null)
        Positioned.fill(child:OrbitSponsoredStoryInterlude(
          key:ValueKey('orbit_story_ad_${_activeStoryAd!.id}'),
          ad:_activeStoryAd!,onNext:_finishStoryAd)),
      if(_mediaLoading)const Positioned.fill(
        child:IgnorePointer(child:Center(child:CircularProgressIndicator(
          key:ValueKey('moment_viewer_loading'),color:AppColors.primaryEnd)))),
      ]),
    );
  }
}
