#!/usr/bin/env bash
# Lists a Vesopa Go build on admin.vesopa.com/downloads (owner, 2026-12-21:
# "Publish the Android and iOS app to the admin.vesopa.com").
#
#   tool/admin_release.sh go-android <version> <file.apk> [notes]
#   tool/admin_release.sh go-ios <version> --link [notes]
#
# Over SSH to the box beside admin.vesopa.com, as windows-till-release.yml
# does it: the caller has set up ssh (askpass with VESOPA_SSH_PASSWORD).
# vesopa_admin/scripts/add-release.js records it; a version already there is
# refused, so a re-run says so and changes nothing.
set -euo pipefail
SERVER="${ADMIN_SERVER:-root@34.63.118.67}"
APP_USER="${ADMIN_APP_USER:-vesopasoftware}"
app="$1"; version="$2"; shift 2
private="/home/$APP_USER/web/admin.vesopa.com/private"
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\"'\"'/g")"; }
if [ "${1:-}" = "--link" ]; then
  notes="${2:-}"
  inner="cd $private/nodeapp && node scripts/add-release.js $app $version --link --by github"
  [ -n "$notes" ] && inner="$inner --notes $(q "$notes")"
  ssh -n "$SERVER" "su - $APP_USER -c $(q "$inner")"
  exit 0
fi
file="$1"; notes="${2:-}"
test -f "$file" || { echo "admin_release: $file not found" >&2; exit 1; }
name=$(basename "$file")
remote="$private/release-uploads/$(date -u +%Y%m%d_%H%M%S)-$app"
ssh -n "$SERVER" "mkdir -p '$remote'"
scp "$file" "$SERVER:$remote/$name"
inner="cd $private/nodeapp && node scripts/add-release.js $app $version $remote/$name --signed --by github"
[ -n "$notes" ] && inner="$inner --notes $(q "$notes")"
ssh -n "$SERVER" "chown -R $APP_USER:$APP_USER '$remote' && su - $APP_USER -c $(q "$inner"); rc=\$?; rm -rf '$remote'; exit \$rc"
