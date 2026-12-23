#!/usr/bin/env bash
# Fails when a new commit was made with an e-mail address that isn't BMJ Software's or GitHub's own no-reply address, so a
# private address can't end up in the public history. It never prints an address, only the commit's number.
# Use: check-commit-addresses.sh <arguments for git rev-list>, for example: origin/main..HEAD
set -euo pipefail
ok() { case "${1,,}" in bmjsoftware@gmail.com|noreply@github.com|*@users.noreply.github.com) return 0;; *) return 1;; esac; }
list=$(git rev-list "$@")
bad=0; seen=0
for c in $list; do
  seen=$((seen+1)); hit=0
  ok "$(git show -s --format=%ae "$c")" || hit=1
  ok "$(git show -s --format=%ce "$c")" || hit=1
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    a="${line##*<}"; ok "${a%%>*}" || hit=1
  done < <(git show -s --format=%B "$c" | grep -iE '^(co-authored-by|signed-off-by):' || true)
  if [ "$hit" = 1 ]; then echo "other address found: commit $c"; bad=1; fi
done
echo "$seen new commit(s) looked at"
exit $bad
