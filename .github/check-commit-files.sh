#!/usr/bin/env bash
# Fails when a new commit adds or changes a file that YUMRAM writes while it runs: logs, "-last" lists, histories, settings,
# results. They describe the PC they come from and must never become public. The list is .gitignore: git leaves these files
# out by itself, unless someone adds one by force or before it was on the list, and that is what this finds.
# It prints the commit's number and the rule, never the file's content.
# Use: check-commit-files.sh <arguments for git rev-list>, for example: origin/main..HEAD
set -euo pipefail
list=$(git rev-list "$@")
bad=0; seen=0; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
for c in $list; do
  seen=$((seen+1))
  # git check-ignore ends with 0 (a rule fits), 1 (none fits) or more (it broke). Broken is a failure, never "all is fine".
  git diff-tree --root -r -c -z --no-commit-id --name-only --diff-filter=d "$c" > "$tmp/names"
  code=0; git check-ignore --no-index -v -z --stdin < "$tmp/names" > "$tmp/rules" 2>/dev/null || code=$?
  if [ "$code" -gt 1 ]; then echo "commit $c could not be checked (git check-ignore ended with $code)"; exit 2; fi
  hit=$(tr '\0' '\n' < "$tmp/rules" | awk 'NR%4==3' | grep -v '^!' | sort -u || true)
  if [ -n "$hit" ]; then echo "a file YUMRAM writes itself is in commit $c (rule: $(echo $hit))"; bad=1; fi
done
echo "$seen new commit(s) looked at for working files"
exit $bad
