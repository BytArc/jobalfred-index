#!/usr/bin/env bash
# The Workday and Oracle feed read from a Mac they answer (they refuse GitHub's servers, and Cloudflare challenges the AWS server).
# Hour-long runs, each continuing where the last stopped (tenants read under FEED_MAX_AGE_HOURS ago are skipped); after every run
# the feed so far is published to release aws-feed with the gh CLI's own sign-in (no token file). Workday is read at about one
# request a second; the first 429 or challenge stops all Workday hosts for that run (polite.py).
# Usage: feed_mac.sh [RUNS]   (default 30)
set -uo pipefail
cd "$(dirname "$0")/.."
REPO=BytArc/jobalfred-index
mkdir -p work/feed work/logs
echo $$ > work/feed-mac.pid
for i in $(seq 1 "${1:-30}"); do
  curl -fsSL --retry 3 -o work/tenants.json.gz.new https://github.com/$REPO/releases/download/index-latest/tenants.json.gz \
    && mv work/tenants.json.gz.new work/tenants.json.gz
  log=work/logs/run-$(date -u +%Y%m%d-%H%M).log; t0=$(date +%s)
  nice -n 10 python3 -u -m jobalfred_index feed --only "${FEED_SOURCES:-workday,oracle}" --minutes "${FEED_MINUTES:-60}" \
    --state work/feed.db --tenants work/tenants.json.gz --extra-tenants data/companies/tenants.json --feed-out work/feed \
    --carry-days 3 --industry-budget 0 --new-max "${FEED_NEW_MAX:-100}" --max-age-hours "${FEED_MAX_AGE_HOURS:-20}" \
    --host-pace "${FEED_WORKDAY_PACE:-.myworkdayjobs.com=1.0:2}" > "$log" 2>&1
  echo "$(date -u +%FT%TZ) run $i exit $? $(grep -E 'feed written' "$log" | tail -1 | cut -c1-260)"
  grep -E "ABORTED|Traceback" "$log" | tail -3
  new=$(ls -1t work/feed/feed-*.jsonl.gz 2>/dev/null | head -1)
  if [ -n "$new" ]; then
    gh release upload aws-feed "$new" --clobber -R $REPO && echo "published $(basename "$new")"
    for old in $(gh release view aws-feed -R $REPO --json assets --jq '.assets[].name' | grep '^feed-' | sort -r | tail -n +3); do
      gh release delete-asset aws-feed "$old" --yes -R $REPO
    done
    ls -1t work/feed/feed-*.jsonl.gz | tail -n +4 | xargs rm -f
  fi
  # a run that ended early had nothing left to read (or was refused): wait before the next pass
  [ $(( $(date +%s) - t0 )) -lt 1500 ] && /bin/sleep 1800
done
rm -f work/feed-mac.pid
