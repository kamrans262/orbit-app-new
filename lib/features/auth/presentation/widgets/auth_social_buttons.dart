import 'package:flutter/material.dart';

import '../../../../core/widgets/app_social_button.dart';

class AuthSocialButtons extends StatelessWidget {
  const AuthSocialButtons({
    required this.onApplePressed,
    required this.onGooglePressed,
    this.appleKey,
    this.googleKey,
    this.googleBusy=false,
    super.key,
  });

  final VoidCallback onApplePressed;
  final VoidCallback onGooglePressed;
  final Key? appleKey;
  final Key? googleKey;
  final bool googleBusy;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stackVertically = constraints.maxWidth < 260;
        final google = AppSocialButton(
          key: googleKey,
          label: googleBusy?'Signing in...':'Google',
          icon: googleBusy?const SizedBox.square(dimension:18,
            child:CircularProgressIndicator(strokeWidth:2)):
            const GoogleGMark(size: 20),
          onPressed: onGooglePressed,
        );

        if (Theme.of(context).platform != TargetPlatform.iOS) {
          return google;
        }

        final apple = AppSocialButton(
          key: appleKey,
          label: 'Apple',
          icon: const Icon(Icons.apple, size: 22, color: Colors.black),
          onPressed: onApplePressed,
        );

        if (stackVertically) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[apple, const SizedBox(height: 10), google],
          );
        }

        return Row(
          children: <Widget>[
            Expanded(child: apple),
            const SizedBox(width: 12),
            Expanded(child: google),
          ],
        );
      },
    );
  }
}
