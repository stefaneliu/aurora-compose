#!/usr/bin/env bash
# Only inspect objects. Never run unreviewed code in this write-enabled job.
set -euo pipefail
base=https://github.com/aurora-admin-panel
out=$(mktemp)
trap 'rm -f "$out"' EXIT
git fetch --no-tags "$base/compose.git" main
official=$(git rev-parse FETCH_HEAD)
git push origin "$official:refs/heads/official-stable"
review=0
check_merge() {
  local repo=$1 mine=$2 theirs=$3 rc=0
  if git merge-base --is-ancestor "$theirs" "$mine"; then
    echo "- $repo: already included." >> "$out"
    return
  fi
  review=1
  git merge-tree --write-tree "$mine" "$theirs" >/dev/null || rc=$?
  if [ "$rc" = 0 ]; then
    echo "- $repo: clean text merge, integration tests still required." >> "$out"
  elif [ "$rc" = 1 ]; then
    echo "- $repo: merge conflicts, review manually." >> "$out"
  else
    echo "- $repo: incompatible history or merge check failed ($rc)." >> "$out"
  fi
}
echo "Official compose: $official" > "$out"
check_merge compose HEAD "$official"
for part in backend frontend; do
  mine=$(git rev-parse "HEAD:$part")
  target=$(git rev-parse "$official:$part" 2>/dev/null || true)
  name=$part
  if [ "$part" = frontend ]; then name=frontend-old; fi
  git fetch --no-tags "https://github.com/stefaneliu/aurora-$name.git" "$mine"
  if [[ $target =~ ^[a-f0-9]{40}$ ]] && git fetch --no-tags "$base/$name.git" "$target"; then
    check_merge "$name" "$mine" "$target"
  else
    review=1
    echo "- $part: upstream layout changed. Check native multi-key support." >> "$out"
  fi
done
for entry in backend:db9a8a76 frontend:d680d4ff; do
  name=${entry%:*}
  tip=$(git ls-remote --exit-code "$base/$name.git" refs/heads/main | cut -f1)
  echo "- $name main: $tip" >> "$out"
  if [[ $tip != "${entry#*:}"* ]]; then
    review=1
    echo "Review native SSH keys, periodic traffic, deployment and schema migration." >> "$out"
  fi
done
cat "$out" >> "$GITHUB_STEP_SUMMARY"
if [ "$review" = 1 ]; then
  title="Aurora upstream changes require review"
  issue=$(gh issue list --repo "$GITHUB_REPOSITORY" --state open --json title,number --jq '.[] | select(.title=="Aurora upstream changes require review") | .number' | head -1)
  if [ -n "$issue" ]; then
    gh issue edit "$issue" --repo "$GITHUB_REPOSITORY" --body-file "$out"
  else
    gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --body-file "$out"
  fi
fi
