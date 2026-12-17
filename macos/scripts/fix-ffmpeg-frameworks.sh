#!/bin/sh
#
# FFmpegKit (dépendance de KSPlayer) livre ses frameworks macOS au format « à plat »
# d'iOS (Info.plist à la racine). Xcode les intègre à l'app, puis la validation macOS
# les refuse : « expected Versions/Current/Resources/Info.plist ».
#
# Lancé en pre-action du schéma (avant toute tâche de build), ce script remet chaque
# framework macOS des xcframeworks au format versionné attendu :
#   X.framework/Versions/A/{X, Headers, Modules, Resources/Info.plist}
#   X.framework/{X, Headers, Modules, Resources} -> Versions/Current/…
# Idempotent : un framework déjà versionné est laissé tel quel.
#
# Limite connue : avec xcodebuild sur un dossier de build vierge, le tout premier build peut
# encore échouer (les paquets sont récupérés après la pre-action) ; le suivant passe. Dans
# Xcode, les paquets sont résolus à l'ouverture du projet, avant le premier build.
#
set -eu

derived_data="${BUILD_DIR:?}/../.."
checkouts="$derived_data/SourcePackages/checkouts/FFmpegKit/Sources"

# Premier build (dossier de build vierge) : les paquets ne sont pas encore téléchargés.
if [ ! -d "$checkouts" ]; then
    xcodebuild -resolvePackageDependencies -project "${PROJECT_FILE_PATH:?}" -scheme TrackerMac \
        -derivedDataPath "$derived_data" >/dev/null || true
fi
[ -d "$checkouts" ] || exit 0

for framework in "$checkouts"/*.xcframework/macos-*/*.framework; do
    [ -d "$framework" ] || continue
    [ -d "$framework/Versions" ] && continue
    [ -f "$framework/Info.plist" ] || continue

    name=$(basename "$framework" .framework)
    version="$framework/Versions/A"
    chmod -R u+w "$framework"
    mkdir -p "$version/Resources"
    mv "$framework/Info.plist" "$version/Resources/Info.plist"
    mv "$framework/$name" "$version/$name"
    for dir in Headers Modules; do
        [ -d "$framework/$dir" ] && mv "$framework/$dir" "$version/$dir"
    done

    ln -s A "$framework/Versions/Current"
    ln -s "Versions/Current/$name" "$framework/$name"
    ln -s Versions/Current/Resources "$framework/Resources"
    for dir in Headers Modules; do
        [ -d "$version/$dir" ] && ln -s "Versions/Current/$dir" "$framework/$dir"
    done
done
