import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image/image.dart' as img;

/// ⚡ QW5 — Service d'upload des photos d'annonces vers Firebase Storage.
///
/// AVANT : photos encodées en base64 DANS le document Firestore
///   → documents de ~750 KB, chaque lecture de liste téléchargeait TOUT
///   (20 annonces ≈ 15 Mo ≈ 60 s sur 4G).
/// APRÈS : photos dans Firebase Storage (CDN Google + cache HTTP natif),
///   le document ne contient que les URLs + une miniature base64 ~15 KB
///   → documents de ~20 KB (-97 %).
///
/// RÉTROCOMPATIBILITÉ TOTALE :
///   - PropertyImage affiche déjà les 2 formats (base64 ET URLs) ;
///   - la v1.5.5 en production lit `images` comme avant (URLs comprises) ;
///   - plus AUCUN repli base64 (hors miniature) : en cas d'échec d'upload,
///     l'appelant affiche une erreur et l'utilisateur réessaie. La session
///     Firebase requise par les règles est garantie par
///     FirebaseSessionService.ensureSession.
class StorageService {
  static final StorageService _instance = StorageService._internal();
  factory StorageService() => _instance;
  StorageService._internal();

  bool _retryConfigured = false;

  FirebaseStorage get _storage {
    final s = FirebaseStorage.instance;
    if (!_retryConfigured) {
      _retryConfigured = true;
      // Par défaut le SDK réessaie EN SILENCE jusqu'à 10 min (upload) /
      // 2 min (opérations) sur certaines erreurs (App Check, réseau…) :
      // notre délai coupait avant et masquait la vraie cause derrière un
      // « TimeoutException ». 20 s → la vraie erreur remonte.
      s.setMaxUploadRetryTime(const Duration(seconds: 20));
      s.setMaxOperationRetryTime(const Duration(seconds: 20));
    }
    return s;
  }

  /// Envoi commun : délai global [_uploadTimeout] (> délai de réessai du
  /// SDK) ; en cas de dépassement, l'envoi est ANNULÉ (il ne continue pas
  /// en arrière-plan) et l'erreur indique l'avancement atteint.
  static const Duration _uploadTimeout = Duration(seconds: 90);

  Future<String> _put(Reference ref, Uint8List bytes, String contentType) async {
    final task = ref.putData(
      bytes,
      SettableMetadata(
        contentType: contentType,
        // Cache CDN/navigateur 30 jours : les fichiers sont immuables (une
        // modification ré-uploade sous un autre nom).
        cacheControl: 'public, max-age=2592000',
      ),
    );
    try {
      await task.timeout(_uploadTimeout);
    } on TimeoutException {
      final snap = task.snapshot;
      try {
        await task.cancel();
      } catch (_) {}
      throw TimeoutException(
          'Envoi Storage interrompu après ${_uploadTimeout.inSeconds} s '
          '(${snap.bytesTransferred}/${bytes.length} octets envoyés, '
          'état ${snap.state.name}) — connexion trop lente ou envoi bloqué');
    }
    return ref.getDownloadURL().timeout(const Duration(seconds: 30));
  }

  /// Côté long max des photos réduites avant envoi (migration).
  static const int uploadMaxSize = 1600;

  /// Réduit une photo avant envoi (isolate). Retourne (bytes, contentType) :
  /// JPEG réduit si plus léger, sinon l'originale inchangée.
  static Future<(Uint8List, String)> shrinkForUpload(
      Uint8List bytes, String contentType) async {
    try {
      final out = await compute(_shrinkPhoto, bytes);
      if (out != null) return (out, 'image/jpeg');
    } catch (e) {
      if (kDebugMode) debugPrint('[StorageService.shrink] $e');
    }
    return (bytes, contentType);
  }

  /// Taille max du côté long de la miniature (listes/cartes).
  static const int thumbMaxSize = 360;

  /// Qualité JPEG de la miniature (~10-25 KB à 360px).
  static const int thumbQuality = 55;

  /// Upload une photo d'annonce. Retourne l'URL de téléchargement.
  /// Lève une exception en cas d'échec.
  Future<String> uploadPropertyPhoto({
    required String propertyId,
    required int index,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
  }) async {
    final ext = contentType == 'image/png'
        ? 'png'
        : contentType == 'image/webp'
            ? 'webp'
            : 'jpg';
    final ref = _storage.ref('properties/$propertyId/photo_$index.$ext');
    return _put(ref, bytes, contentType);
  }

  /// Upload un avatar utilisateur → URL. Nom horodaté (le cache CDN de
  /// 30 jours ne sert jamais l'ancienne photo) ; l'ancien avatar Storage
  /// [previous] est supprimé en best-effort.
  Future<String> uploadAvatar({
    required String userId,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
    String? previous,
  }) async {
    final url = await _uploadImage(
      'avatars/$userId/avatar_${DateTime.now().millisecondsSinceEpoch}',
      bytes,
      contentType,
    );
    await _deleteIfStorage(previous, 'avatars/$userId/');
    return url;
  }

  /// Upload l'image d'une publicité → URL (même logique que les avatars).
  Future<String> uploadAdImage({
    required String adId,
    required Uint8List bytes,
    String contentType = 'image/jpeg',
    String? previous,
  }) async {
    final url = await _uploadImage(
      'ads/$adId/image_${DateTime.now().millisecondsSinceEpoch}',
      bytes,
      contentType,
    );
    await _deleteIfStorage(previous, 'ads/$adId/');
    return url;
  }

  Future<String> _uploadImage(
      String pathNoExt, Uint8List bytes, String contentType) async {
    final ext = contentType == 'image/png' ? 'png' : 'jpg';
    final ref = _storage.ref('$pathNoExt.$ext');
    return _put(ref, bytes, contentType);
  }

  /// Supprime [url] s'il s'agit d'un fichier Storage sous [prefix].
  Future<void> _deleteIfStorage(String? url, String prefix) async {
    if (url == null || !url.startsWith('http')) return;
    try {
      final ref = _storage.refFromURL(url);
      if (ref.fullPath.startsWith(prefix)) await ref.delete();
    } catch (e) {
      if (kDebugMode) debugPrint('[StorageService.delete] $e');
    }
  }

  /// Vérifie qu'un upload est bien présent dans Storage avec la taille
  /// attendue (étape VÉRIFIER de la migration : on ne nettoie le base64
  /// qu'après cette confirmation).
  Future<bool> verifyUpload(String url, int expectedSize) async {
    try {
      final meta = await _storage
          .refFromURL(url)
          .getMetadata()
          .timeout(const Duration(seconds: 20));
      return meta.size == expectedSize;
    } catch (e) {
      if (kDebugMode) debugPrint('[StorageService.verifyUpload] $e');
      return false;
    }
  }

  /// Supprime toutes les photos Storage d'une annonce (best-effort —
  /// silencieux si le dossier n'existe pas, ex: annonce 100 % base64).
  Future<void> deletePropertyPhotos(String propertyId) async {
    try {
      final root = _storage.ref('properties/$propertyId');
      final list = await root.listAll().timeout(const Duration(seconds: 20));
      for (final item in list.items) {
        try {
          await item.delete();
        } catch (_) {}
      }
      // Sous-dossiers (migrated/, edit_*/ …) — 1 niveau suffit.
      for (final prefix in list.prefixes) {
        try {
          final sub = await prefix.listAll().timeout(const Duration(seconds: 20));
          for (final item in sub.items) {
            try {
              await item.delete();
            } catch (_) {}
          }
        } catch (_) {}
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[StorageService.deletePhotos] $e');
    }
  }

  /// Génère la miniature base64 (data URI JPEG ~15 KB) à partir des bytes
  /// de la photo principale. Exécuté dans un isolate (compute) pour ne pas
  /// bloquer l'UI. Retourne null si le décodage échoue (format exotique) —
  /// dans ce cas les listes retomberont sur mainImage (fallback du modèle).
  static Future<String?> makeThumbnail(Uint8List bytes) async {
    try {
      return await compute(_encodeThumbnail, bytes);
    } catch (e) {
      if (kDebugMode) debugPrint('[StorageService.makeThumbnail] $e');
      return null;
    }
  }
}

/// Fonction TOP-LEVEL pour compute() : décode → redimensionne → ré-encode.
String? _encodeThumbnail(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final resized = decoded.width >= decoded.height
        ? img.copyResize(decoded,
            width: StorageService.thumbMaxSize,
            interpolation: img.Interpolation.average)
        : img.copyResize(decoded,
            height: StorageService.thumbMaxSize,
            interpolation: img.Interpolation.average);
    final jpg = img.encodeJpg(resized, quality: StorageService.thumbQuality);
    return 'data:image/jpeg;base64,${base64Encode(jpg)}';
  } catch (_) {
    return null;
  }
}

/// Fonction TOP-LEVEL pour compute() : réduit une photo avant envoi
/// (côté long ≤ [StorageService.uploadMaxSize], JPEG qualité 80).
/// Retourne null si l'image est illisible ou si la version réduite n'est
/// pas plus légère que l'originale (on envoie alors l'originale).
Uint8List? _shrinkPhoto(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    const max = StorageService.uploadMaxSize;
    final resized = decoded.width <= max && decoded.height <= max
        ? decoded
        : decoded.width >= decoded.height
            ? img.copyResize(decoded,
                width: max, interpolation: img.Interpolation.average)
            : img.copyResize(decoded,
                height: max, interpolation: img.Interpolation.average);
    final jpg = img.encodeJpg(resized, quality: 80);
    return jpg.length < bytes.length ? jpg : null;
  } catch (_) {
    return null;
  }
}
