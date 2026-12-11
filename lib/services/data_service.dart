import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/property_model.dart';
import 'storage_service.dart';
import '../models/user_model.dart';
import '../models/message_model.dart';
import '../models/quota_model.dart';
import '../models/ad_model.dart';

import '../models/payment_model.dart';
import '../models/credit_model.dart';
import '../models/report_model.dart';
import '../models/audit_log_model.dart';
import '../models/app_notification_model.dart';
import '../models/parrain_model.dart';
import '../models/platform_stats_model.dart';
import '../core/constants/app_constants.dart';

class DataService {
  static final DataService _instance = DataService._internal();
  factory DataService() => _instance;
  DataService._internal();

  final FirebaseFirestore _db = FirebaseFirestore.instance;
  SharedPreferences? _prefs;

  // Collections Firestore
  CollectionReference get _propertiesCol => _db.collection('properties');
  CollectionReference get _usersCol => _db.collection('users');
  /// Accès public à la collection users — utilisé par ex. dans property_detail
  /// pour lire le champ brut 'createdAt' sans passer par UserModel.fromMap.
  CollectionReference get usersCollection => _db.collection('users');
  CollectionReference get _creditsCol => _db.collection('credits');
  CollectionReference get _notificationsCol => _db.collection('notifications');
  CollectionReference get _messagesCol => _db.collection('messages');
  CollectionReference get _paymentsCol => _db.collection('payments');
  CollectionReference get _refundsCol => _db.collection('refunds');
  CollectionReference get _reportsCol => _db.collection('reports');
  CollectionReference get _logsCol => _db.collection('audit_logs');
  CollectionReference get _contactLogsCol => _db.collection('contact_logs');
  CollectionReference get _quotasCol => _db.collection('quotas');
  DocumentReference get _settingsDoc => _db.collection('config').doc('system_settings');
  CollectionReference get _parrainCol => _db.collection('parrains');
  CollectionReference get _adsCol => _db.collection('ads');
  DocumentReference get _zonesDoc => _db.collection('config').doc('geographic_zones');
  DocumentReference get _zonesConfigDoc => _db.collection('config').doc('zones_config');
  DocumentReference get _paymentMethodsDoc => _db.collection('config').doc('payment_methods');
  DocumentReference get _packsDoc => _db.collection('config').doc('subscription_packs');
  DocumentReference get _contactsDoc => _db.collection('config').doc('admin_contacts');
  DocumentReference get _officialMsgDoc => _db.collection('config').doc('official_message');
  DocumentReference get _rechargeTiersDoc => _db.collection('config').doc('recharge_promo_tiers');

  // ─── INIT ────────────────────────────────────────────────────────────────────

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    // ── Caches Firestore rafraîchis en ARRIÈRE-PLAN (non bloquant) ──────────
    // Avant : 3 awaits Firestore bloquaient main() AVANT runApp() → le splash
    // natif Android (petit logo sans texte) restait affiché 5 s et plus.
    // Maintenant : l'UI démarre immédiatement (splash Flutter avec logo+slogan),
    // les caches se remplissent pendant son affichage. Les getters concernés
    // ont tous des valeurs par défaut tant que le cache n'est pas prêt.
    Future.wait([
      _refreshSettingsCache(),
      _refreshPacksCache(),
      _refreshRechargeTiersCache(),
    ]).catchError((e) {
      // Non fatal: les caches se rafraîchiront au prochain accès réseau
      return <void>[];
    });
  }

  // ─── SESSION LOCALE (SharedPreferences) ─────────────────────────────────────
  // L'auth session est gérée par Firebase Auth + SharedPreferences pour accès sync

  bool get isLoggedIn => _prefs?.getBool(AppConstants.keyIsLoggedIn) ?? false;
  String get currentUserId => _prefs?.getString(AppConstants.keyUserId) ?? '';
  String get currentUserRole => _prefs?.getString(AppConstants.keyUserRole) ?? '';
  String get currentUserName => _prefs?.getString(AppConstants.keyUserName) ?? '';
  String get currentUserEmail => _prefs?.getString(AppConstants.keyUserEmail) ?? '';

  Future<void> _saveSession(UserModel user) async {
    await _prefs?.setString(AppConstants.keyUserId, user.id);
    await _prefs?.setString(AppConstants.keyUserName, user.name);
    await _prefs?.setString(AppConstants.keyUserEmail, user.email);
    await _prefs?.setString(AppConstants.keyUserRole, user.role);
    await _prefs?.setBool(AppConstants.keyIsLoggedIn, true);
    // ── Cache du profil complet pour survie aux refreshs web (Firestore lent) ──
    try {
      await _prefs?.setString('cached_user_profile', jsonEncode(user.toMap()));
    } catch (_) {}
  }

  Future<void> _clearSession() async {
    await _prefs?.remove(AppConstants.keyUserId);
    await _prefs?.remove(AppConstants.keyUserName);
    await _prefs?.remove(AppConstants.keyUserEmail);
    await _prefs?.remove(AppConstants.keyUserRole);
    await _prefs?.setBool(AppConstants.keyIsLoggedIn, false);
    await _prefs?.remove('cached_user_profile');
  }

  /// Retourne le profil mis en cache lors du dernier login (fallback réseau).
  UserModel? getCachedUser() {
    final raw = _prefs?.getString('cached_user_profile');
    if (raw == null || raw.isEmpty) return null;
    try {
      return UserModel.fromMap(Map<String, dynamic>.from(jsonDecode(raw)));
    } catch (_) {
      return null;
    }
  }

  // ─── PARAMÈTRES SYSTÈME ────────────────────────────────────────────────────

  Map<String, dynamic> _defaultSettings() => {
    'free_trial_enabled': false,
    'price_unit_publication': 2.0,
    'price_monthly_sub': 2.0,
    'price_annual_sub': 20.0,
    'home_title': 'Trouvez Votre\nMaison de Rêve',
    'home_subtitle': 'Des milliers de propriétés à votre portée',
    'pack_3_discount': 5.0,
    'pack_5_discount': 10.0,
    'pack_10_discount': 15.0,
    'pack_50_discount': 20.0,
    'boost_week_price': 1.0,
    'boost_month_price': 5.0,
    'monthly_free_quota': 3,
    'free_quota_count': 3,   // Nombre d'annonces gratuites offertes au nouvel utilisateur
    'free_quota_days': 30,   // Durée (en jours) de validité de chaque annonce gratuite
    'max_photos': 5,
    'min_photos': 1,
    'announcement_validity_days': 30,
    'default_publication_credits': 1,
    'credits_per_dollar': 10,
  };

  Future<Map<String, dynamic>> _getSettings() async {
    try {
      final snap = await _settingsDoc.get();
      if (snap.exists) return Map<String, dynamic>.from(snap.data() as Map);
    } catch (_) {}
    return _defaultSettings();
  }

  Map<String, dynamic> get systemSettings {
    // Retourne les settings en cache local ou defaults (sync getter)
    final raw = _prefs?.getString('system_settings_cache');
    if (raw != null) {
      try { return Map<String, dynamic>.from(jsonDecode(raw)); } catch (_) {}
    }
    return _defaultSettings();
  }

  /// Getter public async pour lire les settings depuis Firestore (ou cache).
  Future<Map<String, dynamic>> getSettingsMap() => _getSettings();

  Future<void> _refreshSettingsCache() async {
    final s = await _getSettings();
    await _prefs?.setString('system_settings_cache', jsonEncode(s));
  }

  Future<void> _refreshPacksCache() async {
    try {
      final snap = await _packsDoc.get();
      if (snap.exists) {
        final data = snap.data() as Map<String, dynamic>;
        final packs = (data['packs'] as List?)?.cast<Map<String, dynamic>>();
        if (packs != null && packs.isNotEmpty) {
          await _prefs?.setString('packs_cache', jsonEncode(packs));
        }
      }
    } catch (_) {}
  }

  /// Public method to refresh packs cache from Firestore (called when packs screen opens)
  Future<void> refreshPacksFromFirestore() => _refreshPacksCache();

  Future<void> _refreshRechargeTiersCache() async {
    try {
      final snap = await _rechargeTiersDoc.get();
      if (snap.exists) {
        final data = snap.data() as Map<String, dynamic>;
        final tiers = (data['tiers'] as List?)?.cast<Map<String, dynamic>>();
        if (tiers != null) {
          await _prefs?.setString('recharge_tiers_cache', jsonEncode(tiers));
        }
      }
    } catch (_) {}
  }

  bool get isFreeTrial => systemSettings['free_trial_enabled'] == true;
  bool get isPromoActive => systemSettings['promo_active'] == true;
  int get promoFreeAnnouncements =>
      (systemSettings['promo_free_announcements'] as num?)?.toInt() ?? 2;

  /// Titre affiché dans le hero de la page d'accueil (configurable depuis l'admin)
  String get homeTitle =>
      systemSettings['home_title'] as String? ??
      _prefs?.getString('home_title_cache') ??
      'Trouvez Votre\nMaison de Rêve';

  /// Sous-titre affiché dans le hero de la page d'accueil (configurable depuis l'admin)
  String get homeSubtitle =>
      systemSettings['home_subtitle'] as String? ??
      _prefs?.getString('home_subtitle_cache') ??
      'Des milliers de propriétés à votre portée';

  /// Met à jour le texte d'accueil (titre + sous-titre)
  Future<void> updateHomeText({required String title, required String subtitle}) async {
    await updateSettings({
      'home_title': title,
      'home_subtitle': subtitle,
    });
    await _prefs?.setString('home_title_cache', title);
    await _prefs?.setString('home_subtitle_cache', subtitle);
  }

  Future<void> updateSettings(Map<String, dynamic> settings) async {
    final current = await _getSettings();
    current.addAll(settings);
    await _settingsDoc.set(current, SetOptions(merge: true));
    await _prefs?.setString('system_settings_cache', jsonEncode(current));
  }

  Future<void> toggleFreeTrial(bool enable) async {
    await updateSettings({'free_trial_enabled': enable});
  }

  Future<Map<String, dynamic>> launchPromotion({
    required int freeAnnouncements,
    String reason = 'Promotion administrative',
    String? targetCountry,
    String? targetCity,
    String? targetZone, // Zone de publication : Standard / Intermédiaire / Premium / Luxe
  }) async {
    // Build promo scope label
    String scope = 'global';
    if (targetZone != null && targetZone.isNotEmpty) {
      scope = 'zone:$targetZone';
      if (targetCity != null && targetCity.isNotEmpty) scope += ':city:$targetCity';
      else if (targetCountry != null && targetCountry.isNotEmpty) scope += ':country:$targetCountry';
    } else if (targetCity != null && targetCity.isNotEmpty) {
      scope = 'city:$targetCity';
    } else if (targetCountry != null && targetCountry.isNotEmpty) {
      scope = 'country:$targetCountry';
    }

    await updateSettings({
      'promo_active': true,
      'promo_free_announcements': freeAnnouncements,
      'promo_reason': reason,
      'promo_launched_at': DateTime.now().toIso8601String(),
      'promo_scope': scope,
    });
    final users = await getUsers();
    int credited = 0;
    for (final user in users) {
      if (user.role == 'admin') continue;
      // Zone-based filtering: match users whose commune belongs to targetZone
      if (targetZone != null && targetZone.isNotEmpty) {
        final userZone = getZoneStanding(user.commune ?? '');
        if (userZone != targetZone) continue;
        // Additionally filter by city if specified
        if (targetCity != null && targetCity.isNotEmpty) {
          if ((user.city ?? '').toLowerCase() != targetCity.toLowerCase()) continue;
        }
      } else if (targetCity != null && targetCity.isNotEmpty) {
        if ((user.city ?? '').toLowerCase() != targetCity.toLowerCase()) continue;
      }
      // Note: country filter is informational only (users don't have country field yet)
      // Create a promo quota (year=8888 = push admin promo marker)
      final promoQuota = QuotaModel(
        id: 'quota_push_${user.id}_${DateTime.now().millisecondsSinceEpoch}',
        userId: user.id,
        year: 8888,   // marqueur «quota push admin»
        month: 0,
        freeQuota: freeAnnouncements,
        usedFreeQuota: 0,
        resetDate: DateTime.now().add(const Duration(days: 365)),
      );
      await _quotasCol.doc(promoQuota.id).set(promoQuota.toMap());

      // Envoyer une notification à l'utilisateur avec les détails de la promotion
      final annoncePlural = freeAnnouncements > 1 ? 's' : '';
      await addNotification(AppNotification(
        id: 'notif_promo_${user.id}_${DateTime.now().millisecondsSinceEpoch}',
        userId: user.id,
        type: 'promo',
        title: 'Promotion ImmoZone !',
        body: 'Félicitations ! Vous bénéficiez de $freeAnnouncements annonce$annoncePlural gratuite$annoncePlural offerte${annoncePlural.isEmpty ? '' : 's'} — $reason',
        createdAt: DateTime.now(),
      ));

      credited++;
    }
    return {'credited_users': credited, 'free_ads_per_user': freeAnnouncements};
  }

  Future<void> suspendPromotion() async {
    await updateSettings({
      'promo_active': false,
      'promo_suspended_at': DateTime.now().toIso8601String(),
    });
  }

  // ─── PROMOTIONS PAR PALIERS DE RECHARGE ────────────────────────────────────

  /// Paliers par défaut (3 niveaux configurables)
  static List<Map<String, dynamic>> _defaultRechargeTiers() => [
    {
      'enabled': true,
      'minAmount': 20.0,
      'maxAmount': 49.0,  // -1 = pas de plafond (dernier palier)
      'bonusCreditPct': 10,  // pourcentage de crédits bonus (0–100)
      'bonusFreeAds': 2,     // annonces gratuites offertes (0–5)
      'label': 'Palier 1',
      'targetCountry': null,
      'targetCity': null,
      'targetZone': null,
    },
    {
      'enabled': true,
      'minAmount': 50.0,
      'maxAmount': 99.0,
      'bonusCreditPct': 25,
      'bonusFreeAds': 3,
      'label': 'Palier 2',
      'targetCountry': null,
      'targetCity': null,
      'targetZone': null,
    },
    {
      'enabled': true,
      'minAmount': 100.0,
      'maxAmount': -1.0,   // pas de plafond
      'bonusCreditPct': 50,
      'bonusFreeAds': 5,
      'label': 'Palier 3',
      'targetCountry': null,
      'targetCity': null,
      'targetZone': null,
    },
  ];

  /// Retourne les paliers depuis le cache local (accès synchrone)
  List<Map<String, dynamic>> get rechargeTiers {
    final raw = _prefs?.getString('recharge_tiers_cache');
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;
        return list.cast<Map<String, dynamic>>();
      } catch (_) {}
    }
    return _defaultRechargeTiers();
  }

  /// Active / désactive la promo par paliers globalement
  bool get isRechargeTiersPromoActive =>
      systemSettings['recharge_tiers_promo_active'] == true;

  /// Charge les paliers depuis Firestore et met à jour le cache
  Future<List<Map<String, dynamic>>> loadRechargeTiers() async {
    try {
      final snap = await _rechargeTiersDoc.get();
      if (snap.exists) {
        final data = snap.data() as Map<String, dynamic>;
        final list = (data['tiers'] as List?)?.cast<Map<String, dynamic>>()
            ?? _defaultRechargeTiers();
        await _prefs?.setString('recharge_tiers_cache', jsonEncode(list));
        return list;
      }
    } catch (_) {}
    return _defaultRechargeTiers();
  }

  /// Sauvegarde les paliers en Firestore + cache local
  Future<void> saveRechargeTiers(List<Map<String, dynamic>> tiers) async {
    await _rechargeTiersDoc.set({'tiers': tiers});
    await _prefs?.setString('recharge_tiers_cache', jsonEncode(tiers));
  }

  /// Active ou désactive la promo par paliers
  Future<void> setRechargeTiersPromoActive(bool active) async {
    await updateSettings({'recharge_tiers_promo_active': active});
  }

  /// Retourne le palier correspondant au montant donné (null si aucun match ou promo inactive)
  /// [userCommune] sert au filtrage optionnel par zone
  Map<String, dynamic>? getMatchingTier(double amountUsd, {String userCommune = ''}) {
    if (!isRechargeTiersPromoActive) return null;
    final tiers = rechargeTiers;
    for (final tier in tiers) {
      if (tier['enabled'] != true) continue;
      final min = (tier['minAmount'] as num?)?.toDouble() ?? 0;
      final max = (tier['maxAmount'] as num?)?.toDouble() ?? -1;
      if (amountUsd < min) continue;
      if (max >= 0 && amountUsd > max) continue;
      // Zone targeting (optional)
      final tZone = tier['targetZone'] as String?;
      if (tZone != null && tZone.isNotEmpty && userCommune.isNotEmpty) {
        final zone = getZoneStanding(userCommune);
        if (zone != tZone) continue;
      }
      return tier;
    }
    return null;
  }

  // ─── AUTH ───────────────────────────────────────────────────────────────────
  // Note: l'auth Firebase (email/password) est gérée dans AuthProvider via FirebaseAuth.
  // DataService gère les profils utilisateurs dans Firestore.

  Future<UserModel?> login(String email, String password) async {
    // Appelé par AuthProvider après validation Firebase Auth
    // On charge juste le profil Firestore
    try {
      final snap = await _usersCol
          .where('email', isEqualTo: email.toLowerCase())
          .limit(1)
          .get();
      if (snap.docs.isEmpty) return null;
      final user = UserModel.fromMap(snap.docs.first.data() as Map<String, dynamic>);
      await _saveSession(user);
      return user;
    } catch (_) {
      return null;
    }
  }

  Future<UserModel?> loginById(String uid) async {
    try {
      final snap = await _usersCol.doc(uid).get();
      if (!snap.exists) return null;
      final user = UserModel.fromMap(snap.data() as Map<String, dynamic>);
      await _saveSession(user);
      return user;
    } catch (e, st) {
      // Log l'erreur réelle pour faciliter le diagnostic
      if (kDebugMode) {
        debugPrint('[DataService.loginById] Erreur: $e');
        debugPrint('[DataService.loginById] Stack: $st');
      }
      return null;
    }
  }

  /// Cherche un utilisateur par numéro de téléphone (pour vérification doublon)
  Future<UserModel?> findUserByPhone(String phone) async {
    try {
      final snap = await _usersCol
          .where('phone', isEqualTo: phone)
          .limit(1)
          .get();
      if (snap.docs.isEmpty) return null;
      return UserModel.fromMap(snap.docs.first.data() as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<UserModel?> register({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String role,
    String? whatsApp,
    String? category,
    String? uid, // Firebase Auth UID
    bool isVerified = false, // true pour les comptes vérifiés par OTP
    String? sponsorCode, // code parrainage saisi à l'inscription
    String? province,    // province de résidence
    String? city,        // ville de résidence
    String? commune,     // commune de résidence
  }) async {
    final userId = uid ?? 'usr_${DateTime.now().millisecondsSinceEpoch}';

    // ── Forcer le refresh du token Firebase avant toute écriture Firestore.
    // Sans ça, les règles de sécurité reçoivent un token non encore propagé
    // et refusent l'écriture malgré un auth.currentUser valide.
    // Le délai de 500ms laisse le temps au token de se propager côté serveur.
    try {
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser != null) {
        await firebaseUser.getIdToken(true); // force refresh
        await Future.delayed(const Duration(milliseconds: 500)); // propagation token
      }
    } catch (_) {
      // non-bloquant si le refresh échoue
    }

    // Générer le code parrain personnel de ce nouvel utilisateur
    final myReferralCode = generateUserReferralCode(name);

    final newUser = UserModel(
      id: userId,
      name: name,
      email: email.toLowerCase(),
      phone: phone,
      role: role,
      category: category,
      whatsApp: whatsApp ?? phone,
      createdAt: DateTime.now(),
      isVerified: isVerified, // transmis depuis le flux d'inscription
      sponsorCode: sponsorCode,
      myReferralCode: myReferralCode,
      province: province,
      city: city,
      commune: commune,
    );

    // Écriture Firestore — on laisse remonter l'exception pour un vrai message d'erreur
    final firestoreData = _userToFirestore(newUser);
    // Stocker le mot de passe pour permettre la connexion aux comptes Phone Auth
    // (ces comptes n'ont pas de session Firebase Auth email, la vérif se fait côté Firestore)
    if (password.isNotEmpty) {
      firestoreData['password'] = password;
    }
    // Stocker le code parrainage reçu + le code parrain personnel généré
    if (sponsorCode != null && sponsorCode.isNotEmpty) {
      firestoreData['sponsorCode'] = sponsorCode;
    }
    firestoreData['myReferralCode'] = myReferralCode;
    await _usersCol.doc(userId).set(firestoreData);
    await _saveSession(newUser);

    // NOTE: Les 3 publications gratuites de bienvenue sont gérées exclusivement
    // par le système QuotaModel (getCurrentQuota crée le doc mensuel avec freeQuota=3).
    // Ne PAS ajouter de CreditModel ici — ce serait un double-comptage.
    return newUser;
  }

  Future<void> logout() async {
    await _clearSession();
  }

  // ─── CONNEXION DIRECTE (comptes Phone Auth sans session Firebase email) ────
  // Utilisé quand l'utilisateur s'est inscrit via OTP et n'a pas de compte
  // email virtuel Firebase Auth. On sauvegarde la session localement.
  Future<void> saveSessionDirectly(UserModel user) async {
    await _saveSession(user);
  }

  // ─── RÉCUPÉRATION MOT DE PASSE DEPUIS FIRESTORE ───────────────────────────
  // Permet de vérifier le mot de passe des comptes Phone Auth lors de la connexion.
  Future<String?> getUserPassword(String userId) async {
    try {
      final doc = await _usersCol.doc(userId).get();
      if (!doc.exists) return null;
      final data = doc.data() as Map<String, dynamic>?;
      return data?['password'] as String?;
    } catch (_) {
      return null;
    }
  }

  // ─── MISE À JOUR MOT DE PASSE DANS FIRESTORE ─────────────────────────────
  // Utilisé par le flux "mot de passe oublié" via OTP SMS.
  Future<bool> updateUserPassword(String userId, String newPassword) async {
    try {
      await _usersCol.doc(userId).update({'password': newPassword});
      return true;
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.updateUserPassword] Erreur: $e');
      return false;
    }
  }

  // ─── USERS ──────────────────────────────────────────────────────────────────

  Map<String, dynamic> _userToFirestore(UserModel u) => {
    'id': u.id,
    'name': u.name,
    'email': u.email,
    'phone': u.phone,
    'role': u.role,
    'category': u.category,
    'avatar': u.avatar,
    'city': u.city,
    'commune': u.commune,
    'address': u.address,
    'isActive': u.isActive,
    'isVerified': u.isVerified,
    'createdAt': u.createdAt.toIso8601String(),
    'lastLogin': u.lastLogin?.toIso8601String(),
    'totalProperties': u.totalProperties,
    'description': u.description,
    'whatsApp': u.whatsApp,
  };

  /// S'assure qu'un token Firebase Auth valide est disponible avant les
  /// lectures de collection admin (évite PERMISSION_DENIED sur token expiré).
  /// ⚡ PERF : getIdToken() SANS force-refresh — le SDK renvoie le token en
  /// cache s'il est encore valide et ne fait un aller réseau QUE s'il a
  /// expiré. L'ancien getIdToken(true) forçait un round-trip réseau de
  /// 300-800 ms vers securetoken.googleapis.com AVANT CHAQUE requête.
  /// Filet de sécurité : un force-refresh est quand même fait au maximum
  /// toutes les 10 minutes (claims non propagés / edge cases).
  /// ⚡ PERF démarrage : le PREMIER appel n'est JAMAIS un force-refresh —
  /// le SDK vient de restaurer la session avec un token valide ; forcer ici
  /// ajoutait 300-800 ms bloquants avant la toute première requête Firestore.
  DateTime? _lastTokenForceRefresh;
  Future<void> _ensureFreshToken() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final now = DateTime.now();
      if (_lastTokenForceRefresh == null) {
        // Premier appel du process : token du SDK = déjà frais. On démarre
        // simplement l'horloge du filet de sécurité 10 min.
        _lastTokenForceRefresh = now;
        await user.getIdToken();
      } else if (now.difference(_lastTokenForceRefresh!) >
          const Duration(minutes: 10)) {
        _lastTokenForceRefresh = now;
        await user.getIdToken(true);
      } else {
        await user.getIdToken();
      }
    } catch (_) {}
  }

  Future<List<UserModel>> getUsers() async {
    try {
      await _ensureFreshToken();
      final snap = await _usersCol.get();
      return snap.docs
          .map((d) => UserModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[DataService.getUsers] Erreur: $e');
        debugPrint('[DataService.getUsers] Stack: $st');
      }
      return [];
    }
  }

  // ── Cache avatar en mémoire (évite les N+1 queries) ─────────────────────
  final Map<String, String?> _avatarCache = {};

  // ⚡ LOT B (F8) : cache des PROFILS PUBLICS (public_profiles/{uid} —
  // miroir minimal maintenu par Cloud Function : name, avatar, createdAt).
  // → plus AUCUNE lecture du doc users/ complet côté public : le mot de
  // passe et les données privées ne transitent plus vers les clients.
  final Map<String, Map<String, dynamic>?> _publicProfileCache = {};
  CollectionReference get _publicProfilesCol =>
      _db.collection('public_profiles');

  /// Profil public d'un utilisateur (name, avatar, createdAt) — 1 lecture,
  /// mise en cache. Fallback sur users/{id} si le miroir n'existe pas encore
  /// (transition avant le premier backfill de la Cloud Function).
  Future<Map<String, dynamic>?> getPublicProfile(String userId) async {
    if (userId.isEmpty) return null;
    if (_publicProfileCache.containsKey(userId)) {
      return _publicProfileCache[userId];
    }
    Map<String, dynamic>? result;
    try {
      final snap = await _publicProfilesCol.doc(userId).get();
      if (snap.exists) {
        result = Map<String, dynamic>.from(snap.data() as Map<String, dynamic>);
      }
    } catch (_) {}
    // Fallback transition : miroir absent → lecture users (ancien chemin)
    if (result == null) {
      try {
        final snap = await _usersCol.doc(userId).get();
        if (snap.exists) {
          final data = snap.data() as Map<String, dynamic>?;
          result = {
            'name': data?['name'],
            'avatar': data?['avatar'],
            'createdAt': data?['createdAt'],
            'category': data?['category'],
            'description': data?['description'],
          };
        }
      } catch (_) {}
    }
    _publicProfileCache[userId] = result;
    if (result != null) _avatarCache[userId] = result['avatar'] as String?;
    return result;
  }

  /// Enrichit une liste de PropertyModel avec l'avatar de chaque annonceur.
  /// ⚡ LOT B (F8) : lit public_profiles (miroir sans données sensibles) au
  /// lieu de users/ — le mot de passe n'est plus téléchargé par les clients.
  /// Cache mémoire + groupement par ownerId → 1 requête par annonceur unique.
  Future<List<PropertyModel>> enrichWithAvatars(List<PropertyModel> props) async {
    // Collecter les ownerIds uniques qui ne sont pas encore dans le cache
    final missingIds = props
        .map((p) => p.ownerId)
        .toSet()
        .where((id) => id.isNotEmpty && !_avatarCache.containsKey(id))
        .toList();

    // Charger les avatars manquants — PLAFONNÉ à 4 s : si le réseau est lent,
    // on affiche les annonces SANS avatar (placeholder) plutôt que de bloquer
    // toute la liste. Les avatars manquants arriveront au prochain refresh.
    try {
      await Future.wait(missingIds.map((id) async {
        try {
          final profile = await getPublicProfile(id);
          _avatarCache[id] = profile?['avatar'] as String?;
        } catch (_) {
          _avatarCache[id] = null;
        }
      })).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Timeout → on continue avec ce qu'on a déjà en cache
    }

    // Injecter les avatars dans les PropertyModel
    return props.map((p) => p.ownerId.isNotEmpty
        ? p.copyWith(ownerAvatar: _avatarCache[p.ownerId])
        : p).toList();
  }

  Future<UserModel?> getUserById(String id) async {
    if (id.isEmpty) return null;
    // ── Ne pas attraper les erreurs réseau ici — on les laisse remonter
    // pour que checkAuth() puisse distinguer "user inexistant" vs "réseau lent".
    final snap = await _usersCol.doc(id).get();
    if (!snap.exists) return null;
    // Injecter le document ID dans la map — Firestore ne l'inclut pas dans data()
    final data = Map<String, dynamic>.from(snap.data() as Map<String, dynamic>);
    data['id'] = snap.id;
    return UserModel.fromMap(data);
  }

  Future<void> updateUser(UserModel user) async {
    await _usersCol.doc(user.id).set(_userToFirestore(user), SetOptions(merge: true));
    // Mettre à jour la session locale si c'est l'utilisateur courant
    if (user.id == currentUserId) {
      await _saveSession(user);
    }
  }

  Future<void> toggleUserStatus(String userId) async {
    final user = await getUserById(userId);
    if (user == null) return;
    await _usersCol.doc(userId).update({'isActive': !user.isActive});
  }

  Future<void> deleteUser(String userId) async {
    await _usersCol.doc(userId).delete();
  }

  /// Suppression COMPLÈTE d'un compte utilisateur via la Cloud Function
  /// deleteUserAccount : doc users + crédits + notifications + compte
  /// Firebase Auth + clôture des annonces. Retourne un résumé lisible.
  /// Lève une exception avec message métier en cas d'échec.
  Future<String> deleteUserAccountComplete({
    required String userId,
    required String adminId,
  }) async {
    final resp = await http
        .post(
          Uri.parse(
              'https://us-central1-immozone-d9a68.cloudfunctions.net/deleteUserAccount'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'userId': userId, 'adminId': adminId}),
        )
        .timeout(const Duration(seconds: 45));

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode == 200 && data['success'] == true) {
      final s = (data['summary'] as Map<String, dynamic>?) ?? {};
      return 'Compte supprimé — ${s['credits'] ?? 0} lot(s) de crédits effacé(s), '
          '${s['propertiesClosed'] ?? 0} annonce(s) clôturée(s)'
          '${s['authDeleted'] == true ? ', accès définitivement révoqué' : ''}.';
    }
    throw Exception(data['error'] ?? 'La suppression du compte a échoué. Réessayez.');
  }

  /// 🍎 AUTO-SUPPRESSION du compte de l'utilisateur CONNECTÉ (exigence
  /// Apple 5.1.1(v) : toute app avec création de compte doit permettre sa
  /// suppression). Authentifiée par ID token — la CF vérifie que le uid du
  /// token correspond bien au compte supprimé.
  Future<String> deleteOwnAccount({
    required String userId,
    required String password,
  }) async {
    // Les utilisateurs normaux n'ont PAS de session Firebase Auth (login
    // téléphone+mot de passe vérifié dans Firestore). On ré-authentifie donc
    // par mot de passe, vérifié côté Cloud Function. Si une session Firebase
    // Auth existe (ex. inscription OTP récente), on joint aussi l'ID token.
    final headers = <String, String>{'Content-Type': 'application/json'};
    try {
      final fbUser = FirebaseAuth.instance.currentUser;
      if (fbUser != null && fbUser.uid == userId) {
        final token = await fbUser.getIdToken();
        if (token != null) headers['Authorization'] = 'Bearer $token';
      }
    } catch (_) {}
    final resp = await http
        .post(
          Uri.parse(
              'https://us-central1-immozone-d9a68.cloudfunctions.net/deleteUserAccount'),
          headers: headers,
          body: jsonEncode({
            'userId': userId,
            'selfDelete': true,
            'password': password,
          }),
        )
        .timeout(const Duration(seconds: 45));
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode == 200 && data['success'] == true) {
      return 'Votre compte et vos données ont été supprimés définitivement.';
    }
    throw Exception(data['error'] ?? 'La suppression a échoué. Réessayez.');
  }

  // ─── PROPERTIES ─────────────────────────────────────────────────────────────

  Map<String, dynamic> _propertyToFirestore(PropertyModel p) => {
    'id': p.id,
    'title': p.title,
    'description': p.description,
    'type': p.type,
    'transactionType': p.transactionType,
    'price': p.price,
    'currency': p.currency,
    'country': p.country,
    'province': p.province,
    'city': p.city,
    'commune': p.commune,
    'quartier': p.quartier,
    'address': p.address,
    'surface': p.surface,
    'bedrooms': p.bedrooms,
    'bathrooms': p.bathrooms,
    'floors': p.floors,
    'hasParking': p.hasParking,
    'hasWater': p.hasWater,
    'hasElectricity': p.hasElectricity,
    'amenities': p.amenities,
    'images': p.images,
    'mainImageIndex': p.mainImageIndex,
    'ownerId': p.ownerId,
    'ownerName': p.ownerName,
    'ownerPhone': p.ownerPhone,
    'ownerEmail': p.ownerEmail,
    'ownerWhatsApp': p.ownerWhatsApp,
    'ownerCategory': p.ownerCategory,
    'status': p.status,
    'isSold': p.isSold,
    'isRented': p.isRented,
    'createdAt': p.createdAt.toIso8601String(),
    'updatedAt': p.updatedAt?.toIso8601String(),
    'expiresAt': p.expiresAt?.toIso8601String(),
    // Publication directe : false tant qu'un admin n'a pas contrôlé l'annonce.
    // (withdrawReason / withdrawnAt ne sont écrits QUE par withdrawProperty.)
    'reviewed': p.reviewed,
    'views': p.views,
    'isFeatured': p.isFeatured,
    'boostEnd': p.boostEnd?.toIso8601String(),
    'boostType': p.boostType,
    'latitude': p.latitude,
    'longitude': p.longitude,
    'pricePerNight': p.pricePerNight,
    'numberOfBeds': p.numberOfBeds,
    'hasAirConditioning': p.hasAirConditioning,
    'hasBreakfast': p.hasBreakfast,
    'pricePerDay': p.pricePerDay,
    'capacity': p.capacity,
    'minLeaseDuration': p.minLeaseDuration,
    'garantieMois': p.garantieMois,
    'hasCommission': p.hasCommission,
    'commissionPct': p.commissionPct,
    'hasAscenseur': p.hasAscenseur,
    'hasCuisineEquipee': p.hasCuisineEquipee,
    'longueurM': p.longueurM,
    'largeurM': p.largeurM,
    // 🐛 FIX audit C3 : ces clés étaient calculées par les écrans mais jamais
    // persistées par le sérialiseur → QW4 (miniature) sans effet sur les
    // annonces créées/modifiées, et pricePeriod 'journalier' perdu (bug prix).
    'thumbnail': p.thumbnail,
    'pricePeriod': p.pricePeriod,
    'establishmentName': p.establishmentName,
  };

  // ── CACHE PROPERTIES (déduplication + TTL court) ─────────────────────
  // PERF : la collection properties (avec images base64) était téléchargée
  // 3-4 fois au démarrage (splash → loadAllProperties, accueil →
  // loadProperties, getPublicStats → getActiveProperties + getProperties).
  // Désormais : UNE seule requête partagée. Si un fetch est déjà en cours
  // (lancé pendant le splash), tous les appels suivants réutilisent la MÊME
  // future → les annonces commencent à charger PENDANT le spinner, pas après.
  List<PropertyModel>? _propsCache;
  DateTime? _propsCacheAt;
  Future<List<PropertyModel>>? _propsInflight;
  static const Duration _propsCacheTtl = Duration(seconds: 45);

  /// Invalide le cache annonces — appelé après toute écriture sur properties.
  void invalidatePropertiesCache() {
    _propsCache = null;
    _propsCacheAt = null;
  }

  /// Fetch UNIQUE de la collection properties, dédupliqué et mis en cache.
  Future<List<PropertyModel>> _fetchAllProperties({bool forceRefresh = false}) {
    final now = DateTime.now();
    if (!forceRefresh &&
        _propsCache != null &&
        _propsCacheAt != null &&
        now.difference(_propsCacheAt!) < _propsCacheTtl) {
      return Future.value(_propsCache!);
    }
    // Une requête identique est DÉJÀ en cours → la réutiliser (déduplication)
    final inflight = _propsInflight;
    if (inflight != null) return inflight;
    final future = () async {
      try {
        await _ensureFreshToken();
        final snap = await _propertiesCol.get();
        final list = snap.docs
            .map((d) => PropertyModel.fromMap(d.data() as Map<String, dynamic>))
            .toList();
        _propsCache = list;
        _propsCacheAt = DateTime.now();
        return list;
      } finally {
        _propsInflight = null;
      }
    }();
    _propsInflight = future;
    return future;
  }

  Future<List<PropertyModel>> getProperties({bool forceRefresh = false}) async {
    try {
      return List.of(await _fetchAllProperties(forceRefresh: forceRefresh));
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getProperties] Erreur: $e');
      return [];
    }
  }

  // ─── PAGINATION SERVEUR (Lot C anticipé) ───────────────────────────────────
  // Le flux public principal ne télécharge plus TOUTE la collection :
  // pages de [propertiesPageSize] docs triées createdAt DESC, curseur
  // startAfterDocument. Les chemins admin/historique gardent le fetch complet.
  static const int propertiesPageSize = 60;
  DocumentSnapshot? _pageCursor;
  bool _hasMorePages = true;

  /// True s'il reste potentiellement des annonces à charger côté serveur.
  bool get hasMoreProperties => _hasMorePages;

  /// Charge la page suivante (ou la première si [reset]) d'annonces brutes,
  /// triées createdAt DESC. Retourne [] en fin de collection ou sur erreur.
  Future<List<PropertyModel>> fetchPropertiesPage({bool reset = false}) async {
    if (reset) {
      _pageCursor = null;
      _hasMorePages = true;
    }
    if (!_hasMorePages) return [];
    try {
      await _ensureFreshToken();
      Query q = _propertiesCol
          .orderBy('createdAt', descending: true)
          .limit(propertiesPageSize);
      if (_pageCursor != null) q = q.startAfterDocument(_pageCursor!);
      final snap = await q.get();
      if (snap.docs.isNotEmpty) _pageCursor = snap.docs.last;
      _hasMorePages = snap.docs.length >= propertiesPageSize;
      return snap.docs
          .map((d) => PropertyModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.fetchPropertiesPage] Erreur: $e');
      // Ne pas fermer la pagination sur une erreur transitoire : le prochain
      // appel retentera la même page (curseur inchangé).
      return [];
    }
  }

  /// ⚡ PERF (phase 1) : première page lue depuis le CACHE LOCAL Firestore
  /// (persistance hors ligne, active par défaut sur Android/iOS) — aucun
  /// appel réseau, réponse en quelques ms. Sert à afficher l'accueil
  /// immédiatement avec les annonces de la session précédente ; la page
  /// serveur fraîche les remplace dès son arrivée. Ne touche PAS au curseur
  /// de pagination. Retourne [] si le cache est vide (premier lancement) ou
  /// sur web.
  Future<List<PropertyModel>> fetchCachedFirstPage() async {
    if (kIsWeb) return [];
    try {
      final snap = await _propertiesCol
          .orderBy('createdAt', descending: true)
          .limit(propertiesPageSize)
          .get(const GetOptions(source: Source.cache));
      return filterPublicVisible(snap.docs
          .map((d) => PropertyModel.fromMap(d.data() as Map<String, dynamic>))
          .toList());
    } catch (_) {
      return [];
    }
  }

  /// Filtre de visibilité PUBLIQUE (même logique que getActiveProperties) :
  /// actives non expirées (boostées d'abord) + vendues/occupées < 72 h.
  List<PropertyModel> filterPublicVisible(List<PropertyModel> all) {
    final now = DateTime.now();
    final boosted = all.where((p) =>
        p.status == 'Actif' && !p.isExpired && p.isBoostActive && !p.isSold && !p.isRented).toList();
    final normal = all.where((p) =>
        p.status == 'Actif' && !p.isExpired && !p.isBoostActive && !p.isSold && !p.isRented).toList();
    final soldOccupied = all.where((p) {
      if (!(p.isSold || p.isRented)) return false;
      if (p.updatedAt == null) return false;
      return now.difference(p.updatedAt!).inHours < AppConstants.soldAutoDeleteHours;
    }).toList();
    return [...boosted, ...normal, ...soldOccupied];
  }

  /// ── DÉMARRAGE PROGRESSIF ──────────────────────────────────────────────────
  /// Charge UNIQUEMENT la catégorie par défaut de l'accueil (Maison / Villa)
  /// pour afficher l'écran en quelques centaines de ms, même avec 10 000+
  /// annonces. La collection complète est ensuite chargée en arrière-plan.
  /// Requête mono-champ (type ==) → aucun index composite requis.
  Future<List<PropertyModel>> getPriorityProperties() async {
    try {
      final now = DateTime.now();
      await _ensureFreshToken();
      // ⚠️ FIX : inclure les types LEGACY ('Maison' sans « / Villa ») encore
      // présents en base — la requête stricte 'Maison / Villa' ne ramenait
      // qu'une seule annonce et l'accueil semblait vide.
      // Filet de sécurité : si whereIn échoue (réseau/première requête après
      // install), on retombe sur la requête d'égalité simple.
      QuerySnapshot snap;
      try {
        snap = await _propertiesCol
            .where('type', whereIn: ['Maison / Villa', 'Maison', 'Maison/Villa'])
            .get();
      } catch (_) {
        snap = await _propertiesCol
            .where('type', isEqualTo: 'Maison / Villa')
            .get();
      }
      final all = snap.docs
          .map((d) => PropertyModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      // Même logique de visibilité que getActiveProperties
      final boosted = all.where((p) =>
          p.status == 'Actif' && !p.isExpired && p.isBoostActive && !p.isSold && !p.isRented).toList();
      final normal = all.where((p) =>
          p.status == 'Actif' && !p.isExpired && !p.isBoostActive && !p.isSold && !p.isRented).toList();
      final soldOccupied = all.where((p) {
        if (!(p.isSold || p.isRented)) return false;
        if (p.updatedAt == null) return false;
        return now.difference(p.updatedAt!).inHours < AppConstants.soldAutoDeleteHours;
      }).toList();
      return enrichWithAvatars([...boosted, ...normal, ...soldOccupied]);
    } catch (_) {
      return [];
    }
  }

  Future<List<PropertyModel>> getActiveProperties(
      {bool forceRefresh = false}) async {
    try {
      final now = DateTime.now();
      final all = await _fetchAllProperties(forceRefresh: forceRefresh);

      // ⚠️ FIX expiration : les annonces dont expiresAt est dépassé (isExpired)
      // ne doivent JAMAIS apparaître dans les listes publiques.
      final boosted = all.where((p) =>
          p.status == 'Actif' && !p.isExpired && p.isBoostActive && !p.isSold && !p.isRented).toList();
      final normal = all.where((p) =>
          p.status == 'Actif' && !p.isExpired && !p.isBoostActive && !p.isSold && !p.isRented).toList();
      final soldOccupied = all.where((p) {
        if (!(p.isSold || p.isRented)) return false;
        if (p.updatedAt == null) return false;
        return now.difference(p.updatedAt!).inHours < AppConstants.soldAutoDeleteHours;
      }).toList();

      final merged = [...boosted, ...normal, ...soldOccupied];
      // Enrichir avec les avatars annonceurs (cache groupé, 1 requête/annonceur unique)
      return enrichWithAvatars(merged);
    } catch (_) {
      return [];
    }
  }

  Future<List<PropertyModel>> getUserProperties(String userId) async {
    try {
      final snap = await _propertiesCol
          .where('ownerId', isEqualTo: userId)
          .get();
      final list = snap.docs
          .map((d) => PropertyModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<List<PropertyModel>> getPendingProperties() async {
    try {
      final snap = await _propertiesCol
          .where('status', isEqualTo: 'En attente')
          .get();
      return snap.docs
          .map((d) => PropertyModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Stream TEMPS RÉEL du nombre d'annonces « En attente ».
  /// Utilisé pour le badge de notifications sur la bottom nav admin :
  /// le compteur se met à jour automatiquement dès qu'une annonce est
  /// soumise, approuvée ou rejetée — sans rafraîchissement manuel.
  Stream<int> pendingPropertiesCountStream() {
    return _propertiesCol
        .where('status', isEqualTo: 'En attente')
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  /// Annonces publiées directement, en ligne mais pas encore contrôlées par
  /// un admin (onglet « À vérifier »). Requête mono-champ → aucun index
  /// composite requis ; le statut est filtré côté client.
  Stream<int> toReviewCountStream() {
    return _propertiesCol
        .where('reviewed', isEqualTo: false)
        .snapshots()
        .map((snap) => snap.docs
            .where((d) => (d.data() as Map<String, dynamic>)['status'] == 'Actif')
            .length);
  }

  /// Badge « Réception » de l'admin : annonces à vérifier + renouvellements
  /// en attente de validation, mis à jour en temps réel.
  Stream<int> moderationCountStream() {
    late StreamController<int> controller;
    StreamSubscription<int>? subPending;
    StreamSubscription<int>? subReview;
    var pending = 0;
    var review = 0;
    controller = StreamController<int>(
      onListen: () {
        subPending = pendingPropertiesCountStream().listen((n) {
          pending = n;
          controller.add(pending + review);
        }, onError: controller.addError);
        subReview = toReviewCountStream().listen((n) {
          review = n;
          controller.add(pending + review);
        }, onError: controller.addError);
      },
      onCancel: () async {
        await subPending?.cancel();
        await subReview?.cancel();
      },
    );
    return controller.stream;
  }

  /// Contrôle admin d'une annonce publiée directement : RAS → elle reste en
  /// ligne et sort de l'onglet « À vérifier ».
  Future<void> markPropertyReviewed(String id) async {
    await _propertiesCol.doc(id).update({
      'reviewed': true,
      'reviewedAt': DateTime.now().toIso8601String(),
    });
    invalidatePropertiesCache();
  }

  /// Retrait admin d'une annonce EN LIGNE contraire aux règles.
  /// statut « Retiré » + motif, annonceur notifié. AUCUN remboursement
  /// (décision produit) et l'annonce ne peut pas être renouvelée.
  Future<void> withdrawProperty(String id, String reason) async {
    final now = DateTime.now();
    await _propertiesCol.doc(id).update({
      'status': 'Retiré',
      'reviewed': true,
      'withdrawReason': reason,
      'withdrawnAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
    });
    invalidatePropertiesCache();
    try {
      final snap = await _propertiesCol.doc(id).get();
      if (snap.exists) {
        final prop = PropertyModel.fromMap(snap.data() as Map<String, dynamic>);
        if (prop.ownerId.isNotEmpty) {
          await addNotification(AppNotification(
            id: 'notif_withdrawn_${prop.id}_${now.millisecondsSinceEpoch}',
            userId: prop.ownerId,
            type: 'retrait',
            title: 'Annonce retirée',
            body: 'Votre annonce "${prop.title}" a été retirée par l\'équipe '
                'ImmoZone car elle ne respecte pas nos règles de publication.\n'
                'Motif : $reason\n'
                'Ce retrait est définitif et non remboursable.',
            propertyId: prop.id,
            propertyTitle: prop.title,
            createdAt: now,
          ));
        }
      }
    } catch (_) {}
  }

  /// Récupère une annonce par son identifiant depuis Firestore.
  /// Effectue un accès direct au document (plus fiable que la liste
  /// pour les documents contenant de grandes images base64).
  Future<PropertyModel?> getPropertyById(String id) async {
    try {
      final snap = await _propertiesCol.doc(id).get();
      if (!snap.exists) return null;
      return PropertyModel.fromMap(snap.data() as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> addProperty(PropertyModel property) async {
    await _propertiesCol.doc(property.id).set(_propertyToFirestore(property));
    invalidatePropertiesCache();
  }

  Future<void> updateProperty(PropertyModel property) async {
    await _propertiesCol.doc(property.id)
        .set(_propertyToFirestore(property), SetOptions(merge: true));
    invalidatePropertiesCache();
  }

  Future<void> deleteProperty(String id) async {
    // Récupérer l'annonce pour notification avant suppression
    try {
      final snap = await _propertiesCol.doc(id).get();
      if (snap.exists) {
        final prop = PropertyModel.fromMap(snap.data() as Map<String, dynamic>);
        // Annonce jamais publiée (En attente/Rejetée) supprimée par l'admin →
        // restituer les crédits prélevés (le service n'a pas été rendu).
        // Une annonce Active/Vendue a consommé son service → pas de refund.
        if (prop.status == 'En attente' || prop.status == 'Rejeté') {
          try {
            await refundPublicationCredits(id);
          } catch (_) {}
        }
        if (prop.ownerId.isNotEmpty) {
          await notifyPropertyDeleted(prop);
        }
      }
    } catch (_) {}
    await _propertiesCol.doc(id).delete();
    // Nettoyage best-effort des photos Storage (évite les orphelins).
    // Ne bloque jamais la suppression si Storage échoue/indisponible.
    try {
      await StorageService().deletePropertyPhotos(id);
    } catch (_) {}
    invalidatePropertiesCache();
  }

  /// Suppression douce : marque status='Supprimé' + deletedAt, ne supprime pas de Firestore.
  /// La restauration est possible dans les 24 h.
  Future<void> softDeleteProperty(String id, String reason) async {
    final now = DateTime.now();
    // Récupérer l'annonce pour notification
    try {
      final snap = await _propertiesCol.doc(id).get();
      if (snap.exists) {
        final prop = PropertyModel.fromMap(snap.data() as Map<String, dynamic>);
        if (prop.ownerId.isNotEmpty) {
          await addNotification(AppNotification(
            id: 'notif_del_${prop.id}_${now.millisecondsSinceEpoch}',
            userId: prop.ownerId,
            type: 'suppression',
            title: 'Annonce supprimée',
            body: 'Votre annonce "${prop.title}" a été supprimée.\nMotif : $reason\nCette suppression est définitive et non remboursable.',
            propertyId: prop.id,
            propertyTitle: prop.title,
            createdAt: now,
          ));
        }
      }
    } catch (_) {}
    await _propertiesCol.doc(id).update({
      'status': 'Supprimé',
      'deletedAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
    });
    invalidatePropertiesCache();
  }

  /// Restaurer une annonce supprimée (dans les 24 h) → remet status='En attente'.
  Future<void> restoreProperty(String id) async {
    final now = DateTime.now();
    // Vérifier que deletedAt < 24 h
    final snap = await _propertiesCol.doc(id).get();
    if (!snap.exists) throw Exception('Annonce introuvable');
    final data = snap.data() as Map<String, dynamic>;
    final deletedAtStr = data['deletedAt'] as String?;
    if (deletedAtStr != null) {
      final deletedAt = DateTime.tryParse(deletedAtStr);
      if (deletedAt != null && now.difference(deletedAt).inHours >= 24) {
        throw Exception('Délai de restauration de 24 h dépassé');
      }
    }
    await _propertiesCol.doc(id).update({
      'status': 'En attente',
      'deletedAt': null,
      'updatedAt': now.toIso8601String(),
    });
    invalidatePropertiesCache();
    // Notifier l'annonceur
    try {
      final prop = PropertyModel.fromMap(data);
      if (prop.ownerId.isNotEmpty) {
        await addNotification(AppNotification(
          id: 'notif_restore_${prop.id}_${now.millisecondsSinceEpoch}',
          userId: prop.ownerId,
          type: 'restauration',
          title: 'Annonce restaurée',
          body: 'Votre annonce "${prop.title}" a été restaurée et est à nouveau en cours de révision.',
          propertyId: prop.id,
          propertyTitle: prop.title,
          createdAt: now,
        ));
      }
    } catch (_) {}
  }

  /// ⚠️ CHEMIN D'ACTIVATION UNIQUE — toute activation d'annonce DOIT passer ici.
  /// Quand status = 'Actif', expiresAt est TOUJOURS défini/réparé dans la MÊME
  /// écriture Firestore (atomique — plus de race condition, plus d'annonce
  /// "immortelle" sans date d'expiration).
  Future<void> updatePropertyStatus(String id, String status) async {
    final now = DateTime.now();
    final update = <String, dynamic>{
      'status': status,
      'updatedAt': now.toIso8601String(),
    };

    PropertyModel? prop;
    Map<String, dynamic> rawData = {};
    try {
      final snap = await _propertiesCol.doc(id).get();
      if (snap.exists) {
        rawData = snap.data() as Map<String, dynamic>;
        prop = PropertyModel.fromMap(rawData);
      }
    } catch (_) {}

    // ── RÈGLE 24H ── Une annonce REJETÉE ne peut être ré-approuvée que dans
    // les 24 h suivant le rejet. Au-delà, l'annonceur doit soumettre à nouveau.
    if (status == 'Actif' && prop != null && prop.status == 'Rejeté') {
      final rejectedAtStr = (rawData['rejectedAt'] ?? rawData['updatedAt']) as String?;
      final rejectedAt = rejectedAtStr != null ? DateTime.tryParse(rejectedAtStr) : null;
      if (rejectedAt != null) {
        final hours = now.difference(rejectedAt).inHours;
        if (hours >= 24) {
          throw Exception(
              'Ré-approbation impossible : cette annonce a été rejetée il y a '
              '${hours}h (limite 24h). L\'annonceur doit soumettre une nouvelle annonce.');
        }
      }
    }

    // Horodater le rejet → base de la fenêtre de ré-approbation de 24 h
    if (status == 'Rejeté') {
      update['rejectedAt'] = now.toIso8601String();
    }

    if (status == 'Actif') {
      // Activation par un admin (renouvellement validé, réactivation) :
      // l'annonce est de fait contrôlée.
      update['reviewed'] = true;
      final days =
          (systemSettings['announcement_validity_days'] as num?)?.toInt() ?? 30;
      final existing = prop?.expiresAt;
      // expiresAt absent OU déjà dépassé → (re)démarrer la validité de [days] jours
      if (existing == null || existing.isBefore(now)) {
        update['expiresAt'] = now.add(Duration(days: days)).toIso8601String();
        // ── BLINDAGE DATE ── L'annonce était expirée (ou sans date) et
        // redevient active : sa date d'affichage (createdAt) doit refléter
        // cette remise en ligne. renewProperty() le fait déjà dans le flux
        // nominal ; ceci couvre TOUT autre chemin d'activation (réactivation
        // admin directe, données legacy, etc.). On ne touche PAS createdAt
        // pour une simple approbation d'annonce encore dans sa fenêtre.
        final wasExpired = existing != null && existing.isBefore(now);
        if (wasExpired) {
          update['createdAt'] = now.toIso8601String();
        }
      }
    }

    // Écriture UNIQUE et atomique : statut + date d'expiration ensemble
    await _propertiesCol.doc(id).update(update);
    invalidatePropertiesCache();

    // Notifier l'annonceur si l'annonce vient d'être approuvée
    if (status == 'Actif' && prop != null && prop.ownerId.isNotEmpty) {
      try {
        await notifyPropertyApproved(prop);
      } catch (_) {}

      // ── RÉAPPROBATION après rejet remboursé → RE-PRÉLEVER ──────────────
      // Sinon l'annonceur garderait les crédits restitués ET l'annonce en ligne.
      try {
        final freshSnap = await _propertiesCol.doc(id).get();
        final fresh = freshSnap.data() as Map<String, dynamic>? ?? {};
        if (fresh['creditsRefunded'] == true) {
          final charge = await consumePublicationRight(prop.ownerId,
              commune: prop.commune, transactionType: prop.transactionType);
          await _propertiesCol.doc(id).update({
            'creditsRefunded': false,
            'chargeType': charge['type'],
            'chargeCredits': charge['credits'] ?? 0,
            if (charge['quotaId'] != null) 'chargeQuotaId': charge['quotaId'],
          });
        }
      } catch (e) {
        if (kDebugMode) debugPrint('re-charge on reapprove error: $e');
      }
    }

    // ── REJET → restituer les crédits prélevés à la publication ────────────
    // (idempotent — flag creditsRefunded, jamais de double restitution)
    if (status == 'Rejeté') {
      try {
        await refundPublicationCredits(id);
      } catch (e) {
        if (kDebugMode) debugPrint('refund on reject error: $e');
      }
    }
  }

  /// Renouvelle une annonce expirée : remet le statut à 'En attente'.
  /// ⚠️ expiresAt N'EST PAS repoussé ici — il le sera à l'APPROBATION admin
  /// (updatePropertyStatus('Actif') répare toute date dépassée : now + validité).
  /// Ainsi, en cas de REJET, l'annonce redevient automatiquement "Expirée"
  /// (statut initial) et peut être renouvelée à nouveau.
  Future<void> renewProperty(String id, {int days = 30}) async {
    final now = DateTime.now();
    await _propertiesCol.doc(id).update({
      'status': 'En attente',
      'renewalRequestedAt': now.toIso8601String(),
      // Renouvellement = republication → la date de l'annonce est REMISE À JOUR
      // (affichée sur la carte et la page de détail, réouvre la fenêtre
      // de modification 24h, remonte l'annonce dans les tris par date)
      'createdAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
    });
    invalidatePropertiesCache();
  }

  /// Incrémente atomiquement le compteur de vues d'une annonce.
  /// ⚡ FIX audit v3 : AUCUNE relecture du document — FieldValue.increment
  /// suffit, l'écran affiche déjà la valeur optimiste (+1). 0 lecture.
  Future<void> incrementPropertyViews(String propertyId) async {
    try {
      // update() atomique — échoue si le doc n'existe pas
      await _propertiesCol.doc(propertyId).update({
        'views': FieldValue.increment(1),
      });
    } catch (e) {
      if (kDebugMode) debugPrint('[Views] increment failed for $propertyId: $e');
      // set merge en secours (crée le champ si update a échoué)
      try {
        await _propertiesCol
            .doc(propertyId)
            .set({'views': FieldValue.increment(1)}, SetOptions(merge: true));
      } catch (_) {}
    }
  }

  Future<void> markPropertySoldOrRented(String id,
      {bool sold = false, bool rented = false}) async {
    await _propertiesCol.doc(id).update({
      'isSold': sold,
      'isRented': rented,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    invalidatePropertiesCache();
  }

  Future<int> clearSoldAndRentedProperties() async {
    try {
      final snap = await _propertiesCol
          .where('isSold', isEqualTo: true)
          .get();
      final snap2 = await _propertiesCol
          .where('isRented', isEqualTo: true)
          .get();
      final ids = <String>{
        ...snap.docs.map((d) => d.id),
        ...snap2.docs.map((d) => d.id),
      };
      for (final id in ids) {
        await _propertiesCol.doc(id).delete();
      }
      invalidatePropertiesCache();
      return ids.length;
    } catch (_) {
      return 0;
    }
  }

  /// Active le boost sur une annonce.
  /// [boostLevel] : 1=Standard, 2=Premium, 3=VIP
  /// [days]       : durée en jours (7, 15 ou 30)
  Future<void> boostProperty(String id, {
    required int boostLevel,
    required int days,
  }) async {
    final boostType = days <= 7 ? 'semaine' : days <= 15 ? '15jours' : 'mois';
    await _propertiesCol.doc(id).update({
      'isFeatured': true,
      'boostLevel': boostLevel,
      'boostEnd': DateTime.now().add(Duration(days: days)).toIso8601String(),
      'boostType': boostType,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    invalidatePropertiesCache();
  }

  /// Retire le boost d'une annonce.
  Future<void> removeBoost(String id) async {
    await _propertiesCol.doc(id).update({
      'isFeatured': false,
      'boostLevel': 0,
      'boostEnd': null,
      'boostType': null,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    invalidatePropertiesCache();
  }

  // ─── QUOTAS ─────────────────────────────────────────────────────────────────

  Future<QuotaModel> getCurrentQuota(String userId) async {
    // Quota de bienvenue unique (non mensuel) : year=0, month=0
    // Une fois attribué, jamais réinitialisé.
    try {
      final snap = await _quotasCol
          .where('userId', isEqualTo: userId)
          .where('year', isEqualTo: 0)
          .where('month', isEqualTo: 0)
          .limit(1)
          .get();
      if (snap.docs.isNotEmpty) {
        return QuotaModel.fromMap(snap.docs.first.data() as Map<String, dynamic>);
      }
    } catch (_) {}

    // Créer le quota de bienvenue une seule fois — lit les réglages admin
    final settings  = await _getSettings();
    final quotaCount = (settings['free_quota_count'] as num?)?.toInt() ?? 3;
    final quotaDays  = (settings['free_quota_days']  as num?)?.toInt() ?? 30;
    final welcomeQuota = QuotaModel(
      id: 'quota_${userId}_welcome',
      userId: userId,
      year: 0,   // marqueur «quota unique à vie»
      month: 0,
      freeQuota: quotaCount,
      usedFreeQuota: 0,
      resetDate: DateTime.now().add(Duration(days: quotaDays * quotaCount + 365)),
    );
    await _quotasCol.doc(welcomeQuota.id).set(welcomeQuota.toMap());
    return welcomeQuota;
  }

  Future<void> consumeFreeQuota(String userId) async {
    // Consomme une unité du quota de bienvenue unique (year=0, month=0)
    try {
      final snap = await _quotasCol
          .where('userId', isEqualTo: userId)
          .where('year', isEqualTo: 0)
          .where('month', isEqualTo: 0)
          .limit(1)
          .get();
      if (snap.docs.isNotEmpty) {
        final q = QuotaModel.fromMap(snap.docs.first.data() as Map<String, dynamic>);
        await _quotasCol.doc(q.id).update({'usedFreeQuota': q.usedFreeQuota + 1});
      }
    } catch (_) {}
  }

  // ─── CRÉDITS ────────────────────────────────────────────────────────────────

  static const int creditsPerDollar = 10;

  Future<List<CreditModel>> getUserCredits(String userId) async {
    try {
      final snap = await _creditsCol
          .where('userId', isEqualTo: userId)
          .get();
      final all = snap.docs
          .map((d) => CreditModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      return all.where((c) => c.hasCredits).toList();
    } catch (_) {
      return [];
    }
  }

  Future<int> getUserAvailableCredits(String userId) async {
    final credits = await getUserCredits(userId);
    return credits.fold<int>(0, (sum, c) => sum + c.remaining);
  }

  Future<void> addCredit(CreditModel credit) async {
    // Crédits payants (paiement_*, admin_manuel, promo_admin) → pas d'expiration
    // Quota gratuit mensuel → expiration 30 jours (cycle mensuel)
    final isPaidCredit = !credit.source.startsWith('quota_');
    final creditWithExpiry = (credit.expiresAt == null && !isPaidCredit)
        ? credit.copyWith(
            expiresAt: credit.createdAt.add(const Duration(days: 30)))
        : credit; // crédits payants : on garde expiresAt null = pas d'expiration
    await _creditsCol.doc(creditWithExpiry.id).set(creditWithExpiry.toMap());
  }

  Future<void> consumeCredits(String userId, int amount) async {
    int toConsume = amount;
    final credits = await getUserCredits(userId);
    for (final credit in credits) {
      if (toConsume <= 0) break;
      final use = credit.remaining >= toConsume ? toConsume : credit.remaining;
      await _creditsCol.doc(credit.id).update({'remaining': credit.remaining - use});
      toConsume -= use;
    }
  }

  Future<void> consumeCredit(String userId) => consumeCredits(userId, 1);

  // ─── NOTIFICATIONS ───────────────────────────────────────────────────────────

  Future<List<AppNotification>> getNotificationsForUser(String userId) async {
    try {
      final snap = await _notificationsCol
          .where('userId', isEqualTo: userId)
          .get();
      final list = snap.docs
          .map((d) => AppNotification.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<int> getUnreadNotificationCount(String userId) async {
    final notifs = await getNotificationsForUser(userId);
    return notifs.where((n) => !n.isRead).length;
  }

  /// Stream TEMPS RÉEL du nombre de notifications non lues.
  /// Firestore pousse instantanément chaque changement (nouvelle notification,
  /// marquage lu...) sans que l'app ait besoin de re-poller — supprime le
  /// retard de transmission constaté après approbation d'une publication.
  /// (Deux filtres d'égalité → pas d'index composite requis.)
  Stream<int> unreadNotificationCountStream(String userId) {
    return _notificationsCol
        .where('userId', isEqualTo: userId)
        .where('isRead', isEqualTo: false)
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  Future<void> addNotification(AppNotification notif) async {
    await _notificationsCol.doc(notif.id).set(notif.toMap());
  }

  /// Récupère toutes les notifications (tous utilisateurs) — Admin Service Client
  Future<List<AppNotification>> getGlobalNotifications() async {
    try {
      final snap = await _notificationsCol.get();
      final list = snap.docs
          .map((d) => AppNotification.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> markNotificationRead(String notifId) async {
    await _notificationsCol.doc(notifId).update({'isRead': true});
  }

  Future<void> deleteNotification(String notifId) async {
    await _notificationsCol.doc(notifId).delete();
  }

  Future<void> markAllNotificationsRead(String userId) async {
    final snap = await _notificationsCol
        .where('userId', isEqualTo: userId)
        .where('isRead', isEqualTo: false)
        .get();
    for (final doc in snap.docs) {
      await doc.reference.update({'isRead': true});
    }
  }

  Future<void> notifyPropertyApproved(PropertyModel prop) async {
    await addNotification(AppNotification(
      id: 'notif_approved_${prop.id}_${DateTime.now().millisecondsSinceEpoch}',
      userId: prop.ownerId,
      type: 'approbation',
      title: 'Annonce approuvée et en ligne !',
      body: 'Félicitations ! Votre annonce "${prop.title}" a été approuvée par notre équipe et est maintenant visible en ligne.',
      propertyId: prop.id,
      propertyTitle: prop.title,
      createdAt: DateTime.now(),
    ));
  }

  Future<void> notifyPropertyRejected(PropertyModel prop, String reason) async {
    await addNotification(AppNotification(
      id: 'notif_rej_${prop.id}_${DateTime.now().millisecondsSinceEpoch}',
      userId: prop.ownerId,
      type: 'rejet',
      title: 'Annonce rejetée',
      body: 'Votre annonce "${prop.title}" a été rejetée.\nMotif : $reason',
      propertyId: prop.id,
      propertyTitle: prop.title,
      createdAt: DateTime.now(),
    ));
  }

  Future<void> notifyPropertyDeleted(PropertyModel prop) async {
    await addNotification(AppNotification(
      id: 'notif_del_${prop.id}_${DateTime.now().millisecondsSinceEpoch}',
      userId: prop.ownerId,
      type: 'suppression',
      title: 'Annonce supprimée',
      body: 'Votre annonce "${prop.title}" a été supprimée par l\'administrateur.',
      propertyId: prop.id,
      propertyTitle: prop.title,
      createdAt: DateTime.now(),
    ));
  }

  // ─── ZONES GÉOGRAPHIQUES ─────────────────────────────────────────────────────

  Map<String, dynamic> get geographicZones {
    final raw = _prefs?.getString('zones_cache');
    if (raw != null) {
      try { return Map<String, dynamic>.from(jsonDecode(raw)); } catch (_) {}
    }
    return {};
  }

  Future<void> saveGeographicZones(Map<String, dynamic> zones) async {
    await _zonesDoc.set(zones);
    await _prefs?.setString('zones_cache', jsonEncode(zones));
  }

  Future<void> refreshZonesCache() async {
    try {
      final snap = await _zonesDoc.get();
      if (snap.exists) {
        final data = snap.data() as Map<String, dynamic>;
        await _prefs?.setString('zones_cache', jsonEncode(data));
      }
    } catch (_) {}
  }

  // ── Zones config (unites par zone) ──────────────────────────────────────────

  Map<String, dynamic> get zonesConfig {
    final raw = _prefs?.getString('zones_config_cache');
    if (raw != null) {
      try { return Map<String, dynamic>.from(jsonDecode(raw)); } catch (_) {}
    }
    return {};
  }

  Future<void> saveZonesConfig(Map<String, dynamic> config) async {
    await _zonesConfigDoc.set(config);
    await _prefs?.setString('zones_config_cache', jsonEncode(config));
  }

  Future<void> refreshZonesConfigCache() async {
    try {
      final snap = await _zonesConfigDoc.get();
      if (snap.exists) {
        final data = snap.data() as Map<String, dynamic>;
        await _prefs?.setString('zones_config_cache', jsonEncode(data));
      }
    } catch (_) {}
  }

  // Retourne le nombre d'unites pour une commune
  // Nouveau format : commune -> { zone: 'Standard' } + zones_config -> { Standard: { units: 1 } }
  // Ancien format  : commune -> { credits: 3, standing: 'Premium' }
  //
  /// Retourne le nombre d'unites requis pour publier dans [commune] pendant [days] jours.
  /// [days] doit etre 7, 15 ou 30 (defaut = 30).
  /// [transactionType] : 'Location' (defaut) ou 'Vente'.
  ///   Pour 'Vente', les unites Location sont multiplies par le coefficient vente
  ///   configure dans la zone (champ 'vente_coefficient', defaut = 2.0).
  int getCreditsForCommune(String commune,
      {int days = 30, String transactionType = 'Location'}) {
    final zones = geographicZones;
    final cfg   = zonesConfig;

    // Cle de la duree : 'units_7d' | 'units_15d' | 'units_30d'
    final dKey = days == 7 ? 'units_7d' : days == 15 ? 'units_15d' : 'units_30d';

    // Defaults par zone si pas encore configure
    const Map<String, Map<int, int>> fallbackDurations = {
      'Standard':      {7: 1,  15: 2,  30: 3},
      'Intermediaire': {7: 3,  15: 5,  30: 8},
      'Premium':       {7: 5,  15: 8,  30: 12},
      'Luxe':          {7: 10, 15: 15, 30: 20},
    };

    int baseUnits;

    if (zones.containsKey(commune)) {
      final data = zones[commune] as Map<String, dynamic>;
      // Nouveau format : via zone
      if (data.containsKey('zone')) {
        final zoneName = data['zone'] as String? ?? 'Standard';
        if (cfg.containsKey(zoneName)) {
          final zoneCfg = cfg[zoneName];
          if (zoneCfg is Map && zoneCfg.containsKey(dKey)) {
            baseUnits = (zoneCfg[dKey] as num?)?.toInt() ?? 1;
          } else if (zoneCfg is Map && zoneCfg.containsKey('units')) {
            // Ancien format (un seul 'units') — compatibilite
            baseUnits = (zoneCfg['units'] as num?)?.toInt() ?? 1;
          } else {
            baseUnits = fallbackDurations[zoneName]?[days] ?? 1;
          }

          // Appliquer le coefficient vente si applicable
          if (transactionType == 'Vente' && zoneCfg is Map) {
            final coeff = (zoneCfg['vente_coefficient'] as num?)?.toDouble() ?? 2.0;
            return (baseUnits * coeff).round();
          }
          return baseUnits;
        }
        baseUnits = fallbackDurations[zoneName]?[days] ?? 1;
        if (transactionType == 'Vente') {
          return (baseUnits * 2.0).round(); // coefficient defaut
        }
        return baseUnits;
      }
      // Ancien format : credits direct
      if (data.containsKey('credits')) {
        baseUnits = (data['credits'] as num?)?.toInt() ?? 1;
        if (transactionType == 'Vente') {
          return (baseUnits * 2.0).round();
        }
        return baseUnits;
      }
    }

    // Commune non configuree -> zone Standard par defaut
    if (cfg.containsKey('Standard')) {
      final stdCfg = cfg['Standard'];
      if (stdCfg is Map && stdCfg.containsKey(dKey)) {
        baseUnits = (stdCfg[dKey] as num?)?.toInt() ?? 1;
        if (transactionType == 'Vente') {
          final coeff = (stdCfg['vente_coefficient'] as num?)?.toDouble() ?? 2.0;
          return (baseUnits * coeff).round();
        }
        return baseUnits;
      }
    }
    baseUnits = fallbackDurations['Standard']?[days] ?? 1;
    if (transactionType == 'Vente') {
      return (baseUnits * 2.0).round();
    }
    return baseUnits;
  }

  String getZoneStanding(String commune) {
    final zones = geographicZones;
    if (zones.containsKey(commune)) {
      final data = zones[commune] as Map<String, dynamic>;
      // Nouveau format
      if (data.containsKey('zone')) return data['zone'] as String? ?? 'Standard';
      // Ancien format
      if (data.containsKey('standing')) return data['standing'] as String? ?? 'Standard';
    }
    return 'Standard';
  }

  // ─── MESSAGES ───────────────────────────────────────────────────────────────

  Future<List<MessageModel>> getMessages() async {
    try {
      await _ensureFreshToken();
      final snap = await _messagesCol.get();
      return snap.docs
          .map((d) => MessageModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getMessages] Erreur: $e');
      return [];
    }
  }

  /// Exécute une requête messages triée createdAt DESC (les N PLUS RÉCENTS).
  /// ⚠️ FIX audit v3 : limit() sans orderBy renvoyait les plus ANCIENS
  /// (IDs msg_<ms> → ordre naturel croissant) — au-delà de la limite, les
  /// messages RÉCENTS disparaissaient. Fallback sans orderBy si l'index
  /// composite n'est pas encore déployé (transition).
  Future<QuerySnapshot> _msgQuery(Query base, int limit) async {
    try {
      return await base
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get();
    } catch (_) {
      // Index composite absent → ancien comportement (mieux que rien)
      return base.limit(limit).get();
    }
  }

  Future<List<MessageModel>> getConversation(String u1, String u2) async {
    try {
      // ⚡ FIX audit C4 : requêtes ciblées au lieu de lire TOUTE la collection
      // messages de la plateforme (confidentialité + coût O(total messages)).
      // Tri serveur createdAt DESC → on garde les 300 plus RÉCENTS de chaque
      // sens, puis tri chronologique croissant pour l'affichage.
      final snaps = await Future.wait([
        _msgQuery(
            _messagesCol
                .where('senderId', isEqualTo: u1)
                .where('receiverId', isEqualTo: u2),
            300),
        _msgQuery(
            _messagesCol
                .where('senderId', isEqualTo: u2)
                .where('receiverId', isEqualTo: u1),
            300),
      ]);
      final all = <MessageModel>[
        for (final s in snaps)
          ...s.docs.map(
              (d) => MessageModel.fromMap(d.data() as Map<String, dynamic>)),
      ];
      all.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return all;
    } catch (_) {
      return [];
    }
  }

  Future<void> sendMessage(MessageModel message) async {
    await _messagesCol.doc(message.id).set(message.toMap());
  }

  // ─── FAVORIS (local uniquement) ──────────────────────────────────────────────

  Future<List<String>> getFavorites() async =>
      _prefs?.getStringList(AppConstants.keyFavorites) ?? [];

  Future<void> toggleFavorite(String propertyId) async {
    final favs = await getFavorites();
    if (favs.contains(propertyId)) {
      favs.remove(propertyId);
    } else {
      favs.add(propertyId);
    }
    await _prefs?.setStringList(AppConstants.keyFavorites, favs);
  }

  Future<bool> isFavorite(String propertyId) async =>
      (await getFavorites()).contains(propertyId);

  // ─── STATS PUBLIQUES ────────────────────────────────────────────────────────

  /// ⚡ LOT B (F7) : les stats sont désormais AGRÉGÉES CÔTÉ SERVEUR dans le
  /// document config/public_stats (maintenu par la Cloud Function à chaque
  /// écriture sur properties + recalcul horaire). → 1 SEULE lecture Firestore
  /// au lieu de télécharger toute la collection.
  /// Fallback : si le doc n'existe pas encore (CF pas déployée) ou est
  /// illisible, on recalcule côté client comme avant.
  Future<Map<String, dynamic>> getPublicStats({bool forceRefresh = false}) async {
    // ── Voie rapide : document agrégé serveur (1 lecture) ──────────────────
    try {
      final snap = await _db.collection('config').doc('public_stats').get();
      if (snap.exists) {
        final data = snap.data();
        // Sanity check : le doc doit contenir la clé pivot totalActif
        if (data != null && data.containsKey('totalActif')) {
          return Map<String, dynamic>.from(data)..remove('updatedAt');
        }
      }
    } catch (_) {
      // Doc inaccessible → fallback calcul client ci-dessous
    }

    // ── Fallback : calcul côté client (comportement historique) ────────────
    final active = await getActiveProperties(forceRefresh: forceRefresh);
    final all    = await getProperties(forceRefresh: forceRefresh);
    final now    = DateTime.now();

    // ⚠️ getActiveProperties() inclut volontairement les biens vendus/occupés
    // < 72h (pour affichage avec badge). Pour les DISPONIBILITÉS, on doit les
    // exclure strictement : un bien marqué vendu/loué n'est PLUS disponible.
    final props = active.where((p) => !p.isSold && !p.isRented).toList();

    // Annonces fermées dans les 3 derniers jours (72h) — vendues ou louées/occupées
    final recentes = all.where((p) {
      if (!(p.isSold || p.isRented)) return false;
      if (p.updatedAt == null) return false;
      return now.difference(p.updatedAt!).inHours < 72; // 3 jours
    }).toList();

    return {
      // ── Disponibilités (annonces actives NON vendues/occupées) ─────────────
      'maisonVente':       props.where((p) => p.type == 'Maison / Villa' && p.transactionType == 'Vente').length,
      'maisonLocation':    props.where((p) => p.type == 'Maison / Villa' && p.transactionType == 'Location').length,
      'appartVente':       props.where((p) => p.type.contains('Appartement') && p.transactionType == 'Vente').length,
      'appartLocation':    props.where((p) => p.type.contains('Appartement') && p.transactionType == 'Location').length,
      'bureauLocation':    props.where((p) => p.type == 'Bureau' && p.transactionType == 'Location').length,
      'bureauVente':       props.where((p) => p.type == 'Bureau' && p.transactionType == 'Vente').length,
      'propCommerciale':   props.where((p) => p.type.toLowerCase().contains('commerciale')).length,
      'propIndustrielle':  props.where((p) => p.type.toLowerCase().contains('industrielle')).length,
      'terrainDispo':      props.where((p) => p.type.contains('Terrain')).length,
      'concessionDispo':   props.where((p) => p.type == 'Concession').length,
      'chambreHotel':      props.where((p) => p.type.contains('h\u00f4tel') || p.type.contains('hotel')).length,
      'salleFetes':        props.where((p) => p.type.toLowerCase().contains('salle de f')).length,
      'sallePolyvalente':  props.where((p) => p.type == 'Salle polyvalente').length,
      'espaceFuneraire':   props.where((p) => p.type.contains('Fun\u00e9r') || p.type.contains('Funer')).length,
      'totalActif':        props.length,

      // ── Historique 3 jours (72h) — miroir COMPLET des cat\u00e9gories actives ───
      'hist72_maisonVendue':        recentes.where((p) => p.type == 'Maison / Villa' && p.isSold).length,
      'hist72_maisonOccupee':       recentes.where((p) => p.type == 'Maison / Villa' && p.isRented).length,
      'hist72_appartVendu':         recentes.where((p) => p.type.contains('Appartement') && p.isSold).length,
      'hist72_appartOccupe':        recentes.where((p) => p.type.contains('Appartement') && p.isRented).length,
      'hist72_bureauVendu':         recentes.where((p) => p.type == 'Bureau' && p.isSold).length,
      'hist72_bureauOccupe':        recentes.where((p) => p.type == 'Bureau' && p.isRented).length,
      'hist72_propCommerciale':     recentes.where((p) => p.type.toLowerCase().contains('commerciale')).length,
      'hist72_propIndustrielle':    recentes.where((p) => p.type.toLowerCase().contains('industrielle')).length,
      'hist72_terrainVendu':        recentes.where((p) => p.type.contains('Terrain')).length,
      'hist72_concessionVendue':    recentes.where((p) => p.type == 'Concession').length,
      'hist72_chambreHotel':        recentes.where((p) => p.type.contains('h\u00f4tel') || p.type.contains('hotel')).length,
      'hist72_salleFetes':          recentes.where((p) => p.type.toLowerCase().contains('salle de f')).length,
      'hist72_sallePolyvalente':    recentes.where((p) => p.type == 'Salle polyvalente').length,
      'hist72_espaceFuneraire':     recentes.where((p) => p.type.contains('Fun\u00e9r') || p.type.contains('Funer')).length,
      'hist72_total':               recentes.length,
    };
  }

  // ─── PAIEMENTS ──────────────────────────────────────────────────────────────

  Future<List<PaymentModel>> getPayments() async {
    try {
      await _ensureFreshToken();
      final snap = await _paymentsCol.get();
      return snap.docs
          .map((d) => PaymentModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getPayments] Erreur: $e');
      return [];
    }
  }

  Future<List<PaymentModel>> getUserPayments(String userId) async {
    try {
      final snap = await _paymentsCol
          .where('userId', isEqualTo: userId)
          .get();
      return snap.docs
          .map((d) => PaymentModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> addPayment(PaymentModel payment) async {
    await _paymentsCol.doc(payment.id).set(payment.toMap());
  }

  Future<void> confirmPayment(String paymentId) async {
    await _paymentsCol.doc(paymentId).update({
      'status': 'confirmed',
      'confirmedAt': DateTime.now().toIso8601String(),
      'isConfirmed': true,
    });
    // Appliquer la commission de parrainage user (1ère recharge seulement)
    try {
      final payDoc = await _paymentsCol.doc(paymentId).get();
      if (payDoc.exists) {
        final data = payDoc.data() as Map<String, dynamic>;
        final filleulId = data['userId'] as String?;
        final creditsQty = data['creditsQty'] as int? ?? 0;
        if (filleulId != null && creditsQty > 0) {
          await applyUserReferralCommission(
            filleulId: filleulId,
            creditsQty: creditsQty,
            paymentId: paymentId,
          );
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[confirmPayment] parrainage check error: $e');
    }
  }

  Future<void> rejectPayment(String paymentId) async {
    await _paymentsCol.doc(paymentId).update({'status': 'rejected'});
  }

  // ─── SIGNALEMENTS ───────────────────────────────────────────────────────────

  Future<List<ReportModel>> getPendingReports() async {
    try {
      final snap = await _reportsCol
          .where('status', isEqualTo: 'pending')
          .get();
      return snap.docs
          .map((d) => ReportModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> addReport(ReportModel report) async {
    await _reportsCol.doc(report.id).set(report.toMap());
  }

  Future<void> resolveReport(String reportId) async {
    await _reportsCol.doc(reportId).update({'status': 'resolved'});
  }

  // ─── LOGS AUDIT ─────────────────────────────────────────────────────────────
  // Note: getAuditLogs() with optional limit is defined below near end of file.

  // ─── CONFIG PACKS & PAIEMENTS ────────────────────────────────────────────────

  List<Map<String, dynamic>> get paymentMethods {
    // Build App Store : aucun moyen de paiement externe — const → le reste
    // du getter (et les chaînes des défauts) est éliminé du binaire.
    if (AppConstants.appStoreBuild || AppConstants.isIosNative) return const [];
    final raw = _prefs?.getString('payment_methods_cache');
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;
        return list.cast<Map<String, dynamic>>();
      } catch (_) {}
    }
    return _defaultPaymentMethods();
  }

  List<Map<String, dynamic>> _defaultPaymentMethods() => [
    {'id': 'pm_1', 'name': 'M-Pesa (Vodacom)', 'number': '+243 81 000 0001', 'icon': 'mpesa', 'active': true},
    {'id': 'pm_2', 'name': 'Orange Money', 'number': '+243 84 000 0002', 'icon': 'orange', 'active': true},
    {'id': 'pm_3', 'name': 'Airtel Money', 'number': '+243 99 000 0003', 'icon': 'airtel', 'active': true},
  ];

  Future<void> savePaymentMethods(List<Map<String, dynamic>> methods) async {
    await _paymentMethodsDoc.set({'methods': methods});
    await _prefs?.setString('payment_methods_cache', jsonEncode(methods));
  }

  /// Rafraîchit les moyens de paiement depuis Firestore et met à jour le cache.
  Future<void> refreshPaymentMethodsFromFirestore() async {
    try {
      final snap = await _paymentMethodsDoc.get();
      if (snap.exists) {
        final data = snap.data() as Map<String, dynamic>?;
        final list = data?['methods'] as List?;
        if (list != null) {
          final methods = list.cast<Map<String, dynamic>>();
          await _prefs?.setString('payment_methods_cache', jsonEncode(methods));
        }
      }
    } catch (_) {
      // Utilise le cache existant en cas d'échec réseau
    }
  }

  List<Map<String, dynamic>> get subscriptionPacks {
    final raw = _prefs?.getString('packs_cache');
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;
        return list.cast<Map<String, dynamic>>();
      } catch (_) {}
    }
    return _defaultPacks();
  }

  List<Map<String, dynamic>> _defaultPacks() => [
    {'id': 'credits_10', 'name': 'Recharge 100 crédits', 'qty': 100, 'price': 10.0, 'currency': 'USD', 'active': true, 'type': 'credits', 'productType': 'souscription_credits_10', 'description': '10 \$ = 100 crédits'},
    {'id': 'credits_5',  'name': 'Recharge 50 crédits',  'qty': 50,  'price': 5.0,  'currency': 'USD', 'active': true, 'type': 'credits', 'productType': 'souscription_credits_5',  'description': '5 \$ = 50 crédits'},
    {'id': 'credits_20', 'name': 'Recharge 200 crédits', 'qty': 200, 'price': 20.0, 'currency': 'USD', 'active': true, 'type': 'credits', 'productType': 'souscription_credits_20', 'description': '20 \$ = 200 crédits'},
  ];

  Future<void> saveSubscriptionPacks(List<Map<String, dynamic>> packs) async {
    await _packsDoc.set({'packs': packs});
    await _prefs?.setString('packs_cache', jsonEncode(packs));
  }

  // ─── PACKS IAP iOS (App Store) ───────────────────────────────────────────────
  // Mapping productId ASC → crédits livrés, modifiable par l'admin SANS
  // re-review Apple (les produits ASC sont des paliers de PRIX figés).
  // Structure Firestore config/iap_packs :
  //   { packs: { '<productId>': { credits: int, active: bool } } }
  // Lu côté serveur par verifyAppleReceipt (functions) et côté client par
  // IapService (affichage).

  DocumentReference get _iapPacksDoc => _db.collection('config').doc('iap_packs');

  Future<Map<String, dynamic>> getIapPacks() async {
    try {
      final doc = await _iapPacksDoc.get();
      final data = doc.data() as Map<String, dynamic>?;
      final packs = data?['packs'];
      if (packs is Map) return Map<String, dynamic>.from(packs);
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getIapPacks] $e');
    }
    return {};
  }

  Future<void> saveIapPacks(Map<String, dynamic> packs) async {
    await _iapPacksDoc.set({'packs': packs});
  }

  // ─── CONTACTS ADMIN ─────────────────────────────────────────────────────────

  List<Map<String, dynamic>> get adminContacts {
    final raw = _prefs?.getString('contacts_cache');
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;
        return list.cast<Map<String, dynamic>>();
      } catch (_) {}
    }
    return _defaultContacts();
  }

  List<Map<String, dynamic>> _defaultContacts() => [
    {'id': 'ct_1', 'label': 'WhatsApp ImmoZone', 'value': '+243 81 000 0001', 'type': 'whatsapp', 'hidden': false},
    {'id': 'ct_2', 'label': 'Téléphone Assistance', 'value': '+243 84 000 0002', 'type': 'phone', 'hidden': false},
    {'id': 'ct_3', 'label': 'Email Contact', 'value': 'contact@immozone.cd', 'type': 'email', 'hidden': false},
    {'id': 'ct_4', 'label': 'Page Facebook', 'value': 'facebook.com/immozone', 'type': 'facebook', 'hidden': false},
  ];

  Future<void> saveAdminContacts(List<Map<String, dynamic>> contacts) async {
    await _contactsDoc.set({'contacts': contacts});
    await _prefs?.setString('contacts_cache', jsonEncode(contacts));
  }

  // ─── MESSAGE OFFICIEL ────────────────────────────────────────────────────────

  String get officialMessage =>
      _prefs?.getString('official_message') ??
      'ImmoZone est une plateforme de mise en relation entre vendeurs, '
      'bailleurs et acquéreurs. Nous facilitons le contact entre les parties '
      'sans intervenir dans la suite de la procédure ni assumer aucune '
      'responsabilité quant aux transactions conclues entre elles. '
      'Vérifiez toujours l\'authenticité des documents avant toute transaction.';

  Future<void> saveOfficialMessage(String message) async {
    await _officialMsgDoc.set({'message': message});
    await _prefs?.setString('official_message', message);
  }

  // ─── NUMÉRO WHATSAPP CONTACT (bouton Contact bottom nav) ─────────────────────

  /// Numéro WhatsApp configurable par l'admin (ex: "243812345678" sans +).
  /// Stocké dans system_settings['whatsapp_contact_number'] + cache SharedPrefs.
  String get whatsappContactNumber =>
      systemSettings['whatsapp_contact_number'] as String? ??
      _prefs?.getString('whatsapp_contact_number_cache') ??      '';

  Future<void> saveWhatsappContactNumber(String number) async {
    final cleaned = number.replaceAll(RegExp(r'[\s\-\(\)\+]'), '');
    await updateSettings({'whatsapp_contact_number': cleaned});
    await _prefs?.setString('whatsapp_contact_number_cache', cleaned);
  }

  /// Numéro téléphone normal configurable par l'admin.
  /// Stocké dans system_settings['phone_contact_number'] + cache SharedPrefs.
  String get phoneContactNumber =>
      systemSettings['phone_contact_number'] as String? ??
      _prefs?.getString('phone_contact_number_cache') ?? '';

  Future<void> savePhoneContactNumber(String number) async {
    final cleaned = number.replaceAll(RegExp(r'[\s\(\)]'), '');
    await updateSettings({'phone_contact_number': cleaned});
    await _prefs?.setString('phone_contact_number_cache', cleaned);
  }

  /// Email de contact configurable par l'admin.
  /// Stocké dans system_settings['email_contact'] + cache SharedPrefs.
  String get emailContact =>
      systemSettings['email_contact'] as String? ??
      _prefs?.getString('email_contact_cache') ?? '';

  Future<void> saveEmailContact(String email) async {
    final trimmed = email.trim();
    await updateSettings({'email_contact': trimmed});
    await _prefs?.setString('email_contact_cache', trimmed);
  }

  // ─── STATS ADMIN ────────────────────────────────────────────────────────────

  /// Sauvegarde la date de réinitialisation du CA dans Firestore settings.
  Future<void> setRevenueResetDate(DateTime date) async {
    try {
      await _settingsDoc.set(
        {'revenue_reset_date': date.toIso8601String()},
        SetOptions(merge: true),
      );
      // Mettre à jour le cache local
      await _refreshSettingsCache();
    } catch (e) {
      if (kDebugMode) debugPrint('setRevenueResetDate error: $e');
    }
  }

  /// Remboursements confirmés — utilisés pour déduire du CA dans les KPI.
  /// Retourne une liste de maps {amount: double, createdAt: DateTime?}.
  Future<List<Map<String, dynamic>>> getConfirmedRefunds() async {
    try {
      final snap = await _refundsCol.get();
      final List<Map<String, dynamic>> out = [];
      for (final doc in snap.docs) {
        final r = doc.data() as Map<String, dynamic>;
        if (r['status'] != 'confirmed') continue;
        out.add({
          'amount': ((r['amount'] as num?) ?? 0).toDouble(),
          'createdAt': DateTime.tryParse(r['createdAt'] as String? ?? ''),
        });
      }
      return out;
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getConfirmedRefunds] $e');
      return [];
    }
  }

  // ─── LECTURES « LÉGÈRES » (PERF) ────────────────────────────────────────────
  // ⚡ PROBLÈME : les documents properties contiennent les photos en base64
  // (~400-950 KB/doc) et les users contiennent l'avatar base64. Firestore SDK
  // ne supporte PAS la projection de champs → chaque lecture de collection
  // téléchargeait TOUT (20 annonces ≈ 15 Mo ≈ 60 s sur 4G). Le dashboard
  // admin n'a besoin QUE des métadonnées (status, dates, rôles…).
  // SOLUTION : l'API REST Firestore (runQuery + select) renvoie UNIQUEMENT
  // les champs demandés → ~20-50 KB au lieu de ~15 Mo (-99,7 %).
  // SÉCURITÉ : mêmes règles Firestore (token Auth), et FALLBACK automatique
  // vers les lectures SDK complètes si le REST échoue → zéro régression.

  /// Décode une valeur typée du format REST Firestore → valeur Dart simple.
  dynamic _decodeRestValue(Map<String, dynamic> v) {
    if (v.containsKey('stringValue')) return v['stringValue'];
    if (v.containsKey('booleanValue')) return v['booleanValue'];
    if (v.containsKey('integerValue')) {
      return int.tryParse('${v['integerValue']}') ?? 0;
    }
    if (v.containsKey('doubleValue')) {
      return (v['doubleValue'] as num).toDouble();
    }
    if (v.containsKey('timestampValue')) return v['timestampValue'];
    if (v.containsKey('nullValue')) return null;
    if (v.containsKey('arrayValue')) {
      final vals = (v['arrayValue']?['values'] as List?) ?? const [];
      return vals
          .map((e) => _decodeRestValue(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (v.containsKey('mapValue')) {
      final f = (v['mapValue']?['fields'] as Map?) ?? const {};
      return f.map((k, val) => MapEntry(
          k as String, _decodeRestValue(Map<String, dynamic>.from(val as Map))));
    }
    return null;
  }

  /// Lit une collection en ne téléchargeant QUE les champs [fields]
  /// (projection via l'API REST runQuery). Retourne null en cas d'échec
  /// → l'appelant retombe sur la lecture SDK complète.
  Future<List<Map<String, dynamic>>?> _fetchCollectionLight(
      String collectionId, List<String> fields) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return null;
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return null;
      final pid = _db.app.options.projectId;
      final uri = Uri.parse(
          'https://firestore.googleapis.com/v1/projects/$pid/databases/(default)/documents:runQuery');
      final resp = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'structuredQuery': {
                'from': [{'collectionId': collectionId}],
                'select': {
                  'fields': [for (final f in fields) {'fieldPath': f}],
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! List) return null;
      final out = <Map<String, dynamic>>[];
      for (final entry in decoded) {
        final doc = (entry as Map)['document'];
        if (doc == null) continue; // entrée readTime sans document
        final name = doc['name'] as String? ?? '';
        final fieldsMap = (doc['fields'] as Map?) ?? const {};
        final m = <String, dynamic>{};
        fieldsMap.forEach((k, v) {
          m[k as String] = _decodeRestValue(Map<String, dynamic>.from(v as Map));
        });
        // Injecter l'ID document si le champ 'id' n'est pas stocké dans le doc
        if ((m['id'] as String?)?.isNotEmpty != true && name.isNotEmpty) {
          m['id'] = name.split('/').last;
        }
        out.add(m);
      }
      return out;
    } catch (e) {
      if (kDebugMode) debugPrint('[_fetchCollectionLight($collectionId)] $e');
      return null;
    }
  }

  /// Annonces SANS les photos base64 (métadonnées uniquement) — pour les
  /// stats/KPI admin. ~1 KB/annonce au lieu de ~750 KB.
  /// `images` absent → PropertyModel.images = [] (jamais affichées ici).
  Future<List<PropertyModel>> getPropertiesLight() async {
    const fields = [
      'id', 'title', 'type', 'transactionType', 'status',
      'isSold', 'isRented', 'createdAt', 'updatedAt', 'expiresAt',
      'isFeatured', 'boostEnd', 'boostLevel', 'ownerId',
      'price', 'currency', 'city', 'commune', 'views',
    ];
    final maps = await _fetchCollectionLight('properties', fields);
    if (maps == null) return getProperties(); // fallback SDK complet
    return maps.map(PropertyModel.fromMap).toList();
  }

  /// Utilisateurs SANS avatar base64 (ni mot de passe — bonus sécurité) —
  /// pour les stats/KPI admin.
  Future<List<UserModel>> getUsersLight() async {
    const fields = [
      'id', 'name', 'email', 'phone', 'role', 'category',
      'city', 'commune', 'country', 'province',
      'isActive', 'isVerified', 'createdAt', 'lastLogin', 'totalProperties',
    ];
    final maps = await _fetchCollectionLight('users', fields);
    if (maps == null) return getUsers(); // fallback SDK complet
    return maps.map(UserModel.fromMap).toList();
  }

  /// Utilisateurs réduits aux champs du parrainage (export Excel parrains) :
  /// nom, téléphone, code parrain personnel, code saisi et date d'inscription.
  Future<List<UserModel>> getReferralUsersLight() async {
    const fields = [
      'id', 'name', 'phone', 'role', 'myReferralCode', 'sponsorCode',
      'createdAt',
    ];
    final maps = await _fetchCollectionLight('users', fields);
    if (maps == null) return getUsers(); // fallback SDK complet
    return maps.map(UserModel.fromMap).toList();
  }

  /// Nombre de messages via agrégation count() — AUCUN document téléchargé.
  Future<int> getMessagesCount() async {
    try {
      final agg = await _messagesCol.count().get();
      return agg.count ?? 0;
    } catch (_) {
      try {
        return (await _messagesCol.get()).docs.length;
      } catch (_) {
        return 0;
      }
    }
  }

  /// Nombre de signalements en attente via agrégation count().
  Future<int> getPendingReportsCount() async {
    try {
      final agg =
          await _reportsCol.where('status', isEqualTo: 'pending').count().get();
      return agg.count ?? 0;
    } catch (_) {
      try {
        return (await getPendingReports()).length;
      } catch (_) {
        return 0;
      }
    }
  }

  /// Remboursements bruts (docs légers) — pour _computeAdminStats.
  Future<List<Map<String, dynamic>>> _getRefundsRaw() async {
    try {
      final snap = await _refundsCol.get();
      return snap.docs
          .map((d) => Map<String, dynamic>.from(d.data() as Map))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[_getRefundsRaw] $e');
      return [];
    }
  }

  // ── Cache court des stats admin (dédoublonne dashboard + stream) ─────────
  Map<String, dynamic>? _adminStatsCache;
  DateTime? _adminStatsCacheAt;
  Future<Map<String, dynamic>>? _adminStatsInflight;
  static const Duration _adminStatsTtl = Duration(seconds: 15);

  /// Listes brutes du dernier calcul de stats (null avant le 1er calcul).
  AdminRawData? _adminRaw;
  AdminRawData? get lastAdminRaw => _adminRaw;

  /// Paiements CONFIRMÉS uniquement (filtre mono-champ → aucun index).
  /// Les tentatives échouées/annulées/en attente ne sont plus téléchargées.
  Future<List<PaymentModel>> getConfirmedPayments() async {
    try {
      final snap =
          await _paymentsCol.where('status', isEqualTo: 'confirmed').get();
      return snap.docs
          .map((d) => PaymentModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[getConfirmedPayments] $e');
      return (await getPayments()).where((p) => p.isConfirmed).toList();
    }
  }

  /// Nombre de paiements manuels en attente via count() — aucun document lu.
  Future<int> getPendingManualPaymentsCount() async {
    if (AppConstants.appStoreBuild || AppConstants.isIosNative) return 0;
    try {
      final agg = await _paymentsCol
          .where('status', isEqualTo: 'awaiting_manual')
          .count()
          .get();
      return agg.count ?? 0;
    } catch (_) {
      return (await getPendingManualPayments()).length;
    }
  }

  /// Stats admin — ⚡ réécrit pour la performance :
  ///   • AVANT : getProperties + getUsers + getMessages + getPayments +
  ///     getPendingReports en SÉRIE, documents COMPLETS (photos base64
  ///     incluses) → ~15 Mo téléchargés, jusqu'à 60 s sur 4G.
  ///   • APRÈS : lectures légères (projection REST sans images/avatars),
  ///     count() agrégés pour messages/signalements, le tout en PARALLÈLE
  ///     → ~50 KB, ~1-2 s. Calcul via _computeAdminStats (logique STRICTEMENT
  ///     identique à l'ancienne implémentation, partagée avec le stream).
  /// [forceRefresh] contourne le cache 15 s (pull-to-refresh / après action).
  Future<Map<String, dynamic>> getAdminStats({bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (!forceRefresh &&
        _adminStatsCache != null &&
        _adminStatsCacheAt != null &&
        now.difference(_adminStatsCacheAt!) < _adminStatsTtl) {
      return Map<String, dynamic>.from(_adminStatsCache!);
    }
    final inflight = _adminStatsInflight;
    if (inflight != null) return inflight;
    final future = () async {
      try {
        await _ensureFreshToken();
        final results = await Future.wait<dynamic>([
          getPropertiesLight(),            // 0
          getUsersLight(),                 // 1
          getMessagesCount(),              // 2
          getConfirmedPayments(),          // 3 — confirmés seulement
          getPendingReportsCount(),        // 4
          _getRefundsRaw(),                // 5
          _getSettings(),                  // 6
          getPendingManualPaymentsCount(), // 7 — count() agrégé
        ]);
        final props = results[0] as List<PropertyModel>;
        final users = results[1] as List<UserModel>;
        final confirmed = results[3] as List<PaymentModel>;
        final refunds = results[5] as List<Map<String, dynamic>>;
        final stats = _computeAdminStats(
          props: props,
          users: users,
          messagesCount: results[2] as int,
          payments: confirmed,
          pendingReportsCount: results[4] as int,
          refunds: refunds,
          settings: results[6] as Map<String, dynamic>,
          pendingPaymentsCount: results[7] as int,
        );
        // Listes brutes conservées : le dashboard les réutilise pour ses
        // KPI au lieu de re-télécharger les mêmes collections.
        _adminRaw = AdminRawData(
          properties: props,
          users: users,
          confirmedPayments: List.of(confirmed)
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
          confirmedRefunds: [
            for (final r in refunds)
              if (r['status'] == 'confirmed')
                {
                  'amount': ((r['amount'] as num?) ?? 0).toDouble(),
                  'createdAt':
                      DateTime.tryParse(r['createdAt'] as String? ?? ''),
                },
          ],
        );
        _adminStatsCache = stats;
        _adminStatsCacheAt = DateTime.now();
        return stats;
      } finally {
        _adminStatsInflight = null;
      }
    }();
    _adminStatsInflight = future;
    return future;
  }

  // ─── STATS ADMIN EN TEMPS RÉEL ───────────────────────────────────────────────
  // Mêmes calculs que getAdminStats(), mais alimentés par des snapshots()
  // Firestore → chaque création/validation/suppression met à jour le
  // dashboard INSTANTANÉMENT, sans pull-to-refresh.

  /// Calcule la map de stats à partir des listes brutes (logique unique,
  /// partagée entre getAdminStats one-shot et le stream temps réel).
  Map<String, dynamic> _computeAdminStats({
    required List<PropertyModel> props,
    required List<UserModel> users,
    required int messagesCount,
    required List<PaymentModel> payments,
    required int pendingReportsCount,
    required List<Map<String, dynamic>> refunds,
    required Map<String, dynamic> settings,
    required int pendingPaymentsCount,
  }) {
    final resetDateStr = settings['revenue_reset_date'] as String?;
    final resetDate =
        resetDateStr != null ? DateTime.tryParse(resetDateStr) : null;

    final confirmedPayments = payments.where((p) => p.isConfirmed);
    final revenuePayments = resetDate != null
        ? confirmedPayments.where((p) => p.createdAt.isAfter(resetDate))
        : confirmedPayments;
    final grossRevenue = revenuePayments.fold(0.0, (sum, p) => sum + p.amount);

    double totalRefunded = 0.0;
    for (final r in refunds) {
      if (r['status'] != 'confirmed') continue;
      if (resetDate != null) {
        final created = DateTime.tryParse(r['createdAt'] as String? ?? '');
        if (created == null || !created.isAfter(resetDate)) continue;
      }
      totalRefunded += ((r['amount'] as num?) ?? 0).toDouble();
    }
    final revenue = grossRevenue - totalRefunded;

    final trulyActive = props.where((p) =>
        p.status == 'Actif' && !p.isExpired && !p.isSold && !p.isRented).toList();

    return {
      'totalProperties': props.length,
      'activeProperties': trulyActive.length,
      'pendingProperties': props.where((p) => p.status == 'En attente').length,
      'soldProperties': props.where((p) => p.isSold || p.isRented).length,
      'suspendedProperties': props.where((p) => p.status == 'Suspendu').length,
      'expiredProperties': props.where((p) =>
          p.status == 'Expire' || p.status == 'Expiré' ||
          (p.status == 'Actif' && p.isExpired)).length,
      'rejectedProperties': props.where((p) =>
          p.status == 'Rejeté' || p.status == 'Rejete').length,
      'totalUsers': users.where((u) => u.role != 'admin').length,
      'annonceurs': users.where((u) => u.role == 'annonceur').length,
      'demandeurs': users.where((u) => u.role == 'demandeur').length,
      'totalMessages': messagesCount,
      'vente': trulyActive.where((p) => p.transactionType == 'Vente').length,
      'location':
          trulyActive.where((p) => p.transactionType == 'Location').length,
      'totalRevenue': revenue,
      'grossRevenue': grossRevenue,
      'totalRefunded': totalRefunded,
      'revenueResetDate': resetDateStr,
      'pendingPayments': pendingPaymentsCount,
      'pendingReports': pendingReportsCount,
      'boostedProperties': props.where((p) => p.isBoostActive).length,
      'freeTrial': isFreeTrial,
    };
  }

  /// Stream des stats admin — ⚡ réécrit pour la performance.
  ///   • AVANT : 7 listeners snapshots() sur les collections COMPLÈTES
  ///     (properties avec photos base64, users avec avatars…). Chaque
  ///     ouverture de dashboard re-téléchargeait ~15 Mo, et CHAQUE
  ///     modification d'un document (ex: views +1 à chaque visite d'annonce)
  ///     re-poussait le document entier (~750 KB) vers le dashboard ouvert.
  ///   • APRÈS : émission initiale immédiate via getAdminStats() (lectures
  ///     légères ~50 KB), puis ré-émission :
  ///       - en QUASI temps réel sur les événements qui comptent pour
  ///         l'admin : 2 listeners snapshots() CIBLÉS et FILTRÉS (annonces
  ///         'En attente' et paiements 'awaiting_manual' — collections quasi
  ///         vides en pratique, donc quelques KB) ;
  ///       - et un polling léger toutes les 5 min (coupé quand le stream est en pause).
  Stream<Map<String, dynamic>> adminStatsStream() {
    final controller = StreamController<Map<String, dynamic>>();
    Timer? pollTimer;
    final subs = <StreamSubscription>[];
    bool refreshing = false;

    Future<void> refresh({bool force = false}) async {
      if (controller.isClosed || refreshing) return;
      refreshing = true;
      try {
        final stats = await getAdminStats(forceRefresh: force);
        if (!controller.isClosed) controller.add(stats);
      } catch (_) {
        // silencieux — prochaine tentative au tick suivant
      } finally {
        refreshing = false;
      }
    }

    // 2. Temps réel CIBLÉ : requêtes filtrées sur les files d'attente admin
    //    (snapshots de quelques documents, pas de photos lourdes en pratique).
    // 3. Polling léger (toutes les 5 min) pour le reste (CA, users…).
    // ⚡ PERF : listeners + polling sont COUPÉS quand l'abonné met le stream
    // en pause (onglet dashboard masqué, app en arrière-plan) et relancés
    // à la reprise avec un rafraîchissement immédiat.
    void start({bool force = false}) {
      refresh(force: force);
      bool primedPending = false, primedPayments = false;
      subs.add(_propertiesCol
          .where('status', isEqualTo: 'En attente')
          .snapshots()
          .listen((_) {
        if (!primedPending) { primedPending = true; return; } // snapshot initial
        refresh(force: true);
      }, onError: (_) {}));
      if (!AppConstants.appStoreBuild) {
        subs.add(_paymentsCol
            .where('status', isEqualTo: 'awaiting_manual')
            .snapshots()
            .listen((_) {
          if (!primedPayments) { primedPayments = true; return; }
          refresh(force: true);
        }, onError: (_) {}));
      }
      pollTimer = Timer.periodic(const Duration(minutes: 5), (_) {
        refresh(force: true);
      });
    }

    Future<void> stop() async {
      pollTimer?.cancel();
      pollTimer = null;
      final old = List.of(subs);
      subs.clear();
      for (final s in old) {
        await s.cancel();
      }
    }

    // 1. Émission initiale immédiate (cache 15 s partagé avec _load()
    //    du dashboard → pas de double téléchargement à l'ouverture).
    start();

    controller.onPause = () { stop(); };
    controller.onResume = () => start(force: true);
    controller.onCancel = stop;
    return controller.stream;
  }

  // ─── MESSAGES (USER) ────────────────────────────────────────────────────────

  Future<List<MessageModel>> getUserMessages(String userId) async {
    try {
      // ⚡ FIX audit C4 + v3 : requêtes ciblées (envoyés + reçus) TRIÉES
      // createdAt DESC → on conserve les 500 plus RÉCENTS de chaque sens
      // (l'ancien limit sans orderBy perdait les récents au-delà de 500).
      final snaps = await Future.wait([
        _msgQuery(_messagesCol.where('senderId', isEqualTo: userId), 500),
        _msgQuery(_messagesCol.where('receiverId', isEqualTo: userId), 500),
      ]);
      final seen = <String>{};
      final filtered = <MessageModel>[];
      for (final s in snaps) {
        for (final d in s.docs) {
          final m = MessageModel.fromMap(d.data() as Map<String, dynamic>);
          if (seen.add(m.id)) filtered.add(m);
        }
      }
      filtered.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return filtered;
    } catch (_) {
      return [];
    }
  }

  // ─── PAIEMENTS MANUELS ───────────────────────────────────────────────────────

  Future<List<PaymentModel>> getPendingManualPayments() async {
    if (AppConstants.appStoreBuild || AppConstants.isIosNative) return const [];
    try {
      final snap = await _paymentsCol
          .where('status', isEqualTo: 'awaiting_manual')
          .get();
      final list = snap.docs
          .map((d) => PaymentModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> createPayment(PaymentModel payment) async {
    await _paymentsCol.doc(payment.id).set(payment.toMap());
  }

  /// Soumet une demande de recharge manuelle depuis l'écran Recharger.
  /// Crée un PaymentModel avec status='awaiting_manual' que l'admin valide.
  Future<void> submitManualPaymentRequest({
    required String userId,
    required String userName,
    required String packId,
    required String packName,
    required int credits,
    required double amount,
    required String currency,
    required String operator,
    required String phoneNumber,
    required String transactionRef,
  }) async {
    final id = _paymentsCol.doc().id;
    final payment = PaymentModel(
      id: id,
      userId: userId,
      userName: userName,
      orderId: 'PACK-${DateTime.now().millisecondsSinceEpoch}',
      operator: operator,
      phoneNumber: phoneNumber,
      amount: amount,
      currency: currency,
      status: 'awaiting_manual',
      transactionReference: transactionRef,
      createdAt: DateTime.now(),
      productType: packId.isNotEmpty ? packId : 'pack_credits',
      creditsQty: credits,
    );
    await _paymentsCol.doc(id).set({
      ...payment.toMap(),
      'packName': packName,
      'packId': packId,
    });
  }

  Future<void> validatePaymentManually(
    String paymentId, {
    required String adminId,
    required String adminName,
    required bool approve,
    String? note,
  }) async {
    try {
      final snap = await _paymentsCol.doc(paymentId).get();
      if (!snap.exists) return;
      final payment = PaymentModel.fromMap(snap.data() as Map<String, dynamic>);

      if (approve) {
        await _paymentsCol.doc(paymentId).update({
          'status': 'confirmed',
          'isConfirmed': true,
          'confirmedAt': DateTime.now().toIso8601String(),
          'validatedBy': adminId,
          'manualNote': note,
        });
        // Créditer l'utilisateur :
        // Priorité 1 : creditsQty stocké dans le paiement (valeur exacte du pack)
        // Priorité 2 : déduire depuis productType (fallback)
        final qty = payment.creditsQty > 0
            ? payment.creditsQty
            : _creditsForProduct(payment.productType);
        if (qty > 0) {
          // ── Palier de recharge : bonus crédits + annonces gratuites ─────
          final tier = getMatchingTier(payment.amount);
          final bonusPct = tier != null ? (tier['bonusCreditPct'] as num?)?.toInt() ?? 0 : 0;
          final bonusFreeAds = tier != null ? (tier['bonusFreeAds'] as num?)?.toInt() ?? 0 : 0;
          final bonusCredits = bonusPct > 0 ? (qty * bonusPct / 100).round() : 0;
          final totalCredits = qty + bonusCredits;

          await addCredit(CreditModel(
            id: 'credit_${paymentId}_${DateTime.now().millisecondsSinceEpoch}',
            userId: payment.userId,
            quantity: totalCredits,
            remaining: totalCredits,
            source: 'paiement_${payment.productType}',
            createdAt: DateTime.now(),
          ));

          // Bonus annonces gratuites via quota promo
          if (bonusFreeAds > 0) {
            final quota = await getCurrentQuota(payment.userId);
            if (quota != null) {
              await _quotasCol.doc(quota.id).update({
                'freeQuota': quota.freeQuota + bonusFreeAds,
              });
            } else {
              // Créer un quota promo (année spéciale = 9999)
              final newQuota = QuotaModel(
                id: 'quota_promo_${payment.userId}_${DateTime.now().millisecondsSinceEpoch}',
                userId: payment.userId,
                year: 9999,
                month: 1,
                freeQuota: bonusFreeAds,
                usedFreeQuota: 0,
                resetDate: DateTime.now().add(const Duration(days: 365)),
              );
              await _quotasCol.doc(newQuota.id).set(newQuota.toMap());
            }
          }

          // Notification de recharge (sans mention de l'admin)
          String bonusMsg = '';
          if (bonusCredits > 0 && bonusFreeAds > 0) {
            bonusMsg = '\n+ $bonusCredits crédits bonus ($bonusPct%) + $bonusFreeAds annonce(s) gratuite(s) offerte(s) !';
          } else if (bonusCredits > 0) {
            bonusMsg = '\n+ $bonusCredits crédits bonus ($bonusPct%) offerts !';
          } else if (bonusFreeAds > 0) {
            bonusMsg = '\n+ $bonusFreeAds annonce(s) gratuite(s) offerte(s) !';
          }

          // 🆕 Mentionner la référence fournie par le user et le montant payé
          final ref = payment.transactionReference;
          final refMsg = (ref != null && ref.trim().isNotEmpty)
              ? '\nRéf. transaction : ${ref.trim()}'
              : '';
          final amountMsg =
              '\nMontant payé : ${payment.amount.toStringAsFixed(payment.amount.truncateToDouble() == payment.amount ? 0 : 2)} ${payment.currency}';

          await addNotification(AppNotification(
            id: 'notif_pay_${paymentId}_${DateTime.now().millisecondsSinceEpoch}',
            userId: payment.userId,
            type: 'success',
            title: 'Recharge confirmée',
            body: 'Vous avez reçu $totalCredits crédit${totalCredits > 1 ? 's' : ''}, valable 30 jours.$bonusMsg$amountMsg$refMsg',
            createdAt: DateTime.now(),
          ));

          // 🆕 Commission de parrainage (1ère recharge du filleul).
          // Était prévue depuis confirmPayment() (jamais appelé → code mort) ;
          // branchée ici, au seul endroit où la recharge est réellement validée.
          try {
            await applyUserReferralCommission(
              filleulId: payment.userId,
              creditsQty: qty,
              paymentId: paymentId,
            );
          } catch (e) {
            if (kDebugMode) debugPrint('[validatePaymentManually] parrainage: $e');
          }
        }
      } else {
        await _paymentsCol.doc(paymentId).update({
          'status': 'rejected',
          'validatedBy': adminId,
          'manualNote': note,
        });
        await addNotification(AppNotification(
          id: 'notif_payrej_${paymentId}_${DateTime.now().millisecondsSinceEpoch}',
          userId: payment.userId,
          type: 'rejet',
          title: 'Paiement non validé',
          body: 'La transaction indiquée n\'a pas été retrouvée. '
              'Votre compte n\'a pas été crédité. '
              'Pour toute assistance, contactez le service client.'
              '${note != null ? '\nMotif : $note' : ''}',
          createdAt: DateTime.now(),
        ));
      }
    } catch (e, st) {
      debugPrint('[validatePaymentManually] ERROR: $e\n$st');
      rethrow; // remonte l'erreur pour que l'admin voit un message d'échec
    }
  }

  /// Remboursement Orange Money (service CREDIT) d'un paiement confirmé.
  /// Appelle la Cloud Function refundOrangePayment qui déclenche
  /// POST /{country}/credit côté Orange. Retourne le message de résultat.
  /// Lève une exception avec le message d'erreur en cas d'échec.
  Future<String> refundOrangePayment(
    String paymentId, {
    required String adminId,
    required String adminName,
    required String refundPhoneNumber, // numéro OM à créditer (saisi par l'admin)
    required String buyerPhoneNumber,  // compte Immozone qui avait été crédité
    required double declaredAmount,    // montant déclaré (vérifié == Firestore)
    String? reason,
  }) async {
    final resp = await http
        .post(
          Uri.parse(
              'https://us-central1-immozone-d9a68.cloudfunctions.net/refundOrangePayment'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'paymentId': paymentId,
            'adminId': adminId,
            'adminName': adminName,
            'refundPhoneNumber': refundPhoneNumber,
            'buyerPhoneNumber': buyerPhoneNumber,
            'declaredAmount': declaredAmount,
            'reason': reason,
          }),
        )
        .timeout(const Duration(seconds: 45));

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode == 200 && data['success'] == true) {
      // 🆕 Notifier l'acheteur : crédits révoqués + remboursement.
      // Id idempotent partagé avec la Cloud Function (notif_refund_<refundId>)
      // → aucun doublon quand la CF à jour sera déployée.
      await _notifyRefundToBuyer(
        paymentId: paymentId,
        refundId: data['refundId'] as String?,
        creditsRevoked: (data['creditsRevoked'] as num?)?.toInt() ?? 0,
        amount: (data['amount'] as num?)?.toDouble(),
        currency: data['currency'] as String? ?? 'USD',
        refundPhoneNumber: refundPhoneNumber,
      );
      return data['message'] as String? ?? 'Remboursement initié';
    }
    throw Exception(data['error'] ?? 'Remboursement échoué (HTTP ${resp.statusCode})');
  }

  /// 🆕 Notification in-app à l'acheteur après révocation/remboursement.
  /// Retrouve le userId depuis le document payment (le remboursement est
  /// déclenché par l'admin, pas par l'acheteur).
  Future<void> _notifyRefundToBuyer({
    required String paymentId,
    required String? refundId,
    required int creditsRevoked,
    required double? amount,
    required String currency,
    required String refundPhoneNumber,
  }) async {
    try {
      final paySnap = await _paymentsCol.doc(paymentId).get();
      if (!paySnap.exists) return;
      final payData = paySnap.data() as Map<String, dynamic>;
      final buyerId = payData['userId'] as String? ?? '';
      if (buyerId.isEmpty) return;

      final amtStr = amount != null
          ? (amount.truncateToDouble() == amount
              ? amount.toStringAsFixed(0)
              : amount.toStringAsFixed(2))
          : '${payData['amount'] ?? ''}';

      await addNotification(AppNotification(
        id: 'notif_refund_${refundId ?? paymentId}',
        userId: buyerId,
        type: 'remboursement',
        title: 'Remboursement effectué',
        body: 'Votre achat de $amtStr $currency a été remboursé au '
            '$refundPhoneNumber.\n'
            '$creditsRevoked crédit${creditsRevoked > 1 ? 's ont été révoqués' : ' a été révoqué'} de votre compte.',
        createdAt: DateTime.now(),
      ));
    } catch (e) {
      if (kDebugMode) debugPrint('[_notifyRefundToBuyer] $e');
    }
  }

  /// Remboursement Orange Money SÉCURISÉ (dashboard admin) : envoie [amount]
  /// au numéro [phoneNumber] via la Cloud Function directOrangeCredit.
  /// 🔒 Le serveur exige [buyerPhoneNumber] (compte Immozone crédité), retrouve
  /// l'achat confirmé correspondant (< 72h, montant exact), révoque ses crédits
  /// D'ABORD puis rembourse. Refus si aucun achat ne correspond.
  Future<String> directOrangeCredit({
    required String phoneNumber,
    required String buyerPhoneNumber,
    required double amount,
    required String adminId,
    required String adminName,
    String? reason,
  }) async {
    // Build App Store / iOS : fonctionnalité absente — const → corps éliminé.
    if (AppConstants.appStoreBuild || AppConstants.isIosNative) {
      throw UnsupportedError('Indisponible dans cette version');
    }
    final resp = await http
        .post(
          Uri.parse(
              'https://us-central1-immozone-d9a68.cloudfunctions.net/directOrangeCredit'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'phoneNumber': phoneNumber,
            'buyerPhoneNumber': buyerPhoneNumber,
            'amount': amount,
            'adminId': adminId,
            'adminName': adminName,
            'reason': reason,
          }),
        )
        .timeout(const Duration(seconds: 45));

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode == 200 && data['success'] == true) {
      // 🆕 Notifier l'acheteur (même mécanique idempotente que refundOrangePayment)
      final matchedPaymentId = data['paymentId'] as String?;
      if (matchedPaymentId != null && matchedPaymentId.isNotEmpty) {
        await _notifyRefundToBuyer(
          paymentId: matchedPaymentId,
          refundId: data['refundId'] as String?,
          creditsRevoked: (data['creditsRevoked'] as num?)?.toInt() ?? 0,
          amount: (data['amount'] as num?)?.toDouble() ?? amount,
          currency: data['currency'] as String? ?? 'USD',
          refundPhoneNumber: phoneNumber,
        );
      }
      return data['message'] as String? ?? 'Remboursement envoyé';
    }
    throw Exception(data['error'] ?? 'Remboursement échoué (HTTP ${resp.statusCode})');
  }

  int _creditsForProduct(String productType) {
    switch (productType) {
      case 'publication_unitaire': return 1;
      case 'souscription_credits_5': return 50;
      case 'souscription_credits_10': return 100;
      case 'souscription_credits_20': return 200;
      case 'pack_3': return 3;
      case 'pack_5': return 5;
      case 'pack_10': return 10;
      case 'pack_50': return 50;
      default:
        // Tenter d'extraire le nombre depuis le productType (ex: "credits_50" → 50)
        final match = RegExp(r'(\d+)').firstMatch(productType);
        return match != null ? int.tryParse(match.group(1)!) ?? 1 : 1;
    }
  }

  // ─── SIGNALEMENTS (ALL) ──────────────────────────────────────────────────────

  Future<List<ReportModel>> getReports() async {
    try {
      await _ensureFreshToken();
      final snap = await _reportsCol.get();
      final list = snap.docs
          .map((d) => ReportModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getReports] Erreur: $e');
      return [];
    }
  }

  Future<void> handleReport(
    String reportId,
    String status, {
    String? adminNote,
  }) async {
    await _reportsCol.doc(reportId).update({
      'status': status,
      'adminNote': adminNote,
      'handledBy': currentUserId,
      'handledAt': DateTime.now().toIso8601String(),
    });
  }

  // ─── DROITS DE PUBLICATION ──────────────────────────────────────────────────
  // Retourne: 'free_trial' | 'free_quota' | 'paid_credit' | 'no_right'

  Future<String> checkPublicationRight(String userId,
      {String commune = '', int days = 30, String transactionType = 'Location'}) async {
    // 1. Free trial activé globalement ?
    if (isFreeTrial) return 'free_trial';

    // 2. Quota gratuit (bienvenue year=0, push promo year=8888, recharge promo year=9999)
    final quota = await getCurrentQuota(userId);
    if (quota.usedFreeQuota < quota.freeQuota) return 'free_quota';

    // 2b. Quotas promo supplémentaires (push admin year=8888, recharge tier year=9999)
    final promoQuota = await _getFirstAvailablePromoQuota(userId);
    if (promoQuota != null) return 'free_quota';

    // 3. Crédits payants disponibles ?
    // ── CORRECTION CRITIQUE : s'assurer que le cache des zones est chargé ────
    // geographicZones lit depuis SharedPreferences. Si le cache est vide
    // (premier lancement, cache expiré, ou nouvelle commune), la commune n'est
    // pas trouvée et required tombe à 1 — ce qui laisse passer n'importe quel
    // solde. On force un refresh Firestore si la commune n'est pas dans le cache.
    if (commune.isNotEmpty && !geographicZones.containsKey(commune)) {
      await refreshZonesCache();
      await refreshZonesConfigCache();
    }
    final required = commune.isNotEmpty
        ? getCreditsForCommune(commune, days: days, transactionType: transactionType)
        : 1;
    final available = await getUserAvailableCredits(userId);
    if (available >= required) return 'paid_credit';

    return 'no_right';
  }

  /// Retourne le premier quota promo disponible (year=8888 ou year=9999)
  Future<QuotaModel?> _getFirstAvailablePromoQuota(String userId) async {
    try {
      for (final promoYear in [8888, 9999]) {
        final snap = await _quotasCol
            .where('userId', isEqualTo: userId)
            .where('year', isEqualTo: promoYear)
            .get();
        for (final doc in snap.docs) {
          final q = QuotaModel.fromMap(doc.data() as Map<String, dynamic>);
          if (q.usedFreeQuota < q.freeQuota) return q;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Compte le total d'annonces promo disponibles (year=8888 push admin + year=9999 recharge)
  Future<int> getAvailablePromoQuotaCount(String userId) async {
    int total = 0;
    try {
      for (final promoYear in [8888, 9999]) {
        final snap = await _quotasCol
            .where('userId', isEqualTo: userId)
            .where('year', isEqualTo: promoYear)
            .get();
        for (final doc in snap.docs) {
          final q = QuotaModel.fromMap(doc.data() as Map<String, dynamic>);
          final remaining = q.freeQuota - q.usedFreeQuota;
          if (remaining > 0) total += remaining;
        }
      }
    } catch (_) {}
    return total;
  }

  /// Prélève le droit de publication et RETOURNE le détail du prélèvement
  /// (pour traçage sur l'annonce → remboursement possible en cas de rejet).
  /// Retour: {type: free_trial|free_quota|promo_quota|paid_credit,
  ///          credits: n, quotaId?: id}
  Future<Map<String, dynamic>> consumePublicationRight(String userId,
      {String commune = '', int days = 30, String transactionType = 'Location'}) async {
    // 1. Free trial : rien à consommer
    if (isFreeTrial) return {'type': 'free_trial', 'credits': 0};

    // 2. Quota bienvenue (year=0)
    final quota = await getCurrentQuota(userId);
    if (quota.usedFreeQuota < quota.freeQuota) {
      await consumeFreeQuota(userId);
      return {'type': 'free_quota', 'credits': 0, 'quotaId': quota.id};
    }

    // 2b. Quotas promo (year=8888 push admin, year=9999 recharge tier)
    final promoQuota = await _getFirstAvailablePromoQuota(userId);
    if (promoQuota != null) {
      await _quotasCol.doc(promoQuota.id).update({
        'usedFreeQuota': promoQuota.usedFreeQuota + 1,
      });
      return {'type': 'promo_quota', 'credits': 0, 'quotaId': promoQuota.id};
    }

    // 3. Crédits payants
    final required = commune.isNotEmpty
        ? getCreditsForCommune(commune, days: days, transactionType: transactionType)
        : 1;
    await consumeCredits(userId, required);
    return {'type': 'paid_credit', 'credits': required};
  }

  /// Enregistre sur l'annonce le détail du prélèvement effectué à la
  /// publication (appelé juste après addProperty) — utilisé pour restituer
  /// exactement ce qui a été prélevé en cas de rejet/annulation.
  Future<void> recordPublicationCharge(
      String propertyId, Map<String, dynamic> charge) async {
    try {
      await _propertiesCol.doc(propertyId).update({
        'chargeType': charge['type'],
        'chargeCredits': charge['credits'] ?? 0,
        if (charge['quotaId'] != null) 'chargeQuotaId': charge['quotaId'],
        // Un NOUVEAU prélèvement vient d'avoir lieu (publication ou
        // renouvellement) → réarmer le droit à restitution. Sans ça, un
        // renouvellement payé après un ancien rejet resterait bloqué par le
        // flag creditsRefunded=true et l'utilisateur perdrait ses crédits.
        'creditsRefunded': false,
      });
    } catch (e) {
      if (kDebugMode) debugPrint('recordPublicationCharge error: $e');
    }
  }

  /// ── RESTITUTION des crédits prélevés à la publication ──────────────────
  /// Appelé quand une annonce est rejetée (ou supprimée avant publication).
  /// - Crédits payants → nouveau doc credits source 'remboursement_annonce'
  /// - Quota gratuit/promo → décrémente usedFreeQuota du quota d'origine
  /// - Idempotent : flag creditsRefunded sur l'annonce (jamais de double refund)
  /// - Annonces anciennes (sans chargeType) → recalcul du tarif de la commune
  /// Retourne le nombre de crédits payants restitués (0 si quota/free).
  Future<int> refundPublicationCredits(String propertyId) async {
    try {
      final snap = await _propertiesCol.doc(propertyId).get();
      if (!snap.exists) return 0;
      final data = snap.data() as Map<String, dynamic>;

      if (data['creditsRefunded'] == true) return 0; // déjà restitué
      final ownerId = data['ownerId'] as String? ?? '';
      if (ownerId.isEmpty) return 0;

      final chargeType = data['chargeType'] as String?;
      int refunded = 0;
      String notifBody = '';

      if (chargeType == 'free_trial') {
        // Rien n'avait été prélevé → rien à restituer
      } else if (chargeType == 'free_quota' || chargeType == 'promo_quota') {
        // Restituer l'unité de quota consommée
        final quotaId = data['chargeQuotaId'] as String?;
        if (quotaId != null) {
          final qSnap = await _quotasCol.doc(quotaId).get();
          if (qSnap.exists) {
            final used = ((qSnap.data() as Map<String, dynamic>)['usedFreeQuota']
                        as num?)?.toInt() ?? 0;
            if (used > 0) {
              await _quotasCol.doc(quotaId).update({'usedFreeQuota': used - 1});
              notifBody = 'Votre publication gratuite vous a été restituée.';
            }
          }
        }
      } else {
        // Crédits payants (chargeType == 'paid_credit')
        // ou annonce ancienne sans traçage → recalcul du tarif commune (30 j)
        int credits = (data['chargeCredits'] as num?)?.toInt() ?? 0;
        if (chargeType == null && credits == 0 && !isFreeTrial) {
          final commune = data['commune'] as String? ?? '';
          final tx = data['transactionType'] as String? ?? 'Location';
          credits = commune.isNotEmpty
              ? getCreditsForCommune(commune, days: 30, transactionType: tx)
              : 1;
        }
        if (credits > 0) {
          await addCredit(CreditModel(
            id: 'credit_refund_${propertyId}_${DateTime.now().millisecondsSinceEpoch}',
            userId: ownerId,
            source: 'remboursement_annonce',
            orderId: propertyId,
            quantity: credits,
            remaining: credits,
            createdAt: DateTime.now(),
          ));
          refunded = credits;
          notifBody =
              '$credits crédit${credits > 1 ? 's' : ''} vous ${credits > 1 ? 'ont' : 'a'} été restitué${credits > 1 ? 's' : ''} suite à l\'annulation de votre annonce.';
        }
      }

      // Marquer comme restitué (même si 0 — évite tout recalcul futur)
      await _propertiesCol.doc(propertyId).update({
        'creditsRefunded': true,
        'creditsRefundedAt': DateTime.now().toIso8601String(),
      });

      // Notifier l'annonceur
      if (notifBody.isNotEmpty) {
        try {
          await addNotification(AppNotification(
            id: 'notif_refund_${propertyId}_${DateTime.now().millisecondsSinceEpoch}',
            userId: ownerId,
            type: 'approbation',
            title: 'Crédits restitués',
            body: notifBody,
            propertyId: propertyId,
            propertyTitle: data['title'] as String? ?? '',
            createdAt: DateTime.now(),
          ));
        } catch (_) {}
      }

      return refunded;
    } catch (e) {
      if (kDebugMode) debugPrint('refundPublicationCredits error: $e');
      return 0;
    }
  }

  // ─── AUDIT LOGS (avec limit optionnel) ──────────────────────────────────────

  Future<List<AuditLogModel>> getAuditLogs({int? limit}) async {
    try {
      await _ensureFreshToken();
      final snap = await _logsCol.get();
      final list = snap.docs
          .map((d) => AuditLogModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (limit != null && list.length > limit) {
        return list.sublist(0, limit);
      }
      return list;
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getAuditLogs] Erreur: $e');
      return [];
    }
  }

  // ─── PUBLICITÉS INTERNES ────────────────────────────────────────────────────

  /// Récupère toutes les pubs (admin).
  Future<List<AdModel>> getAllAds() async {
    try {
      final snap = await _adsCol.orderBy('createdAt', descending: true).get();
      return snap.docs
          .map((d) => AdModel.fromMap(d.data() as Map<String, dynamic>, d.id))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getAllAds] $e');
      return [];
    }
  }

  /// Récupère uniquement les pubs actives et dans leur période (côté public).
  Future<List<AdModel>> getLiveAds() async {
    try {
      final snap = await _adsCol
          .where('isActive', isEqualTo: true)
          .get();
      final now = DateTime.now();
      final list = snap.docs
          .map((d) => AdModel.fromMap(d.data() as Map<String, dynamic>, d.id))
          .where((a) => now.isAfter(a.startDate) && now.isBefore(a.endDate))
          .toList();
      // Trier par position puis date de création
      list.sort((a, b) => a.position.compareTo(b.position));
      return list;
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getLiveAds] $e');
      return [];
    }
  }

  /// Crée une nouvelle pub.
  Future<String> createAd(AdModel ad) async {
    try {
      final ref = _adsCol.doc();
      final data = ad.toMap();
      data['id'] = ref.id;
      await ref.set(data);
      return ref.id;
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.createAd] $e');
      rethrow;
    }
  }

  /// Met à jour une pub existante.
  Future<void> updateAd(String id, Map<String, dynamic> data) async {
    data['updatedAt'] = DateTime.now().toIso8601String();
    await _adsCol.doc(id).update(data);
  }

  /// Active ou désactive une pub.
  Future<void> toggleAdStatus(String id, bool isActive) async {
    await _adsCol.doc(id).update({
      'isActive': isActive,
      'updatedAt': DateTime.now().toIso8601String(),
    });
  }

  /// Supprime une pub.
  Future<void> deleteAd(String id) async {
    await _adsCol.doc(id).delete();
  }

  /// Incrémente le compteur de clics d'une pub.
  Future<void> recordAdClick(String id) async {
    try {
      await _adsCol.doc(id).update({
        'clicks': FieldValue.increment(1),
      });
    } catch (_) {}
  }

  /// Incrémente le compteur d'impressions d'une pub.
  Future<void> recordAdImpression(String id) async {
    try {
      await _adsCol.doc(id).update({
        'impressions': FieldValue.increment(1),
      });
    } catch (_) {}
  }

  // ─── REFRESH CACHES AU DÉMARRAGE ────────────────────────────────────────────

  Future<void> refreshAllCaches() async {
    await _refreshSettingsCache();
    await refreshZonesCache();
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // PARRAINS — CRUD
  // ═══════════════════════════════════════════════════════════════════════════

  /// Génère un code parrainage unique à partir du nom (ex: PATOU-A3F2)
  String generateSponsorCode(String name) {
    final base = name.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '').substring(0, name.length.clamp(0, 6));
    final suffix = (DateTime.now().millisecondsSinceEpoch % 10000).toString().padLeft(4, '0');
    return '$base$suffix';
  }

  /// Crée un parrain avec un code unique.
  Future<ParrainModel> createParrain({required String name}) async {
    final code = generateSponsorCode(name);
    final id = 'parrain_${DateTime.now().millisecondsSinceEpoch}';
    final parrain = ParrainModel(
      id: id,
      name: name,
      code: code,
      createdById: currentUserId,
      createdAt: DateTime.now(),
    );
    await _parrainCol.doc(id).set(parrain.toMap());
    return parrain;
  }

  /// Retourne tous les parrains.
  Future<List<ParrainModel>> getParrains() async {
    try {
      final snap = await _parrainCol.get();
      return snap.docs
          .map((d) => ParrainModel.fromMap(d.data() as Map<String, dynamic>))
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (_) {
      return [];
    }
  }

  /// Supprime un parrain.
  Future<void> deleteParrain(String id) async {
    await _parrainCol.doc(id).delete();
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // STATISTIQUES PLATEFORME (Marketing + Admin)
  // ═══════════════════════════════════════════════════════════════════════════

  /// Retourne toutes les données brutes nécessaires aux stats en un seul appel
  /// (users, properties, payments, credits) avec filtre géographique optionnel.
  Future<PlatformStats> getPlatformStats({
    required DateTime from,
    required DateTime to,
    String? country,
    String? province,
    String? city,
    String? commune,
  }) async {
    final allUsers = await getUsers();
    final allProperties = await getProperties();
    final allPayments = await getPayments();

    // Crédits consommés (source != 'admin_manuel' pour ne compter que les vrais achats)
    List<Map<String, dynamic>> allCreditsRaw = [];
    try {
      final snap = await _creditsCol.get();
      allCreditsRaw = snap.docs
          .map((d) => d.data() as Map<String, dynamic>)
          .toList();
    } catch (_) {}

    // Filtre géographique sur les utilisateurs
    bool matchUserGeo(UserModel u) {
      if (country != null && country.isNotEmpty && (u.country ?? '') != country) return false;
      if (province != null && province.isNotEmpty && (u.province ?? '') != province) return false;
      if (city != null && city.isNotEmpty && (u.city ?? '') != city) return false;
      if (commune != null && commune.isNotEmpty && (u.commune ?? '') != commune) return false;
      return true;
    }

    // Filtre géographique sur les annonces
    bool matchPropGeo(PropertyModel p) {
      if (country != null && country.isNotEmpty && p.country != country) return false;
      if (province != null && province.isNotEmpty && p.province != province) return false;
      if (city != null && city.isNotEmpty && p.city != city) return false;
      // commune : on filtre sur les annonces si le champ exist dans PropertyModel
      return true;
    }

    // Filtre période
    bool inPeriod(DateTime dt) => dt.isAfter(from) && dt.isBefore(to.add(const Duration(days: 1)));

    final cutoff90 = DateTime.now().subtract(const Duration(days: 90));

    // ── Calculs ──
    final geoUsers = allUsers.where(matchUserGeo).toList();
    final geoProps = allProperties.where(matchPropGeo).toList();

    // 1. Total dépôts (paiements confirmés dans la période)
    final deposits = allPayments
        .where((p) => p.isConfirmed && inPeriod(p.createdAt))
        .fold(0.0, (s, p) => s + p.amount);

    // 2. Total crédits consommés dans la période
    double creditsConsumed = 0;
    for (final c in allCreditsRaw) {
      final used = (c['quantity'] as num? ?? 0) - (c['remaining'] as num? ?? 0);
      if (used > 0) {
        DateTime? dt;
        try { dt = (c['createdAt'] as dynamic)?.toDate() as DateTime?; } catch (_) {
          try { dt = DateTime.parse(c['createdAt'].toString()); } catch (_) {}
        }
        if (dt != null && inPeriod(dt)) creditsConsumed += used;
      }
    }

    // 3. Annonces postées dans la période
    final postedProps = geoProps.where((p) => inPeriod(p.createdAt)).toList();

    // 4. Annonces expirées dans la période
    final expiredProps = geoProps
        .where((p) => p.status == AppConstants.statusExpired && inPeriod(p.createdAt))
        .toList();

    // 5. Annonces clôturées par les annonceurs (Vendu / Loué) dans la période
    final closedByType = <String, int>{};
    for (final p in geoProps) {
      if ((p.isSold || p.isRented) && inPeriod(p.createdAt)) {
        final key = '${p.transactionType} / ${p.type}';
        closedByType[key] = (closedByType[key] ?? 0) + 1;
      }
    }

    // 6. Nouveaux utilisateurs dans la période (hors admins)
    final newUsers = geoUsers
        .where((u) => !u.isAdminRole && inPeriod(u.createdAt))
        .toList();

    // 7. Total utilisateurs (hors admins)
    final totalUsers = geoUsers.where((u) => !u.isAdminRole).toList();

    // 8. Utilisateurs actifs (lastLogin dans les 30 derniers jours)
    final activeUsers = totalUsers
        .where((u) => u.lastLogin != null &&
            u.lastLogin!.isAfter(DateTime.now().subtract(const Duration(days: 30))))
        .toList();

    // 9. Utilisateurs inactifs depuis 90 jours
    final inactiveUsers = totalUsers
        .where((u) => u.lastLogin == null || u.lastLogin!.isBefore(cutoff90))
        .toList();

    // Bar chart data : dépôts par jour/semaine/mois selon la plage
    final chartData = _buildChartData(allPayments, from, to);

    return PlatformStats(
      totalDeposits: deposits,
      creditsConsumed: creditsConsumed,
      postedProperties: postedProps.length,
      expiredProperties: expiredProps.length,
      closedByType: closedByType,
      newUsersCount: newUsers.length,
      totalUsersCount: totalUsers.length,
      activeUsersCount: activeUsers.length,
      inactiveUsersCount: inactiveUsers.length,
      chartData: chartData,
    );
  }

  Map<String, double> _buildChartData(
      List<PaymentModel> payments, DateTime from, DateTime to) {
    final diff = to.difference(from).inDays;
    final result = <String, double>{};

    if (diff <= 31) {
      // Par jour
      for (int i = 0; i <= diff; i++) {
        final day = from.add(Duration(days: i));
        final label = '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}';
        result[label] = payments
            .where((p) =>
                p.isConfirmed &&
                p.createdAt.year == day.year &&
                p.createdAt.month == day.month &&
                p.createdAt.day == day.day)
            .fold(0.0, (s, p) => s + p.amount);
      }
    } else {
      // Par mois
      final months = <String>{};
      for (int i = 0; i <= diff; i++) {
        final day = from.add(Duration(days: i));
        months.add('${day.month.toString().padLeft(2, '0')}/${day.year}');
      }
      for (final m in months) {
        final parts = m.split('/');
        final month = int.parse(parts[0]);
        final year = int.parse(parts[1]);
        const monthNames = ['Jan','Fév','Mar','Avr','Mai','Jun','Jul','Aoû','Sep','Oct','Nov','Déc'];
        final label = '${monthNames[month - 1]} $year';
        result[label] = payments
            .where((p) =>
                p.isConfirmed &&
                p.createdAt.month == month &&
                p.createdAt.year == year)
            .fold(0.0, (s, p) => s + p.amount);
      }
    }
    return result;
  }

  /// Stats d'un parrain spécifique sur une période.
  Future<ParrainStats> getParrainStats({
    required String sponsorCode,
    required DateTime from,
    required DateTime to,
  }) async {
    final allUsers = await getUsers();
    final allProperties = await getProperties();
    final allPayments = await getPayments();

    bool inPeriod(DateTime dt) => dt.isAfter(from) && dt.isBefore(to.add(const Duration(days: 1)));
    final cutoff90 = DateTime.now().subtract(const Duration(days: 90));

    // Comptes associés à ce parrain
    final sponsored = allUsers
        .where((u) => (u.sponsorCode ?? '').toUpperCase() == sponsorCode.toUpperCase())
        .toList();

    // 10. Comptes associés dans la période
    final associatedInPeriod = sponsored.where((u) => inPeriod(u.createdAt)).toList();

    // 11. Comptes actifs dans la période (lastLogin dans la période)
    final activeInPeriod = sponsored
        .where((u) => u.lastLogin != null && inPeriod(u.lastLogin!))
        .toList();

    // 12. Dépôts en $ dans la période
    final sponsoredIds = sponsored.map((u) => u.id).toSet();
    final depositsInPeriod = allPayments
        .where((p) => p.isConfirmed && inPeriod(p.createdAt) && sponsoredIds.contains(p.userId))
        .fold(0.0, (s, p) => s + p.amount);

    // 13. Annonces réalisées dans la période
    final propsInPeriod = allProperties
        .where((p) => inPeriod(p.createdAt) && sponsoredIds.contains(p.ownerId))
        .length;

    // 14. Comptes inactifs depuis 90 jours
    final inactiveCount = sponsored
        .where((u) => u.lastLogin == null || u.lastLogin!.isBefore(cutoff90))
        .length;

    return ParrainStats(
      sponsorCode: sponsorCode,
      associatedCount: associatedInPeriod.length,
      activeCount: activeInPeriod.length,
      depositsUsd: depositsInPeriod,
      propertiesCount: propsInPeriod,
      inactiveCount: inactiveCount,
    );
  }

  // ── KPI 3 : Contact Logs (clics WhatsApp / Appel) ──────────────────────────

  /// Enregistre un clic de contact dans Firestore.
  /// [type] = 'whatsapp' | 'call'
  Future<void> logContactClick({
    required String propertyId,
    required String propertyTitle,
    required String ownerId,
    required String type, // 'whatsapp' | 'call'
    String? visitorId,
  }) async {
    try {
      await _contactLogsCol.add({
        'property_id':    propertyId,
        'property_title': propertyTitle,
        'owner_id':       ownerId,
        'type':           type,
        'visitor_id':     visitorId ?? '',
        'created_at':     FieldValue.serverTimestamp(),
        'created_at_iso': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.logContactClick] error: $e');
    }
  }

  /// Logs de contact triés du plus récent au plus ancien.
  /// [since] borne la lecture (⚡ PERF : la collection grossit à chaque clic) ;
  /// filtre + tri sur le MÊME champ → aucun index composite requis.
  Future<List<Map<String, dynamic>>> getContactLogs({DateTime? since}) async {
    try {
      Query q = _contactLogsCol;
      if (since != null) {
        q = q.where('created_at',
            isGreaterThanOrEqualTo: Timestamp.fromDate(since));
      }
      final snap = await q.orderBy('created_at', descending: true).get();
      return snap.docs
          .map((d) => d.data() as Map<String, dynamic>)
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getContactLogs] error: $e');
      return [];
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // PARRAINAGE UTILISATEUR (user referral — distinct des parrains marketing)
  // Chaque user a son propre code parrain (myReferralCode).
  // Quand un filleul fait sa 1ère recharge, le parrain reçoit le même nombre
  // de crédits (commission = 100% de la 1ère recharge, une seule fois).
  // ═══════════════════════════════════════════════════════════════════════════

  /// Génère un code parrain pour un utilisateur (ex: JEAN-A3F2).
  String generateUserReferralCode(String name) {
    final base = name.trim().toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '')
        .substring(0, name.length.clamp(0, 5));
    final suffix = (DateTime.now().millisecondsSinceEpoch % 100000)
        .toString()
        .padLeft(5, '0');
    return '$base-$suffix';
  }

  /// Assigne un myReferralCode à l'utilisateur s'il n'en a pas encore.
  Future<String> ensureUserReferralCode(UserModel user) async {
    if (user.myReferralCode != null && user.myReferralCode!.isNotEmpty) {
      return user.myReferralCode!;
    }
    final code = generateUserReferralCode(user.name);
    await _usersCol.doc(user.id).update({'myReferralCode': code});
    return code;
  }

  /// Retourne tous les filleuls d'un parrain (users qui ont saisi son myReferralCode).
  /// Le champ sponsorCode de l'utilisateur contient le myReferralCode du parrain.
  Future<List<UserModel>> getUserFilleuls(String myReferralCode) async {
    try {
      final snap = await _usersCol
          .where('sponsorCode', isEqualTo: myReferralCode)
          .get();
      return snap.docs
          .map((d) => UserModel.fromMap(d.data() as Map<String, dynamic>))
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.getUserFilleuls] $e');
      return [];
    }
  }

  /// Pour chaque filleul, vérifie s'il a déjà effectué une recharge confirmée.
  /// Retourne la liste des paiements confirmés triés par date.
  Future<List<PaymentModel>> getFilleulFirstRecharge(String filleulId) async {
    try {
      final snap = await _paymentsCol
          .where('userId', isEqualTo: filleulId)
          .where('status', isEqualTo: 'confirmed')
          .get();
      final payments = snap.docs
          .map((d) => PaymentModel.fromMap(d.data() as Map<String, dynamic>))
          .toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return payments;
    } catch (e) {
      return [];
    }
  }

  /// Calcule les crédits totaux reçus via parrainage user (source = 'parrainage_user').
  Future<int> getUserParrainageCreditsTotal(String userId) async {
    try {
      final snap = await _creditsCol
          .where('userId', isEqualTo: userId)
          .where('source', isEqualTo: 'parrainage_user')
          .get();
      final credits = snap.docs
          .map((d) => CreditModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      return credits.fold<int>(0, (sum, c) => sum + c.quantity);
    } catch (e) {
      return 0;
    }
  }

  /// Calcule les crédits de parrainage reçus pour un mois donné.
  Future<int> getUserParrainageCreditsByMonth(
      String userId, int year, int month) async {
    try {
      final snap = await _creditsCol
          .where('userId', isEqualTo: userId)
          .where('source', isEqualTo: 'parrainage_user')
          .get();
      final credits = snap.docs
          .map((d) => CreditModel.fromMap(d.data() as Map<String, dynamic>))
          .toList();
      return credits
          .where((c) =>
              c.createdAt.year == year && c.createdAt.month == month)
          .fold<int>(0, (sum, c) => sum + c.quantity);
    } catch (e) {
      return 0;
    }
  }

  /// Attribue la commission de parrainage au parrain quand son filleul
  /// effectue sa 1ère recharge confirmée.
  /// Doit être appelé depuis confirmPayment / validation de paiement.
  Future<void> applyUserReferralCommission({
    required String filleulId,
    required int creditsQty,
    required String paymentId,
  }) async {
    try {
      // 1. Récupérer le filleul pour connaître le code de son parrain
      final filleulDoc = await _usersCol.doc(filleulId).get();
      if (!filleulDoc.exists) return;
      final filleulData = filleulDoc.data() as Map<String, dynamic>;
      final sponsorCode = filleulData['sponsorCode'] as String?;
      if (sponsorCode == null || sponsorCode.isEmpty) return;

      // 2. Vérifier que c'est bien la 1ère recharge du filleul
      final existingPayments = await _paymentsCol
          .where('userId', isEqualTo: filleulId)
          .where('status', isEqualTo: 'confirmed')
          .get();
      // Si plus d'un paiement confirmé → ce n'est plus la 1ère recharge
      if (existingPayments.docs.length > 1) return;

      // 3. Trouver le parrain via son myReferralCode
      final parrainSnap = await _usersCol
          .where('myReferralCode', isEqualTo: sponsorCode)
          .limit(1)
          .get();
      if (parrainSnap.docs.isEmpty) return;
      final parrainData = parrainSnap.docs.first.data() as Map<String, dynamic>;
      final parrainId = parrainData['id'] as String? ?? parrainSnap.docs.first.id;

      // 4. Vérifier qu'on n'a pas déjà attribué la commission pour ce paiement
      final alreadyGiven = await _creditsCol
          .where('userId', isEqualTo: parrainId)
          .where('source', isEqualTo: 'parrainage_user')
          .where('orderId', isEqualTo: 'ref_$paymentId')
          .get();
      if (alreadyGiven.docs.isNotEmpty) return;

      // 5. Créer le CreditModel de commission pour le parrain
      final commissionCredit = CreditModel(
        id: 'ref_${parrainId}_$paymentId',
        userId: parrainId,
        source: 'parrainage_user',
        orderId: 'ref_$paymentId',
        quantity: creditsQty,
        remaining: creditsQty,
        createdAt: DateTime.now(),
      );
      await _creditsCol.doc(commissionCredit.id).set(commissionCredit.toMap());

      // 🆕 Notifier le parrain : sa commission de parrainage a été créditée.
      // Idempotente : même id que le crédit (ref_<parrainId>_<paymentId>).
      try {
        final filleulName = filleulData['name'] as String? ?? '';
        await addNotification(AppNotification(
          id: 'notif_ref_${parrainId}_$paymentId',
          userId: parrainId,
          type: 'success',
          title: 'Commission de parrainage',
          body: 'Vous avez reçu $creditsQty crédit${creditsQty > 1 ? 's' : ''} '
              'de commission suite à la 1ère recharge de votre filleul'
              '${filleulName.isNotEmpty ? ' $filleulName' : ''}. Merci de faire '
              'connaître ImmoZone !',
          createdAt: DateTime.now(),
        ));
      } catch (nErr) {
        if (kDebugMode) debugPrint('[Parrainage] notif error: $nErr');
      }

      if (kDebugMode) {
        debugPrint('[Parrainage] Commission $creditsQty crédits attribuée à $parrainId pour filleul $filleulId');
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[DataService.applyUserReferralCommission] $e');
    }
  }
}

/// Listes brutes utilisées pour calculer les stats admin — partagées avec le
/// dashboard (KPI) pour éviter un second téléchargement des collections.
class AdminRawData {
  final List<PropertyModel> properties;
  final List<UserModel> users;
  final List<PaymentModel> confirmedPayments; // triés createdAt DESC
  final List<Map<String, dynamic>> confirmedRefunds; // {amount, createdAt}

  const AdminRawData({
    required this.properties,
    required this.users,
    required this.confirmedPayments,
    required this.confirmedRefunds,
  });
}
