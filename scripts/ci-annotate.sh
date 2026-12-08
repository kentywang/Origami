#!/usr/bin/env bash
# Passes xcodebuild output through unchanged and repeats compiler errors and
# failed test assertions as GitHub Actions annotations, so they show up on
# the commit and the pull request without opening the log.
#
#   make build 2>&1 | scripts/ci-annotate.sh
set -euo pipefail

root="${GITHUB_WORKSPACE:-$PWD}"
count=0
percent='%'
escaped='%25'
while IFS= read -r line; do
  printf '%s\n' "$line"
  if [[ "$line" =~ ^(/[^:]+):([0-9]+):([0-9]+:)?\ error:\ (.*)$ ]] && (( count < 40 )); then
    file="${BASH_REMATCH[1]#"$root"/}"
    message="${BASH_REMATCH[4]}"
    # Annotation text may not contain raw percent signs or line breaks.
    message="${message//$percent/$escaped}"
    printf '::error file=%s,line=%s::%s\n' "$file" "${BASH_REMATCH[2]}" "$message"
    count=$((count + 1))
  elif [[ "$line" =~ ^(error|ld):\ (.*)$ ]] && (( count < 40 )); then
    printf '::error::%s\n' "${line//$percent/$escaped}"
    count=$((count + 1))
  fi
done
