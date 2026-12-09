import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/utils/share_helper.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/text_formatter.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:typed_data';
import 'dart:io';
import '../../../providers/auth_provider.dart';
import '../../../providers/property_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/widgets/property_card.dart';
import '../../../models/property_model.dart';
import '../../../models/user_model.dart';
import '../../auth/login_screen.dart';
import '../property_detail/property_detail_screen.dart';
import '../post_property/edit_property_screen.dart';
import '../../../services/data_service.dart';
import '../../../core/widgets/recharge_form_widget.dart';
import '../parrainage/user_parrainage_screen.dart';
import '../../../core/widgets/property_image.dart';
import '../../../services/storage_service.dart';
import '../../../services/firebase_session_service.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<PropertyModel> _myProperties = [];
  bool _loading = true;
  int _availableCredits = 0;
  final DataService _ds = DataService();
  bool _uploadingPhoto = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final auth = context.read<AuthProvider>();
    final userId = auth.currentUser?.id;
    if (userId != null) {
      final credits = await _ds.getUserAvailableCredits(userId);
      if (mounted) setState(() => _availableCredits = credits);
    }
    if (auth.currentUser?.role == AppConstants.roleAnnonceur) {
      final props = await context.read<PropertyProvider>()
          .getUserProperties(auth.currentUser!.id);
      if (mounted) setState(() { _myProperties = props; _loading = false; });
    } else {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.currentUser;
    final isAnnonceur = user?.role == AppConstants.roleAnnonceur;

    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      body: CustomScrollView(
        slivers: [
          // Header
          SliverAppBar(
            expandedHeight: 200,
            pinned: true,
            backgroundColor: AppTheme.primaryColor,
            foregroundColor: Colors.white,
            // ── Retour + Refresh à gauche ───────────────────────────────
            automaticallyImplyLeading: false,
            leadingWidth: 100,
            leading: Row(mainAxisSize: MainAxisSize.min, children: [
              if (Navigator.of(context).canPop())
                const BackButton(color: Colors.white),
              IconButton(
                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                tooltip: 'Rafraîchir',
                onPressed: _load,
              ),
            ]),
            title: const Text('Mon Profil',
                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600)),
            actions: [
              // ── Badge solde crédits dans l'AppBar ─────────────────────
              if (isAnnonceur)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                    decoration: BoxDecoration(
                      color: _availableCredits > 0
                          ? AppTheme.accentColor.withValues(alpha: 0.9)
                          : Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _availableCredits > 0
                            ? AppTheme.accentColor
                            : Colors.white.withValues(alpha: 0.35),
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _availableCredits > 0
                              ? Icons.toll_rounded
                              : Icons.account_balance_wallet_outlined,
                          color: Colors.white,
                          size: 13,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '$_availableCredits crédit${_availableCredits != 1 ? 's' : ''}',
                          style: const TextStyle(
                            fontFamily: 'Poppins',
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => _showEditProfile(context, user),
              ),
              PopupMenuButton(
                icon: const Icon(Icons.more_vert),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    onTap: () async {
                      await auth.logout();
                      if (!context.mounted) return;
                      Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute(builder: (_) => const LoginScreen()),
                        (_) => false,
                      );
                    },
                    child: const ListTile(
                      leading: Icon(Icons.logout, color: Colors.red),
                      title: Text('Déconnexion',
                          style: TextStyle(color: Colors.red, fontFamily: 'Poppins')),
                      dense: true,
                    ),
                  ),
                ],
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppTheme.primaryDark, AppTheme.primaryLight],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: SafeArea(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(height: 40),
                      // ── Photo de profil (cliquable) ────────────────────────
                      Stack(
                        alignment: Alignment.bottomRight,
                        children: [
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: user?.avatar != null && user!.avatar!.isNotEmpty
                                  ? () => _showFullscreenPhoto(context, user)
                                  : null,
                              child: CircleAvatar(
                                radius: 42,
                                backgroundColor: Colors.white.withValues(alpha: 0.25),
                                child: _buildAvatarContent(user),
                              ),
                            ),
                          ),
                          // Bouton modifier photo
                          Positioned(
                            bottom: 0,
                            right: 0,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: _uploadingPhoto ? null : () => _pickAndUploadPhoto(context, auth),
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: AppTheme.accentColor,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 2),
                                  ),
                                  child: _uploadingPhoto
                                      ? const Padding(
                                          padding: EdgeInsets.all(5),
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2, color: Colors.white),
                                        )
                                      : const Icon(Icons.camera_alt_rounded,
                                          color: Colors.white, size: 14),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        user?.name ?? '',
                        style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w700,
                          color: Colors.white, fontFamily: 'Poppins',
                        ),
                      ),
                      const SizedBox(height: 6),
                      // ── Solde crédits + Badge rôle ─────────────────────────
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Badge rôle
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isAnnonceur ? Icons.home_outlined : Icons.search,
                                  color: Colors.white, size: 13,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  user?.roleLabel ?? '',
                                  style: const TextStyle(
                                    fontSize: 11, color: Colors.white,
                                    fontWeight: FontWeight.w600, fontFamily: 'Poppins',
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Badge solde crédits
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: _availableCredits > 0
                                  ? AppTheme.accentColor.withValues(alpha: 0.85)
                                  : Colors.white.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: _availableCredits > 0
                                    ? AppTheme.accentColor
                                    : Colors.white.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _availableCredits > 0
                                      ? Icons.toll_rounded
                                      : Icons.account_balance_wallet_outlined,
                                  color: Colors.white, size: 13,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'Solde : $_availableCredits crédit${_availableCredits != 1 ? 's' : ''}',
                                  style: const TextStyle(
                                    fontSize: 11, color: Colors.white,
                                    fontWeight: FontWeight.w700, fontFamily: 'Poppins',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          SliverToBoxAdapter(
            child: Column(
              children: [
                // Info Card
                Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 10, offset: const Offset(0, 2))],
                  ),
                  child: Column(
                    children: [
                      _infoRow(Icons.email_outlined, 'Email', user?.email ?? ''),
                      const Divider(height: 20),
                      _infoRow(Icons.phone_outlined, 'Téléphone', user?.phone ?? ''),
                      if (user?.city != null) ...[
                        const Divider(height: 20),
                        _infoRow(Icons.location_city_outlined, 'Ville', user!.city!),
                      ],
                    ],
                  ),
                ),

                // Stats for annonceurs
                if (isAnnonceur) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(child: _statCard('Actives',
                            '${_myProperties.where((p) => p.status == 'Actif' && !p.isExpired).length}',
                            Icons.check_circle_outline, AppTheme.successColor)),
                        const SizedBox(width: 12),
                        Expanded(child: _statCard('En attente',
                            '${_myProperties.where((p) => p.status == 'En attente').length}',
                            Icons.pending_outlined, AppTheme.warningColor)),
                        const SizedBox(width: 12),
                        Expanded(child: _statCard('Expirées',
                            '${_myProperties.where((p) => p.isExpired && p.status != 'En attente').length}',
                            Icons.timer_off_outlined, Colors.red)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // My Properties Tab
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    child: DefaultTabController(
                      length: 2,
                      child: Column(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: TabBar(
                              controller: _tabController,
                              indicatorColor: AppTheme.primaryColor,
                              labelColor: AppTheme.primaryColor,
                              unselectedLabelColor: AppTheme.textSecondary,
                              labelStyle: const TextStyle(
                                  fontFamily: 'Poppins', fontSize: 13, fontWeight: FontWeight.w600),
                              tabs: const [
                                Tab(text: 'Mes annonces'),
                                Tab(text: 'Paramètres'),
                              ],
                            ),
                          ),
                          SizedBox(
                            height: 400,
                            child: TabBarView(
                              controller: _tabController,
                              children: [
                                _myPropertiesTab(),
                                _settingsTab(context, auth),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else ...[
                  _settingsTab(context, auth),
                ],
                const SizedBox(height: 80),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Contenu de l'avatar (photo ou initiales) ─────────────────────────────
  Widget _buildAvatarContent(UserModel? user) {
    final avatarData = user?.avatar;
    if (avatarData != null && avatarData.isNotEmpty) {
      try {
        return ClipOval(
          child: PropertyImage.avatarImage(avatarData,
              width: 84, height: 84, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _initialsWidget(user)),
        );
      } catch (_) {
        return _initialsWidget(user);
      }
    }
    return _initialsWidget(user);
  }

  Widget _initialsWidget(UserModel? user) {
    return Text(
      user?.initials ?? '?',
      style: const TextStyle(
        fontSize: 28, fontWeight: FontWeight.w700,
        color: Colors.white, fontFamily: 'Poppins',
      ),
    );
  }

  // ── Affichage plein écran de la photo ─────────────────────────────────────
  void _showFullscreenPhoto(BuildContext context, UserModel user) {
    final avatarData = user.avatar;
    if (avatarData == null || avatarData.isEmpty) return;

    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: EdgeInsets.zero,
        child: Stack(children: [
          InteractiveViewer(
            child: Center(
              child: Builder(builder: (ctx) {
                try {
                  return PropertyImage.avatarImage(avatarData,
                      fit: BoxFit.contain,
                      width: MediaQuery.of(context).size.width,
                      height: MediaQuery.of(context).size.height);
                } catch (_) {
                  return const Icon(Icons.broken_image, color: Colors.white, size: 64);
                }
              }),
            ),
          ),
          Positioned(
            top: 40, right: 16,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white30),
                  ),
                  child: const Icon(Icons.close, color: Colors.white, size: 22),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  // ── Sélectionner et enregistrer la photo de profil ────────────────────────
  Future<void> _pickAndUploadPhoto(BuildContext context, AuthProvider auth) async {
    final user = auth.currentUser;
    if (user == null) return;

    final picker = ImagePicker();
    try {
      final XFile? picked = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 50,
        maxWidth: 512,
        maxHeight: 512,
      );
      if (picked == null) return;

      setState(() => _uploadingPhoto = true);

      // Lire les bytes selon la plateforme
      final Uint8List bytes;
      if (kIsWeb) {
        bytes = await picked.readAsBytes();
      } else {
        bytes = await File(picked.path).readAsBytes();
      }

      // Envoi vers Firebase Storage (plus de base64 dans Firestore) —
      // session Firebase requise par les règles Storage.
      if (!context.mounted) return;
      final hasSession =
          await FirebaseSessionService.ensureSession(context, userId: user.id);
      if (!hasSession) {
        throw Exception(
            'Confirmation du mot de passe nécessaire pour changer votre photo.');
      }
      final isPng = picked.name.toLowerCase().endsWith('.png');
      final avatarUrl = await StorageService().uploadAvatar(
        userId: user.id,
        bytes: bytes,
        contentType: isPng ? 'image/png' : 'image/jpeg',
        previous: user.avatar,
      );

      // Sauvegarder l'URL dans Firestore via updateUser
      final updatedUser = user.copyWith(avatar: avatarUrl);
      await _ds.updateUser(updatedUser);

      // Mettre à jour la session locale dans AuthProvider
      auth.updateCurrentUserLocally(updatedUser);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Photo de profil mise à jour !',
                style: TextStyle(fontFamily: 'Poppins')),
            backgroundColor: AppTheme.successColor,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorHelper.friendly(e),
                style: const TextStyle(fontFamily: 'Poppins')),
            backgroundColor: AppTheme.errorColor,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Widget _myPropertiesTab() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: AppTheme.accentColor));
    }
    if (_myProperties.isEmpty) {
      return const Center(
        child: Text('Aucune annonce publiée',
            style: TextStyle(color: AppTheme.textSecondary, fontFamily: 'Poppins')),
      );
    }

    // Séparer annonces actives/en attente et expirées
    // ⚠️ Une annonce 'En attente' (renouvellement en cours de validation)
    // garde son ancienne date dépassée → elle reste côté actif, pas expirée.
    // ⚠️ Une annonce 'Retiré' (retrait admin) n'est JAMAIS renouvelable :
    // elle reste dans la liste principale avec son motif.
    bool isRenewable(PropertyModel p) =>
        p.isExpired && p.status != 'En attente' && !p.isWithdrawn;
    final expiredProps = _myProperties.where(isRenewable).toList();
    final activeProps =
        _myProperties.where((p) => !isRenewable(p)).toList();

    return ListView(
      padding: const EdgeInsets.only(top: 14),
      children: [
        // ── Annonces actives / en attente ────────────────────────────────
        if (activeProps.isNotEmpty) ...[
          ...activeProps.map((p) => _buildPropertyItem(p, expired: false)),
        ] else
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Center(
              child: Text('Aucune annonce active',
                  style: TextStyle(color: AppTheme.textSecondary,
                      fontFamily: 'Poppins', fontSize: 12)),
            ),
          ),

        // ── Section annonces expirées ─────────────────────────────────────
        if (expiredProps.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.red.withValues(alpha: 0.25)),
            ),
            child: Row(children: [
              const Icon(Icons.timer_off_outlined, color: Colors.red, size: 15),
              const SizedBox(width: 7),
              Text(
                'Annonces expirées (${expiredProps.length}) — '
                'non visibles au public',
                style: const TextStyle(fontFamily: 'Poppins', fontSize: 11,
                    fontWeight: FontWeight.w600, color: Colors.red),
              ),
            ]),
          ),
          ...expiredProps.map((p) => _buildPropertyItem(p, expired: true)),
        ],
        const SizedBox(height: 20),
      ],
    );
  }

  /// Construit la carte d'une annonce avec ses actions selon son état.
  Widget _buildPropertyItem(PropertyModel p, {required bool expired}) {
    final hoursElapsed = DateTime.now().difference(p.createdAt).inHours;
    final canEdit = !expired && !p.isWithdrawn && hoursElapsed < 24;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Carte de l'annonce (avec opacité réduite si expirée)
          Opacity(
            opacity: expired ? 0.7 : 1.0,
            child: PropertyCard(
              property: p,
              showStatus: true,
              onShare: () => _shareProperty(p),
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => PropertyDetailScreen(property: p))),
            ),
          ),

          // ── Barre d'actions ──────────────────────────────────────────
          Container(
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: expired
                  ? Colors.red.withValues(alpha: 0.04)
                  : Colors.white,
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(12),
                bottomRight: Radius.circular(12),
              ),
              border: expired
                  ? Border.all(color: Colors.red.withValues(alpha: 0.2))
                  : null,
              boxShadow: [BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 4, offset: const Offset(0, 2),
              )],
            ),
            child: expired
                // ── ANNONCE EXPIRÉE : bouton Renouveler ─────────────────
                ? Row(children: [
                    const Icon(Icons.timer_off_outlined,
                        size: 14, color: Colors.red),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        p.expiresAt != null
                            ? 'Expirée le ${_formatDate(p.expiresAt!)}'
                            : 'Annonce expirée',
                        style: const TextStyle(fontFamily: 'Poppins',
                            fontSize: 10, color: Colors.red),
                      ),
                    ),
                    // Bouton Renouveler
                    ElevatedButton.icon(
                      onPressed: () => _confirmRenew(context, p),
                      icon: const Icon(Icons.refresh_rounded,
                          size: 14, color: Colors.white),
                      label: const Text('Renouveler',
                          style: TextStyle(fontFamily: 'Poppins',
                              fontSize: 11, fontWeight: FontWeight.w700,
                              color: Colors.white)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        elevation: 1,
                      ),
                    ),
                  ])
                // ── ANNONCE ACTIVE : Modifier (24h) + Supprimer ─────────
                // (annonce RETIRÉE : motif affiché, pas de modification)
                : Row(children: [
                    if (p.isWithdrawn)
                      Expanded(
                        child: Text(
                          'Retirée par l’équipe ImmoZone — motif : '
                          '${(p.withdrawReason ?? '').isNotEmpty ? p.withdrawReason : 'non-respect des règles'}',
                          style: const TextStyle(fontFamily: 'Poppins',
                              fontSize: 10, color: AppTheme.statusWithdrawn,
                              fontWeight: FontWeight.w600),
                        ),
                      )
                    else
                      const Spacer(),
                    if (canEdit) ...[
                      IconButton(
                        onPressed: () async {
                          final result = await Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => EditPropertyScreen(property: p)),
                          );
                          if (result == true && mounted) _load();
                        },
                        icon: const Icon(Icons.edit_outlined,
                            size: 20, color: AppTheme.accentColor),
                        tooltip: 'Modifier',
                        padding: const EdgeInsets.all(8),
                        constraints: const BoxConstraints(),
                      ),
                      const SizedBox(width: 4),
                    ],
                    IconButton(
                      onPressed: () => _confirmDelete(context, p),
                      icon: const Icon(Icons.delete_outline,
                          size: 20, color: Colors.red),
                      tooltip: 'Supprimer',
                      padding: const EdgeInsets.all(8),
                      constraints: const BoxConstraints(),
                    ),
                    const SizedBox(width: 4),
                  ]),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

  Future<void> _shareProperty(PropertyModel p) => ShareHelper.shareProperty(p);

  Future<void> _confirmDelete(BuildContext ctx, PropertyModel p) async {
    final confirmed = await showDialog<bool>(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer l\'annonce',
            style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w700,
                fontSize: 16)),
        content: Text(
          'Voulez-vous vraiment supprimer "${p.title}" ?\nCette action est irréversible.',
          style: const TextStyle(fontFamily: 'Poppins', fontSize: 13,
              color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Annuler',
                style: TextStyle(fontFamily: 'Poppins', color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dCtx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Supprimer',
                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await context.read<PropertyProvider>().deleteProperty(p.id);
      setState(() => _myProperties.removeWhere((x) => x.id == p.id));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Annonce supprimée',
                style: TextStyle(fontFamily: 'Poppins')),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // ── Renouveler une annonce expirée (PAYANT — mêmes règles qu'une publication) ──
  // Flux : vérif du droit (essai/quota/crédits) → si solde insuffisant,
  // redirection vers l'espace de recharge (RechargeDialog) → sinon dialogue de
  // confirmation avec le coût affiché → prélèvement (consumePublicationRight)
  // → renewProperty → traçage (recordPublicationCharge).
  Future<void> _confirmRenew(BuildContext ctx, PropertyModel p) async {
    // Annonce rejetée → parcours "Réessayer" (mêmes règles, libellés adaptés)
    final bool isRetry = p.status == 'Rejeté' || p.status == 'Rejete';
    final auth = context.read<AuthProvider>();
    final user = auth.currentUser;
    if (user == null) return;

    // 1. Vérifier le droit de publication (rafraîchit le cache des zones si besoin)
    final right = await _ds.checkPublicationRight(user.id,
        commune: p.commune, days: 30, transactionType: p.transactionType);
    final required = _ds.getCreditsForCommune(p.commune,
        days: 30, transactionType: p.transactionType);
    final available = await _ds.getUserAvailableCredits(user.id);
    final bool isFree = right == 'free_trial' || right == 'free_quota';
    final bool enough =
        isFree || (right == 'paid_credit' && available >= required);
    if (!mounted) return;

    // 2. Solde insuffisant → reconduire vers l'espace de paiement / recharge
    if (!enough) {
      final goRecharge = await showDialog<bool>(
        context: context,
        builder: (dCtx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTheme.errorColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.account_balance_wallet_rounded,
                  color: AppTheme.errorColor, size: 18),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('Crédits insuffisants',
                  style: TextStyle(fontFamily: 'Poppins',
                      fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ]),
          content: Text(
            'Le renouvellement de « ${p.title} » coûte '
            '$required crédit${required > 1 ? 's' : ''} '
            '(${p.commune} · ${p.transactionType} · 30 jours).\n\n'
            'Solde actuel : $available crédit${available != 1 ? 's' : ''}.'
            // Apple 3.1.1 : aucune mention de recharge sur iOS (anti-steering)
            '${AppConstants.iosReaderMode ? '' : '\n\nVeuillez recharger votre compte pour continuer.'}',
            style: const TextStyle(fontFamily: 'Poppins', fontSize: 13,
                color: AppTheme.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx, false),
              child: Text(
                  AppConstants.iosReaderMode ? 'Fermer' : 'Annuler',
                  style: const TextStyle(fontFamily: 'Poppins',
                      color: AppTheme.textSecondary)),
            ),
            // Apple 3.1.1 : pas de bouton Recharger sur iOS
            if (!AppConstants.iosReaderMode)
              ElevatedButton.icon(
                onPressed: () => Navigator.pop(dCtx, true),
                icon: const Icon(Icons.add_circle_outline_rounded,
                    size: 16, color: Colors.white),
                label: const Text('Recharger',
                    style: TextStyle(fontFamily: 'Poppins',
                        fontWeight: FontWeight.w600, color: Colors.white)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.accentColor,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
              ),
          ],
        ),
      );
      if (goRecharge == true && mounted) {
        // Espace de paiement : même flux éprouvé que post_property (CAS 4b)
        await showDialog(
          context: context,
          builder: (_) => RechargeDialog(user: user, ds: _ds),
        );
        // Rafraîchir le solde après une éventuelle recharge —
        // l'utilisateur pourra recliquer sur « Renouveler » ensuite.
        await _load();
      }
      return;
    }

    // 3. Confirmation avec affichage du coût réel
    final String costLabel = right == 'free_trial'
        ? 'Gratuit (période d\'essai)'
        : right == 'free_quota'
            ? 'Gratuit (quota disponible)'
            : '$required crédit${required > 1 ? 's' : ''} '
              '(solde : $available)';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTheme.primaryColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.refresh_rounded,
                color: AppTheme.primaryColor, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(isRetry ? 'Réessayer la publication' : 'Renouveler l\'annonce',
                style: const TextStyle(fontFamily: 'Poppins',
                    fontWeight: FontWeight.w700, fontSize: 15)),
          ),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('"${p.title}"',
                style: const TextStyle(fontFamily: 'Poppins',
                    fontSize: 13, fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.primaryColor.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                isRetry
                    ? 'L\'annonce sera soumise à nouveau pour validation. '
                      'Pensez à corriger le motif du rejet avant de réessayer.\n\n'
                      'Durée de publication : 30 jours.'
                    : 'L\'annonce sera remise en attente de validation '
                      'et redeviendra visible au public après approbation.\n\n'
                      'Durée de renouvellement : 30 jours.',
                style: const TextStyle(fontFamily: 'Poppins', fontSize: 12,
                    color: AppTheme.textSecondary),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.accentColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: AppTheme.accentColor.withValues(alpha: 0.25)),
              ),
              child: Text(
                'Coût du renouvellement : $costLabel',
                style: const TextStyle(fontFamily: 'Poppins', fontSize: 12.5,
                    fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Annuler',
                style: TextStyle(fontFamily: 'Poppins',
                    color: AppTheme.textSecondary)),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(dCtx, true),
            icon: const Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
            label: Text(isRetry ? 'Réessayer' : 'Renouveler',
                style: const TextStyle(fontFamily: 'Poppins',
                    fontWeight: FontWeight.w600, color: Colors.white)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryColor,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        // 4. RE-VÉRIFICATION finale (protection anti-race) puis PRÉLÈVEMENT
        final rightNow = await _ds.checkPublicationRight(user.id,
            commune: p.commune, days: 30, transactionType: p.transactionType);
        final availNow = await _ds.getUserAvailableCredits(user.id);
        final okNow = rightNow == 'free_trial' || rightNow == 'free_quota' ||
            (rightNow == 'paid_credit' && availNow >= required);
        if (!okNow) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  'Solde insuffisant : $availNow disponible, $required requis.',
                  style: const TextStyle(fontFamily: 'Poppins')),
              backgroundColor: AppTheme.errorColor,
              behavior: SnackBarBehavior.floating,
            ));
          }
          return;
        }
        final charge = await _ds.consumePublicationRight(user.id,
            commune: p.commune, days: 30, transactionType: p.transactionType);
        await _ds.renewProperty(p.id, days: 30);
        await _ds.recordPublicationCharge(p.id, charge);
        await _load();
        if (mounted) {
          final debited = (charge['credits'] as int? ?? 0);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                debited > 0
                    ? '✅ Annonce renouvelée — $debited crédit${debited > 1 ? 's' : ''} débité${debited > 1 ? 's' : ''}. En attente de validation.'
                    : '✅ Annonce renouvelée (gratuit) — en attente de validation',
                style: const TextStyle(fontFamily: 'Poppins'),
              ),
              backgroundColor: AppTheme.primaryColor,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(ErrorHelper.friendly(e),
                  style: const TextStyle(fontFamily: 'Poppins')),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  Widget _settingsTab(BuildContext context, AuthProvider auth) {
    return ListView(
      padding: const EdgeInsets.only(top: 14),
      children: [
        // ── Parrainage ─────────────────────────────────────────────────────
        // Apple 3.1.1 : le parrainage mentionne les recharges → masqué sur iOS
        if (!AppConstants.iosReaderMode)
        _settingsTileColored(
          Icons.card_giftcard_rounded,
          AppTheme.orangeColor,
          'Parrainage',
          () => Navigator.of(context).push(
            MaterialPageRoute(
                builder: (_) => const UserParrainageScreen()),
          ),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppTheme.orangeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              'Gagner des crédits',
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppTheme.orangeColor,
              ),
            ),
          ),
        ),
        const Divider(height: 1, indent: 16, endIndent: 16),
        _settingsTile(Icons.notifications_outlined, 'Notifications', () {}),
        _settingsTile(Icons.security_outlined, 'Sécurité & Confidentialité', () {}),
        _settingsTile(Icons.help_outline, 'Aide & Support', () {}),
        _settingsTile(Icons.info_outline, 'À propos d\'ImmoZone', () {}),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 0),
          child: OutlinedButton.icon(
            onPressed: () async {
              await auth.logout();
              if (!context.mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const LoginScreen()),
                (_) => false,
              );
            },
            icon: const Icon(Icons.logout, color: Colors.red),
            label: const Text('Déconnexion',
                style: TextStyle(color: Colors.red, fontFamily: 'Poppins')),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Colors.red),
              padding: const EdgeInsets.symmetric(vertical: 9),
            ),
          ),
        ),
        const SizedBox(height: 12),
        // 🍎 Exigence Apple 5.1.1(v) : suppression de compte accessible in-app.
        // Bouton pleine largeur, clairement visible (exigé par la review Apple).
        OutlinedButton.icon(
          onPressed: _confirmDeleteAccount,
          icon: const Icon(Icons.delete_forever_outlined,
              color: Color(0xFFB71C1C), size: 20),
          label: const Text('Supprimer mon compte',
              style: TextStyle(
                  color: Color(0xFFB71C1C),
                  fontFamily: 'Poppins',
                  fontWeight: FontWeight.w600)),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: Color(0xFFB71C1C)),
            backgroundColor: const Color(0xFFB71C1C).withValues(alpha: 0.05),
            padding: const EdgeInsets.symmetric(vertical: 9),
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  /// 🍎 Suppression définitive du compte (exigence Apple / Google Play).
  /// Double confirmation, puis appel de la Cloud Function authentifiée.
  Future<void> _confirmDeleteAccount() async {
    final auth = context.read<AuthProvider>();
    final user = auth.currentUser;
    if (user == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer votre compte ?',
            style: TextStyle(
                fontFamily: 'Poppins', fontWeight: FontWeight.w700, fontSize: 16)),
        content: const Text(
          'Cette action est DÉFINITIVE et irréversible :\n\n'
          '• Votre profil et vos informations personnelles seront supprimés\n'
          '• Vos crédits restants seront perdus\n'
          '• Vos annonces seront retirées de la plateforme\n'
          '• Vous ne pourrez plus vous reconnecter avec ce compte\n\n'
          'Voulez-vous vraiment continuer ?',
          style: TextStyle(fontFamily: 'Poppins', fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler',
                style: TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Supprimer définitivement',
                style: TextStyle(fontFamily: 'Poppins', color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // Deuxième confirmation : saisie du mot de passe (ré-authentification —
    // les comptes téléphone+mot de passe n'ont pas de session Firebase Auth).
    final pwdController = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Dernière confirmation',
            style: TextStyle(
                fontFamily: 'Poppins', fontWeight: FontWeight.w700, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Entrez votre mot de passe pour confirmer la suppression définitive de votre compte.',
              style: TextStyle(fontFamily: 'Poppins', fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: pwdController,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Mot de passe',
                labelStyle: const TextStyle(fontFamily: 'Poppins', fontSize: 13),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler', style: TextStyle(fontFamily: 'Poppins')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, pwdController.text.trim()),
            child: const Text('Oui, supprimer',
                style: TextStyle(fontFamily: 'Poppins', color: Colors.red,
                    fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (password == null || password.isEmpty || !mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    try {
      final msg =
          await _ds.deleteOwnAccount(userId: user.id, password: password);
      if (!mounted) return;
      Navigator.of(context).pop(); // ferme le loader
      await auth.logout();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg, style: const TextStyle(fontFamily: 'Poppins')),
        backgroundColor: Colors.green,
      ));
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop(); // ferme le loader
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ErrorHelper.friendly(e),
            style: const TextStyle(fontFamily: 'Poppins')),
        backgroundColor: Colors.red,
      ));
    }
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppTheme.accentColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: AppTheme.accentColor, size: 18),
        ),
        const SizedBox(width: 14),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(
                fontSize: 11, color: AppTheme.textHint, fontFamily: 'Poppins')),
            Text(value, style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w500, fontFamily: 'Poppins')),
          ],
        ),
      ],
    );
  }

  Widget _statCard(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(
              fontSize: 20, fontWeight: FontWeight.w700,
              color: color, fontFamily: 'Poppins')),
          Text(label, style: const TextStyle(
              fontSize: 10, color: AppTheme.textSecondary, fontFamily: 'Poppins')),
        ],
      ),
    );
  }

  Widget _settingsTile(IconData icon, String label, VoidCallback onTap,
      {Widget? trailing}) {
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: AppTheme.accentColor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: AppTheme.accentColor, size: 18),
      ),
      title: Text(label, style: const TextStyle(
          fontSize: 14, fontFamily: 'Poppins', fontWeight: FontWeight.w500)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: AppTheme.textHint),
      onTap: onTap,
    );
  }

  /// Variante avec couleur personnalisée pour l'icône (ex: Parrainage en orange)
  Widget _settingsTileColored(IconData icon, Color color, String label,
      VoidCallback onTap, {Widget? trailing}) {
    return ListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(label, style: const TextStyle(
          fontSize: 14, fontFamily: 'Poppins', fontWeight: FontWeight.w500)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: AppTheme.textHint),
      onTap: onTap,
    );
  }

  void _showEditProfile(BuildContext context, UserModel? user) {
    if (user == null) return;
    final nameCtrl = TextEditingController(text: user.name);
    final phoneCtrl = TextEditingController(text: user.phone);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
          left: 24, right: 24, top: 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Modifier le profil',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700,
                    fontFamily: 'Poppins')),
            const SizedBox(height: 20),
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(
                // Agence → « Nom de l'agence » (cohérent avec l'inscription)
                labelText: user.category == AppConstants.categoryAgence
                    ? 'Nom de l\'agence'
                    : 'Nom complet',
                prefixIcon: const Icon(Icons.person_outline, color: AppTheme.accentColor),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Téléphone',
                prefixIcon: Icon(Icons.phone_outlined, color: AppTheme.accentColor),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () async {
                  final updated = user.copyWith(
                    // Title Case : uniformise les noms dès la saisie
                    name: TextFormatter.toTitleCase(nameCtrl.text.trim()),
                    phone: phoneCtrl.text.trim(),
                  );
                  await _ds.updateUser(updated);
                  await context.read<AuthProvider>().refreshUser();
                  if (!context.mounted) return;
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Profil mis à jour avec succès!'),
                      backgroundColor: AppTheme.successColor,
                    ),
                  );
                },
                child: const Text('Enregistrer'),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}
