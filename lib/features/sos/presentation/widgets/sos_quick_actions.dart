import 'package:flutter/material.dart';

import '../../../../app/theme/app_typography.dart';
import '../../domain/models/sos_models.dart';

class SosQuickActions extends StatelessWidget {
  const SosQuickActions({
    required this.onAction,
    this.shareLocationSelected = false,
    this.recordingConsentSelected = false,
    super.key,
  });

  final ValueChanged<SosQuickActionType> onAction;
  final bool shareLocationSelected, recordingConsentSelected;

  static const List<_SosQuickActionData> _actions = <_SosQuickActionData>[
    _SosQuickActionData(
      type: SosQuickActionType.emergencyContacts,
      label: 'Emergency\nContacts',
      icon: Icons.phone_in_talk_outlined,
    ),
    _SosQuickActionData(
      type: SosQuickActionType.shareLocation,
      label: 'Share\nLocation',
      icon: Icons.location_on_outlined,
    ),
    _SosQuickActionData(
      type: SosQuickActionType.recordAudio,
      label: 'Record\nAudio',
      icon: Icons.mic_none_rounded,
    ),
    _SosQuickActionData(
      type: SosQuickActionType.callEmergency,
      label: 'Call\nEmergency',
      icon: Icons.phone_in_talk_rounded,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _actions
          .map(
            (_SosQuickActionData action) => Expanded(
              child: _SosQuickActionItem(
                key: ValueKey(action.type),
                data: action,
                selected: switch (action.type) {
                  SosQuickActionType.shareLocation => shareLocationSelected,
                  SosQuickActionType.recordAudio => recordingConsentSelected,
                  _ => null,
                },
                onTap: () => onAction(action.type),
              ),
            ),
          )
          .toList(growable: false),
    );
  }
}

class _SosQuickActionItem extends StatefulWidget {
  const _SosQuickActionItem({
    required this.data,
    required this.onTap,
    required this.selected,
    super.key,
  });

  final _SosQuickActionData data;
  final VoidCallback onTap;
  // null indicates a navigation/action button rather than a consent toggle.
  final bool? selected;

  @override
  State<_SosQuickActionItem> createState() => _SosQuickActionItemState();
}

class _SosQuickActionItemState extends State<_SosQuickActionItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected == true;
    final highlighted = selected || _pressed;
    final data = widget.data;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: data.label.replaceAll('\n', ' '),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          splashColor: const Color(0x26E84040),
          highlightColor: Colors.transparent,
          onHighlightChanged: (value) {
            if (mounted) setState(() => _pressed = value);
          },
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AnimatedContainer(
                  key: ValueKey('sos-action-icon-'+data.type.name),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: highlighted
                        ? const Color(0xFF491B28)
                        : const Color(0x1F1A1A1A),
                    gradient: highlighted ? const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFC72C38), Color(0xFF831A27)],
                    ) : null,
                    border: Border.all(
                      width: 1,
                      color: highlighted
                          ? const Color(0xFFF16A70)
                          : const Color(0xFF2A2A2A),
                    ),
                    boxShadow: highlighted ? const [
                      BoxShadow(color: Color(0x38E84040), blurRadius: 14,
                        offset: Offset(0, 3)),
                    ] : const [],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(data.icon, size: 27,
                        color: highlighted ? Colors.white : const Color(0xE6FFFFFF)),
                      if (selected)
                        Positioned(
                          top: 1,
                          right: 1,
                          child: Container(
                            key: ValueKey('sos-action-selected-'+data.type.name),
                            width: 17,
                            height: 17,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFFFFE6E7),
                              border: Border.all(color: const Color(0xFFB72A35)),
                            ),
                            child: const Icon(Icons.check_rounded,
                              size: 12, color: Color(0xFF9C202B)),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  data.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AppTypography.fontFamily,
                    fontSize: 11,
                    height: 1.3,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: highlighted ? const Color(0xFFFFA4A8) : const Color(0xA6FFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SosQuickActionData {
  const _SosQuickActionData({
    required this.type,
    required this.label,
    required this.icon,
  });

  final SosQuickActionType type;
  final String label;
  final IconData icon;
}
