import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:path_provider/path_provider.dart';

/// Persisted snapshot of the signed-in Google account profile.
class GoogleUserProfile {
  /// Unique Google account identifier.
  final String id;

  /// User's display name.
  final String? displayName;

  /// User's email address.
  final String email;

  /// User's profile avatar URL.
  final String? photoUrl;

  /// Associated Firebase Auth UID for Firestore sync isolation.
  final String? firebaseUid;

  /// Creates a Google user profile snapshot.
  const GoogleUserProfile({
    required this.id,
    this.displayName,
    required this.email,
    this.photoUrl,
    this.firebaseUid,
  });

  /// Serializes this profile into a JSON-encodable map.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'displayName': displayName,
    'email': email,
    'photoUrl': photoUrl,
    'firebaseUid': firebaseUid,
  };

  /// Restores a profile from a persisted JSON map.
  factory GoogleUserProfile.fromJson(Map<String, dynamic> json) {
    return GoogleUserProfile(
      id: (json['id'] ?? '').toString(),
      displayName: json['displayName']?.toString(),
      email: (json['email'] ?? '').toString(),
      photoUrl: json['photoUrl']?.toString(),
      firebaseUid: json['firebaseUid']?.toString(),
    );
  }
}

/// Manages native Google Sign-In state using [GoogleSignIn].
class GoogleAuthService extends ChangeNotifier {
  /// Shared singleton instance used across the app.
  static final GoogleAuthService instance = GoogleAuthService._();

  GoogleAuthService._();

  static const String _serverClientId =
      '143651174318-3v308tam8kveeg2ep1nrq2i709otu2tk.apps.googleusercontent.com';
  static const MethodChannel _platformChannel = MethodChannel(
    'com.mkx.google_music/download_notification',
  );

  GoogleUserProfile? _currentUser;
  List<GoogleUserProfile> _knownAccounts = <GoogleUserProfile>[];
  StreamSubscription<GoogleSignInAuthenticationEvent>? _authSub;
  Future<void>? _initFuture;
  bool _googleSignInReady = false;
  bool _isBusy = false;
  String? _lastError;

  /// Currently signed-in Google profile, or null if signed out.
  GoogleUserProfile? get currentUser => _currentUser;

  /// All Google accounts previously signed into this app on this device.
  List<GoogleUserProfile> get knownAccounts =>
      List<GoogleUserProfile>.unmodifiable(_knownAccounts);

  /// Previously signed-in Google accounts excluding the active [currentUser].
  List<GoogleUserProfile> get otherAccounts => _knownAccounts
      .where(
        (GoogleUserProfile a) =>
            a.id != _currentUser?.id && a.email != _currentUser?.email,
      )
      .toList(growable: false);

  /// Whether a Google account is currently signed in.
  bool get isSignedIn => _currentUser != null;

  FirebaseAuth? get _firebaseAuth =>
      Firebase.apps.isNotEmpty ? FirebaseAuth.instance : null;

  /// Active Firebase Auth user ID for Firestore security rules, or null if not signed into Firebase.
  String? get firebaseUid => _firebaseAuth?.currentUser?.uid;

  /// Filesystem-safe storage folder key for the currently active account (or `'guest'`).
  String get activeStorageKey => storageKeyForProfile(_currentUser);

  /// Computes a filesystem-safe folder key for [profile], or `'guest'` if null.
  static String storageKeyForProfile(GoogleUserProfile? profile) {
    if (profile == null) return 'guest';
    final String raw =
        (profile.firebaseUid != null && profile.firebaseUid!.isNotEmpty)
        ? profile.firebaseUid!
        : profile.id;
    final String sanitized = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    return sanitized.isEmpty ? 'guest' : sanitized;
  }

  /// Whether a sign-in or sign-out operation is currently in progress.
  bool get isBusy => _isBusy;

  /// Last non-cancellation authentication error message, if any.
  String? get lastError => _lastError;

  Future<bool> _isPlatformGoogleSignInConfigured() async {
    if (kIsWeb) return true;
    if (Platform.isIOS) {
      try {
        final bool? configured = await _platformChannel.invokeMethod<bool>(
          'isGoogleSignInConfigured',
        );
        return configured ?? false;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isMacOS) {
      return Firebase.apps.isNotEmpty;
    }
    return true;
  }

  /// Initializes [GoogleSignIn] and restores only explicit non-backed-up local session.
  Future<void> init() {
    return _initFuture ??= _performInit();
  }

  Future<void> _performInit() async {
    try {
      if (kIsWeb) {
        FirebaseAuth.instance.authStateChanges().listen((User? webUser) {
          if (webUser != null) {
            _currentUser = GoogleUserProfile(
              id: webUser.uid,
              displayName: webUser.displayName,
              email: webUser.email ?? '',
              photoUrl: webUser.photoURL,
              firebaseUid: webUser.uid,
            );
          } else {
            _currentUser = null;
          }
          notifyListeners();
        });
        final User? webUser = FirebaseAuth.instance.currentUser;
        if (webUser != null) {
          _currentUser = GoogleUserProfile(
            id: webUser.uid,
            displayName: webUser.displayName,
            email: webUser.email ?? '',
            photoUrl: webUser.photoURL,
            firebaseUid: webUser.uid,
          );
          notifyListeners();
        }
        return;
      }
      _knownAccounts = await _readKnownAccounts();
      _currentUser = await _readSavedProfile();
      if (_currentUser != null) {
        await _rememberAccount(_currentUser!);
        notifyListeners();
      }

      if (!await _isPlatformGoogleSignInConfigured()) {
        debugPrint(
          '[GoogleAuthService] Google Sign-In disabled on ${Platform.operatingSystem}: missing GoogleService-Info.plist / URL scheme.',
        );
        return;
      }

      await GoogleSignIn.instance.initialize(serverClientId: _serverClientId);
      _googleSignInReady = true;

      final FirebaseAuth? auth = _firebaseAuth;
      if (_currentUser != null && auth != null && auth.currentUser == null) {
        try {
          final GoogleSignInAccount? silentAccount = await GoogleSignIn.instance
              .attemptLightweightAuthentication();
          final String? idToken = silentAccount?.authentication.idToken;
          if (idToken != null && idToken.isNotEmpty) {
            await auth.signInWithCredential(
              GoogleAuthProvider.credential(idToken: idToken),
            );
          }
        } catch (e) {
          debugPrint('[GoogleAuthService] Silent Firebase sign-in error: $e');
        }
      }
      _authSub = GoogleSignIn.instance.authenticationEvents.listen(
        (GoogleSignInAuthenticationEvent event) {
          if (event is GoogleSignInAuthenticationEventSignOut) {
            _currentUser = null;
            unawaited(_writeSavedProfile(null));
            notifyListeners();
          }
        },
        onError: (Object error) {
          debugPrint('[GoogleAuthService] Auth stream error: $error');
        },
      );
    } catch (e) {
      debugPrint('[GoogleAuthService] Init error: $e');
    }
  }

  /// Prompts the native Google Account Picker only when user taps Sign In.
  Future<bool> signIn() async {
    if (_isBusy) return false;
    _isBusy = true;
    _lastError = null;
    notifyListeners();

    try {
      await init();
      if (kIsWeb) {
        final FirebaseAuth? auth = _firebaseAuth;
        if (auth == null) {
          _lastError = 'Firebase is not initialized on Web.';
          _isBusy = false;
          notifyListeners();
          return false;
        }
        try {
          final UserCredential credential = await auth.signInWithPopup(
            GoogleAuthProvider(),
          );
          final User? user = credential.user;
          if (user == null) {
            _isBusy = false;
            notifyListeners();
            return false;
          }
          final profile = GoogleUserProfile(
            id: user.uid,
            displayName: user.displayName,
            email: user.email ?? '',
            photoUrl: user.photoURL,
            firebaseUid: user.uid,
          );
          _currentUser = profile;
          _isBusy = false;
          notifyListeners();
          return true;
        } on FirebaseAuthException catch (e) {
          if (e.code == 'popup-blocked') {
            _lastError =
                'Popup blocked by browser. Please allow popups for googlemusic.vercel.app and try again.';
            _isBusy = false;
            notifyListeners();
            return false;
          }
          rethrow;
        }
      }
      if (!_googleSignInReady) {
        _lastError =
            'Google Sign-In is not configured for ${Platform.operatingSystem} yet (missing GoogleService-Info.plist & URL scheme).';
        _isBusy = false;
        notifyListeners();
        return false;
      }
      final account = await GoogleSignIn.instance.authenticate();
      final String? idToken = account.authentication.idToken;
      final FirebaseAuth? auth = _firebaseAuth;
      String? resolvedFirebaseUid = auth?.currentUser?.uid;
      if (auth != null && idToken != null && idToken.isNotEmpty) {
        final UserCredential credential = await auth.signInWithCredential(
          GoogleAuthProvider.credential(idToken: idToken),
        );
        resolvedFirebaseUid = credential.user?.uid ?? resolvedFirebaseUid;
      }
      final profile = GoogleUserProfile(
        id: account.id,
        displayName: account.displayName,
        email: account.email,
        photoUrl: account.photoUrl,
        firebaseUid: resolvedFirebaseUid,
      );
      _currentUser = profile;
      await _writeSavedProfile(profile);
      await _rememberAccount(profile);
      _isBusy = false;
      notifyListeners();
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code != GoogleSignInExceptionCode.canceled) {
        _lastError = e.description ?? e.code.name;
      }
      debugPrint(
        '[GoogleAuthService] Sign-in failed: ${e.code} ${e.description}',
      );
      _isBusy = false;
      notifyListeners();
      return false;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('[GoogleAuthService] Sign-in error: $e');
      _isBusy = false;
      notifyListeners();
      return false;
    }
  }

  /// Switches the active app profile to a previously signed-in [profile]
  /// without reopening Google's Credential Manager picker.
  Future<void> switchToSavedAccount(GoogleUserProfile profile) async {
    if (_isBusy) return;
    _currentUser = profile;
    await _writeSavedProfile(profile);
    await _rememberAccount(profile);
    notifyListeners();
  }

  /// Signs out the active Google account, removes it from saved accounts,
  /// and clears local session state.
  Future<void> signOut() async {
    if (_isBusy) return;
    _isBusy = true;
    _lastError = null;
    notifyListeners();

    try {
      final GoogleUserProfile? previousUser = _currentUser;
      await _writeSavedProfile(null);
      if (previousUser != null) {
        await _removeKnownAccount(previousUser);
      }
      await _firebaseAuth?.signOut();
      if (!kIsWeb && _googleSignInReady) {
        await GoogleSignIn.instance.signOut();
      }
      _currentUser = null;
    } catch (e) {
      debugPrint('[GoogleAuthService] Sign-out error: $e');
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Resolves a local file inside Android's no_backup directory so uninstalls wipe it cleanly.
  Future<File> _resolveSessionFile() async {
    final docDir = await getApplicationDocumentsDirectory();
    final noBackupDir = Directory('${docDir.parent.path}/no_backup');
    if (await noBackupDir.exists()) {
      return File('${noBackupDir.path}/google_auth_state.json');
    }
    return File('${docDir.path}/google_auth_state.json');
  }

  /// Reads the locally persisted Google profile if present.
  Future<GoogleUserProfile?> _readSavedProfile() async {
    try {
      final file = await _resolveSessionFile();
      if (!await file.exists()) return null;
      final dynamic decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic> &&
          (decoded['email'] ?? '').toString().isNotEmpty) {
        return GoogleUserProfile.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }

  /// Persists or deletes the local Google profile snapshot.
  Future<void> _writeSavedProfile(GoogleUserProfile? profile) async {
    try {
      final file = await _resolveSessionFile();
      if (profile == null) {
        if (await file.exists()) {
          await file.delete();
        }
        return;
      }
      await file.writeAsString(jsonEncode(profile.toJson()));
    } catch (e) {
      debugPrint('[GoogleAuthService] Persist profile error: $e');
    }
  }

  /// Resolves the local JSON file storing previously used account profiles.
  Future<File> _resolveKnownAccountsFile() async {
    final docDir = await getApplicationDocumentsDirectory();
    final noBackupDir = Directory('${docDir.parent.path}/no_backup');
    if (await noBackupDir.exists()) {
      return File('${noBackupDir.path}/google_auth_accounts.json');
    }
    return File('${docDir.path}/google_auth_accounts.json');
  }

  /// Reads all previously signed-in Google accounts stored locally.
  Future<List<GoogleUserProfile>> _readKnownAccounts() async {
    try {
      final file = await _resolveKnownAccountsFile();
      if (!await file.exists()) return <GoogleUserProfile>[];
      final dynamic decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(GoogleUserProfile.fromJson)
            .where((GoogleUserProfile p) => p.email.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return <GoogleUserProfile>[];
  }

  /// Adds or updates [profile] at the top of [_knownAccounts] and persists it.
  Future<void> _rememberAccount(GoogleUserProfile profile) async {
    if (profile.email.isEmpty) return;
    _knownAccounts.removeWhere(
      (GoogleUserProfile a) => a.id == profile.id || a.email == profile.email,
    );
    _knownAccounts.insert(0, profile);
    try {
      final file = await _resolveKnownAccountsFile();
      await file.writeAsString(
        jsonEncode(
          _knownAccounts.map((GoogleUserProfile p) => p.toJson()).toList(),
        ),
      );
    } catch (e) {
      debugPrint('[GoogleAuthService] Persist known accounts error: $e');
    }
  }

  /// Removes [profile] from [_knownAccounts] and persists the updated list.
  Future<void> _removeKnownAccount(GoogleUserProfile profile) async {
    _knownAccounts.removeWhere(
      (GoogleUserProfile a) => a.id == profile.id || a.email == profile.email,
    );
    try {
      final file = await _resolveKnownAccountsFile();
      await file.writeAsString(
        jsonEncode(
          _knownAccounts.map((GoogleUserProfile p) => p.toJson()).toList(),
        ),
      );
    } catch (e) {
      debugPrint('[GoogleAuthService] Remove known account error: $e');
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }
}
