#!/bin/bash
# Compile "R-Bloc.app". Nécessite seulement les Command Line Tools (xcode-select --install).
set -e
cd "$(dirname "$0")"

APP="build/R-Bloc.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -target "$(uname -m)-apple-macos11.0" *.swift -o "$APP/Contents/MacOS/RBloc"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

# Le Finder garde en cache l'icône d'une app recompilée au même endroit :
# on lui signale que le paquet a changé (sans effet sur la signature).
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"

echo "OK : $APP"
echo "Lancer : open \"$APP\""
