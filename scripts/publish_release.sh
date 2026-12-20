#!/usr/bin/env bash
# Publish dist/*.json.gz, dist/manifest.json and the tenant list as assets of release index-latest.
# Usage: publish_release.sh DIST_DIR TENANTS_FILE [WORK_DIR]
set -euo pipefail
DIST="$1"; TENANTS="$2"
TAG="index-latest"
if ! gh release view "$TAG" >/dev/null 2>&1; then
  gh release create "$TAG" --title "Job index (latest)" --notes "Built by .github/workflows/index.yml. See manifest.json." --latest=false
fi
# a bad run must not replace a good index: refuse anything under 80% of what is published (GitHub's servers can be blocked by
# sites that answer other machines). But a published index older than STALE_DAYS (3) is always replaced: its roles were read
# that long ago and many have closed since, and showing closed roles is worse than showing fewer (from 26 Nov to 20 Dec 2026 this
# guard kept a 25 Nov index live while every night built a fresh one). FORCE_PUBLISH=1 overrides the guard.
read -r new_total old_total old_age <<EOF_GUARD
$( (gh release download "$TAG" --pattern manifest.json --output - 2>/dev/null || echo '{}') | python3 -c "
import json, sys, time, calendar
old = json.load(sys.stdin); new = json.load(open('$DIST/manifest.json'))
built = old.get('built', '')
age = (time.time() - calendar.timegm(time.strptime(built, '%Y-%m-%dT%H:%M:%SZ'))) / 86400 if built else 0
print(new['total'], old.get('total', 0), int(age))")
EOF_GUARD
if [ "${FORCE_PUBLISH:-0}" != "1" ] && [ "$old_total" -gt 0 ] && [ "$new_total" -lt $((old_total * 8 / 10)) ]; then
  if [ "$old_age" -ge "${STALE_DAYS:-3}" ]; then
    echo "Publishing $new_total roles over $old_total: the published index is $old_age days old, and old roles are closed roles."
  else
    echo "Refusing to publish: $new_total roles against $old_total already published." >&2
    exit 1
  fi
fi
# upload shards first and the manifest last, so a reader never sees a manifest that points at missing files
gh release upload "$TAG" "$DIST"/*.json.gz "$TENANTS" --clobber
# the code-to-label map for the industry field, and the homepage cache so the next nightly run starts from it
[ -f "$DIST/industries.json" ] && gh release upload "$TAG" "$DIST/industries.json" --clobber
[ -f "$DIST/functions.json" ] && gh release upload "$TAG" "$DIST/functions.json" --clobber
[ -f "$DIST/companies.json" ] && gh release upload "$TAG" "$DIST/companies.json" --clobber
[ -f data/industry/homepages.json.gz ] && gh release upload "$TAG" data/industry/homepages.json.gz --clobber
gh release upload "$TAG" "$DIST/manifest.json" --clobber
# remove shard assets that the new manifest no longer lists
keep=$(python3 -c "import json,sys; m=json.load(open('$DIST/manifest.json')); print('\n'.join(s['file'] for s in m['shards']))")
for name in $(gh release view "$TAG" --json assets --jq '.assets[].name'); do
  case "$name" in
    manifest.json|tenants.json.gz|vc-eu.json.gz|vc-world.json.gz|homepages.json.gz) ;;   # vc-eu and vc-world are published by vc-eu.yml
    *.json.gz) echo "$keep" | grep -qx "$name" || gh release delete-asset "$TAG" "$name" --yes ;;
  esac
done
