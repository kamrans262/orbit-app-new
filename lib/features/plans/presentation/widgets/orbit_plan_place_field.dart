import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../../data/orbit_place_autocomplete.dart';

/// Same approved Orbit field and rounded selection surface. Suggestions are
/// transient; only explicit selection changes the existing meeting-place label.
class OrbitPlanPlaceField extends StatefulWidget {
  const OrbitPlanPlaceField({super.key,required this.controller,
    this.enabled=true,this.search,this.label='Location',
    this.hintText='Search or enter a place',this.maxLength=160,this.onChanged});
  final TextEditingController controller;
  final bool enabled;
  final String label,hintText;
  final int maxLength;
  final ValueChanged<String>? onChanged;
  final Future<List<String>> Function(String)? search;
  @override
  State<OrbitPlanPlaceField> createState()=>_OrbitPlanPlaceFieldState();
}

class _OrbitPlanPlaceFieldState extends State<OrbitPlanPlaceField>
    with WidgetsBindingObserver {
  Timer? _debounce;
  int _serial=0;
  bool _focused=false,_loading=false,_failed=false,_searched=false,_selecting=false;
  String _last='';
  String _provider='google';
  List<String> _suggestions=const [];

  @override
  void initState(){
    super.initState();
    _last=widget.controller.text;
    WidgetsBinding.instance.addObserver(this);
  }
  @override
  void didUpdateWidget(covariant OrbitPlanPlaceField oldWidget){
    super.didUpdateWidget(oldWidget);
    if(!widget.enabled||widget.controller!=oldWidget.controller){
      _clear();
      _last=widget.controller.text;
    }
  }
  void _clear(){
    _debounce?.cancel();++_serial;
    _loading=false;_failed=false;_searched=false;_suggestions=const [];
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state!=AppLifecycleState.resumed&&mounted)setState(_clear);
  }
  @override
  void dispose(){
    _debounce?.cancel();++_serial;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  void _changed(String value){
    if(value==_last)return;
    _last=value;
    widget.onChanged?.call(value);
    if(_selecting||!_focused||!widget.enabled)return;
    final query=value.trim();
    setState(_clear);
    if(query.length<3)return;
    final serial=_serial;
    _debounce=Timer(const Duration(milliseconds:350),() async{
      if(!mounted||serial!=_serial||!_focused||!widget.enabled)return;
      setState(()=>_loading=true);
      try{
        final custom=widget.search;
        final result=custom==null
          ?await const OrbitPlaceAutocomplete().searchWithProvider(query)
          :(labels:await custom(query),provider:'google');
        if(!mounted||serial!=_serial||!_focused||!widget.enabled)return;
        setState((){_suggestions=result.labels.where((label)=>label.length<=widget.maxLength).toList(growable:false);_provider=result.provider;_loading=false;_searched=true;});
      }catch(error){
        // Debug-only diagnostic: never log the query, response, credential,
        // exception message, or platform details.
        if(kDebugMode){
          final code=error is PlatformException?error.code:'';
          const prefix='places_http_';
          final status=code.startsWith(prefix)
              ?int.tryParse(code.substring(prefix.length)):null;
          final String safeCode;
          if(status!=null&&status>=0&&status<=599){
            safeCode='places_http_$status';
          }else if(code=='places_unavailable'||code=='invalid'){
            safeCode=code;
          }else if(error is TimeoutException){
            safeCode='timeout';
          }else if(error is MissingPluginException){
            safeCode='missing_plugin';
          }else if(error is FormatException){
            safeCode='invalid_response';
          }else{
            safeCode='unknown';
          }
          debugPrint('Orbit Places autocomplete failed: $safeCode');
        }
        if(mounted&&serial==_serial&&_focused&&widget.enabled){
          setState((){_loading=false;_failed=true;});
        }
      }
    });
  }
  void _select(String label){
    if(!widget.enabled)return;
    _selecting=true;
    setState(_clear);
    widget.controller.value=TextEditingValue(text:label,
      selection:TextSelection.collapsed(offset:label.length));
    _last=label;_selecting=false;
    FocusManager.instance.primaryFocus?.unfocus();
  }
  @override
  Widget build(BuildContext context)=>Focus(
    onFocusChange:(focused){
      if(!mounted)return;
      _focused=focused;
      if(!focused)setState(_clear);
    },
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      AppTextField(label:widget.label,controller:widget.controller,
        enabled:widget.enabled,showOutline:true,hintText:widget.hintText,
        inputFormatters:[LengthLimitingTextInputFormatter(widget.maxLength)],onChanged:_changed),
      if(_focused&&widget.enabled&&(_loading||_failed||_searched))...[
        const SizedBox(height:8),
        Material(color:AppColors.white,
          shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(AppTextField.radius),
            side:BorderSide(color:AppColors.primaryEnd.withValues(alpha:0.16))),
          clipBehavior:Clip.antiAlias,
          child:Column(mainAxisSize:MainAxisSize.min,children:[
            if(_loading)const Padding(padding:EdgeInsets.all(14),
              child:SizedBox.square(dimension:20,child:CircularProgressIndicator(
                strokeWidth:2,color:AppColors.primaryEnd))),
            if(_failed||(_searched&&_suggestions.isEmpty))
              Padding(padding:const EdgeInsets.all(14),child:Text(
                _failed?'Search unavailable. Enter a place manually.'
                  :'No matches. Enter a place manually.',
                style:AppTypography.bodyMuted)),
            for(final label in _suggestions)
              ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:16),
                leading:const Icon(Icons.location_on_outlined,color:AppColors.primaryEnd),
                title:Text(label,style:AppTypography.body),
                onTap:()=>_select(label)),
            if(_suggestions.isNotEmpty)
              Padding(padding:const EdgeInsets.fromLTRB(16,4,16,10),
                child:Align(alignment:Alignment.centerRight,child:Text(_provider=='apple'?'Apple Maps':'Google Maps',
                  style:const TextStyle(fontFamily:AppTypography.fontFamily,fontSize:12,
                    color:Color(0xFF5E5E5),fontWeight:FontWeight.w400)))),
          ])),
      ],
    ]),
  );
}
