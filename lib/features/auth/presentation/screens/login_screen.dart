import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../app/theme/app_typography.dart';
import '../../../../core/widgets/app_primary_button.dart';
import '../../../../core/widgets/app_text_field.dart';
import '../widgets/auth_account_switch.dart';
import '../widgets/auth_card.dart';
import '../widgets/auth_divider.dart';
import '../widgets/auth_header.dart';
import '../widgets/auth_password_visibility_button.dart';
import '../widgets/auth_screen_layout.dart';
import '../widgets/auth_social_buttons.dart';

abstract final class LoginKeys {
  static const card = Key('login_card');
  static const heading = Key('login_heading');
  static const subtitle = Key('login_subtitle');
  static const emailField = Key('login_email_field');
  static const passwordField = Key('login_password_field');
  static const forgotPassword = Key('login_forgot_password');
  static const passwordVisibility = Key('login_password_visibility');
  static const loginButton = Key('login_button');
  static const appleButton = Key('login_apple_button');
  static const googleButton = Key('login_google_button');
  static const signUp = Key('login_sign_up');
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    required this.onLogIn,
    this.preflight,
    required this.onForgotPassword,
    required this.onAppleLogin,
    required this.onGoogleLogin,
    required this.onSignUp,
    super.key,
  });

  final void Function(String emailOrPhone, String password) onLogIn;
  // Optional API gate: keep validation and delivery on the Login screen.
  final Future<String?> Function(String emailOrPhone, String password)? preflight;
  final VoidCallback onForgotPassword;
  final VoidCallback onAppleLogin;
  final FutureOr<void> Function() onGoogleLogin;
  final VoidCallback onSignUp;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _submitting = false;
  bool _googleSubmitting=false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitGoogle() async {
    if(_submitting||_googleSubmitting)return;
    setState(()=>_googleSubmitting=true);
    try{await widget.onGoogleLogin();}
    finally{if(mounted)setState(()=>_googleSubmitting=false);}
  }

  Future<void> _submit() async {
    if (_submitting||_googleSubmitting) return;
    final destination = _emailController.text;
    final password = _passwordController.text;
    if (widget.preflight == null) {
      widget.onLogIn(destination, password);
      return;
    }
    setState(() => _submitting = true);
    String? error;
    try {
      error = await widget.preflight!(destination, password);
    } catch (_) {
      error = 'Unable to connect to Orbit. Please try again.';
    }
    if (!mounted) return;
    setState(() => _submitting = false);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error)),
      );
      return;
    }
    widget.onLogIn(destination, password);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(canPop:!_googleSubmitting,child:AbsorbPointer(
      absorbing:_googleSubmitting,child:AuthScreenLayout(
      child: AuthCard(
        cardKey: LoginKeys.card,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const AuthHeader(
              heading: 'Welcome back \u{1F44B}',
              subtitle: 'Log in to continue',
              headingKey: LoginKeys.heading,
              subtitleKey: LoginKeys.subtitle,
            ),
            const SizedBox(height: 16),
            AppTextField(
              label: 'Email or Phone',
              fieldKey: LoginKeys.emailField,
              controller: _emailController,
              hintText: 'Emma Johnson',
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            AppTextField(
              label: 'Password',
              fieldKey: LoginKeys.passwordField,
              controller: _passwordController,
              hintText: '••••••••',
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              labelTrailing: _ForgotPasswordAction(
                onPressed: widget.onForgotPassword,
              ),
              suffixIcon: AuthPasswordVisibilityButton(
                buttonKey: LoginKeys.passwordVisibility,
                obscurePassword: _obscurePassword,
                onPressed: () {
                  setState(() {
                    _obscurePassword = !_obscurePassword;
                  });
                },
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              key: LoginKeys.loginButton,
              child: AppPrimaryButton(label: 'Log in', onPressed: _submit, enabled: !_submitting),
            ),
            const SizedBox(height: 20),
            const AuthDivider(),
            const SizedBox(height: 16),
            AuthSocialButtons(
              appleKey: LoginKeys.appleButton,
              googleKey: LoginKeys.googleButton,
              googleBusy: _googleSubmitting,
              onApplePressed: widget.onAppleLogin,
              onGooglePressed: _submitGoogle,
            ),
            const SizedBox(height: 16),
            AuthAccountSwitch(
              prompt: "Don't have an account?",
              actionLabel: 'Sign Up',
              actionKey: LoginKeys.signUp,
              onActionPressed: widget.onSignUp,
            ),
          ],
        ),
      ),
    )));
  }
}

class _ForgotPasswordAction extends StatelessWidget {
  const _ForgotPasswordAction({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Forgot Password?',
      child: GestureDetector(
        key: LoginKeys.forgotPassword,
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 2),
          child: Text(
            'Forgot Password?',
            style: TextStyle(
              fontFamily: AppTypography.fontFamily,
              fontFamilyFallback: const <String>[
                'Noto Color Emoji',
                'Apple Color Emoji',
                'Segoe UI Emoji',
              ],
              fontSize: 13,
              height: 1.3,
              fontWeight: FontWeight.w500,
              color: Color(0xFF7C3AED),
            ),
          ),
        ),
      ),
    );
  }
}
