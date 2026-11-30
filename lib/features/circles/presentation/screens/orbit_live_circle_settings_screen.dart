import 'package:flutter/material.dart';

import '../../../../core/navigation/app_fade_slide_page_route.dart';
import '../../../../core/popups/orbit_popup_modal.dart';
import '../../../auth/data/orbit_identity_client.dart';
import '../../../welcome/data/orbit_circle_onboarding_permissions.dart';
import '../widgets/orbit_circle_confirmation.dart';
import '../../data/orbit_circle_repository.dart';
import '../../domain/models/circle_settings.dart';
import 'circle_setting_screen.dart';
import 'orbit_live_circle_manage_screen.dart';
import 'orbit_live_circle_invites_screen.dart';

class OrbitLiveCircleSettingsScreen extends StatefulWidget {
  const OrbitLiveCircleSettingsScreen({required this.circle,super.key,this.repository,this.permissions});
  final OrbitCircle circle;
  final OrbitCircleRepository? repository;
  final OrbitCircleOnboardingPermissions? permissions;
  @override
  State<OrbitLiveCircleSettingsScreen> createState()=>_OrbitLiveCircleSettingsScreenState();
}

class _OrbitLiveCircleSettingsScreenState extends State<OrbitLiveCircleSettingsScreen> with WidgetsBindingObserver {
  late final OrbitCircleRepository _repo=widget.repository ?? OrbitCircleRepository();
  late OrbitCircle _circle=widget.circle;
  CircleSettings? _pending;
  bool _saving = false;
  bool _loadingPermissions=false,_changingPermission=false;
  List<bool?> _permissionStates=List<bool?>.filled(5,null);
  late final _permissions=widget.permissions??OrbitCircleOnboardingPermissions(widget.circle.id);
  bool get _permissionBusy=>_loadingPermissions||_changingPermission;

  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if(_circle.can('edit'))_loadPermissions();
  }

  @override
  void dispose(){
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed&&_circle.can('edit')&&!_permissionBusy&&!_saving&&
      ModalRoute.of(context)?.isCurrent==true){_loadPermissions();}
  }

  Future<void> _loadPermissions() async {
    if(_permissionBusy||!mounted)return;
    setState(()=>_loadingPermissions=true);
    try{
      final values=await _permissions.load();
      if(values.length!=5)throw const FormatException('Invalid Circle permissions.');
      if(mounted)setState(()=>_permissionStates=List<bool?>.of(values));
    }catch(_){
      if(mounted)setState(()=>_permissionStates=List<bool?>.filled(5,null));
    }finally{if(mounted)setState(()=>_loadingPermissions=false);}
  }

  Future<void> _changePermission(String id,bool enabled)async{
    if(_permissionBusy||_saving||!_circle.can('edit'))return;
    final index=const ['live_location','moment_sharing','ping','sos_alerts'].indexOf(id);
    if(index<0)return;
    if(_permissionStates[index]==null){
      await _loadPermissions();
      if(!mounted)return;
      if(_permissionStates[index]==null){
        _notice('This permission could not be verified. Check the service and try again.');
      }else{
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Permission refreshed. Tap again to change it.')));
      }
      return;
    }
    setState(()=>_changingPermission=true);
    try{
      final saved=await _permissions.set(context,index,enabled);
      if(!mounted)return;
      if(saved!=null){
        setState(()=>_permissionStates[index]=saved);
        if(saved!=enabled)_notice('Permission is not active. Check the service and Privacy Settings.');
      }
    }catch(error){
      if(mounted)_error(error);
    }finally{
      if(mounted){
        setState(()=>_changingPermission=false);
        await _loadPermissions();
      }
    }
  }

  int _color(String? input) {
    final value=input?.replaceFirst('#','') ?? '';
    final rgb=int.tryParse(value,radix:16);
    return rgb == null ? 0xFF4D6EF5 : (0xFF000000|rgb);
  }
  String _hex(int color) => '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6,'0').toUpperCase()}';

  CircleSettings get _settings=>CircleSettings(
    id:_circle.id,name:_circle.name,memberCount:_circle.memberCount,
    colorValue:_color(_circle.colorValue),
    liveLocationEnabled:_permissionStates[0]==true,momentSharingEnabled:_permissionStates[1]==true,
    pingEnabled:_permissionStates[2]==true,sosAlertsEnabled:_permissionStates[3]==true,
  );

  void _notice(String message) {
    if (!mounted) return;
    showOrbitPopupModal<void>(
      context: context,
      builder: (dialog) => OrbitPopupModal(
        title: 'Circle settings',
        description: message,
        primaryAction: OrbitPopupPrimaryButton(
          label: 'OK',
          onPressed: () => Navigator.of(dialog).pop(),
        ),
      ),
    );
  }

  void _error(Object e) {
    _notice(e is OrbitIdentityException ? e.message :
        e is FormatException ? e.message :
        'Could not save Circle changes. Reconnect and try again.');
  }

  CircleSettings get _displaySettings=>_settings.copyWith(name:_pending?.name,colorValue:_pending?.colorValue);

  void _onChanged(CircleSettings next) {
    if (!_circle.can('edit') || _saving) return;
    final changed = next.name.trim() != _circle.name.trim() ||
        _hex(next.colorValue) != _hex(_color(_circle.colorValue));
    setState(() => _pending = changed ? next : null);
  }

  Future<bool> _persist() async {
    if (_saving || _changingPermission) return false;
    final next = _pending;
    if (next == null) return true;
    final name = next.name.trim();
    if (name.isEmpty || name.length > 80) {
      _error(const FormatException('Circle name must be between 1 and 80 characters.'));
      return false;
    }
    setState(() => _saving = true);
    try {
      final updated = await _repo.update(
        _circle.id, name: name, color: _hex(next.colorValue));
      if (!mounted) return false;
      setState(() {
        _circle = updated;
        _pending = null;
      });
      _notice('Circle changes saved.');
      return true;
    } catch (error) {
      // Retain the draft so a failed request never silently discards edits.
      _error(error);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _back() async {
    if (_saving || _changingPermission) return;
    if (_pending != null) {
      final discard = await showOrbitCircleConfirmation(
        context: context,
        title: 'Discard unsaved changes?',
        description: 'Changes to this Circle have not been saved.',
        confirmLabel: 'Discard changes',
        cancelLabel: 'Keep editing',
        destructive: true,
      );
      if (!discard || !mounted) return;
      setState(() => _pending = null);
    }
    if (mounted) Navigator.of(context).maybePop();
  }

  bool _checkSaved() {
    if (_saving || _changingPermission) return false;
    if (_pending != null) {
      _error(const FormatException('Please save your Circle changes first.'));
      return false;
    }
    return true;
  }

  Future<void> _manage() async {
    if (!_checkSaved()) return;
    final outcome = await Navigator.of(context).push<String>(
      AppFadeSlidePageRoute<String>(
        builder: (_) => OrbitLiveCircleManageScreen(circle: _circle, repository: _repo)));
    if (!mounted) return;
    if (outcome == 'left' || outcome == 'archived') {
      Navigator.of(context).pop('unavailable');
      return;
    }
    try {
      final updated = await _repo.detail(_circle.id);
      if (mounted) {setState(() => _circle = updated);await _loadPermissions();}
    } catch (_) {
      if (mounted) Navigator.of(context).maybePop();
    }
  }

  Future<void> _invites() async {
    if (!_checkSaved()) return;
    await Navigator.of(context).push<void>(AppFadeSlidePageRoute<void>(
      builder: (_) => OrbitLiveCircleInvitesScreen(circle: _circle, repository: _repo)));
  }

  Future<void> _archive() async {
    if (!_checkSaved()) return;
    try {
      await _repo.archive(_circle.id);
      if (mounted) Navigator.of(context).pop('unavailable');
    } catch (error) { _error(error); }
  }

  @override
  Widget build(BuildContext context) {
    // Role-scoped: members cannot edit the settings form.
    if(!_circle.can('edit')){
      return OrbitLiveCircleManageScreen(circle:_circle,repository:_repo);
    }
    return PopScope(
      canPop: _pending == null && !_saving && !_changingPermission,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_saving && !_changingPermission) _back();
      },
      child: CircleSettingScreen(
      settings:_displaySettings,
      sharingControlsEnabled:!_permissionBusy&&!_saving,
      sharingControlsReadOnly:true,
      permissionStates:_permissionStates,
      onPermissionChanged:_changePermission,
      archiveInsteadOfDelete:true,
      showDestructiveAction:_circle.can('archive'),
      onBack:_back,
      onSettingsChanged:_onChanged,
      onDeleteConfirmed:(_)=>_archive(),
      onInviteManagementPressed:_circle.can('invite') ? _invites : null,
      onManagePressed:_manage,
      onSavePressed:() { _persist(); },
      saveEnabled:_pending != null&&!_changingPermission,
      saving:_saving||_changingPermission,
    ),
    );
  }
}
