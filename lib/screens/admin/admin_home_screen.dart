import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/constants/app_constants.dart';
import '../../services/data_service.dart';
import '../../providers/auth_provider.dart';
import 'dashboard/admin_dashboard_screen.dart';
import 'reception/admin_reception_screen.dart';
import 'properties/admin_properties_screen.dart';
import 'users/admin_users_screen.dart';
import 'settings/admin_settings_screen.dart';
import 'ads/admin_ads_screen.dart';
import 'financier/admin_financier_home_screen.dart';
import 'service_client/admin_service_client_home_screen.dart';
import 'marketing/admin_marketing_home_screen.dart';
import '../public/home/public_home_screen.dart';

class AdminHomeScreen extends StatefulWidget {
  const AdminHomeScreen({super.key});
  @override
  State<AdminHomeScreen> createState() => _AdminHomeScreenState();
}

class _AdminHomeScreenState extends State<AdminHomeScreen> {
  int _currentIndex = 0;
  int _pendingCount = 0;
  final _ds = DataService();
  StreamSubscription<int>? _pendingSub;

  // Rôle courant (lu depuis SharedPreferences)
  String get _currentRole => _ds.currentUserRole;

  bool get _isAdminFinancier => _currentRole == AppConstants.roleAdminFinancier;
  bool get _isAdminServiceClient => _currentRole == AppConstants.roleAdminServiceClient;
  bool get _isAdminMarketing => _currentRole == AppConstants.roleAdminMarketing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startPendingStream();
      // Si on arrive ici sans SplashScreen (refresh direct sur /admin),
      // déclencher checkAuth() en arrière-plan.
      final auth = context.read<AuthProvider>();
      if (!auth.isLoggedIn) {
        auth.checkAuth();
      }
    });
  }

  /// Badge notifications TEMPS RÉEL : le compteur d'annonces « En attente »
  /// est alimenté par un snapshot Firestore — mise à jour instantanée
  /// dès qu'une annonce est soumise/approuvée/rejetée, sans action admin.
  void _startPendingStream() {
    if (_isAdminFinancier || _isAdminServiceClient || _isAdminMarketing) return; // pas besoin
    // Publication directe : badge = annonces en ligne « À vérifier »
    // + renouvellements en attente de validation.
    _pendingSub = _ds.moderationCountStream().listen((count) {
      if (mounted && count != _pendingCount) {
        setState(() => _pendingCount = count);
      }
    });
  }

  @override
  void dispose() {
    _pendingSub?.cancel();
    super.dispose();
  }

  // ── Admin Financier — écran unique ──────────────────────────────────────
  // appStoreBuild est une CONST : en build App Store, les écrans Financier et
  // Service Client ne sont jamais référencés → éliminés du binaire.
  // isIosNative : jamais affichés sur iOS, même sans le flag.
  Widget _buildFinancierScaffold() {
    if (AppConstants.appStoreBuild || AppConstants.isIosNative) {
      return _unavailableScaffold();
    }
    return const AdminFinancierHomeScreen();
  }

  // ── Admin Service Client — écran unique ─────────────────────────────────
  Widget _buildServiceClientScaffold() {
    if (AppConstants.appStoreBuild || AppConstants.isIosNative) {
      return _unavailableScaffold();
    }
    return const AdminServiceClientHomeScreen();
  }

  // Écran neutre affiché à la place des espaces de gestion retirés du build
  // App Store.
  Widget _unavailableScaffold() => Scaffold(
        backgroundColor: AppTheme.backgroundColor,
        appBar: AppBar(title: const Text('ImmoZone',
            style: TextStyle(fontFamily: 'Poppins'))),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Cet espace de gestion est disponible sur la version Android ou web.',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Poppins', fontSize: 14,
                  color: AppTheme.textSecondary),
            ),
          ),
        ),
      );

  // ── Admin Marketing — écran unique ──────────────────────────────────────
  Widget _buildMarketingScaffold() {
    return const AdminMarketingHomeScreen();
  }

  // ⚡ PERF : onglets construits À LA DEMANDE. Avant, l'IndexedStack
  // construisait les 6 écrans dès l'ouverture → Réception + Annonces
  // téléchargeaient toute la collection properties (photos base64),
  // Utilisateurs toute la collection users… en même temps que le
  // dashboard. Un onglet n'est construit qu'à sa première visite, puis
  // conservé (l'état reste vivant comme avant).
  final Set<int> _visited = {0};

  static Widget _screenAt(int i) {
    switch (i) {
      case 0: return const AdminDashboardScreen();
      case 1: return const AdminReceptionScreen();
      case 2: return const AdminPropertiesScreen();
      case 3: return const AdminUsersScreen();
      case 4: return const AdminAdsScreen();
      default: return const AdminSettingsScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Rôles spéciaux : écran dédié sans bottom nav
    if (_isAdminFinancier) return _buildFinancierScaffold();
    if (_isAdminServiceClient) return _buildServiceClientScaffold();
    if (_isAdminMarketing) return _buildMarketingScaffold();

    // Admin général : navigation complète
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: [
          for (int i = 0; i < 6; i++)
            _visited.contains(i) ? _screenAt(i) : const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (i) {
          // Dernier onglet = Accueil : ouvre la page d'accueil publique
          // sans changer l'onglet admin courant.
          if (i == 6) {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PublicHomeScreen()),
            );
            return;
          }
          setState(() {
            _currentIndex = i;
            _visited.add(i);
          });
        },
        type: BottomNavigationBarType.fixed,
        selectedItemColor: const Color(0xFFFFA726),
        unselectedItemColor: Colors.white60,
        // fontSize 8.5 : avec 7 onglets, les libellés complets (« Dashboard »,
        // « Utilisateurs », « Paramètres »…) tiennent sans être coupés
        selectedLabelStyle: const TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600, fontSize: 8.5),
        unselectedLabelStyle: const TextStyle(fontFamily: 'Poppins', fontSize: 8.5, color: Colors.white60),
        backgroundColor: AppTheme.primaryColor,
        items: [
          const BottomNavigationBarItem(
            icon: Icon(Icons.dashboard_outlined),
            activeIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          BottomNavigationBarItem(
            icon: _badgeIcon(Icons.inbox_outlined, _pendingCount),
            activeIcon: _badgeIcon(Icons.inbox_rounded, _pendingCount, active: true),
            label: 'Réception',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.home_work_outlined),
            activeIcon: Icon(Icons.home_work),
            label: 'Annonces',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.people_outline),
            activeIcon: Icon(Icons.people),
            label: 'Utilisateurs',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.campaign_outlined),
            activeIcon: Icon(Icons.campaign_rounded),
            label: 'Publicités',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.settings_outlined),
            activeIcon: Icon(Icons.settings),
            label: 'Paramètres',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.home_outlined),
            activeIcon: Icon(Icons.home_rounded),
            label: 'Accueil',
          ),
        ],
      ),
    );
  }

  Widget _badgeIcon(IconData icon, int count, {bool active = false}) {
    if (count <= 0) return Icon(icon);
    final label = count > 99 ? '99+' : '$count';
    // Badge bien visible : fond rouge vif, texte blanc gras, taille lisible
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon),
        Positioned(
          right: -10, top: -6,
          child: Container(
            constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.red,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white, width: 1.5),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 4, offset: const Offset(0, 1))],
            ),
            child: Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 11,
                    fontWeight: FontWeight.w900, fontFamily: 'Poppins',
                    height: 1.1),
                textAlign: TextAlign.center),
          ),
        ),
      ],
    );
  }
}
