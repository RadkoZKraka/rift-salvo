#!/bin/sh
# SessionStart hook: tells Claude whether this checkout is out of sync with GitHub,
# so it can greet the user with "pull first" / "you have unpushed work" etc.
# Plain stdout from a SessionStart hook is added to Claude's context.

cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0

branch=$(git symbolic-ref --short HEAD 2>/dev/null) || exit 0
upstream=$(git rev-parse --abbrev-ref '@{u}' 2>/dev/null) || exit 0

if ! timeout 15 git fetch --quiet 2>/dev/null && ! git fetch --quiet 2>/dev/null; then
  echo "[repo sync] Could not reach GitHub (offline?) — could not check whether $branch is up to date."
  exit 0
fi

behind=$(git rev-list --count "HEAD..$upstream")
ahead=$(git rev-list --count "$upstream..HEAD")
dirty=$(git status --porcelain)

[ "$behind" -eq 0 ] && [ "$ahead" -eq 0 ] && [ -z "$dirty" ] && exit 0

echo "[repo sync] At the start of your first reply, tell the user (in Polish) about the state below and offer to fix it."
if [ "$behind" -gt 0 ]; then
  echo "- $branch is $behind commit(s) behind $upstream (work pushed from another computer). Offer to run git pull. Incoming:"
  git log --format='    %h %ad %an: %s' --date=format:'%Y-%m-%d %H:%M' "HEAD..$upstream"
fi
if [ "$ahead" -gt 0 ]; then
  echo "- $branch has $ahead local commit(s) not pushed to $upstream. Offer to push."
fi
if [ -n "$dirty" ]; then
  echo "- Uncommitted local changes:"
  echo "$dirty" | sed 's/^/    /'
  [ "$behind" -gt 0 ] && echo "  (Pull may conflict with these — check before pulling.)"
fi
exit 0
