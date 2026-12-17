# Android Concord VPN source candidate
The service is disabled by default. For a manual-selection Android debug build use
both `-PflclashPrototypeConcord=true` and `-PflclashMihomoIsolated=true`. The
first bundles the service and AAR; the second isolates the existing core.
Neither the default core nor a saved subscription is changed.
The JNI bridge is adapted from concord-net/FlClash dc3f620159197a3bfeb99f6d70185266d314de42.
It uses a distinct Android/JNI namespace from the installed Mihomo bindings, and the
same source pin used by that upstream release, concord-net/concord
1a5fa60285bc2a864a5cd539c55a81f13b31eba0. Keep that exact clean checkout at `concord/`.

With a configured Android SDK, the project NDK and the pinned Rust and Go
toolchain, build an arm64 AAR after Flutter generates the project wrapper and local properties:
`./gradlew :concord:assembleDebug -PflclashPrototypeConcord=true -Ptarget-platform=android-arm64`.

The unexported, non-always-on service is isolated in the app's `:concord` process.
Its private, same-UID Binder broker also checks the original per-session owner token;
the controller serializes preflight, incumbent teardown, and candidacy, waits for
process death before recovery, and checks the VPN permission again before handoff.
The Android core manager offers an explicit, one-session Concord action only
with an admitted paired build on Android 10+. Choose a trusted, self-contained
Concord YAML file (1 byte to 16 MiB). Confirm the full-device switch. The app
streams a private copy, submits through ServiceState and removes the staging
copy after preflight or handoff. No stored profile, ordinary start, recovery or
default can silently request Concord. The internal diagnostic entry remains separate.

The action refuses disabled VPN, access control, bypass, system proxy, split routes,
DNS hijacking, MITM and unsupported congestion settings. It does not turn off those
settings for the user. The current subscription is reserved for Mihomo recovery;
it is not a Concord renderer. Device verification and a lossless subscription
renderer remain prerequisites for making this the default. The pinned core can internally configure its empty
fallback for invalid host configuration, but it returns a failed apply RPC. Never start
listeners or establish/hand off the Android tunnel on that path. The core consumes an
adopted descriptor even when it returns zero. Do not retry using the same descriptor.

The gate admits only a fresh Concord v1 RPC peer and a valid, fully applied working
profile. It rejects non-informational or malformed warnings and refuses a missing,
malformed or fallback general-state reply. It returns only a safe warning count,
state sequence and mode, and redacts all core errors to a stage. These checks are
Kotlin/JVM-tested; they do not replace real AAR or device verification.

The one-use lifecycle also provides a service-worker adapter for the eventual
Android owner. It waits for Concord's engine before establishing and again before
detaching the FD. It publishes candidate readiness only after the pinned core
acknowledges `tun.start` and reports a healthy engine. Neither that result nor
the JVM tests prove that Android packets reached the configured outbound.
After reaching native adoption, the local host never closes the raw FD.
`tun.stop` clears native pending handles on failure before engine/host cleanup;
the owner must always retire the dedicated process after stop or failure. A
failed cleanup is a separate error, not permission to activate another route.
