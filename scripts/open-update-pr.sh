#!/usr/bin/env bash
set -euo pipefail

cask=Casks/clash-verge-rev.rb
if git diff --quiet -- "$cask"; then
  echo "No cask update to propose."
  exit 0
fi

version=$(sed -nE 's/^  version "([0-9]+\.[0-9]+\.[0-9]+)"$/\1/p' "$cask")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
branch="automation/clash-verge-rev-v$version"
owner=${GITHUB_REPOSITORY%%/*}

existing_pr=$(gh api --method GET "repos/$GITHUB_REPOSITORY/pulls" \
  -f "head=$owner:$branch" -f "base=$BASE_BRANCH" -f state=all --jq '.[0].html_url // empty')
if [[ -n "$existing_pr" ]]; then
  echo "An update PR already exists for v$version: $existing_pr"
  exit 0
fi

git_with_auth=(git -c credential.helper= -c 'credential.helper=!gh auth git-credential')
base_ref="refs/heads/$BASE_BRANCH"
remote_base=$("${git_with_auth[@]}" ls-remote origin "$base_ref" | cut -f1)
if [[ "$remote_base" != "$(git rev-parse HEAD)" ]]; then
  echo "Default branch moved during verification. Retry from its latest commit." >&2
  exit 1
fi

git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git add -- "$cask"
git commit -m "clash-verge-rev: update to $version"

update_ref="refs/heads/$branch"
remote_update=$("${git_with_auth[@]}" ls-remote origin "$update_ref")
if [[ -z "$remote_update" ]]; then
  "${git_with_auth[@]}" push origin "HEAD:$update_ref"
else
  "${git_with_auth[@]}" fetch --no-tags origin "$update_ref"
  if ! git diff --quiet HEAD FETCH_HEAD || [[ "$(git rev-parse HEAD^)" != "$(git rev-parse FETCH_HEAD^)" ]]; then
    echo "Existing update branch differs. Inspect it before retrying." >&2
    exit 1
  fi
fi

gh pr create --repo "$GITHUB_REPOSITORY" --base "$BASE_BRANCH" --head "$branch" \
  --title "clash-verge-rev: update to $version" \
  --body "Upstream: https://github.com/clash-verge-rev/clash-verge-rev/releases/tag/v$version

Downloaded the Apple Silicon and Intel DMGs and matched both SHA-256 digests to the GitHub Releases API."
