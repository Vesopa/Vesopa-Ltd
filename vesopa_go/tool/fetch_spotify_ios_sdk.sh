#!/bin/sh
# Spotify's iOS SDK for spotify_sdk_ios (Vesopa Play, 2026-12-20).
#
# The plugin's Swift package points at ios-sdk/SpotifyiOS.xcframework, which
# only its CocoaPods prepare_command downloads; Go builds with Swift Package
# Manager, so run the plugin's own script (it clones spotify/ios-sdk at the
# tag it pins and keeps only the xcframework). Run after `flutter pub get`,
# from vesopa_go/.
set -e
dir=$(python3 - <<'PY'
import json, urllib.parse
for p in json.load(open('.dart_tool/package_config.json'))['packages']:
    if p['name'] == 'spotify_sdk_ios':
        print(urllib.parse.unquote(urllib.parse.urlparse(p['rootUri']).path)); break
PY
)
[ -n "$dir" ] || { echo "spotify_sdk_ios is not a dependency: nothing to fetch"; exit 0; }
cd "$dir/ios"
# The published package carries an empty SpotifyiOS.xcframework folder: look
# for the framework binary itself.
if [ -f spotify_sdk_ios/ios-sdk/SpotifyiOS.xcframework/ios-arm64/SpotifyiOS.framework/SpotifyiOS ]; then
  echo "SpotifyiOS.xcframework already in $dir"
  exit 0
fi
sh ./prepare-iOS-SDK.sh
ls spotify_sdk_ios/ios-sdk/SpotifyiOS.xcframework/ios-arm64/SpotifyiOS.framework/SpotifyiOS >/dev/null
echo "SpotifyiOS.xcframework fetched into $dir"
