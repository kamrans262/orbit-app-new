import '../features/auth/data/orbit_identity_client.dart';

/// Transport errors and rate limits are not permission revocations.
bool orbitTemporaryReadFailure(Object error)=>error is OrbitIdentityException &&
  (error.statusCode==null||error.statusCode==408||error.statusCode==429||
   (error.statusCode!=null&&error.statusCode!>=500&&error.statusCode!=503));
