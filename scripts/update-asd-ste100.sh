#!/usr/bin/env bash
# Merge new upstream changes to the asd-ste100 skill into this repo.
#
# Upstream keeps the skill in one folder of a larger blog repo. This script
# splits that folder's history onto a local branch with `git subtree split`,
# then merges the branch into asd-ste100/ with the subtree merge strategy.
# The blog objects stay in the local .git only. A push sends the split
# commits, not the blog.
#
# The merge stops before the commit, so you can examine the result, bump the
# version, and run the tests first.
#
# Usage: scripts/update-asd-ste100.sh [--no-merge]
#   --no-merge   Update the split branch and show the new commits. Do not merge.

set -euo pipefail

REMOTE=asd-ste100-upstream
REMOTE_URL=https://github.com/woosal1337/blog.git
REMOTE_BRANCH=main
UPSTREAM_PATH=videos/ep01-the-cure-for-ai-slop/asd-ste100
SPLIT_BRANCH=upstream-asd-ste100
LOCAL_PATH=asd-ste100

merge=1
case "${1:-}" in
    "") ;;
    --no-merge) merge=0 ;;
    *) echo "usage: $0 [--no-merge]" >&2; exit 2 ;;
esac

die() { echo "error: $*" >&2; exit 1; }

# `git subtree -h` exits 129, so match its output, not its status.
has_subtree() {
    local out
    out=$(git subtree -h 2>&1 || true)
    case "$out" in *"git subtree"*) return 0 ;; *) return 1 ;; esac
}

cd "$(git rev-parse --show-toplevel)"

[ -z "$(git status --porcelain --untracked-files=no)" ] ||
    die "the working tree has changes. Commit or stash them first."

# Some git builds (for example a git built from source in /usr/local) do not
# include git-subtree. Look for a copy from the system package and put its
# folder on the PATH, because git-subtree runs only as `git subtree`.
if ! has_subtree; then
    for dir in /usr/lib/git-core /usr/libexec/git-core \
               /usr/share/doc/git/contrib/subtree \
               /opt/homebrew/opt/git/libexec/git-core; do
        if [ -x "$dir/git-subtree" ]; then
            PATH="$dir:$PATH"
            export PATH
            break
        fi
    done
    has_subtree || die "git subtree is not installed."
fi

if ! git remote get-url "$REMOTE" >/dev/null 2>&1; then
    echo "Adding remote $REMOTE ($REMOTE_URL)"
    git remote add "$REMOTE" "$REMOTE_URL"
fi

echo "Fetching $REMOTE/$REMOTE_BRANCH"
git fetch --no-tags "$REMOTE" "$REMOTE_BRANCH"
upstream_ref="refs/remotes/$REMOTE/$REMOTE_BRANCH"

git cat-file -e "$upstream_ref:$UPSTREAM_PATH" 2>/dev/null ||
    die "$UPSTREAM_PATH does not exist in $REMOTE/$REMOTE_BRANCH."

# git subtree split refuses a prefix that is not in the working folder. Run it
# in a temporary worktree with no checkout, where the prefix is an empty folder.
worktree=$(mktemp -d)
cleanup() { git worktree remove --force "$worktree" >/dev/null 2>&1 || rm -rf "$worktree"; }
trap cleanup EXIT
git worktree add --quiet --no-checkout --detach "$worktree" "$upstream_ref"
mkdir -p "$worktree/$UPSTREAM_PATH"

echo "Splitting $UPSTREAM_PATH (this reads the full upstream history)"
new_tip=$(cd "$worktree" && git subtree split --quiet --prefix="$UPSTREAM_PATH" "$upstream_ref")

old_tip=$(git rev-parse --verify --quiet "refs/heads/$SPLIT_BRANCH" || true)
if [ -n "$old_tip" ] && ! git merge-base --is-ancestor "$old_tip" "$new_tip"; then
    die "the new split $new_tip does not contain $SPLIT_BRANCH ($old_tip). Upstream rewrote its history. Examine it before you continue."
fi
git branch --force "$SPLIT_BRANCH" "$new_tip"

new_commits=$(git log --oneline HEAD.."$SPLIT_BRANCH")
if [ -z "$new_commits" ]; then
    echo "No new upstream changes. $SPLIT_BRANCH is at $(git rev-parse --short "$new_tip")."
    exit 0
fi

echo
echo "New upstream commits:"
echo "$new_commits"
echo

if [ "$merge" -eq 0 ]; then
    echo "Merge them with: git merge --no-ff --no-commit -X subtree=$LOCAL_PATH $SPLIT_BRANCH"
    exit 0
fi

if git merge --no-ff --no-commit -X subtree="$LOCAL_PATH" \
       -m "Merge upstream $LOCAL_PATH ($(git rev-parse --short "$new_tip"))" \
       "$SPLIT_BRANCH"; then
    echo
    echo "The merge stopped before the commit. Next:"
else
    echo
    echo "The merge has conflicts. Next:"
    echo "  0. Fix the conflicts. Expect one in $LOCAL_PATH/.claude-plugin/plugin.json (the version)."
fi
cat <<EOF
  1. Examine the result: git diff --cached
  2. Set a version above upstream's in plugin.json and SKILL.md.
  3. Update the "based on upstream" note in $LOCAL_PATH/README.md.
  4. Run the tests (see $LOCAL_PATH/README.md).
  5. Commit: git commit
To cancel the merge: git merge --abort
EOF
