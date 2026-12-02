#!/bin/sh
# Claude Code PreToolUse hook on shell commands (méthode 1.7.0, CLAUDE.md
# « Permissions et mode autonome »): the only sends the AI runs.
#   - a command where `git` and `push` appear as words (once quotes and
#     backslashes are removed) is, alone and on one line, exactly
#       git push [-u] origin ticket/<name>     (no opinion: the rules decide)
#       git push origin groupe/<name>          (an existing remote branch, and
#                                               only when the « libre » profile
#                                               option envoiGroupe « ia » holds,
#                                               checked by autonomie.sh)
#     anything else is refused: a bare push, --all, --branches, a refspec, two
#     commands. Text that quotes a send goes through a file (git commit -F);
#   - other commands get no opinion. Strict, moyen and ultra also deny
#     `git push *groupe/*` by a rule.
# The app's name comes from REPO in guard-merge.sh (one place to fill).
# Input: the call's JSON on stdin. Output: the decision as JSON.
set -euf

decided=no
decide() {
  decided=yes
  jq -n --arg d "$1" --arg r "guard-groupe.sh: $2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}
pass() {
  decided=yes
  exit 0
}
# A stop without a decision (set -eu error) is a refusal, never a silent pass.
trap '[ "$decided" = yes ] || decide deny "unexpected stop of the guard."' EXIT

if ! command -v jq >/dev/null 2>&1; then
  echo "Refused by .claude/hooks/guard-groupe.sh: jq not found." >&2
  decided=yes
  exit 2
fi

command=$(jq -r '.tool_input.command // ""') || decide deny "unreadable input."
flat=$(printf '%s' "$command" | tr -d "\\\\'\"" | tr '\n\r' '  ')
word() {
  printf '%s\n' "$flat" | grep -qE "(^|[^A-Za-z0-9_.-])$1([^A-Za-z0-9_.-]|\$)"
}
word git && word push || pass

refused="a send is, alone and exactly, git push [-u] origin ticket/<name> or git push origin groupe/<name> (text quoting a send: git commit -F)."
cr=$(printf '\r')
case "$command" in
  *"
"* | *"$cr"*) decide deny "$refused" ;;
esac
name='[A-Za-z0-9_][A-Za-z0-9._-]*'
printf '%s\n' "$command" | grep -qE "^ *git push (-u )?origin ticket/$name *\$" && pass
printf '%s\n' "$command" | grep -qE "^ *git push origin groupe/$name *\$" || decide deny "$refused"

branch=$(printf '%s\n' "$command" | sed -E 's/^ *git push origin (groupe\/[^ ]+) *$/\1/')
repo=$(sed -n "s/^REPO='\(.*\)'\$/\1/p" "$(dirname "$0")/guard-merge.sh" 2>/dev/null) || repo=''
app=${repo#*/}
[ -n "$app" ] && [ "$app" != "$repo" ] || decide deny "REPO is not filled in .claude/hooks/guard-merge.sh (owner/app)."
reason=$(sh "$(dirname "$0")/autonomie.sh" envoiGroupe "${CLAUDE_PROJECT_DIR:-}" "$app" 2>&1) ||
  decide deny "the porteur sends group branches (${reason#autonomie.sh: })."
# Never a new remote branch: a jalon starts with the porteur.
git -C "${CLAUDE_PROJECT_DIR:-}" rev-parse --verify -q "refs/remotes/origin/$branch" >/dev/null 2>&1 ||
  decide deny "origin/$branch does not exist: the porteur creates a group branch."
pass
