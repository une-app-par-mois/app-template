#!/bin/sh
# Claude Code PreToolUse hook on shell commands (méthode 1.7.0, CLAUDE.md
# « Permissions et mode autonome »): the only sends the AI runs.
#   - a command where `git` and `push` appear as words (once quotes and
#     backslashes are removed) is, alone and on one line, exactly
#       git push [-u] origin ticket/<name>     (no opinion, from the project
#                                               root with its hooks plugged in:
#                                               the rules decide)
#       git push origin groupe/<name>          (an existing remote branch, and
#                                               only when the « libre » profile
#                                               option envoiGroupe « ia » holds,
#                                               checked by autonomie.sh)
#     anything else is refused: a bare push, --all, --branches, a refspec, two
#     commands. Text that quotes a send goes through a file (git commit -F);
#       git push -u origin groupe/jalon-<n>-<name>
#                                              (méthode 1.9.0: creating a jalon
#                                               branch, only with creationJalon
#                                               « ia »; the local branch must be
#                                               exactly GitHub's main, read by
#                                               ls-remote, and absent there)
#   - other commands get no opinion. Strict, moyen and ultra also deny
#     `git push *groupe/*` by a rule.
# Every send runs only from the project root (the call's cwd): the send
# leaves from the session's directory, another clone has other branches and
# maybe no hook. The project's pre-push must be executable and be the
# repository's (scripts/hooks as on origin/main); with REPO filled, every send
# goes to it on GitHub. git send-pack, receive-pack and http-push, which send
# without pre-push, are refused wherever cited (méthode 1.9.0, independent
# review). This guard reads the command's text before it runs: an alarm wire,
# not a barrier, against a command disguised by the shell. The check
# that counts is scripts/hooks/pre-push (méthode 1.9.0), which sees the refs
# git really sends (remote.origin.push, push.default, followTags, several
# pushurl, a branch moved meanwhile). Limits (accepted with « libre »): other
# git settings written on purpose (http.<url>.*, ~/.ssh/config) could still
# make ls-remote read another repository; the settings forced here apply to
# the reading only, so core.sshCommand or ~/.ssh/config could send to another
# host, as for any ticket/* send. ssh never prompts (BatchMode): a missing key
# refuses instead of waiting for the hook's timeout.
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

input=$(cat)
command=$(printf '%s' "$input" | jq -r '.tool_input.command // ""') || decide deny "unreadable input."
cwd=$(printf '%s' "$input" | jq -r '.cwd // ""') || decide deny "unreadable input."
flat=$(printf '%s' "$command" | tr -d "\\\\'\"" | tr '\n\r' '  ')
word() {
  printf '%s\n' "$flat" | grep -qE "(^|[^A-Za-z0-9_.-])$1([^A-Za-z0-9_.-]|\$)"
}
# git send-pack, receive-pack and http-push send without the word « push » and
# without pre-push (méthode 1.9.0, independent review): refused wherever cited.
if printf '%s\n' "$flat" | grep -qE '(send|receive)-pack|http-push'; then
  decide deny "git send-pack, receive-pack and http-push send without pre-push: refused."
fi
word git && word push || pass

refused="a send is, alone and exactly, git push [-u] origin ticket/<name>, git push origin groupe/<name> or, to create a jalon branch, git push -u origin groupe/jalon-<n>-<name> (text quoting a send: git commit -F)."
cr=$(printf '\r')
case "$command" in
  *"
"* | *"$cr"*) decide deny "$refused" ;;
esac
name='[A-Za-z0-9_][A-Za-z0-9._-]*'
jalon='groupe/jalon-[1-9][0-9]*-[a-z0-9]+(-[a-z0-9]+)*'
ticket=no
creating=no
if printf '%s\n' "$command" | grep -qE "^ *git push (-u )?origin ticket/$name *\$"; then
  ticket=yes
elif printf '%s\n' "$command" | grep -qE "^ *git push -u origin $jalon *\$"; then
  creating=yes
else
  printf '%s\n' "$command" | grep -qE "^ *git push origin groupe/$name *\$" || decide deny "$refused"
fi

# Every send, ticket included, from the project root only, with the project's
# hooks plugged in: scripts/hooks/pre-push is the check that counts, and
# core.hooksPath is local (scripts/setup-hooks.sh), so another clone, or a
# root whose setting was removed, has no pre-push (second review of 1.9.0).
root=$(cd "${CLAUDE_PROJECT_DIR:-/nonexistent}" 2>/dev/null && pwd -P) || decide deny "unknown project directory."
here=$(cd "${cwd:-/nonexistent}" 2>/dev/null && pwd -P) || decide deny "unknown working directory."
[ "$root" = "$here" ] || decide deny "a send leaves from the project root only."
hooks=$(git -C "$root" config core.hooksPath 2>/dev/null) || hooks=''
[ "$hooks" = scripts/hooks ] ||
  decide deny "the project's hooks are not plugged in (core.hooksPath is '$hooks', not scripts/hooks): run scripts/setup-hooks.sh."
# git skips a hook that is not executable, silently; and the hook that runs is
# the working copy's (méthode 1.9.0, independent review): scripts/hooks must be
# the repository's, as on origin/main (else HEAD). A change to the hooks is
# sent by the porteur.
[ -x "$root/scripts/hooks/pre-push" ] ||
  decide deny "scripts/hooks/pre-push is missing or not executable: git would skip it."
known=refs/remotes/origin/main
git -C "$root" rev-parse -q --verify "$known^{commit}" >/dev/null 2>&1 || known=HEAD
git -C "$root" diff --quiet "$known" -- scripts/hooks 2>/dev/null ||
  decide deny "scripts/hooks differs from $known: a change to the hooks is sent by the porteur."

repo=$(sed -n "s/^REPO='\(.*\)'\$/\1/p" "$(dirname "$0")/guard-merge.sh" 2>/dev/null) || repo=''
app=${repo#*/}
if [ -z "$app" ] || [ "$app" = "$repo" ]; then
  # The template as shipped: a ticket send keeps working before REPO is filled.
  [ "$ticket" = no ] || pass
  decide deny "REPO is not filled in .claude/hooks/guard-merge.sh (owner/app)."
fi

# Every send goes to this repository on GitHub (méthode 1.9.0, independent
# review: the check ran only when creating a jalon branch). No prompt, no
# stdin; settings that could make ls-remote read elsewhere forced.
GITHUB_HTTPS='https://github.com'
project=${CLAUDE_PROJECT_DIR:-}
g() {
  GIT_TERMINAL_PROMPT=0 git -C "$project" -c 'core.sshCommand=ssh -o BatchMode=yes' -c http.proxy= \
    -c http.sslVerify=true "$@" </dev/null 2>/dev/null
}
# The URL the send goes to (pushurl, pushInsteadOf expanded): this repository.
url=$(g remote get-url --push origin) || decide deny "origin has no URL."
case "$url" in
  "$GITHUB_HTTPS/$repo" | "$GITHUB_HTTPS/$repo.git" | "git@github.com:$repo" | "git@github.com:$repo.git") ;;
  *) decide deny "origin does not send to $repo on GitHub." ;;
esac
# ls-remote follows url.*.insteadOf, a send pushInsteadOf: the URL read must
# be the URL sent to, or another repository could answer for GitHub.
read_url=$(g ls-remote --get-url "$url") || decide deny "GitHub unreadable."
[ "$read_url" = "$url" ] || decide deny "the URL read differs from the URL sent to (url.*.insteadOf)."
[ "$ticket" = no ] || pass

branch=$(printf '%s\n' "$command" | sed -E 's/^ *git push (-u )?origin (groupe\/[^ ]+) *$/\2/')

# Creating a jalon branch (méthode 1.9.0): exactly on GitHub's main, nothing
# more, so that no commit of the AI becomes a protected start (Semgrep).
if [ "$creating" = yes ]; then
  reason=$(sh "$(dirname "$0")/autonomie.sh" creationJalon "$project" "$app" 2>&1) ||
    decide deny "the porteur creates a jalon branch (${reason#autonomie.sh: })."
  refs=$(g ls-remote "$url" refs/heads/main "refs/heads/$branch") || decide deny "GitHub unreadable."
  main=$(printf '%s\n' "$refs" | awk '$2 == "refs/heads/main" { print $1 }')
  there=$(printf '%s\n' "$refs" | awk -v b="refs/heads/$branch" '$2 == b { print $1 }')
  [ -z "$there" ] || decide deny "$branch already exists on GitHub."
  here=$(g rev-parse --verify -q "refs/heads/$branch^{commit}") || decide deny "no local branch $branch."
  [ -n "$main" ] && [ "$here" = "$main" ] ||
    decide deny "$branch must point exactly at GitHub's main, nothing more."
  pass
fi
reason=$(sh "$(dirname "$0")/autonomie.sh" envoiGroupe "${CLAUDE_PROJECT_DIR:-}" "$app" 2>&1) ||
  decide deny "the porteur sends group branches (${reason#autonomie.sh: })."
# Never a new remote branch on this path: creating one is the porteur's, or,
# with creationJalon « ia », `git push -u origin groupe/jalon-<n>-<name>`.
git -C "${CLAUDE_PROJECT_DIR:-}" rev-parse --verify -q "refs/remotes/origin/$branch" >/dev/null 2>&1 ||
  decide deny "origin/$branch does not exist: a new group branch is the porteur's, or, with creationJalon « ia », git push -u origin groupe/jalon-<n>-<name>."
pass
