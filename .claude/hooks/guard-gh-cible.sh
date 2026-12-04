#!/bin/sh
# Claude Code PreToolUse hook on shell commands (méthode 1.8.0, CLAUDE.md
# « Permissions et mode autonome »): gh's target is this app's repository.
# Without --repo (refused by the profiles), gh aims at the remote marked
# `gh-resolved` (`gh repo set-default`), or else picks one by name, upstream
# before origin. The « libre » profile lets the AI open a PR without a question
# (narrow rule `Bash(gh pr create *)`): it must land on REPO. So a command where
# `gh` and `pr` appear as words (once quotes and backslashes are removed) is
# refused unless:
#   - it is alone, on one line, starts with `gh pr` and is run from the project
#     root (no `cd x &&`, no `;`, `&`, `|`, `$(`, backquote);
#   - no variable moves gh's or git's target (GH_REPO, GH_HOST, GIT_CONFIG*,
#     GIT_DIR, GIT_WORK_TREE, GIT_COMMON_DIR; GIT_CONFIG_NOSYSTEM only drops a
#     scope);
#   - origin alone is marked (`base` or REPO), and every URL of origin, once
#     url.*.insteadOf or pushInsteadOf are applied, is REPO on github.com.
# Then no opinion: the rules decide. The app's name comes from REPO in
# guard-merge.sh (one place to fill); empty, every `gh pr` is refused.
# Limit: the hook sees its own environment, not a variable set by the shell
# profile alone; a name built at run time escapes any reading of the text.
# Input: the call's JSON on stdin. Output: the decision as JSON.
set -euf

decided=no
decide() {
  decided=yes
  jq -n --arg r "guard-gh-cible.sh: $1" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
  exit 0
}
pass() {
  decided=yes
  exit 0
}
# A stop without a decision (set -eu error) is a refusal, never a silent pass.
trap '[ "$decided" = yes ] || decide "unexpected stop of the guard."' EXIT

if ! command -v jq >/dev/null 2>&1; then
  echo "Refused by .claude/hooks/guard-gh-cible.sh: jq not found." >&2
  decided=yes
  exit 2
fi

input=$(cat)
command=$(printf '%s' "$input" | jq -r '.tool_input.command // ""') || decide "unreadable input."
cwd=$(printf '%s' "$input" | jq -r '.cwd // ""') || decide "unreadable input."
flat=$(printf '%s' "$command" | tr -d "\\\\'\"" | tr '\n\r' '  ')
word() {
  printf '%s\n' "$flat" | grep -qE "(^|[^A-Za-z0-9_.-])$1([^A-Za-z0-9_.-]|\$)"
}
word gh && word pr || pass

# Alone, first, on one line, from the project root.
cr=$(printf '\r')
case "$command" in
  *"
"* | *"$cr"* | *";"* | *"&"* | *"|"* | *'$('* | *'`'*)
    decide "a gh pr command is written alone, on one line, without shell syntax." ;;
esac
printf '%s\n' "$command" | grep -qE '^ *gh pr ' || decide "gh pr is written first, with no option before pr."
root=$(cd "${CLAUDE_PROJECT_DIR:-/nonexistent}" 2>/dev/null && pwd -P) || decide "unknown project directory."
here=$(cd "${cwd:-/nonexistent}" 2>/dev/null && pwd -P) || decide "unknown working directory."
[ "$root" = "$here" ] || decide "gh pr runs from the project root only."

# Variables that move gh's repository or git's configuration.
moved=$(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' |
  grep -E '^(GH_REPO|GH_HOST|GIT_CONFIG|GIT_CONFIG_(GLOBAL|SYSTEM|COUNT|PARAMETERS|KEY_[0-9]+|VALUE_[0-9]+)|GIT_DIR|GIT_WORK_TREE|GIT_COMMON_DIR)$' |
  head -1) || true
[ -z "$moved" ] || decide "$moved is set: gh's or git's target could be elsewhere."

repo=$(sed -n "s/^REPO='\(.*\)'\$/\1/p" "$(dirname "$0")/guard-merge.sh" 2>/dev/null) || repo=''
case "$repo" in
  */*) ;;
  *) decide "REPO is not filled in .claude/hooks/guard-merge.sh (owner/app)." ;;
esac
lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }
target=$(lower "$repo")

gitc() { git -C "$root" config "$@"; }
# Only origin is gh's target.
marks=$(gitc --get-regexp '^remote\..*\.gh-resolved$' 2>/dev/null) || marks=''
[ -n "$marks" ] || decide "gh must aim at origin (gh repo set-default $repo)."
printf '%s\n' "$marks" | while IFS= read -r line; do
  key=${line%% *}
  value=${line#* }
  [ "$key" = "remote.origin.gh-resolved" ] || exit 1
  [ "$value" = base ] || [ "$(lower "$value")" = "$target" ] || exit 1
done || decide "only origin is gh's target, marked base or $repo."
[ "$(printf '%s\n' "$marks" | wc -l | tr -d ' ')" = 1 ] || decide "origin is marked twice."

# Every URL of origin, rewritten or not, is REPO on github.com.
urls=$( (gitc --get-all remote.origin.url; gitc --get-all remote.origin.pushurl) 2>/dev/null) || true
[ -n "$(gitc --get-all remote.origin.url 2>/dev/null || true)" ] || decide "no origin remote."
rewrites=$(gitc --get-regexp '^url\..*\.(insteadof|pushinsteadof)$' 2>/dev/null) || rewrites=''
is_repo() {
  case "$(lower "$1")" in
    "https://github.com/$target" | "https://github.com/$target.git" | "https://github.com/$target/" | \
      "https://github.com/$target.git/" | "git@github.com:$target" | "git@github.com:$target.git" | \
      "ssh://git@github.com/$target" | "ssh://git@github.com/$target.git" | \
      "ssh://git@github.com/$target/" | "ssh://git@github.com/$target.git/") return 0 ;;
  esac
  return 1
}
printf '%s\n' "$urls" | while IFS= read -r url; do
  [ -n "$url" ] || continue
  is_repo "$url" || exit 1
  [ -n "$rewrites" ] || continue
  printf '%s\n' "$rewrites" | while IFS= read -r rule; do
    key=${rule%% *}
    prefix=${rule#* }
    base=${key#url.}
    base=${base%.*}
    [ -n "$prefix" ] || continue
    case "$url" in
      "$prefix"*) is_repo "$base${url#"$prefix"}" || exit 1 ;;
    esac
  done || exit 1
done || decide "origin must point at $repo only, url.*.insteadOf included."
pass
