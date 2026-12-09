#!/usr/bin/env bash
set -euo pipefail

tap=${1:?Usage: bash scripts/validate.sh OWNER/TAP [--install]}
mode=${2:-}
if [[ -n "$mode" && "$mode" != "--install" ]]; then
  echo "Usage: bash scripts/validate.sh OWNER/TAP [--install]" >&2
  exit 2
fi

root=$(brew --repository "$tap")
shopt -s nullglob

for file in "$root"/Formula/*.rb; do
  ruby -c "$file"
  package="$tap/$(basename "$file" .rb)"
  brew audit --formula --online "$package"
  if [[ "$mode" == "--install" ]]; then
    brew install --formula "$package"
    brew test "$package"
    brew uninstall --formula "$package"
  fi
done

for file in "$root"/Casks/*.rb; do
  ruby -c "$file"
  package="$tap/$(basename "$file" .rb)"
  brew audit --cask --online "$package"
  if [[ "$mode" == "--install" ]]; then
    brew install --cask "$package"
    if [[ "$package" == "$tap/clash-verge-rev" ]]; then
      test -d "/Applications/Clash Verge.app"
    fi
    brew uninstall --cask "$package"
  fi
done
