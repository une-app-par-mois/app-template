#!/bin/sh
# Claude Code PreToolUse hook on shell commands (méthode 1.7.0, CLAUDE.md
# « Permissions et mode autonome »): sends to a group or jalon branch.
#   - a command where `git` and `push` appear as words (once quotes and
#     backslashes are removed) and that names a groupe/ branch is accepted only
#     as `git push origin groupe/<name>`, alone, and only when the « libre »
#     profile option envoiGroupe « ia » holds (autonomie.sh); else refused;
#   - a push naming no branch while the project is on a groupe/ branch is
#     refused (it would go there unseen);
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

if ! printf '%s\n' "$flat" | grep -q 'groupe'; then
  project=${CLAUDE_PROJECT_DIR:-}
  [ -n "$project" ] || pass
  current=$(git -C "$project" symbolic-ref --short HEAD 2>/dev/null) || pass
  case "$current" in
    groupe/*)
      printf '%s\n' "$flat" | grep -qE 'ticket/' ||
        decide deny "on $current, a push names its branch: git push origin groupe/<name>."
      ;;
  esac
  pass
fi

form='^ *git push origin groupe/[A-Za-z0-9_][A-Za-z0-9._-]* *$'
printf '%s\n' "$command" | grep -qE "$form" ||
  decide deny "a send to a group branch is, alone and exactly, git push origin groupe/<name>."

repo=$(sed -n "s/^REPO='\(.*\)'\$/\1/p" "$(dirname "$0")/guard-merge.sh" 2>/dev/null) || repo=''
app=${repo#*/}
[ -n "$app" ] && [ "$app" != "$repo" ] || decide deny "REPO is not filled in .claude/hooks/guard-merge.sh (owner/app)."
reason=$(sh "$(dirname "$0")/autonomie.sh" envoiGroupe "${CLAUDE_PROJECT_DIR:-}" "$app" 2>&1) ||
  decide deny "the porteur sends group branches (${reason#autonomie.sh: })."
pass
