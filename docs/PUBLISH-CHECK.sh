#!/usr/bin/env bash
# Fails (exit 1) when a leak shows up in a file that would be published.
# Published files = everything git tracks or would track (untracked, not ignored). Skipped: LICENSE (author name),
# this script (it holds the patterns) and config.json.
# Generic patterns (below) ship with the repo: email addresses (example.com/.org allowed), tokens, Tailscale
# names, home paths, private IPs. Your own private words go one per line (extended regex, case-insensitive) in
# local/private-patterns.txt, which is gitignored; when it exists it is checked too.
# Image files are scanned for the same patterns in their metadata (exiftool when installed, else strings).
# Run before every publish: docs/PUBLISH-CHECK.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

EMAIL='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
TOKENS='ghp_|github_pat_|sk-[A-Za-z0-9]|xox[bp]-|AKIA[0-9A-Z]'
HOSTS='\.ts\.net|/Users/'
PRIV_IP='(^|[^0-9.])(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3})'
GENERIC="$TOKENS|$HOSTS|$PRIV_IP"
fail=0

# scan <label> <file or stdin text via function>: prints matching lines, sets fail.
scan_text() { # $1 = label, stdin = text
  local label="$1" text hit=0 out
  text="$(cat)"
  out="$(printf '%s\n' "$text" | grep -n -i -E "$GENERIC" )" && { printf '%s\n' "$out"; hit=1; }
  out="$(printf '%s\n' "$text" | grep -n -i -E "$EMAIL" | grep -v -i -E '@[A-Za-z0-9-]+\.(example\.com|example\.org)|@example\.(com|org)' )" && { printf '%s\n' "$out"; hit=1; }
  if [ -f local/private-patterns.txt ]; then
    out="$(printf '%s\n' "$text" | grep -n -i -E -f local/private-patterns.txt)" && { printf '%s\n' "$out"; hit=1; }
  fi
  if [ "$hit" -ne 0 ]; then echo "  ^ leak in $label"; fail=1; fi
}

while IFS= read -r f; do
  case "$f" in LICENSE|docs/PUBLISH-CHECK.sh|config.json|local/*) continue ;; esac
  [ -f "$f" ] || continue
  case "$f" in
    *.png|*.jpg|*.jpeg|*.gif|*.tiff|*.heic|*.webp|*.icns)
      # Metadata only: exiftool prints every tag; without it, printable strings in the file.
      if command -v exiftool >/dev/null 2>&1; then
        scan_text "$f (image metadata)" < <(exiftool -a -G1 -s "$f" 2>/dev/null | grep -v -E '^\[(File|System)\]')
      else
        scan_text "$f (image strings)" < <(strings -n 6 "$f")
      fi ;;
    *)
      grep -I -q . "$f" 2>/dev/null || continue
      scan_text "$f" < "$f" ;;
  esac
done < <(git ls-files -co --exclude-standard)

if [ "$fail" -ne 0 ]; then
  echo "PUBLISH-CHECK FAILED"
  exit 1
fi
note=""; [ -f local/private-patterns.txt ] || note=" (no local/private-patterns.txt: generic patterns only)"
echo "PUBLISH-CHECK passed: $(git ls-files -co --exclude-standard | wc -l | tr -d ' ') files$note"
