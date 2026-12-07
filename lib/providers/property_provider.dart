import 'dart:async';
import 'package:flutter/material.dart';
import '../models/property_model.dart';
import '../services/data_service.dart';
import '../core/constants/app_constants.dart';

class PropertyProvider extends ChangeNotifier {
  final DataService _dataService = DataService();
  List<PropertyModel> _properties = [];
  List<PropertyModel> _filteredProperties = [];
  bool _isLoading = false;
  String? _error;
  String _searchQuery = '';
  String? _selectedType;
  String? _selectedTransaction;
  String? _selectedCity;
  String? _selectedCommune;
  String? _selectedCountry;
  String? _selectedProvince;
  double? _minPrice;
  double? _maxPrice;
  // Mode historique : affiche uniquement les annonces vendues/occupées (72h)
  bool _historiqueMode = false;

  List<PropertyModel> get properties => _properties;
  List<PropertyModel> get filteredProperties => _filteredProperties;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String get searchQuery => _searchQuery;
  String? get selectedType => _selectedType;
  String? get selectedTransaction => _selectedTransaction;
  String? get selectedCity => _selectedCity;
  bool get historiqueMode => _historiqueMode;

  // ─── BOOST ──────────────────────────────────────────────────────────────────
  // Retourne les annonces boostées actives selon les filtres courants.
  // VIP : toujours inclus (ignore tous les filtres).
  // Premium/Standard : inclus si les 6 critères de base correspondent.
  List<PropertyModel> getBoostedProperties({
    String? country,
    String? province,
    String? city,
    String? commune,
    String? transactionType,
    String? propertyType,
  }) {
    final now = DateTime.now();
    // Pool source : toutes les annonces actives (non vendues, non expirées)
    final pool = _properties.where((p) =>
        p.isBoostActive && p.status == 'Actif' && !p.isExpired &&
        !p.isSold && !p.isRented).toList();

    final result = pool.where((p) {
      // VIP → toujours visible
      if (p.isVip) return true;
      // Standard / Premium → les 6 critères de base doivent correspondre
      final matchCountry      = country == null || country.isEmpty ||
          p.country.toLowerCase() == country.toLowerCase();
      final matchProvince     = province == null || province.isEmpty ||
          p.province.toLowerCase() == province.toLowerCase();
      final matchCity         = city == null || city.isEmpty ||
          p.city.toLowerCase() == city.toLowerCase();
      final matchCommune      = commune == null || commune.isEmpty ||
          p.commune.toLowerCase() == commune.toLowerCase();
      final matchTransaction  = transactionType == null || transactionType.isEmpty ||
          p.transactionType == transactionType;
      final matchType         = propertyType == null || propertyType.isEmpty ||
          p.type == propertyType;
      return matchCountry && matchProvince && matchCity &&
             matchCommune && matchTransaction && matchType;
    }).toList();

    // Tri : VIP (3) > Premium (2) > Standard (1) ; à égalité : boost récent en premier
    result.sort((a, b) {
      if (a.boostLevel != b.boostLevel) return b.boostLevel.compareTo(a.boostLevel);
      final aEnd = a.boostEnd ?? now;
      final bEnd = b.boostEnd ?? now;
      return bEnd.compareTo(aEnd);
    });
    return result;
  }

  /// ── DÉMARRAGE PROGRESSIF (2 phases) ─────────────────────────────────────
  /// Phase 1 : catégorie par défaut de l'accueil (Location + Maison / Villa)
  ///   → requête légère, l'accueil s'affiche immédiatement avec du contenu.
  /// Phase 2 : collection complète en ARRIÈRE-PLAN → les autres catégories
  ///   deviennent disponibles quelques secondes plus tard, sans bloquer.
  /// Indispensable pour rester rapide avec 10 000+ annonces.
  // ── Enrichissement avatars NON BLOQUANT ──────────────────────────────────
  // ⚡ PERF démarrage : la liste s'affiche IMMÉDIATEMENT (les annonces portent
  // déjà ownerAvatar dénormalisé) ; enrichWithAvatars (1 lecture/annonceur,
  // plafonné 4 s) tourne ensuite en arrière-plan et re-notifie.
  // Compteur de génération = garde anti-course : si la liste a été remplacée
  // entre-temps (ex. phase 2 arrivée pendant l'enrichissement de la phase 1),
  // le résultat obsolète est jeté au lieu d'écraser la liste plus récente.
  int _propsGeneration = 0;

  void _setProperties(List<PropertyModel> list) {
    _properties = list;
    _propsGeneration++;
    _applyFilters();
  }

  /// ⚡ PERF (phase 1) : si rien n'est encore affiché, montre tout de suite
  /// les annonces du cache local Firestore (session précédente). Le
  /// chargement serveur qui suit les remplace par les données fraîches.
  Future<void> _showCachedFirst() async {
    if (_properties.isNotEmpty) return;
    final cached = await _dataService.fetchCachedFirstPage();
    if (cached.isEmpty || _properties.isNotEmpty) return;
    _setProperties(cached);
    _isLoading = false;
    notifyListeners();
  }

  Future<void> _enrichAvatarsInBackground() async {
    final gen = _propsGeneration;
    try {
      final enriched = await _dataService.enrichWithAvatars(_properties);
      if (gen != _propsGeneration) return; // liste remplacée entre-temps
      _properties = enriched;
      _applyFilters();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadPropertiesProgressive() async {
    _isLoading = true;
    _historiqueMode = false;
    await _showCachedFirst();
    try {
      // Phase 1 — rapide : uniquement Maison / Villa (catégorie par défaut)
      final priority = await _dataService.getPriorityProperties();
      if (priority.isNotEmpty) {
        _setProperties(priority);
        _isLoading = false;
        notifyListeners(); // l'accueil peut s'afficher MAINTENANT
        unawaited(_enrichAvatarsInBackground());
      }
    } catch (_) {}
    // Phase 2 — ARRIÈRE-PLAN (non attendue par l'appelant) : la future
    // retournée se termine dès la phase 1 → le splash n'attend jamais le
    // chargement complet, crucial avec 10 000+ annonces.
    unawaited(_loadFullInBackground());
  }

  Future<void> _loadFullInBackground() async {
    // ⚡ PAGINATION SERVEUR (Lot C anticipé) : phase 2 = PREMIÈRE PAGE
    // (60 docs max, triés createdAt DESC) au lieu de toute la collection.
    // Les pages suivantes arrivent à la demande via loadMoreProperties()
    // (bouton « Voir plus » de l'accueil).
    // ⚠️ FIX premier démarrage conservé : jusqu'à 3 tentatives (backoff)
    // avant de conclure « aucune annonce » ; dernière tentative = fallback
    // fetch complet (couvre aussi d'éventuels docs legacy sans createdAt,
    // exclus d'un orderBy).
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        List<PropertyModel> visible;
        if (attempt < 2) {
          final page = await _dataService.fetchPropertiesPage(reset: true);
          visible = _dataService.filterPublicVisible(page);
        } else {
          // Fallback final : ancien chemin (collection complète)
          visible = await _dataService.getActiveProperties(forceRefresh: true);
        }
        if (visible.isNotEmpty) {
          // ⚡ Affichage IMMÉDIAT (ownerAvatar dénormalisé déjà présent) ;
          // avatars rafraîchis en arrière-plan, re-notification ensuite.
          _setProperties(visible);
          _isLoading = false;
          notifyListeners();
          unawaited(_enrichAvatarsInBackground());
          return;
        }
      } catch (_) {}
      // Résultat vide ou erreur. Si la phase 1 a déjà fourni du contenu,
      // on le garde tel quel (pas de retry inutile).
      if (_properties.isNotEmpty) break;
      if (attempt < 2) {
        await Future.delayed(Duration(seconds: 2 * (attempt + 1)));
      }
    }
    _isLoading = false;
    notifyListeners();
  }

  // ── PAGINATION « Voir plus » ────────────────────────────────────
  bool _loadingMore = false;
  bool get isLoadingMore => _loadingMore;

  /// True s'il reste des annonces à charger côté serveur.
  bool get hasMoreFromServer => _dataService.hasMoreProperties;

  /// Charge la page suivante et la FUSIONNE (dédup par id) dans la liste.
  Future<void> loadMoreProperties() async {
    if (_loadingMore || !_dataService.hasMoreProperties) return;
    _loadingMore = true;
    notifyListeners();
    try {
      final page = await _dataService.fetchPropertiesPage();
      if (page.isNotEmpty) {
        final visible = _dataService.filterPublicVisible(page);
        final ids = _properties.map((p) => p.id).toSet();
        // ⚡ Fusion immédiate (ownerAvatar dénormalisé déjà présent) ;
        // avatars rafraîchis en arrière-plan sur la liste fusionnée.
        _setProperties([
          ..._properties,
          ...visible.where((p) => !ids.contains(p.id)),
        ]);
        unawaited(_enrichAvatarsInBackground());
      }
    } catch (_) {}
    _loadingMore = false;
    notifyListeners();
  }

  Future<void> loadProperties({bool forceRefresh = false}) async {
    _historiqueMode = false;
    // ⚡ PAGINATION : si le flux progressif (splash) a déjà rempli la liste
    // et qu'on ne force pas, NE RIEN re-télécharger — 0 lecture Firestore.
    if (!forceRefresh && _properties.isNotEmpty) {
      _isLoading = false;
      notifyListeners();
      return;
    }
    _isLoading = true;
    await _showCachedFirst();
    // Pas de notifyListeners() ici — on n'annonce PAS le début du chargement
    // pour éviter un premier rendu "vide" qui cause le tremblement visuel.
    try {
      // Première page serveur (60 docs max) au lieu de toute la collection
      var page = await _dataService.fetchPropertiesPage(reset: true);
      var list = _dataService.filterPublicVisible(page);
      // ⚠️ FIX premier démarrage : résultat vide = possible échec réseau
      // transitoire → une relance, puis fallback fetch complet (couvre
      // aussi les docs legacy sans createdAt, exclus d'un orderBy).
      if (list.isEmpty) {
        await Future.delayed(const Duration(seconds: 2));
        list = await _dataService.getActiveProperties(forceRefresh: true);
      }
      // Ne JAMAIS écraser du contenu déjà affiché (phase 1 du progressif)
      // par une liste vide issue d'un échec.
      if (list.isNotEmpty || _properties.isEmpty) {
        // ⚡ Affichage immédiat, avatars rafraîchis en arrière-plan.
        _setProperties(list);
        unawaited(_enrichAvatarsInBackground());
      }
    } catch (e) {
      _error = 'Erreur de chargement';
    }
    _isLoading = false;
    notifyListeners(); // rendu unique, données complètes
  }

  /// Charge UNIQUEMENT les annonces vendues ou occupées dans les 3 derniers jours (72h).
  /// Utilisé exclusivement depuis SearchScreen en mode historique.
  Future<void> loadHistoriqueProperties() async {
    _isLoading = true;
    _historiqueMode = true;
    notifyListeners();
    try {
      final all = await _dataService.getProperties();
      final now = DateTime.now();
      _properties = all.where((p) {
        if (!(p.isSold || p.isRented)) return false;
        if (p.updatedAt == null) return false;
        return now.difference(p.updatedAt!).inHours < 72; // 3 jours
      }).toList();
      _applyFilters();
    } catch (e) {
      _error = 'Erreur de chargement historique';
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> loadAllProperties() async {
    _isLoading = true;
    // Pas de notifyListeners() au départ — évite le flash vide initial.
    try {
      _properties = await _dataService.getProperties();
      _filteredProperties = List.from(_properties);
    } catch (e) {
      _error = 'Erreur de chargement';
    }
    _isLoading = false;
    notifyListeners(); // rendu unique
  }

  Future<List<PropertyModel>> getUserProperties(String userId) async {
    return await _dataService.getUserProperties(userId);
  }

  Future<List<PropertyModel>> getPendingProperties() async {
    return await _dataService.getPendingProperties();
  }

  List<PropertyModel> getFeaturedProperties() {
    return _properties.where((p) => p.isFeatured).toList();
  }

  void search(String query) {
    _searchQuery = query;
    _applyFilters();
    notifyListeners();
  }

  void filterByType(String? type) {
    _selectedType = type;
    _applyFilters();
    notifyListeners();
  }

  void filterByTransaction(String? transaction) {
    _selectedTransaction = transaction;
    _applyFilters();
    notifyListeners();
  }

  void filterByCity(String? city) {
    _selectedCity = city;
    _applyFilters();
    notifyListeners();
  }

  void filterByPrice(double? min, double? max) {
    _minPrice = min;
    _maxPrice = max;
    _applyFilters();
    notifyListeners();
  }

  void filterByCommune(String? commune) {
    _selectedCommune = commune;
    _applyFilters();
    notifyListeners();
  }

  void filterByCountry(String? country) {
    _selectedCountry = country;
    _applyFilters();
    notifyListeners();
  }

  void filterByProvince(String? province) {
    _selectedProvince = province;
    _applyFilters();
    notifyListeners();
  }

  void clearFilters() {
    _searchQuery = '';
    _selectedType = null;
    _selectedTransaction = null;
    _selectedCity = null;
    _selectedCommune = null;
    _selectedCountry = null;
    _selectedProvince = null;
    _minPrice = null;
    _maxPrice = null;
    // Ne pas réinitialiser _historiqueMode ici — le mode est géré
    // par SearchScreen (loadProperties vs loadHistoriqueProperties)
    _applyFilters();
    notifyListeners();
  }

  // ── Helpers REF:IZ ─────────────────────────────────────────────────────────
  /// Extrait la référence complète IZ depuis la query (IZ inclus).
  /// Ex : "REF:IZ7326" → "IZ7326", "IZ7326" → "IZ7326", "iz 7326" → "IZ7326"
  /// Retourne null si la query ne ressemble pas à une référence IZ.
  static String? _extractRefSuffix(String query) {
    final q = query.trim().toUpperCase().replaceAll(RegExp(r'[\s:\-_]'), '');
    // Cas 1 : contient explicitement le préfixe IZ → extraire IZ + ce qui suit
    final matchIZ = RegExp(r'(IZ[A-Z0-9]{1,10})$').firstMatch(q);
    if (matchIZ != null) return matchIZ.group(1); // ex: "IZ7326"
    // Cas 2 : query = uniquement des chiffres (4 à 10) → les utilisateurs tapent
    // juste "2209" en pensant à la ref IZ2209 — traiter comme ref
    final matchDigits = RegExp(r'^[0-9]{4,10}$').firstMatch(q);
    if (matchDigits != null) return 'IZ${matchDigits.group(0)}'; // → "IZ2209"
    return null;
  }

  /// Vérifie si une annonce correspond à la référence IZ extraite.
  /// La référence affichée d'une annonce est : "IZ" + 4 derniers chars de p.id
  static bool _matchesRef(PropertyModel p, String izRef) {
    final id = p.id.toUpperCase();
    // Référence d'affichage : IZ + 4 derniers chars de l'ID
    final displayRef = 'IZ${id.length >= 4 ? id.substring(id.length - 4) : id}';
    // Suffixe seul (chiffres après IZ) pour match partiel sur l'ID complet
    final suffix = izRef.startsWith('IZ') ? izRef.substring(2) : izRef;

    if (displayRef == izRef) return true;          // match exact ref affichée
    if (displayRef.contains(izRef)) return true;   // ref affichée contient la query
    if (id.endsWith(suffix)) return true;          // l'ID complet se termine par les chiffres
    if (id.contains(suffix)) return true;          // l'ID contient les chiffres
    return false;
  }

  /// True si la query courante est une recherche par référence IZ.
  bool get isRefSearch => _extractRefSuffix(_searchQuery) != null;

  void _applyFilters() {
    final refSuffix = _extractRefSuffix(_searchQuery);

    // ── Mode REF : recherche par référence IZ (ex : REF:IZ7326) ─────────────
    // Tous les filtres géo/type sont ignorés — seule la référence compte.
    // Les boostées sont incluses (override de l'exclusion normale).
    if (refSuffix != null) {
      _filteredProperties = _properties
          .where((p) => _matchesRef(p, refSuffix))
          .toList();
      return;
    }

    // ── Mode normal : filtre classique ───────────────────────────────────────
    // Les annonces boostées sont exclues de la liste normale — elles s'affichent
    // dans la section "Offres Spéciales" via getBoostedProperties().
    _filteredProperties = _properties.where((p) {
      if (p.isBoostActive) return false;
      final matchesSearch = _searchQuery.isEmpty ||
          p.title.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          p.city.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          p.commune.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          (p.province ?? '').toLowerCase().contains(_searchQuery.toLowerCase()) ||
          p.type.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesType        = _selectedType == null || p.type == _selectedType;
      final matchesTransaction = _selectedTransaction == null || p.transactionType == _selectedTransaction;
      final matchesCity        = _selectedCity == null || p.city == _selectedCity;
      final matchesCommune     = _selectedCommune == null || p.commune == _selectedCommune;
      final matchesCountry     = _selectedCountry == null ||
          (p.province != null && AppConstants.getProvincesForCountry(_selectedCountry!)
              .any((prov) => prov == p.province)) ||
          _selectedCountry == AppConstants.defaultCountry;
      final matchesProvince    = _selectedProvince == null || p.province == _selectedProvince;
      final matchesMinPrice    = _minPrice == null || p.price >= _minPrice!;
      final matchesMaxPrice    = _maxPrice == null || p.price <= _maxPrice!;
      return matchesSearch && matchesType && matchesTransaction &&
          matchesCity && matchesCommune && matchesCountry &&
          matchesProvince && matchesMinPrice && matchesMaxPrice;
    }).toList();
  }


  Future<void> addProperty(PropertyModel property) async {
    await _dataService.addProperty(property);
    // ⚠️ FIX CRASH PUBLICATION : le rechargement complet de la collection
    // (docs lourds en base64) se fait en ARRIÈRE-PLAN, sans bloquer la fin
    // de la publication. L'ancien `await` provoquait un pic mémoire
    // (photos encodées encore en RAM + téléchargement de toutes les annonces)
    // → OOM et fermeture de l'app sur téléphones modestes.
    unawaited(loadAllProperties());
  }

  Future<void> updateProperty(PropertyModel property) async {
    await _dataService.updateProperty(property);
    await loadAllProperties();
  }

  Future<void> deleteProperty(String id) async {
    await _dataService.deleteProperty(id);
    await loadAllProperties();
  }

  /// Suppression douce (admin) — status → 'Supprimé' + deletedAt, restaurable 24 h
  Future<void> softDeleteProperty(String id, String reason) async {
    await _dataService.softDeleteProperty(id, reason);
    await loadAllProperties();
  }

  /// Restaurer une annonce supprimée → status → 'En attente'
  Future<void> restoreProperty(String id) async {
    await _dataService.restoreProperty(id);
    await loadAllProperties();
  }

  Future<void> updateStatus(String id, String status) async {
    await _dataService.updatePropertyStatus(id, status);
    await loadAllProperties();
  }

  Future<Map<String, dynamic>> getStats({bool forceRefresh = false}) async {
    return await _dataService.getAdminStats(forceRefresh: forceRefresh);
  }
}
