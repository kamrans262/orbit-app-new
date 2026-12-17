import 'orbit_main_tabs.dart';
import 'package:flutter/material.dart';

import '../features/notifications/presentation/orbit_live_notifications_screen.dart';
import '../features/plans/presentation/screens/orbit_live_plans_screen.dart';
import '../features/sos/presentation/screens/orbit_live_sos_screen.dart';
import '../features/sos/presentation/screens/orbit_live_sos_inbox_screen.dart';
import '../features/sos/presentation/screens/orbit_live_sos_incident_screen.dart';
import '../features/plans/presentation/screens/orbit_live_plan_detail_screen.dart';
import '../features/plans/presentation/screens/orbit_live_plan_editor_screen.dart';
import '../features/plans/presentation/screens/orbit_live_plan_reminder_screen.dart';
import '../features/circles/data/orbit_circle_repository.dart';
import '../features/circles/presentation/screens/orbit_circle_join_screen.dart';
import '../features/circles/presentation/screens/orbit_live_circle_detail_screen.dart';
import '../features/circles/presentation/screens/orbit_onboarding_invite_screen.dart';
import '../features/friends/presentation/screens/orbit_discover_friends_screen.dart';

import '../core/widgets/app_keyboard_dismiss.dart';
import '../core/widgets/orbit_gradient_scaffold_messenger.dart';
import '../features/ping/presentation/navigation/orbit_ping_foreground_observer.dart';
import '../core/navigation/orbit_invite_link_runtime.dart';

import '../features/auth/presentation/screens/login_screen.dart';
import '../features/auth/presentation/screens/orbit_otp_verification_controller.dart';
import '../features/auth/presentation/screens/orbit_profile_basics_screen.dart';
import '../features/auth/data/orbit_identity_client.dart';
import '../features/auth/data/orbit_google_auth.dart';
import '../features/auth/presentation/widgets/orbit_session_welcome_gate.dart';
import '../features/auth/presentation/screens/device_registration_screen.dart';
import '../features/auth/presentation/screens/orbit_password_reset_flow.dart';
import '../features/auth/presentation/screens/orbit_account_deletion_status_screen.dart';
import '../features/auth/presentation/screens/orbit_offline_profile_screen.dart';
import '../features/auth/domain/orbit_auth_validation.dart';
import '../features/auth/presentation/screens/verify_otp_screen.dart';
import '../features/auth/presentation/screens/sign_up_screen.dart';
import '../features/welcome/presentation/screens/circle_permission_screen.dart';
import '../features/welcome/data/orbit_circle_onboarding_permissions.dart';
import '../features/welcome/presentation/screens/create_circle_screen.dart';
import '../features/welcome/presentation/screens/invite_people_screen.dart';
import '../features/welcome/presentation/screens/notifications_screen.dart';
import '../features/welcome/presentation/screens/share_location_screen.dart';
import '../features/location/data/orbit_location_permission_service.dart';
import '../features/welcome/presentation/screens/share_moments_screen.dart';
import '../features/welcome/presentation/screens/welcome2_screen.dart';
import '../features/welcome/presentation/screens/welcome_screen.dart';
import '../features/welcome/presentation/screens/your_circle_screen.dart';
import 'routing/app_routes.dart';
import 'theme/app_theme.dart';
import '../features/app_update/presentation/orbit_update_runtime.dart';
import '../features/connectivity/presentation/orbit_connectivity_runtime.dart';

class OrbitApp extends StatefulWidget {
  const OrbitApp({this.initialRoute = AppRoutes.welcome, this.startupAuthenticated = false, super.key});
  final String initialRoute;
  final bool startupAuthenticated;

  @override
  State<OrbitApp> createState() => _OrbitAppState();
}

class _OrbitAppState extends State<OrbitApp> {
  final OrbitPingForegroundObserver _foregroundPings=OrbitPingForegroundObserver();
  @override
  void initState() {
    super.initState();
    OrbitInviteLinkRuntime.instance.initialize();
    _foregroundPings.start();
  }
  @override
  void dispose(){
    _foregroundPings.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: OrbitInviteLinkRuntime.instance.navigatorKey,
      navigatorObservers: <NavigatorObserver>[
        OrbitInviteLinkRuntime.instance,
        OrbitUpdateNavigatorObserver.instance,
        OrbitConnectivityNavigatorObserver.instance,
        _foregroundPings,
      ],
      title: 'Orbit',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      builder: (context, child) => OrbitGradientScaffoldMessenger(
        child: AppKeyboardDismiss(child: child ?? const SizedBox.shrink()),
      ),
      initialRoute: widget.initialRoute,
      onGenerateInitialRoutes: (name) => <Route<dynamic>>[
        _route(RouteSettings(
          name: name,
          arguments: name == AppRoutes.home && widget.startupAuthenticated
              ? const _VerifiedStartupHome() : null,
        )),
      ],
      onGenerateRoute: _route,
    );
  }

  Future<void> _googleSignIn(BuildContext context) async {
    final identity=OrbitIdentityClient.instance;
    final serverExchange=OrbitGoogleAuth.useAndroidServerExchange;
    try{
      final completed=await OrbitGoogleAuth.authorize((token)async{
        if(!context.mounted||ModalRoute.of(context)?.isCurrent!=true){
          throw OrbitIdentityException('Google sign-in was cancelled.');
        }
        await identity.exchangeGoogleToken(token,androidServerExchange:serverExchange);
      },androidServerExchange:serverExchange);
      if(!completed||!context.mounted)return;
      final state=await identity.verifyFreshGoogleSession();
      if(!context.mounted)return;
      if(state==OrbitRestoreState.signedOut){
        throw OrbitIdentityException('Unable to confirm this session. Please try again.');
      }
      final route=switch(state){
        OrbitRestoreState.authenticated=>identity.pendingSignupName!=null?AppRoutes.profileBasics:AppRoutes.home,
        OrbitRestoreState.deviceRegistration=>AppRoutes.deviceRegistration,
        OrbitRestoreState.deletionPending=>AppRoutes.deletionStatus,
        OrbitRestoreState.offlineProfile=>AppRoutes.offlineProfile,
        OrbitRestoreState.signedOut=>AppRoutes.login,
      };
      // The just-completed /me request passed the same protected Home gate.
      // Reuse the private verified-entry marker rather than rotate again.
      Navigator.of(context).pushNamedAndRemoveUntil(route,(_)=>false,
        arguments:route==AppRoutes.home?const _VerifiedStartupHome():null);
    } on OrbitIdentityException catch(e){
      if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.message)));
    } catch(_){
      if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Google sign-in is unavailable. Please try again.')));
    }
  }

  Route<dynamic> _route(RouteSettings settings) {
    switch (settings.name) {
          case AppRoutes.welcome:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => OrbitSessionWelcomeGate(
                welcome: WelcomeScreen(
                  onGetStarted: () => Navigator.of(context).pushNamed(AppRoutes.welcome2),
                  onLogIn: () => Navigator.of(context).pushNamed(AppRoutes.login),
                ),
              ),
            );
          case AppRoutes.verifyOtp:
            final otpArgument = settings.arguments;
            if (otpArgument is OrbitOtpEntryArguments &&
                otpArgument.recipient != null) {
              return MaterialPageRoute<void>(
                settings: settings,
                builder: (context) => OrbitOtpVerificationController(
                  recipient: otpArgument.recipient!,
                  password: otpArgument.password,
                  codeAlreadySent: otpArgument.codeAlreadySent,
                onVerified: () async {
                  final state = await OrbitIdentityClient.instance.restoreSession();
                  if (!context.mounted) return;
                  if (state == OrbitRestoreState.signedOut) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Unable to confirm this session. Please try logging in again.'),
                    ));
                    return;
                  }
                  final signupPending =
                      OrbitIdentityClient.instance.pendingSignupName != null;
                  Navigator.of(context).pushNamedAndRemoveUntil(
                    state == OrbitRestoreState.authenticated
                        ? (signupPending ? AppRoutes.profileBasics : AppRoutes.home)
                        : state == OrbitRestoreState.deletionPending
                            ? AppRoutes.deletionStatus : AppRoutes.deviceRegistration,
                    (_) => false,
                  );
                },
              ),
              );
            }
            final otpRecipient =
                otpArgument is String && otpArgument.trim().isNotEmpty
                    ? otpArgument
                    : '+123 45886 576';
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => VerifyOtpScreen(
                recipient: otpRecipient,
                onVerifyCode: (_) {},
              ),
            );
          case AppRoutes.offlineProfile:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => const OrbitOfflineProfileScreen(),
            );
          case AppRoutes.deletionStatus:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => const OrbitAccountDeletionStatusScreen(),
            );
          case AppRoutes.login:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => LoginScreen(
                preflight: (emailOrPhone, password) async {
                  final error = OrbitAuthValidation.login(emailOrPhone, password);
                  if (error != null) return error;
                  try {
                    await OrbitIdentityClient.instance.requestPasswordCode(
                      emailOrPhone.trim(), password);
                    return null;
                  } on OrbitIdentityException catch (e) {
                    return e.message;
                  }
                },
                onLogIn: (emailOrPhone, password) {
                  OrbitIdentityClient.instance.abandonStandardSignup();
                  Navigator.of(context).pushNamed(
                    AppRoutes.verifyOtp,
                    arguments: OrbitOtpEntryArguments(
                      recipient: emailOrPhone.trim(),
                      password: password,
                      codeAlreadySent: true,
                    ),
                  );
                },
                onForgotPassword: () {
                  Navigator.of(context).pushNamed(AppRoutes.resetPassword);
                },
                onAppleLogin: () {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Apple sign-in will be enabled after provider verification is configured.'),
                  ));
                },
                onGoogleLogin: () => _googleSignIn(context),
                onSignUp: () {
                  Navigator.of(context).pushNamed(AppRoutes.signUp);
                },
              ),
            );
          case AppRoutes.deviceRegistration:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => DeviceRegistrationScreen(
                onBack: () => Navigator.of(context).maybePop(),
                onContinue: () async {
                  final identity=OrbitIdentityClient.instance;
                  final state=await identity.restoreSession();
                  if(!context.mounted)return;
                  final route=switch(state){
                    OrbitRestoreState.authenticated=>identity.pendingSignupName!=null?AppRoutes.profileBasics:AppRoutes.home,
                    OrbitRestoreState.deviceRegistration=>AppRoutes.deviceRegistration,
                    OrbitRestoreState.deletionPending=>AppRoutes.deletionStatus,
                    OrbitRestoreState.offlineProfile=>AppRoutes.offlineProfile,
                    OrbitRestoreState.signedOut=>AppRoutes.login,
                  };
                  Navigator.of(context).pushNamedAndRemoveUntil(route,(_)=>false);
                },
                onRegisterDevice: OrbitIdentityClient.instance.registerDevice,
                onCheckApproval: OrbitIdentityClient.instance.checkDeviceApproval,
                onRequestRecoveryCode: OrbitIdentityClient.instance.requestDeviceRecoveryCode,
                onCompleteRecovery: OrbitIdentityClient.instance.completeDeviceRecovery,
                onSignInAgain: () async {
                  await OrbitIdentityClient.instance.clearSession();
                  if (!context.mounted) return;
                  Navigator.of(context).pushNamedAndRemoveUntil(
                    AppRoutes.login, (_) => false,
                  );
                },
              ),
            );
          case AppRoutes.profileBasics:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => OrbitProfileBasicsScreen(
                initialName: OrbitIdentityClient.instance.pendingSignupName,
                onCompleted: () => Navigator.of(context)
                    .pushReplacementNamed(AppRoutes.notifications),
              ),
            );
          case AppRoutes.signUp:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => SignUpScreen(
                preflight: (fullName, emailOrPhone, password) async {
                  final destination = emailOrPhone.trim();
                  final error = OrbitAuthValidation.signup(
                      fullName, destination, password);
                  if (error != null) return error;
                  try {
                    await OrbitIdentityClient.instance.requestCode(
                      destination.contains('@') ? 'email' : 'sms',
                      destination,
                      purpose: 'signup',
                    );
                    return null;
                  } on OrbitIdentityException catch (e) {
                    return e.message;
                  }
                },
                onSignUp: (fullName, emailOrPhone, password) {
                  final destination = emailOrPhone.trim();
                  OrbitIdentityClient.instance.beginStandardSignup(fullName, password);
                  Navigator.of(context).pushNamed(
                    AppRoutes.verifyOtp,
                    arguments: OrbitOtpEntryArguments(
                      recipient: destination,
                      codeAlreadySent: true,
                    ),
                  );
                },
                onAppleSignUp: () {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Apple sign-up is awaiting provider configuration.'),
                  ));
                },
                onGoogleSignUp: () => _googleSignIn(context),
                onLogIn: () {
                  OrbitIdentityClient.instance.abandonStandardSignup();
                  Navigator.of(context).pop();
                },
              ),
            );
          case AppRoutes.resetPassword:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => OrbitPasswordResetFlow(
                onCompleted: () {
                  OrbitIdentityClient.instance.abandonStandardSignup();
                  Navigator.of(context).pushNamedAndRemoveUntil(
                    AppRoutes.login, (_) => false);
                },
              ),
            );
          case AppRoutes.welcome2:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => Welcome2Screen(
                onNext: () {
                  Navigator.of(context).pushNamed(AppRoutes.shareMoments);
                },
              ),
            );
          case AppRoutes.shareMoments:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => ShareMomentsScreen(
                onNext: () {
                  Navigator.of(context).pushNamed(AppRoutes.yourCircle);
                },
              ),
            );
          case AppRoutes.yourCircle:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => YourCircleScreen(
                onNext: () {
                  Navigator.of(context).pushReplacementNamed(AppRoutes.login);
                },
              ),
            );
          case AppRoutes.notifications:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => NotificationsScreen(
                onAllowNotification: () {
                  Navigator.of(context).pushNamed(AppRoutes.shareLocation);
                },
                onNotNow: () {
                  Navigator.of(context).pushNamed(AppRoutes.shareLocation);
                },
              ),
            );
          case AppRoutes.shareLocation:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => ShareLocationScreen(
                onAllowAlways: () async {
                  // Approved runtime has foreground-only GPS; do not request
                  // background permission or imply "Always" is enabled.
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content:Text('Background location is not available yet. You can allow location while using Orbit.')));
                },
                onAllowWhileUsing: () async {
                  try {
                    final allowed=await const OrbitLocationPermissionService()
                        .granted(request:true);
                    if(!context.mounted)return;
                    if(!allowed)ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content:Text('Location permission was not granted. Sharing remains off.')));
                  }catch(_){
                    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content:Text('Device location could not be enabled. Sharing remains off.')));
                  }
                  if(context.mounted)Navigator.of(context).pushNamed(AppRoutes.createCircle);
                },
                onNotNow: () {
                  Navigator.of(context).pushNamed(AppRoutes.createCircle);
                },
              ),
            );
          case AppRoutes.joinCircle:
            return MaterialPageRoute<void>(
              settings: settings,
              builder:(context)=>OrbitCircleJoinScreen(
                onJoined:()=>Navigator.of(context).pushNamedAndRemoveUntil(
                  AppRoutes.home, (_) => false,
                ),
              ),
            );
          case AppRoutes.createCircle:
            String? createdCircleId;
            final circleFeatures=OrbitCircleRepository().features();
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => FutureBuilder<Map<String,dynamic>>(
                future:circleFeatures,
                builder:(context,featureState)=>CreateCircleScreen(
                enableTemporary:featureState.data?['temporary_circles']==true,
                onJoinRequested: () => Navigator.of(context).pushNamed(AppRoutes.joinCircle),
                onCreateRequested: (name,color,icon,key,expiresAt) async {
                  final circle=await OrbitCircleRepository()
                      .create(name,color:color,icon:icon,idempotencyKey:key,
                        expiresAt:expiresAt);
                  createdCircleId=circle.id;
                },
                onNext: () {
                  if (createdCircleId == null) return;
                  Navigator.of(context).pushNamed(
                    AppRoutes.circlePermission,arguments:createdCircleId);
                },
                onSkip: () => Navigator.of(context)
                  .pushNamedAndRemoveUntil(AppRoutes.home, (_) => false),
                ),
              ),
            );
          case AppRoutes.circlePermission:
            final createdCircle = settings.arguments is String
              ? settings.arguments as String : null;
            final permissions=createdCircle==null?null:OrbitCircleOnboardingPermissions(createdCircle);
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => CirclePermissionScreen(
                circleAlreadyCreated: createdCircle != null,
                loadPermissions:permissions?.load,
                changePermission:permissions?.set,
                onBack: () => Navigator.of(context).pop(),
                onCreateCircle: () {
                  if (createdCircle == null) {
                    Navigator.of(context).pushNamedAndRemoveUntil(
                      AppRoutes.home, (_) => false);
                  } else {
                    // A committed Circle must open its real roster, never a
                    // simulated onboarding member list or a duplicate create.
                    // Home is the root so Back always exits onboarding safely.
                    final nav=Navigator.of(context);
                    nav.pushNamedAndRemoveUntil(AppRoutes.home, (_) => false);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (nav.mounted) {
                        nav.push<void>(MaterialPageRoute<void>(
                          builder:(_) => OrbitLiveCircleDetailScreen(
                            circleId:createdCircle),
                        ));
                      }
                    });
                  }
                },
                onSkip: () {
                  Navigator.of(context).pushNamedAndRemoveUntil(
                    AppRoutes.home, (_) => false);
                },
              ),
            );
          case AppRoutes.invitePeople:
            if (settings.arguments is String) {
              final circleId=settings.arguments as String;
              return MaterialPageRoute<void>(
                settings:settings,
                builder:(context)=>OrbitOnboardingInviteScreen(
                  circleId:circleId,
                  onCompleted:()=>Navigator.of(context).pushNamedAndRemoveUntil(
                    AppRoutes.home, (_) => false,
                  ),
                ),
              );
            }
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => InvitePeopleScreen(
                onInviteByContacts: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const OrbitDiscoverFriendsScreen())),
                onInviteByQrCode: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const OrbitDiscoverFriendsScreen())),
                onInviteByLink: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const OrbitDiscoverFriendsScreen())),
                onInviteByUsername: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const OrbitDiscoverFriendsScreen())),
                onAddPerson: (_) {},
                nearbyPeople: const [],
                onOpenLogin: () => Navigator.of(context).pushNamed(AppRoutes.login),
                onDone: () => Navigator.of(context).pushNamedAndRemoveUntil(
                  AppRoutes.home, (_) => false),
                onSkip: () => Navigator.of(context).pushNamedAndRemoveUntil(
                  AppRoutes.home, (_) => false),
              ),
            );
          case AppRoutes.notificationInbox:
            return MaterialPageRoute<void>(settings:settings,
              builder:(_)=>const OrbitLiveNotificationsScreen());
          case AppRoutes.sos:
            return MaterialPageRoute<void>(settings:settings,
              builder:(_)=>const OrbitLiveSosScreen());
          case AppRoutes.sosInbox:
            return MaterialPageRoute<void>(settings:settings,
              builder:(_)=>const OrbitLiveSosInboxScreen());
          case AppRoutes.sosIncident:
            if(settings.arguments is String) {
              return MaterialPageRoute<void>(settings:settings,
                builder:(_)=>OrbitLiveSosIncidentScreen(
                  incidentId:settings.arguments as String));
            }
            return MaterialPageRoute<void>(settings:settings,
              builder:(_)=>const OrbitLiveSosInboxScreen());
          case AppRoutes.plans:
            return MaterialPageRoute<void>(settings:settings,
              builder:(_)=>const OrbitLivePlansScreen());
          case AppRoutes.planDetail:
            if(settings.arguments is String){
              return MaterialPageRoute<void>(settings:settings,
                builder:(_)=>OrbitLivePlanDetailScreen(
                  planId:settings.arguments as String));
            }
            return MaterialPageRoute<void>(settings:settings,
              builder:(_)=>const OrbitLivePlansScreen());
          case AppRoutes.planCreate:
            return MaterialPageRoute<String>(settings:settings,
              builder:(_)=>OrbitLivePlanEditorScreen(
                planId:settings.arguments is String?settings.arguments as String:null));
          case AppRoutes.planReminders:
            return MaterialPageRoute<void>(settings:settings,
              builder:(_)=>const OrbitLivePlanReminderScreen());
          case AppRoutes.home:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => OrbitProtectedHome(
                startupVerified: settings.arguments is _VerifiedStartupHome,
                home: const OrbitMainTabs(),
              ),
            );
          default:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (context) => WelcomeScreen(
                onGetStarted: () {
                  Navigator.of(context).pushNamed(AppRoutes.welcome2);
                },
                onLogIn: () {
                  Navigator.of(context).pushNamed(AppRoutes.login);
                },
              ),
            );
        }
  }
}

/// Only the app's verified initial-route builder can attach this marker.
class _VerifiedStartupHome {
  const _VerifiedStartupHome();
}

/// Navigation-only parameters. Password is retained in memory only for
/// authenticated resends; it is never placed in URLs or persisted.
class OrbitOtpEntryArguments {
  const OrbitOtpEntryArguments({
    this.recipient,
    this.password,
    this.codeAlreadySent = false,
  });

  final String? recipient;
  final String? password;
  final bool codeAlreadySent;
}
