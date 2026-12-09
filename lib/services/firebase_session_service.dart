import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../core/theme/app_theme.dart';

// ─────────────────────────────────────────────────────────────────────────────
// FirebaseSessionService — session Firebase Auth pour les comptes
// « téléphone + mot de passe ».
//
// La connexion par mot de passe vérifie le compte dans Firestore mais
// n'ouvrait AUCUNE session Firebase → request.auth == null → les règles
// Storage refusaient l'envoi des photos (qui retombaient en base64).
// La Cloud Function loginWithPassword vérifie le mot de passe côté serveur
// et renvoie un custom token (uid = id du document users).
//
//  • signInWithPassword() : appelé à la connexion (non bloquant pour l'app).
//  • ensureSession()      : appelé AVANT tout envoi Storage ; si la session
//    manque (utilisateur connecté avant cette version), redemande le mot de
//    passe une seule fois.
// ─────────────────────────────────────────────────────────────────────────────
class FirebaseSessionService {
  FirebaseSessionService._();

  static const String _kLoginUrl =
      'https://us-central1-immozone-d9a68.cloudfunctions.net/loginWithPassword';

  static bool get hasSession => FirebaseAuth.instance.currentUser != null;

  /// Ouvre la session Firebase. Lève une [FirebaseAuthException] avec un
  /// message lisible en cas d'échec.
  static Future<void> signInWithPassword({
    required String userId,
    required String password,
  }) async {
    late http.Response resp;
    try {
      resp = await http
          .post(
            Uri.parse(_kLoginUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'userId': userId, 'password': password}),
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw FirebaseAuthException(
        code: 'network-request-failed',
        message: 'Erreur réseau. Vérifiez votre connexion.',
      );
    }

    Map<String, dynamic> body = const {};
    try {
      body = jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {}

    if (resp.statusCode == 200 && body['success'] == true) {
      await FirebaseAuth.instance
          .signInWithCustomToken(body['token'] as String);
      return;
    }
    throw FirebaseAuthException(
      code: resp.statusCode == 401
          ? 'wrong-password'
          : resp.statusCode == 429
              ? 'too-many-requests'
              : 'internal-error',
      message: (body['error'] ?? 'Connexion impossible. Réessayez.').toString(),
    );
  }

  /// Garantit une session Firebase avant un envoi Storage.
  /// Retourne true si la session existe (ou vient d'être ouverte), false si
  /// l'utilisateur a annulé.
  static Future<bool> ensureSession(
    BuildContext context, {
    required String userId,
  }) async {
    if (hasSession) return true;
    if (userId.isEmpty) return false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PasswordDialog(userId: userId),
    );
    return ok == true && hasSession;
  }
}

class _PasswordDialog extends StatefulWidget {
  final String userId;
  const _PasswordDialog({required this.userId});

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pwd = _ctrl.text;
    if (pwd.isEmpty) {
      setState(() => _error = 'Saisissez votre mot de passe.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await FirebaseSessionService.signInWithPassword(
          userId: widget.userId, password: pwd);
      if (mounted) Navigator.pop(context, true);
    } on FirebaseAuthException catch (e) {
      if (kDebugMode) debugPrint('[FirebaseSession] ${e.code}');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message ?? 'Connexion impossible. Réessayez.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Connexion impossible. Réessayez.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('Confirmez votre mot de passe',
          style: TextStyle(
              fontFamily: 'Poppins', fontSize: 16, fontWeight: FontWeight.w700)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text(
          'Pour envoyer vos photos en toute sécurité, confirmez votre mot de '
          'passe. Cette étape n\'est demandée qu\'une seule fois.',
          style: TextStyle(
              fontFamily: 'Poppins',
              fontSize: 13,
              color: AppTheme.textSecondary,
              height: 1.5),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _ctrl,
          obscureText: _obscure,
          autofocus: true,
          enabled: !_busy,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'Mot de passe',
            errorText: _error,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            suffixIcon: IconButton(
              icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
      ]),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Annuler', style: TextStyle(fontFamily: 'Poppins')),
        ),
        ElevatedButton(
          onPressed: _busy ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryColor,
            foregroundColor: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : const Text('Confirmer',
                  style: TextStyle(
                      fontFamily: 'Poppins', fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
