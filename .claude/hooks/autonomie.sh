#!/bin/sh
# The porteur's options of the « libre » profile (méthode 1.7.0, CLAUDE.md
# « Mode autonome »): fusionMain, envoiGroupe and creationJalon (méthode
# 1.9.0, needs envoiGroupe « ia » too), read in
# ~/.config/<app>/autonomie.json. They count only when:
#   - the « libre » profile is in place (.claude/settings.local.json turns the
#     sandbox off: an older copy of another profile never opens them);
#   - the setting is valid and says fusionMain « automatique » with niveau
#     « jalon », envoiGroupe « ia », or creationJalon « ia » with envoiGroupe
#     « ia »;
#   - the setting and .claude/settings.local.json are locked (`chattr +i`,
#     read with lsattr): out of the sandbox nothing else stops a write to them.
# Anything unreadable, invalid or unlocked counts as « no ».
# Limit, accepted with the profile: out of the sandbox the AI could rewrite this
# file, the hooks, or put another lsattr or jq on the PATH. The lock stops
# mistakes, not an AI that would work around it.
# Usage: autonomie.sh <fusionMain|envoiGroupe|creationJalon> <project dir> <app>
#   exit 0: allowed; exit 1: not allowed (why on stderr).
set -eu

option=${1:-}
project=${2:-}
app=${3:-}
no() {
  echo "autonomie.sh: $1" >&2
  exit 1
}
[ -n "$project" ] && [ -n "$app" ] || no "unknown project or app."
case "$app" in */* | .*) no "invalid app name." ;; esac
command -v jq >/dev/null 2>&1 || no "jq not found."

local_settings="$project/.claude/settings.local.json"
setting_file="$HOME/.config/$app/autonomie.json"

jq -e '.sandbox.enabled == false' "$local_settings" >/dev/null 2>&1 ||
  no "the « libre » profile is not in place."
[ -f "$setting_file" ] || no "no setting $setting_file."
value() {
  jq -er --arg k "$1" '.[$k] | strings' "$setting_file" 2>/dev/null
}
niveau=$(value niveau) || no "invalid setting $setting_file."
case "$niveau" in manuel | ticket | jalon) ;; *) no "invalid niveau." ;; esac

case "$option" in
  fusionMain)
    choice=$(value fusionMain) || no "fusionMain « automatique » not chosen."
    [ "$niveau" = jalon ] && [ "$choice" = automatique ] ||
      no "fusionMain « automatique » with niveau « jalon » not chosen."
    ;;
  envoiGroupe)
    choice=$(value envoiGroupe) || no "envoiGroupe « ia » not chosen."
    [ "$choice" = ia ] || no "envoiGroupe « ia » not chosen."
    ;;
  creationJalon)
    # Creating the branch is sending it: never without envoiGroupe « ia ».
    choice=$(value creationJalon) || no "creationJalon « ia » not chosen."
    [ "$choice" = ia ] || no "creationJalon « ia » not chosen."
    envoi=$(value envoiGroupe) || no "creationJalon needs envoiGroupe « ia »."
    [ "$envoi" = ia ] || no "creationJalon needs envoiGroupe « ia »."
    ;;
  *) no "unknown option $option." ;;
esac

locked() {
  flags=$(lsattr -d "$1" 2>/dev/null | awk '{print $1}') || return 1
  case "$flags" in *i*) return 0 ;; *) return 1 ;; esac
}
for file in "$setting_file" "$local_settings"; do
  locked "$file" || no "$file is not locked (sudo chattr +i)."
done
exit 0
