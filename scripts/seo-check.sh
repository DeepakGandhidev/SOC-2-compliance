#!/usr/bin/env bash
# Re-run the on-page audit. Exits non-zero if anything regressed.
# Run after any content change, and after ./scripts/migrate-domain.sh
set -uo pipefail
cd "$(dirname "$0")/.."

FAIL=0
note() { printf '  %-52s %s\n' "$1" "$2"; }
bad()  { FAIL=1; printf '  %-52s \033[31m%s\033[0m\n' "$1" "$2"; }

HOST=$(grep -o '<loc>https\?://[^/<]*' sitemap.xml | head -1 | sed 's|.*://||')
echo "Auditing on-page SEO for $HOST"
echo

echo "PAGES"
PAGES=$(find . -name '*.html' -not -path './.opencode/*' -not -path './.claude/*' -not -path './app/*' -not -name 'google*.html' | sort)
for f in $PAGES; do
  base=$(basename "$f")
  robots=$(grep -o 'name="robots" content="[^"]*"' "$f" | head -1 | sed 's/.*content="//;s/"$//')
  case "$robots" in *noindex*) note "${f#./}" "noindex — skipped"; continue ;; esac

  t=$(grep -o '<title>[^<]*</title>' "$f" | head -1 | sed 's/<[^>]*>//g')
  d=$(grep -o 'name="description" content="[^"]*"' "$f" | head -1 | sed 's/.*content="//;s/"$//')
  can=$(grep -c 'rel="canonical"' "$f")
  ld=$(grep -c 'application/ld+json' "$f")
  h1=$(grep -c '<h1' "$f")
  og=$(grep -c 'property="og:' "$f")

  problems=""
  [ ${#t} -lt 30 ] || [ ${#t} -gt 62 ] && problems="$problems title=${#t}"
  [ ${#d} -lt 120 ] || [ ${#d} -gt 165 ] && problems="$problems desc=${#d}"
  [ "$can" -ne 1 ] && problems="$problems canonical=$can"
  [ "$ld" -lt 1 ] && problems="$problems no-jsonld"
  [ "$h1" -ne 1 ] && problems="$problems h1=$h1"
  [ "$og" -lt 4 ] && problems="$problems og=$og"

  if [ -n "$problems" ]; then bad "${f#./}" "$problems"; else note "${f#./}" "ok"; fi
done

echo
echo "STRUCTURE"
# One page chrome per page, no repeated ids, no guide recommending itself.
# A generator bug once stitched a second footer and read-next list into 13
# guides; nothing else in this audit would have noticed.
for f in $PAGES; do
  case "$(grep -o 'name="robots" content="[^"]*"' "$f" | head -1)" in *noindex*) continue ;; esac
  problems=""
  [ "$(grep -c '<footer' "$f")" -ne 1 ] && problems="$problems footers=$(grep -c '<footer' "$f")"
  [ "$(grep -c '<header' "$f")" -ne 1 ] && problems="$problems headers=$(grep -c '<header' "$f")"
  dups=$(grep -o ' id="[^"]*"' "$f" | sort | uniq -d | tr -d ' \n')
  [ -n "$dups" ] && problems="$problems dup-ids:$dups"
  case "$f" in ./blog/soc-2-*)
    arts=$(grep -c '</article>' "$f"); [ "$arts" -ne 1 ] && problems="$problems articles=$arts"
    slug=$(basename "$f" .html)
    sed -n '/id="read-next"/,/<\/ul>/p' "$f" | grep -q "href=\"/blog/$slug\"" && problems="$problems links-to-itself" ;;
  esac
  if [ -n "$problems" ]; then bad "${f#./}" "$problems"; fi
done
echo "  checked header/footer/article counts, duplicate ids, self-links"

echo
echo "SITEMAP"
SM=$(grep -o '<loc>[^<]*</loc>' sitemap.xml | sed -e 's|<loc>||g' -e 's|</loc>||g' | sed "s|https://$HOST||" | sed 's|^$|/|')
for u in $SM; do
  case "$u" in
    /) f="index.html" ;;
    *) f="${u#/}.html" ;;
  esac
  [ "$u" = "/blog" ] && f="blog/index.html"
  if [ ! -f "$f" ]; then bad "$u" "in sitemap, no such file ($f)"; else note "$u" "-> $f"; fi
done

echo
echo "ORPHANS (indexable pages missing from sitemap)"
ORPH=0
for f in $PAGES; do
  robots=$(grep -o 'name="robots" content="[^"]*"' "$f" | head -1 | sed 's/.*content="//;s/"$//')
  case "$robots" in *noindex*) continue ;; esac
  slug="${f#./}"; slug="${slug%.html}"
  [ "$slug" = "index" ] && slug=""
  [ "$slug" = "blog/index" ] && slug="blog"
  if ! grep -q "<loc>https://$HOST/$slug</loc>" sitemap.xml; then bad "${f#./}" "not in sitemap"; ORPH=1; fi
done
[ "$ORPH" = "0" ] && note "none" "ok"

echo
echo "FILES"
[ -f robots.txt ] && note "robots.txt" "present" || bad "robots.txt" "MISSING"
[ -f llms.txt ] && note "llms.txt" "present" || bad "llms.txt" "MISSING"
grep -q "Sitemap: https://$HOST/sitemap.xml" robots.txt \
  && note "robots.txt sitemap line" "matches $HOST" \
  || bad "robots.txt sitemap line" "does not match $HOST"
K=$(ls -1 [0-9a-f]*.txt 2>/dev/null | head -1)
[ -n "$K" ] && note "indexnow key" "$K" || note "indexnow key" "none (optional)"

echo
if [ "$FAIL" = "0" ]; then echo "PASS — no regressions."; else echo "FAIL — see red rows above."; fi
exit $FAIL
