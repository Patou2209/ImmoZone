#!/usr/bin/env bash
# ============================================================================
# Build iOS App Store — ImmoZone
#
# À lancer sur le Mac depuis la racine du projet :
#   bash tool/build_appstore.sh
#
# Ce script :
#   1. Écarte temporairement les logos des opérateurs de paiement externes
#      (pubspec déclare le dossier assets/images/ → les fichiers absents ne
#      sont simplement pas embarqués dans l'ipa).
#   2. Compile l'ipa avec --dart-define=APP_STORE_BUILD=true : toutes les
#      branches de code dépendant de AppConstants.appStoreBuild (const) sont
#      ÉLIMINÉES du binaire par le compilateur AOT — code, chaînes de
#      caractères et écrans concernés n'existent pas dans l'app compilée.
#   3. Restaure les logos à la fin (même en cas d'échec).
#
# ⚠️ Ne JAMAIS builder l'ipa App Store sans ce script (ou sans le
#    --dart-define) : le build par défaut contient le flux Android complet.
# ============================================================================
set -e
cd "$(dirname "$0")/.."

LOGOS=(
  "assets/images/orange_money_logo.png"
  "assets/images/mpesa_logo.png"
  "assets/images/airtel_money_logo.png"
)

BACKUP_DIR="$(mktemp -d)"
restore_logos() {
  for f in "$BACKUP_DIR"/*; do
    [ -e "$f" ] && mv "$f" assets/images/
  done
}
trap restore_logos EXIT

echo "→ Mise à l'écart des logos opérateurs (restaurés en fin de build)…"
for f in "${LOGOS[@]}"; do
  [ -f "$f" ] && mv "$f" "$BACKUP_DIR/"
done

echo "→ flutter clean + pub get…"
flutter clean
flutter pub get

echo "→ Build ipa App Store (APP_STORE_BUILD=true)…"
flutter build ipa --release --dart-define=APP_STORE_BUILD=true

echo "✅ ipa prêt : build/ios/ipa/ (logos restaurés automatiquement)"
