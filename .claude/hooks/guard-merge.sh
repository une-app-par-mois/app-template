#!/bin/sh
# Claude Code PreToolUse hook on shell commands (méthode 1.4.0, CLAUDE.md « Mode autonome »).
# Decides every merge the AI attempts, in place of an « ask » rule:
#   - a command where `gh` and `merge` (or `alias`) appear as words, once quotes,
#     backslashes and line continuations are removed, is a merge attempt;
#   - the only accepted form is
#       gh pr merge <n> --repo <REPO> --merge|--squash --match-head-commit <40-hex sha>
#     anything else is refused (text quoting a merge goes through a file);
#   - into main: --squash; --merge refused; asked, unless the « libre » profile
#     option fusionMain « automatique » holds (autonomie.sh: niveau « jalon »,
#     profile in place, files locked), the head is a groupe/* branch, the PR
#     touches no guard file, ci-local is green on the exact commit and — for a
#     sensitive jalon — zoneSensible « sans-relecture »;
#   - into groupe/*: --merge; allowed only when the porteur's setting
#     (~/.config/<app>/autonomie.json, outside the repository)
#     says niveau « jalon » and fusionJalon « automatique », the ci-local status of
#     the exact commit is green, the PR touches no guard file, and — for a sensitive
#     PR — zoneSensible « sans-pause » or « sans-relecture »; else asked;
#   - unreadable PR, status or invalid setting, or any unexpected stop: refused.
# Input: the call's JSON on stdin. Output: the decision as JSON.
set -euf

# To fill when the app is created (owner/app). Empty: every merge is refused.
REPO=''
# Extended regex of the app's sensitive-zone paths (docs/CADRAGE.md), e.g.
# '^(src/auth/|src/export/)'. Empty: every PR counts as sensitive.
SENSITIVE_PATHS=''

decided=no
decide() {
  decided=yes
  jq -n --arg d "$1" --arg r "guard-merge.sh: $2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}
pass() {
  decided=yes
  exit 0
}
# A stop without a decision (set -eu error) is a refusal, never a silent pass.
trap '[ "$decided" = yes ] || decide deny "unexpected stop of the guard."' EXIT

# Without jq the command cannot be read: refuse rather than let it through.
if ! command -v jq >/dev/null 2>&1; then
  echo "Refused by .claude/hooks/guard-merge.sh: jq not found." >&2
  decided=yes
  exit 2
fi

command=$(jq -r '.tool_input.command // ""') || decide deny "unreadable input."

# What the shell would see once quoting is gone, on one line.
flat=$(printf '%s' "$command" | tr -d "\\\\'\"" | tr '\n\r' '  ')
word() {
  printf '%s\n' "$flat" | grep -qE "(^|[^A-Za-z0-9_.-])$1([^A-Za-z0-9_.-]|\$)"
}
word gh || pass
word alias && decide deny "gh aliases are refused (a merge could hide behind one)."
# gh api writes could merge, change a base branch, forge the ci-local status or
# create a release and its tag. Short options may be grouped (-iX POST, -if):
# any single-dash group holding X, f or F counts (méthode 1.9.0, independent
# review). An alarm wire on the command's text, not a barrier: a command
# disguised by the shell gets past it.
if word api && printf '%s\n' "$flat" |
  grep -qE 'graphql|(^|[[:space:]])(-[A-Za-z]*[XfF]|--method|--field|--raw-field|--input)'; then
  decide deny "gh api writes are refused (merge, base branch, statuses go through their own commands)."
fi
if word edit && printf '%s\n' "$flat" | grep -qE '(^|[[:space:]])(-B|--base)'; then
  decide deny "changing a PR's base branch is refused."
fi
word merge || pass

# The template ships unfilled: no merge until the porteur names the repository.
printf '%s\n' "$REPO" | grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' ||
  decide deny "REPO is not filled in .claude/hooks/guard-merge.sh (owner/app)."
app=${REPO#*/}
case "$app" in .*) decide deny "invalid REPO in .claude/hooks/guard-merge.sh." ;; esac

# One line, one command, the exact form.
cr=$(printf '\r')
case "$command" in
  *"
"* | *"$cr"*) decide deny "a merge is written alone, on one line." ;;
esac
form='^gh pr merge [0-9]+ --repo [^ ]+ --(merge|squash) --match-head-commit [0-9a-f]{40}$'
refused="refused form. Only form: gh pr merge <n> --repo $REPO --merge|--squash --match-head-commit <40-character sha>. Text quoting a merge goes through a file (git commit -F) or avoids the command's words."
printf '%s\n' "$command" | grep -qE "$form" || decide deny "$refused"
# The repository is compared as plain text: a dot in REPO is not a wildcard.
[ "$(printf '%s\n' "$command" | sed -E 's/.* --repo ([^ ]+) .*/\1/')" = "$REPO" ] || decide deny "$refused"

number=$(printf '%s\n' "$command" | sed -E 's/^gh pr merge ([0-9]+) .*/\1/')
method=$(printf '%s\n' "$command" | sed -E 's/.* --(merge|squash) .*/\1/')
sha=$(printf '%s\n' "$command" | sed -E 's/.* --match-head-commit ([0-9a-f]{40})$/\1/')

pr=$(gh pr view "$number" --repo "$REPO" --json baseRefName,headRefName,body 2>/dev/null) ||
  decide deny "unreadable PR."
base=$(printf '%s\n' "$pr" | jq -r '.baseRefName // empty' 2>/dev/null) || decide deny "unreadable PR."
[ -n "$base" ] || decide deny "unreadable PR base branch."

settings="$HOME/.config/$app/autonomie.json"
setting() {
  jq -er --arg k "$1" '.[$k] | strings' "$settings" 2>/dev/null
}
# Every path the PR touches, old names of renamed files included (gh pr view
# only gives the new one, so a guard moved out of .claude/ would go unseen).
read_paths() {
  files=$(gh api "repos/$REPO/pulls/$number/files" --paginate 2>/dev/null) || decide deny "unreadable PR files."
  paths=$(printf '%s\n' "$files" | jq -r '.[] | .filename, (.previous_filename // empty)' 2>/dev/null) ||
    decide deny "unreadable PR files."
  [ -n "$paths" ] || decide deny "unreadable PR files."
  # A PR that changes the guards is never merged alone.
  # The files API stops at 3000 files: a longer list is not trusted.
  [ "$(printf '%s\n' "$paths" | grep -c .)" -lt 3000 ] || decide ask "3000 files or more: the porteur's approval."
  guards='^(\.claude/|\.github/|scripts/|\.husky/|(.*/)?package(-lock)?\.json$|\.npmrc$|\.nvmrc$|\.semgrep|\.gitleaks|\.gitignore$|(.*/)?CLAUDE(\.local)?\.md$|\.mcp\.json$|docs/CADRAGE\.md$|LICENSE$|SECURITY\.md$)'
  if printf '%s\n' "$paths" | grep -qE "$guards"; then
    decide ask "the PR changes a guard file: the porteur's approval."
  fi
}
# Only a green ci-local status proves the exact commit: with CI on GitHub Actions,
# a group or jalon branch has no CI of its own, so the merge is asked.
check_status() {
  statuses=$(gh api "repos/$REPO/commits/$sha/statuses" 2>/dev/null) || decide ask "ci-local status unreadable."
  state=$(printf '%s\n' "$statuses" | jq -r '[.[] | select(.context == "ci-local")][0].state // empty' 2>/dev/null) ||
    decide ask "ci-local status unreadable."
  [ "$state" = success ] || decide ask "ci-local is not green on $sha."
}
# Sensitive unless SENSITIVE_PATHS is filled, no file matches it, and the PR body
# has exactly one « Zone sensible » mention, written « · Zone sensible : non · »
# (pull request template). After read_paths.
is_sensitive() {
  [ -n "$SENSITIVE_PATHS" ] || return 0
  # grep answers 1 for « no sensitive file »; 2 (invalid expression) is sensitive.
  found=0
  printf '%s\n' "$paths" | grep -qE "$SENSITIVE_PATHS" || found=$?
  [ "$found" -eq 1 ] || return 0
  body=$(printf '%s\n' "$pr" | jq -r '.body // ""') || return 0
  if [ "$(printf '%s\n' "$body" | grep -o 'Zone sensible' | wc -l)" -eq 1 ] &&
    printf '%s\n' "$body" | grep -q '· Zone sensible : non ·'; then
    return 1
  fi
  return 0
}

if [ "$base" = main ]; then
  [ "$method" = squash ] || decide deny "into main, merges use --squash."
  # The « libre » profile's option (méthode 1.7.0), checked by autonomie.sh.
  sh "$(dirname "$0")/autonomie.sh" fusionMain "${CLAUDE_PROJECT_DIR:-}" "$app" 2>/dev/null ||
    decide ask "merge into main: the porteur's approval (fusionMain « automatique » not chosen, or its files not locked)."
  head_ref=$(printf '%s\n' "$pr" | jq -r '.headRefName // empty' 2>/dev/null) || decide deny "unreadable PR head branch."
  case "$head_ref" in
    groupe/?*) ;;
    *) decide ask "into main, only a group or jalon branch merges without the porteur." ;;
  esac
  read_paths
  check_status
  # zoneSensible absent: « pause », its default.
  zone=$(setting zoneSensible) || zone=pause
  case "$zone" in pause | sans-pause | sans-relecture) ;; *) decide deny "invalid zoneSensible in $settings." ;; esac
  if is_sensitive && [ "$zone" != sans-relecture ]; then
    decide ask "the jalon touches a sensitive zone: the porteur's review before main."
  fi
  decide allow "automatic merge of $head_ref into main (fusionMain « automatique »)."
fi
case "$base" in
  groupe/*) ;;
  *) decide ask "base branch $base: the porteur's approval." ;;
esac
[ "$method" = merge ] || decide deny "into a group or jalon branch, commits are kept (--merge)."

[ -e "$settings" ] || decide ask "merge into the jalon: the porteur's approval (no autonomous mode set)."
niveau=$(setting niveau) || decide deny "invalid setting $settings."
zone=$(setting zoneSensible) || decide deny "invalid setting $settings."
fusion=$(setting fusionJalon) || decide deny "invalid setting $settings."
case "$niveau" in manuel | ticket | jalon) ;; *) decide deny "invalid niveau in $settings." ;; esac
case "$zone" in pause | sans-pause | sans-relecture) ;; *) decide deny "invalid zoneSensible in $settings." ;; esac
case "$fusion" in manuelle | automatique) ;; *) decide deny "invalid fusionJalon in $settings." ;; esac

[ "$niveau" = jalon ] && [ "$fusion" = automatique ] ||
  decide ask "merge into the jalon: the porteur's approval (autonomous merge not chosen)."

read_paths
check_status
if is_sensitive && [ "$zone" = pause ]; then
  decide ask "sensitive zone: the porteur's line-by-line review before merging."
fi

decide allow "automatic merge into $base (the porteur's autonomous mode)."
