import 'dart:convert';
import 'package:bip39/bip39.dart' as bip39;
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';

class MnemonicAuthService {
  static final MnemonicAuthService _instance = MnemonicAuthService._internal();
  factory MnemonicAuthService() => _instance;
  MnemonicAuthService._internal();

  User? get currentUser => FirebaseAuth.instance.currentUser;

  String generateMnemonic() {
    return bip39.generateMnemonic();
  }

  String normalizeMnemonic(String input) {
    return input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  bool validateMnemonic(String input) {
    return bip39.validateMnemonic(normalizeMnemonic(input));
  }

  ({String email, String password}) _deriveCredentials(String mnemonic) {
    final normalized = normalizeMnemonic(mnemonic);
    final idHash = sha256.convert(utf8.encode('watchlist-id:$normalized')).toString();
    final pwHash = sha256.convert(utf8.encode('watchlist-pw:$normalized')).toString();
    return (
      email: '${idHash.substring(0, 32)}@watchlist.mnemonic',
      password: pwHash,
    );
  }

  Future<String?> createAccountWithMnemonic(String mnemonic) async {
    final normalized = normalizeMnemonic(mnemonic);
    if (!bip39.validateMnemonic(normalized)) {
      return 'Invalid 12-word recovery phrase.';
    }

    final creds = _deriveCredentials(normalized);
    try {
      await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: creds.email,
        password: creds.password,
      );
      return null;
    } on FirebaseAuthException catch (e) {
      if (e.code == 'email-already-in-use') {
        try {
          await FirebaseAuth.instance.signInWithEmailAndPassword(
            email: creds.email,
            password: creds.password,
          );
          return null;
        } on FirebaseAuthException catch (signInErr) {
          return _friendlyAuthError(signInErr);
        }
      }
      return _friendlyAuthError(e);
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> signInWithMnemonic(String mnemonic) async {
    final normalized = normalizeMnemonic(mnemonic);
    if (!bip39.validateMnemonic(normalized)) {
      return 'Invalid recovery phrase. Please check all 12 words.';
    }

    final creds = _deriveCredentials(normalized);
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: creds.email,
        password: creds.password,
      );
      return null;
    } on FirebaseAuthException catch (e) {
      return _friendlyAuthError(e);
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> signOut() async {
    await FirebaseAuth.instance.signOut();
  }

  String _friendlyAuthError(FirebaseAuthException e) {
    switch (e.code) {
      case 'user-not-found':
      case 'invalid-credential':
        return 'No account found for this recovery phrase.';
      case 'operation-not-allowed':
        return 'Email/Password sign-in is not enabled in Firebase Console yet.';
      case 'network-request-failed':
        return 'Network error. Please check your internet connection.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a moment and try again.';
      default:
        return e.message ?? 'Authentication failed (${e.code}).';
    }
  }
}
