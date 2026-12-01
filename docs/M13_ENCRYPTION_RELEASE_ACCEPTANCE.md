# Orbit M13 encryption release acceptance
## Current state
The application deliberately keeps OrbitMessagingVodozemacCipher.releaseCertified false; the Laravel ORBIT_MESSAGING_E2EE_CLIENT_VERIFIED flag defaults false. Do not turn them on just to hide a readiness message. The current Vodozemac 0.11.1 wrapper and encrypted mailbox are release candidates, not independently certified by an automated build.
## Native builds
Windows: from the app root run `powershell -ExecutionPolicy Bypass -File native/orbit_vodozemac/build_android.ps1`. Requires Rust, Android SDK and NDK. macOS Android: run the existing build_android.sh. macOS iOS: run build_ios.sh, then build the normal signed app or simulator. Keep local Apple signing and Maps keys unchanged. A plain flutter run does not itself compile Rust. Use CI evidence for actual packaged ABIs and iOS linked symbols.
## Evidence needed before changing release gates
- Independent review of Rust bridge, pinned dependency and licenses, Dart framing, recipient identity pinning, state storage and key rotation. Record reviewer, reviewed commit, locked dependency hashes and findings.
- Run focused Laravel and Flutter M13 workflows and full regressions. A native Linux ABI test does not prove on-device iOS/Android interoperability.
- In an isolated disposable test environment, with a reviewed instrumented candidate, verify two trusted physical devices using the same candidate protocol. Do not publish or enable the live environment for testing.
- Verify DM and Circle consent, both directions text, image, video, voice, replies/reactions, retry/restart, read and delivery receipts, typing, group membership and device removal/rekey, revoked access, blocked users, account switch, identity change review, lost registration response, ciphertext-only server logs/storage, and Admin send restriction behavior.
- Verify signed Android/iOS candidate artifacts, device trust and native loading. Record actual two-device test results. Check Laravel sodium support and exact approved protocol list.
- Only after review acceptance, approve the specific app source release and server configuration through the existing two gates. No plaintext fallback, automatic peer identity acceptance or secret logging. Keep rollback capability by disabling the server verification flag.
