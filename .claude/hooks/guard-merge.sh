#!/bin/sh
# Claude Code PreToolUse hook on shell commands (méthode 1.4.0, CLAUDE.md « Mode autonome »).
# Decides every merge the AI attempts, in place of an « ask » rule:
#   - a command where `gh` and `merge` (or `alias`) appear as words, once quotes,
#     backslashes and line continuations are removed, is a merge attempt;
#   - the only accepted form is
#       gh pr merge <n> --repo <REPO> --merge|--squash --match-head-commit <40-hex sha>
#     anything else is refused (text quoting a merge goes through a file);
#   - into main: --squash, always asked; --merge refused;
#   - into groupe/*: --merge; allowed only when the porteur's setting
#     (${XDG_CONFIG_HOME:-~/.config}/<app>/autonomie.json, outside the repository)
#     says niveau « jalon » and fusionJalon « automatique », the ci-local status of
#     the exact commit is green, the PR touches no guard file, and — for a sensitive
#     PR — zoneSensible « sans-pause »; else asked;
#   - unreadable PR, status or invalid setting: refused.
# Input: the call's JSON on stdin. Output: the decision as JSON.
set -euf

# To fill when the app is created (owner/app). Empty: every merge is refused.
REPO=''
# Extended regex of the app's sensitive-zone paths (docs/CADRAGE.md), e.g.
# '^(src/auth/|src/export/)'. Empty: only the PR's « Zone sensible » line counts.
SENSITIVE_PATHS=''

decide() {
  jq -n --arg d "$1" --arg r "guard-merge.sh: $2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}

# Without jq the command cannot be read: refuse rather than let it through.
if ! command -v jq >/dev/null 2>&1; then
  echo "Refused by .claude/hooks/guard-merge.sh: jq not found." >&2
  exit 2
fi

command=$(jq -r '.tool_input.command // ""') || decide deny "unreadable input."

# What the shell would see once quoting is gone, on one line.
flat=$(printf '%s' "$command" | tr -d "\\\\'\"" | tr '\n\r' '  ')
word() {
  printf '%s\n' "$flat" | grep -qE "(^|[^A-Za-z0-9_.-])$1([^A-Za-z0-9_.-]|\$)"
}
word gh || exit 0
word alias && decide deny "gh aliases are refused (a merge could hide behind one)."
# gh api writes could merge, change a base branch or forge the ci-local status.
if word api && printf '%s\n' "$flat" |
  grep -qE 'graphql|(^|[[:space:]])(-[XfF]|--method|--field|--raw-field|--input)'; then
  decide deny "gh api writes are refused (merge, base branch, statuses go through their own commands)."
fi
if word edit && printf '%s\n' "$flat" | grep -qE '(^|[[:space:]])(-B|--base)'; then
  decide deny "changing a PR's base branch is refused."
fi
word merge || exit 0

# The template ships unfilled: no merge until the porteur names the repository.
printf '%s\n' "$REPO" | grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' ||
  decide deny "REPO is not filled in .claude/hooks/guard-merge.sh (owner/app)."
app=${REPO#*/}
case "$app" in .*) decide deny "invalid REPO in .claude/hooks/guard-merge.sh." ;; esac

# One line, one command, the exact form.
case "$command" in
  *"
"* | *"
"*) decide deny "a merge is written alone, on one line." ;;
esac
form="^gh pr merge [0-9]+ --repo $REPO --(merge|squash) --match-head-commit [0-9a-f]{40}\$"
printf '%s\n' "$command" | grep -qE "$form" ||
  decide deny "refused form. Only form: gh pr merge <n> --repo $REPO --merge|--squash --match-head-commit <40-character sha>. Text quoting a merge goes through a file (git commit -F, --body-file)."

number=$(printf '%s\n' "$command" | sed -E 's/^gh pr merge ([0-9]+) .*/\1/')
method=$(printf '%s\n' "$command" | sed -E 's/.* --(merge|squash) .*/\1/')
sha=$(printf '%s\n' "$command" | sed -E 's/.* --match-head-commit ([0-9a-f]{40})$/\1/')

pr=$(gh pr view "$number" --repo "$REPO" --json baseRefName,body,files 2>/dev/null) ||
  decide deny "unreadable PR."
base=$(printf '%s\n' "$pr" | jq -r '.baseRefName // empty' 2>/dev/null) || decide deny "unreadable PR."
[ -n "$base" ] || decide deny "unreadable PR base branch."

if [ "$base" = main ]; then
  [ "$method" = squash ] || decide deny "into main, merges use --squash."
  decide ask "merge into main: always the porteur's approval."
fi
case "$base" in
  groupe/*) ;;
  *) decide ask "base branch $base: the porteur's approval." ;;
esac
[ "$method" = merge ] || decide deny "into a group or jalon branch, commits are kept (--merge)."

settings="${XDG_CONFIG_HOME:-$HOME/.config}/$app/autonomie.json"
[ -e "$settings" ] || decide ask "merge into the jalon: the porteur's approval (no autonomous mode set)."
setting() {
  jq -er --arg k "$1" '.[$k] | strings' "$settings" 2>/dev/null
}
niveau=$(setting niveau) || decide deny "invalid setting $settings."
zone=$(setting zoneSensible) || decide deny "invalid setting $settings."
fusion=$(setting fusionJalon) || decide deny "invalid setting $settings."
case "$niveau" in manuel | ticket | jalon) ;; *) decide deny "invalid niveau in $settings." ;; esac
case "$zone" in pause | sans-pause) ;; *) decide deny "invalid zoneSensible in $settings." ;; esac
case "$fusion" in manuelle | automatique) ;; *) decide deny "invalid fusionJalon in $settings." ;; esac

[ "$niveau" = jalon ] && [ "$fusion" = automatique ] ||
  decide ask "merge into the jalon: the porteur's approval (autonomous merge not chosen)."

paths=$(printf '%s\n' "$pr" | jq -r '.files[]?.path' 2>/dev/null) || decide deny "unreadable PR files."
# A PR that changes the guards is never merged alone.
# gh cuts the list at 100 files: a longer one is not trusted.
[ "$(printf '%s\n' "$paths" | grep -c .)" -lt 100 ] || decide ask "100 files or more: the porteur's approval."
guards='^(\.claude/|\.github/|scripts/|\.husky/|(.*/)?package(-lock)?\.json$|\.npmrc$|\.nvmrc$|\.semgrep|\.gitleaks|\.gitignore$|CLAUDE\.md$|docs/CADRAGE\.md$|LICENSE$|SECURITY\.md$)'
if printf '%s\n' "$paths" | grep -qE "$guards"; then
  decide ask "the PR changes a guard file: the porteur's approval."
fi

# Only a green ci-local status proves the exact commit: with CI on GitHub Actions,
# a group or jalon branch has no CI of its own, so the merge is asked.
statuses=$(gh api "repos/$REPO/commits/$sha/statuses" 2>/dev/null) || decide ask "ci-local status unreadable."
state=$(printf '%s\n' "$statuses" | jq -r '[.[] | select(.context == "ci-local")][0].state // empty' 2>/dev/null) ||
  decide ask "ci-local status unreadable."
[ "$state" = success ] || decide ask "ci-local is not green on $sha."

# Sensitive unless the PR body has exactly one « Zone sensible » mention, written
# « · Zone sensible : non · » (pull request template), and no file matches
# SENSITIVE_PATHS.
body=$(printf '%s\n' "$pr" | jq -r '.body // ""')
sensitive=yes
if [ "$(printf '%s\n' "$body" | grep -o 'Zone sensible' | wc -l)" -eq 1 ] &&
  printf '%s\n' "$body" | grep -q '· Zone sensible : non ·'; then
  sensitive=no
fi
if [ -n "$SENSITIVE_PATHS" ] && printf '%s\n' "$paths" | grep -qE "$SENSITIVE_PATHS"; then
  sensitive=yes
fi
if [ "$sensitive" = yes ] && [ "$zone" != sans-pause ]; then
  decide ask "sensitive zone: the porteur's line-by-line review before merging."
fi

decide allow "automatic merge into $base (the porteur's autonomous mode)."
