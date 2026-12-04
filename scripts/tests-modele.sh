#!/usr/bin/env bash
# Tests du modèle lui-même (garde-fous), lancés par .github/workflows/modele.yml
# dans le dépôt app-template seulement. À supprimer avec ce workflow dans une nouvelle app.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

echecs=0
verifier() { # verifier <description> <code attendu> <commande...>
  local description=$1 attendu=$2
  shift 2
  local obtenu=0
  "$@" >/dev/null 2>&1 || obtenu=$?
  if [ "$obtenu" = "$attendu" ]; then
    echo "ok    $description"
  else
    echo "ÉCHEC $description (code $obtenu, attendu $attendu)"
    echecs=$((echecs + 1))
  fi
}

hook() { # hook <commande shell vue par Claude Code>
  jq -n --arg c "$1" '{tool_input: {command: $c}}' | .claude/hooks/block-secrets.sh
}

# Hook anti-secrets de Claude Code
verifier "hook : cat .env refusé" 2 hook "cat .env"
verifier "hook : .env.local refusé" 2 hook "cp .env.local /tmp/x"
verifier "hook : .envrc refusé" 2 hook "source .envrc"
verifier "hook : .env.example permis" 0 hook "cat .env.example"
verifier "hook : process.env permis" 0 hook "grep -r process.env src"
verifier "hook : .envelope permis" 0 hook "ls .envelope"
verifier "hook : clé Anthropic refusée" 2 hook "echo sk-ant-api03-abcdefghijkl"
verifier "hook : clé privée refusée" 2 hook "echo '-----BEGIN RSA PRIVATE KEY'"

# Hook commit-msg
message=$(mktemp)
commit_msg() { printf '%s\n' "$1" >"$message" && scripts/hooks/commit-msg "$message"; }
verifier "commit-msg : forme correcte" 0 commit_msg "Export : fichier CSV des présences (F-03)"
verifier "commit-msg : sans domaine refusé" 1 commit_msg "ajout de l'export"
verifier "commit-msg : plus de 72 caractères refusé" 1 commit_msg "Export : $(printf 'é%.0s' $(seq 1 70))"
verifier "commit-msg : fusion acceptée" 0 commit_msg "Merge branch 'main' into ticket/003-export"
rm -f "$message"

# Hook pre-push : jamais vers main
pre_push() { printf 'refs/heads/x 0 %s 0\n' "$1" | scripts/hooks/pre-push; }
verifier "pre-push : envoi vers main refusé" 1 pre_push "refs/heads/main"

# scripts/test.sh échoue tant qu'il n'est pas défini (pas de faux vert)
verifier "test.sh non défini : échec" 1 scripts/test.sh

# CI locale : arguments refusés sans rien lancer, et échec tant que test.sh n'est pas défini
sha_factice=$(printf 'a%.0s' $(seq 1 40))
verifier "ci-local : option inconnue refusée" 2 scripts/ci-local.sh --force
verifier "ci-local : --verify sans sha refusé" 2 scripts/ci-local.sh --verify
verifier "ci-local : --verify d'un nom de branche refusé" 2 scripts/ci-local.sh --verify main
verifier "ci-local : --publish et --verify exclusifs" 2 scripts/ci-local.sh --publish --verify "$sha_factice"
# Outils de sécurité remplacés par des doublons qui réussissent : seul test.sh peut échouer.
doublons=$(mktemp -d)
for outil in gitleaks semgrep npm pip-audit; do
  printf '#!/bin/sh\nexit 0\n' >"$doublons/$outil" && chmod +x "$doublons/$outil"
done
ci_sans_outils() { PATH="$doublons:$PATH" scripts/ci-local.sh; }
verifier "ci-local : échec tant que test.sh n'est pas défini" 1 ci_sans_outils
rm -rf "$doublons"
ordre_semgrep() { # Semgrep avant test.sh, sans appel de version
  local s t
  s=$(grep -n '^  etape "Analyse statique (Semgrep)"' scripts/ci-local.sh | head -1 | cut -d: -f1)
  t=$(grep -n '^etape "Tests (scripts/test.sh)"' scripts/ci-local.sh | head -1 | cut -d: -f1)
  [ -n "$s" ] && [ -n "$t" ] && [ "$s" -lt "$t" ] &&
    grep -q 'SEMGREP_ENABLE_VERSION_CHECK=0 semgrep scan' scripts/ci-local.sh
}
verifier "ci-local : Semgrep en premier, sans appel de version" 0 ordre_semgrep

# Scripts d'installation npm, dans un dossier jetable (le script lit le dossier courant).
si=$(mktemp -d)
mkdir -p "$si/scripts" && cp scripts/scripts-installation.sh "$si/scripts/"
cat >"$si/package-lock.json" <<'JSON'
{"lockfileVersion":3,"packages":{"":{"name":"x"},"node_modules/a":{"version":"1.0.0"},
"node_modules/b/node_modules/esb":{"version":"2.0.0","hasInstallScript":true}}}
JSON
paquet_json='{"devDependencies":{"esb":"2.0.0"}}'
installation() { # installation <contenu de .npmrc> <contenu de la liste revue>
  (cd "$si" && echo "$paquet_json" >package.json && printf '%b' "$1" >.npmrc &&
    printf '%b' "$2" >scripts/scripts-installation-revus.txt && scripts/scripts-installation.sh 2>/dev/null)
}
verifier "scripts-installation : désactivés et paquet revu" 0 installation 'ignore-scripts=true\n' 'esb@2.0.0  raison\n'
verifier "scripts-installation : .npmrc sans ignore-scripts refusé" 1 installation '' 'esb@2.0.0  raison\n'
verifier "scripts-installation : dernière valeur false refusée" 1 installation 'ignore-scripts=true\nignore-scripts=false\n' 'esb@2.0.0  raison\n'
verifier "scripts-installation : paquet non revu refusé" 1 installation 'ignore-scripts=true\n' ''
verifier "scripts-installation : nouvelle version à revoir" 1 installation 'ignore-scripts=true\n' 'esb@1.9.0  raison\n'
verifier "scripts-installation : version avec « + » comparée littéralement" 1 installation 'ignore-scripts=true\n' 'esb@2.0.0+x  raison\n'
avec_prepare() { (paquet_json='{"scripts":{"prepare":"husky"}}' installation 'ignore-scripts=true\n' ''); }
verifier "scripts-installation : prepare du projet refusé" 1 avec_prepare
env_contraire() { (export npm_config_ignore_scripts=false; installation 'ignore-scripts=true\n' 'esb@2.0.0  raison\n'); }
verifier "scripts-installation : variable d'environnement contraire refusée" 1 env_contraire
sans_dependance() { (paquet_json='{}'; cd "$si" && mv package-lock.json lock.bak; installation 'ignore-scripts=true\n' ''; r=$?; mv lock.bak package-lock.json; exit $r); }
verifier "scripts-installation : sans dépendance, lockfile facultatif" 0 sans_dependance
sans_lock() { (cd "$si" && echo "$paquet_json" >package.json && rm -f package-lock.json && scripts/scripts-installation.sh 2>/dev/null); }
verifier "scripts-installation : lockfile absent refusé" 1 sans_lock
rm -rf "$si"
verifier "modèle : .npmrc fixe ignore-scripts=true" 0 grep -qx 'ignore-scripts=true' .npmrc

# Commit de départ de Semgrep, dans un clone jetable : un commit vide après le commit cloné
# (qui devient un ancêtre valide), et un commit sans parent (qui n'est pas un ancêtre).
clone=$(mktemp -d)
git clone -q . "$clone"
export GIT_AUTHOR_NAME=modele GIT_AUTHOR_EMAIL=modele@example.invalid
export GIT_COMMITTER_NAME=modele GIT_COMMITTER_EMAIL=modele@example.invalid
ancetre=$(git -C "$clone" rev-parse HEAD)
git -C "$clone" commit -q --allow-empty -m "Modèle : commit de test"
tete=$(git -C "$clone" rev-parse HEAD)
orphelin=$(git -C "$clone" commit-tree -m "Modèle : orphelin" "$tete^{tree}")
depart() { (cd "$clone" && printf '%s\n' "$1" >.semgrep-baseline && scripts/semgrep-depart.sh >/dev/null); }
sans_fichier() { (cd "$clone" && rm -f .semgrep-baseline && [ -z "$(scripts/semgrep-depart.sh)" ]); }
verifier "semgrep-depart : sans fichier, aucun départ" 0 sans_fichier
verifier "semgrep-depart : ancêtre accepté" 0 depart "$ancetre"
verifier "semgrep-depart : sha mal formé refusé" 1 depart "pas-un-sha"
verifier "semgrep-depart : HEAD lui-même refusé" 1 depart "$tete"
verifier "semgrep-depart : commit hors de l'historique refusé" 1 depart "$orphelin"
rm -rf "$clone"
verifier "release-local : tag mal formé refusé" 2 scripts/release-local.sh 1.0
# Réseau requis : interroge origin.
verifier "release-local : tag non poussé refusé" 3 scripts/release-local.sh v0.0.999

# Mode de CI : les workflows lancés par une PR ne tournent que sur les PR vers main
pr_vers_main() { # le bloc « pull_request: » est suivi de « branches: [main] »
  grep -A1 '^  pull_request:' "$1" | grep -q 'branches: \[main\]'
}
for workflow in .github/workflows/*.yml; do
  if grep -q '^  pull_request:' "$workflow"; then
    verifier "$workflow : PR vers main seulement" 0 pr_vers_main "$workflow"
  fi
done

# Garde des fusions (.claude/hooks/guard-merge.sh), avec un faux gh et un réglage jetable.
# Le modèle livre REPO vide : toute fusion est refusée tant qu'il n'est pas rempli.
gm=$(mktemp -d)
mkdir -p "$gm/bin" "$gm/home/.config/app"
sed "s|^REPO=''$|REPO='test/app'|; s|^SENSITIVE_PATHS=''$|SENSITIVE_PATHS='^src/paiement/'|" \
  .claude/hooks/guard-merge.sh >"$gm/guard-merge.sh" 2>/dev/null && chmod +x "$gm/guard-merge.sh"
sed "s|^REPO=''$|REPO='test/my.app'|" .claude/hooks/guard-merge.sh >"$gm/guard-point.sh" 2>/dev/null &&
  chmod +x "$gm/guard-point.sh"
sed "s|^REPO=''$|REPO='test/app'|" .claude/hooks/guard-merge.sh >"$gm/guard-sans-chemins.sh" 2>/dev/null &&
  chmod +x "$gm/guard-sans-chemins.sh"
cat >"$gm/bin/gh" <<'SH'
#!/bin/sh
case "$1 $2" in
  "pr view") cat "$GM_DIR/pr.json" ;;
  "api repos/test/"*"/pulls/12/files") cat "$GM_DIR/fichiers.json" ;;
  "api repos/test/"*"/commits/"*) cat "$GM_DIR/statuts.json" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$gm/bin/gh"
sha_gm=$(printf 'b%.0s' $(seq 1 40))
fusion_gm="gh pr merge 12 --repo test/app --merge --match-head-commit $sha_gm"
tete_gm=ticket/012-x
pr_gm() { # pr_gm <base> <zone sensible oui|non> <fichier> [ancien chemin] ; tête : $tete_gm
  jq -n --arg b "$1" --arg z "$2" --arg h "$tete_gm" \
    '{baseRefName: $b, headRefName: $h, body:("## Ticket\n\n[`docs/tickets/012-x.md`] · Fonctionnalités : F-01 · Zone sensible : " + $z + " · Vise : `groupe/jalon-1-x`")}' \
    >"$gm/pr.json"
  jq -n --arg f "$3" --arg a "${4:-}" \
    '[{filename: $f} + (if $a == "" then {} else {previous_filename: $a, status: "renamed"} end)]' >"$gm/fichiers.json"
}
statut_gm() { printf '[{"context":"ci-local","state":"%s"}]\n' "$1" >"$gm/statuts.json"; }
reglage_gm() { # reglage_gm <niveau> <zoneSensible> <fusionJalon>
  printf '{"niveau":"%s","zoneSensible":"%s","fusionJalon":"%s"}\n' "$1" "$2" "$3" >"$gm/home/.config/app/autonomie.json"
}
garde() { # garde <décision attendue | rien> <commande> [hook]
  local sortie decision
  sortie=$(jq -n --arg c "$2" --arg d "${GM_CWD:-$gm/projet}" '{tool_input: {command: $c}, cwd: $d}' |
    GM_DIR="$gm" HOME="$gm/home" PATH="$gm/bin:$PATH" CLAUDE_PROJECT_DIR="$gm/projet" "${3:-$gm/guard-merge.sh}") || return 1
  decision=$(printf '%s' "$sortie" | jq -r '.hookSpecificOutput.permissionDecision // "rien"' 2>/dev/null || echo rien)
  [ -n "$sortie" ] || decision=rien
  [ "$decision" = "$1" ]
}
pr_gm groupe/jalon-1-x non src/a.js
statut_gm success
reglage_gm jalon pause automatique
verifier "garde : modèle non rempli, fusion refusée" 0 garde deny "$fusion_gm" .claude/hooks/guard-merge.sh
verifier "garde : commande sans gh laissée passer" 0 garde rien "git status"
verifier "garde : gh sans fusion laissé passer" 0 garde rien "gh pr view 12"
verifier "garde : forme libre refusée" 0 garde deny "gh pr merge 12 --merge"
verifier "garde : autre dépôt refusé" 0 garde deny "gh pr merge 12 --repo autre/app --merge --match-head-commit $sha_gm"
verifier "garde : fusion masquée par des guillemets refusée" 0 garde deny "g'h' pr merge 12"
verifier "garde : deux lignes refusées" 0 garde deny "$fusion_gm
echo"
verifier "garde : alias gh refusé" 0 garde deny "gh alias set m 'pr merge'"
verifier "garde : écriture gh api refusée" 0 garde deny "gh api -X PUT repos/test/app/pulls/12/merge"
# Revue indépendante du report 1.9.0 (point 2) : options courtes groupées.
verifier "garde : gh api -iX POST (options groupées), refusé" 0 garde deny "gh api -iX POST repos/test/app/releases"
verifier "garde : gh api -if (options groupées), refusé" 0 garde deny "gh api -if tag_name=v1 repos/test/app/releases"
verifier "garde : gh api -XPOST, refusé" 0 garde deny "gh api -XPOST repos/test/app/releases"
verifier "garde : gh api en lecture avec -i, sans avis" 0 garde rien "gh api -i repos/test/app/pulls/12"
verifier "garde : changement de base refusé" 0 garde deny "gh pr edit 12 --base main"
verifier "garde : fusion automatique dans le jalon permise" 0 garde allow "$fusion_gm"
pr_gm main non src/a.js
verifier "garde : vers main, --squash demandé au porteur" 0 garde ask "gh pr merge 12 --repo test/app --squash --match-head-commit $sha_gm"
verifier "garde : vers main, --merge refusé" 0 garde deny "$fusion_gm"
pr_gm groupe/jalon-1-x non src/a.js
verifier "garde : vers le jalon, --squash refusé" 0 garde deny "gh pr merge 12 --repo test/app --squash --match-head-commit $sha_gm"
statut_gm failure
verifier "garde : CI locale rouge, demandé" 0 garde ask "$fusion_gm"
statut_gm success
pr_gm groupe/jalon-1-x non .claude/settings.json
verifier "garde : garde-fou modifié, demandé" 0 garde ask "$fusion_gm"
pr_gm groupe/jalon-1-x non src/paiement/carte.js
verifier "garde : fichier en zone sensible, demandé" 0 garde ask "$fusion_gm"
pr_gm groupe/jalon-1-x oui src/a.js
verifier "garde : zone sensible annoncée, demandé" 0 garde ask "$fusion_gm"
reglage_gm jalon sans-pause automatique
verifier "garde : zone sensible sans pause, permise" 0 garde allow "$fusion_gm"
reglage_gm ticket pause automatique
pr_gm groupe/jalon-1-x non src/a.js
verifier "garde : niveau ticket, demandé" 0 garde ask "$fusion_gm"
reglage_gm jalon pause automatique
pr_gm groupe/jalon-1-x non src/vieux.sh .claude/hooks/guard-merge.sh
verifier "garde : garde-fou renommé hors de .claude, demandé" 0 garde ask "$fusion_gm"
pr_gm groupe/jalon-1-x non src/CLAUDE.md
verifier "garde : CLAUDE.md d'un sous-dossier, demandé" 0 garde ask "$fusion_gm"
pr_gm groupe/jalon-1-x non .mcp.json
verifier "garde : .mcp.json, demandé" 0 garde ask "$fusion_gm"
pr_gm groupe/jalon-1-x non src/a.js
verifier "garde : SENSITIVE_PATHS vide, PR traitée en sensible" 0 garde ask "$fusion_gm" "$gm/guard-sans-chemins.sh"
verifier "garde : point de REPO pris à la lettre" 0 garde deny "gh pr merge 12 --repo test/myXapp --merge --match-head-commit $sha_gm" "$gm/guard-point.sh"
verifier "garde : retour chariot refusé" 0 garde deny "$fusion_gm$(printf '\r')"
sans_home() { jq -n --arg c "$fusion_gm" '{tool_input: {command: $c}}' |
  env -u HOME GM_DIR="$gm" PATH="$gm/bin:$PATH" "$gm/guard-merge.sh" | jq -e '.hookSpecificOutput.permissionDecision == "deny"'; }
verifier "garde : arrêt imprévu, refus" 0 sans_home
reglage_gm jalon pause partout
verifier "garde : réglage invalide refusé" 0 garde deny "$fusion_gm"
rm -f "$gm/home/.config/app/autonomie.json"
verifier "garde : sans réglage, demandé" 0 garde ask "$fusion_gm"

# Profil libre (méthode 1.7.0) : fusionMain, envoiGroupe, sans-relecture.
# lsattr est simulé : un fichier compte pour verrouillé si <fichier>.verrou existe.
cp .claude/hooks/autonomie.sh "$gm/autonomie.sh"
# GitHub est joué par des dépôts nus sous $gm/github (création d'un jalon, 1.9.0).
sed "s|^GITHUB_HTTPS=.*|GITHUB_HTTPS='$gm/github'|" .claude/hooks/guard-groupe.sh >"$gm/guard-groupe.sh" &&
  chmod +x "$gm/guard-groupe.sh"
mkdir -p "$gm/projet/.claude"
local_gm="$gm/projet/.claude/settings.local.json"
printf '{"sandbox":{"enabled":false}}\n' >"$local_gm"
cat >"$gm/bin/lsattr" <<'SH'
#!/bin/sh
if [ -e "$2.verrou" ]; then echo "----i---------e------- $2"; else echo "--------------e------- $2"; fi
SH
chmod +x "$gm/bin/lsattr"
reglage_libre() { # reglage_libre <niveau> <zoneSensible> <fusionMain> <envoiGroupe> [creationJalon]
  printf '{"niveau":"%s","zoneSensible":"%s","fusionJalon":"automatique","fusionMain":"%s","envoiGroupe":"%s"%s}\n' \
    "$1" "$2" "$3" "$4" "${5:+,\"creationJalon\":\"$5\"}" >"$gm/home/.config/app/autonomie.json"
}
verrous() { # verrous oui|non
  if [ "$1" = oui ]; then
    touch "$gm/home/.config/app/autonomie.json.verrou" "$local_gm.verrou"
  else
    rm -f "$gm/home/.config/app/autonomie.json.verrou" "$local_gm.verrou"
  fi
}
option() { # option <fusionMain|envoiGroupe> [app]
  HOME="$gm/home" PATH="$gm/bin:$PATH" sh "$gm/autonomie.sh" "$1" "$gm/projet" "${2:-app}"
}
reglage_libre jalon pause automatique ia
verifier "autonomie : sans verrou, non" 1 option fusionMain
verrous oui
verifier "autonomie : fusionMain, verrouillé, oui" 0 option fusionMain
verifier "autonomie : envoiGroupe, verrouillé, oui" 0 option envoiGroupe
verifier "autonomie : nom d'app invalide, non" 1 option fusionMain ../app
verifier "autonomie : option inconnue, non" 1 option autre
printf '{"sandbox":{"enabled":true}}\n' >"$local_gm"
verifier "autonomie : profil libre absent, non" 1 option envoiGroupe
printf '{"sandbox":{"enabled":false}}\n' >"$local_gm"
reglage_libre ticket pause automatique porteur
verifier "autonomie : fusionMain sans niveau jalon, non" 1 option fusionMain
verifier "autonomie : envoiGroupe porteur, non" 1 option envoiGroupe
# creationJalon (méthode 1.9.0) : exige aussi envoiGroupe « ia ».
reglage_libre jalon pause manuelle ia ia
verifier "autonomie : creationJalon et envoiGroupe ia, oui" 0 option creationJalon
reglage_libre jalon pause manuelle porteur ia
verifier "autonomie : creationJalon sans envoiGroupe ia, non" 1 option creationJalon
reglage_libre jalon pause manuelle ia
verifier "autonomie : creationJalon absent, non" 1 option creationJalon
reglage_libre jalon pause manuelle ia porteur
verifier "autonomie : creationJalon porteur, non" 1 option creationJalon
printf '{' >"$gm/home/.config/app/autonomie.json"
verifier "autonomie : réglage cassé, non" 1 option fusionMain

squash_gm="gh pr merge 12 --repo test/app --squash --match-head-commit $sha_gm"
reglage_libre jalon pause automatique porteur
tete_gm=groupe/jalon-1-x
pr_gm main non src/a.js
statut_gm success
verifier "garde : vers main, fusionMain automatique, permise" 0 garde allow "$squash_gm"
verifier "garde : vers main, --merge toujours refusé" 0 garde deny "$fusion_gm"
verrous non
verifier "garde : vers main, sans verrou, demandé" 0 garde ask "$squash_gm"
verrous oui
printf '{"sandbox":{"enabled":true}}\n' >"$local_gm"
verifier "garde : vers main, profil libre absent, demandé" 0 garde ask "$squash_gm"
printf '{"sandbox":{"enabled":false}}\n' >"$local_gm"
reglage_libre jalon pause manuelle porteur
verifier "garde : vers main, fusionMain manuelle, demandé" 0 garde ask "$squash_gm"
reglage_libre jalon pause automatique porteur
tete_gm=ticket/012-x
pr_gm main non src/a.js
verifier "garde : vers main depuis un ticket, demandé" 0 garde ask "$squash_gm"
tete_gm=groupe/jalon-1-x
statut_gm failure
pr_gm main non src/a.js
verifier "garde : vers main, CI locale rouge, demandé" 0 garde ask "$squash_gm"
statut_gm success
pr_gm main non .claude/settings.json
verifier "garde : vers main, garde-fou modifié, demandé" 0 garde ask "$squash_gm"
pr_gm main non src/paiement/carte.js
verifier "garde : vers main, jalon sensible, demandé" 0 garde ask "$squash_gm"
pr_gm main oui src/a.js
verifier "garde : vers main, zone sensible annoncée, demandé" 0 garde ask "$squash_gm"
reglage_libre jalon sans-relecture automatique porteur
verifier "garde : vers main, sans-relecture, permise" 0 garde allow "$squash_gm"
tete_gm=ticket/012-x
pr_gm groupe/jalon-1-x oui src/a.js
verifier "garde : vers le jalon, sans-relecture, permise" 0 garde allow "$fusion_gm"

tete_gm=groupe/jalon-1-x
reglage_libre jalon pause automatique porteur
sed "s|^REPO=''$|REPO='test/app'|; s|^SENSITIVE_PATHS=''$|SENSITIVE_PATHS='^(src/paiement/'|" \
  .claude/hooks/guard-merge.sh >"$gm/guard-invalide.sh" && chmod +x "$gm/guard-invalide.sh"
pr_gm main non src/a.js
verifier "garde : vers main, SENSITIVE_PATHS invalide, fichier ordinaire, demandé" 0 garde ask "$squash_gm" "$gm/guard-invalide.sh"
pr_gm main non src/paiement/carte.js
verifier "garde : vers main, SENSITIVE_PATHS invalide, sensible (demandé)" 0 garde ask "$squash_gm" "$gm/guard-invalide.sh"
pr_gm main non src/a.js
printf '{"niveau":"jalon","fusionJalon":"automatique","fusionMain":"automatique"}\n' >"$gm/home/.config/app/autonomie.json"
verifier "garde : vers main, zoneSensible absent vaut pause" 0 garde allow "$squash_gm"
reglage_libre jalon pause automatique ia
rm -f "$local_gm.verrou"
verifier "autonomie : settings.local.json seul non verrouillé, non" 1 option envoiGroupe
touch "$local_gm.verrou"
rm -f "$gm/home/.config/app/autonomie.json.verrou"
verifier "autonomie : réglage seul non verrouillé, non" 1 option envoiGroupe
verrous oui

# Garde des envois : un dépôt avec une branche distante groupe/jalon-1-x.
git init -q -b ticket/012-x "$gm/projet"
# Le vrai pre-push, commité (revue indépendante du report 1.9.0, point 4).
mkdir -p "$gm/projet/scripts/hooks"
cp scripts/hooks/pre-push "$gm/projet/scripts/hooks/pre-push"
git -C "$gm/projet" add scripts/hooks/pre-push
git -C "$gm/projet" -c user.name=t -c user.email=t@t.invalid commit -q -m x
git -C "$gm/projet" update-ref refs/remotes/origin/groupe/jalon-1-x HEAD
git -C "$gm/projet" config core.hooksPath scripts/hooks # comme scripts/setup-hooks.sh
# « GitHub » (un dépôt nu) dès le départ : l'URL d'envoi est vérifiée pour tout
# envoi (revue indépendante du report 1.9.0, point 3).
mkdir -p "$gm/github/test"
git init -q --bare "$gm/github/test/app.git"
git -C "$gm/projet" remote add origin "$gm/github/test/app.git"
envoi_gm="git push origin groupe/jalon-1-x"
envoi() { garde "$1" "$2" "$gm/guard-groupe.sh"; }
reglage_libre jalon pause automatique ia
verifier "garde des envois : groupe/<nom>, envoiGroupe ia, permis" 0 envoi rien "$envoi_gm"
verifier "garde des envois : branche de groupe inconnue, refusé" 0 envoi deny "git push origin groupe/jalon-2-y"
verifier "garde des envois : commande sans envoi, rien" 0 envoi rien "git status"
verifier "garde des envois : envoi d'un ticket, rien" 0 envoi rien "git push -u origin ticket/012-x"
verifier "garde des envois : -u vers groupe, refusé" 0 envoi deny "git push -u origin groupe/jalon-1-x"
verifier "garde des envois : sous-branche, refusé" 0 envoi deny "git push origin groupe/a/b"
verifier "garde des envois : refspec, refusé" 0 envoi deny "git push origin groupe/a:main"
verifier "garde des envois : deux commandes, refusé" 0 envoi deny "$envoi_gm && echo"
verifier "garde des envois : deux lignes, refusé" 0 envoi deny "$envoi_gm
git push origin HEAD:groupe/b"
verifier "garde des envois : retour chariot, refusé" 0 envoi deny "$envoi_gm$(printf '\r')"
verifier "garde des envois : guillemets, refusé" 0 envoi deny "git 'push' origin \"groupe/x\"; true"
for envoi_large in "git push" "git push origin --all" "git push --all" "git push --branches origin" \
  "git push origin 'refs/heads/*'" "git push origin HEAD:groupe/jalon-1-x"; do
  verifier "garde des envois : $envoi_large, refusé" 0 envoi deny "$envoi_large"
done
verifier "garde des envois : ticket/ cité dans un message, refusé" 0 envoi deny "git commit -qm 'Suivi : ticket/012' && git push"
verrous non
verifier "garde des envois : sans verrou, refusé" 0 envoi deny "$envoi_gm"
verrous oui
reglage_libre jalon pause automatique porteur
verifier "garde des envois : envoiGroupe porteur, refusé" 0 envoi deny "$envoi_gm"
sans_jq_groupe() { printf '{}' | PATH=/nonexistent /bin/sh "$gm/guard-groupe.sh"; }
verifier "garde des envois : sans jq, refus (code 2)" 2 sans_jq_groupe

# Revue indépendante du report 1.9.0. Point 1 : send-pack, receive-pack et
# http-push envoient sans pre-push ni le mot de l'envoi.
verifier "garde des envois : git send-pack, refusé" 0 envoi deny "git send-pack $gm/github/test/app.git HEAD:refs/heads/main"
verifier "garde des envois : git-receive-pack cité, refusé" 0 envoi deny "git-receive-pack ."
verifier "garde des envois : git http-push, refusé" 0 envoi deny "git http-push https://x.invalid/ HEAD"
# Point 3 : l'URL d'envoi est vérifiée pour tout envoi, ticket compris.
reglage_libre jalon pause automatique ia
ticket_gm="git $(printf 'pu%s' sh) origin ticket/012-x"
verifier "garde des envois : ticket vers « GitHub », sans avis" 0 envoi rien "$ticket_gm"
git -C "$gm/projet" config remote.origin.pushurl "$gm/faux.git"
verifier "garde des envois : ticket vers un autre dépôt (pushurl), refusé" 0 envoi deny "$ticket_gm"
verifier "garde des envois : groupe vers un autre dépôt (pushurl), refusé" 0 envoi deny "$envoi_gm"
git -C "$gm/projet" config --unset remote.origin.pushurl
mkdir -p "$gm/vide-groupe"
cp .claude/hooks/guard-merge.sh "$gm/vide-groupe/guard-merge.sh"
cp "$gm/guard-groupe.sh" "$gm/autonomie.sh" "$gm/vide-groupe/"
verifier "garde des envois : REPO vide, ticket sans avis" 0 garde rien "$ticket_gm" "$gm/vide-groupe/guard-groupe.sh"
verifier "garde des envois : REPO vide, groupe refusé" 0 garde deny "$envoi_gm" "$gm/vide-groupe/guard-groupe.sh"
# Point 4 : un pre-push non exécutable est sauté par git ; un pre-push changé
# dans la copie de travail n'est pas celui du dépôt.
git -C "$gm/projet" config core.fileMode false # le mode seul ne compte pas comme changement
chmod -x "$gm/projet/scripts/hooks/pre-push"
verifier "garde des envois : pre-push non exécutable, refusé" 0 envoi deny "$ticket_gm"
chmod +x "$gm/projet/scripts/hooks/pre-push"
git -C "$gm/projet" config --unset core.fileMode
printf '\nexit 0\n' >>"$gm/projet/scripts/hooks/pre-push"
verifier "garde des envois : pre-push changé dans la copie de travail, refusé" 0 envoi deny "$ticket_gm"
git -C "$gm/projet" checkout -q -- scripts/hooks/pre-push
mv "$gm/projet/scripts/hooks/pre-push" "$gm/pre-push.bak"
verifier "garde des envois : pre-push absent, refusé" 0 envoi deny "$ticket_gm"
mv "$gm/pre-push.bak" "$gm/projet/scripts/hooks/pre-push"
verifier "garde des envois : pre-push du dépôt, ticket sans avis" 0 envoi rien "$ticket_gm"

# Création d'une branche de jalon (méthode 1.9.0) : creationJalon « ia », la
# branche locale exactement sur le main de « GitHub » (un dépôt nu), absente là-bas.
nu_gm="$gm/github/test/app.git"
mkdir -p "$gm/github/test"
git init -q --bare "$nu_gm"
git init -q --bare "$gm/faux.git"
gp() { git -C "$gm/projet" -c user.name=t -c user.email=t@t.invalid "$@"; }
ancien_gm=$(gp rev-parse HEAD)
main_gm=$(gp commit-tree "HEAD^{tree}" -p "$ancien_gm" -m main)
plus_gm=$(gp commit-tree "HEAD^{tree}" -p "$main_gm" -m plus)
gp "pu""sh" -q --no-verify "$nu_gm" "$main_gm:refs/heads/main" "$main_gm:refs/heads/groupe/jalon-6-existe"
gp "pu""sh" -q --no-verify "$gm/faux.git" "$plus_gm:refs/heads/main"
gp remote set-url origin "$nu_gm"
gp branch groupe/jalon-2-avatar "$main_gm"
gp branch groupe/jalon-3-plus "$plus_gm"
gp branch groupe/jalon-4-ancien "$ancien_gm"
gp branch groupe/jalon-6-existe "$main_gm"
gp branch groupe/jalon-02-x "$main_gm"
cree() { envoi "$1" "git $(printf 'pu%s' sh) -u origin groupe/$2"; }
reglage_libre jalon pause automatique ia ia
verifier "création de jalon : exactement sur main, permise" 0 cree rien jalon-2-avatar
verifier "création de jalon : un commit en plus, refusée" 0 cree deny jalon-3-plus
verifier "création de jalon : main plus ancien, refusée" 0 cree deny jalon-4-ancien
verifier "création de jalon : branche locale absente, refusée" 0 cree deny jalon-5-absent
verifier "création de jalon : déjà sur GitHub, refusée" 0 cree deny jalon-6-existe
verifier "création de jalon : numéro avec zéro, refusée" 0 cree deny jalon-02-x
verifier "création de jalon : hors motif, refusée" 0 cree deny essai
verifier "création de jalon : sans -u, refusée" 0 envoi deny "git $(printf 'pu%s' sh) origin groupe/jalon-2-avatar"
gp config "url.$gm/faux.git.insteadOf" "$nu_gm"
verifier "création de jalon : insteadOf sur l'envoi, refusée" 0 cree deny jalon-2-avatar
# Asymétrie : l'envoi part vers « GitHub » (pushInsteadOf), la lecture vers un
# autre dépôt (insteadOf) : l'URL lue doit être l'URL d'envoi.
gp remote set-url origin "$gm/alias"
gp config "url.$nu_gm.$(printf 'pu%s' sh)InsteadOf" "$gm/alias"
verifier "création de jalon : main lu dans un autre dépôt, refusée" 0 cree deny jalon-3-plus
gp config --remove-section "url.$nu_gm"
gp remote set-url origin "$nu_gm"
gp config --remove-section "url.$gm/faux.git"
gp config remote.origin.pushurl "$gm/faux.git"
verifier "création de jalon : envoi vers un autre dépôt, refusée" 0 cree deny jalon-2-avatar
gp config --unset remote.origin.pushurl
rm -rf "$gm/github/test/hors-ligne"
gp remote set-url origin "$gm/github/test/hors-ligne.git"
verifier "création de jalon : origin hors du dépôt attendu, refusée" 0 cree deny jalon-2-avatar
gp remote set-url origin "$nu_gm"
verrous non
verifier "création de jalon : sans verrou, refusée" 0 cree deny jalon-2-avatar
verrous oui
reglage_libre jalon pause automatique ia
verifier "création de jalon : creationJalon absent, refusée" 0 cree deny jalon-2-avatar
reglage_libre jalon pause automatique porteur ia
verifier "création de jalon : envoiGroupe porteur, refusée" 0 cree deny jalon-2-avatar
reglage_libre jalon pause automatique ia ia
# Revue du report 1.9.0 (B1) : l'envoi part du dossier courant de la session ;
# un autre clone n'a ni la même branche ni forcément le hook pre-push.
git clone -q "$nu_gm" "$gm/autre"
cree_ailleurs() { GM_CWD="$gm/autre" cree "$@"; }
envoi_ailleurs() { GM_CWD="$gm/autre" envoi "$@"; }
cree_nulle_part() { GM_CWD="$gm/nulle-part" cree "$@"; }
verifier "création de jalon : depuis un autre dossier, refusée" 0 cree_ailleurs deny jalon-2-avatar
verifier "création de jalon : dossier courant inexistant, refusée" 0 cree_nulle_part deny jalon-2-avatar
verifier "garde des envois : depuis un autre dossier, refusé" 0 envoi_ailleurs deny "git $(printf 'pu%s' sh) origin groupe/jalon-6-existe"
# Seconde revue du report 1.9.0 (point 7) : un ticket aussi part de la racine,
# hooks branchés : un autre clone n'a pas de pre-push (core.hooksPath est local).
verifier "garde des envois : ticket depuis un autre dossier, refusé" 0 envoi_ailleurs deny "git $(printf 'pu%s' sh) -u origin ticket/012-x"
gp config --unset core.hooksPath
verifier "garde des envois : ticket sans hooks branchés, refusé" 0 envoi deny "git $(printf 'pu%s' sh) -u origin ticket/012-x"
gp config core.hooksPath "$gm/ailleurs"
verifier "garde des envois : ticket, hooks branchés ailleurs, refusé" 0 envoi deny "git $(printf 'pu%s' sh) origin ticket/012-x"
gp config core.hooksPath scripts/hooks
verifier "garde des envois : ticket depuis la racine, hooks branchés, rien" 0 envoi rien "git $(printf 'pu%s' sh) origin ticket/012-x"
creation_message() { # la garde donne la forme de création quand la branche n'existe pas
  jq -n --arg c "git $(printf 'pu%s' sh) origin groupe/jalon-7-x" --arg d "$gm/projet" '{tool_input: {command: $c}, cwd: $d}' |
    HOME="$gm/home" PATH="$gm/bin:$PATH" CLAUDE_PROJECT_DIR="$gm/projet" "$gm/guard-groupe.sh" |
    jq -e '.hookSpecificOutput.permissionDecisionReason | test("-u origin groupe/jalon-<n>-<name>")'
}
verifier "garde des envois : branche absente, message avec la forme de création" 0 creation_message

# Hook pre-push (revue du report 1.9.0, B2) : la ref réellement envoyée, ligne
# par ligne, dans le vrai dépôt, quelle que soit la configuration de git. Le
# hook entier sans ses tests, branché par core.hooksPath ; GitHub joué par le
# dépôt nu.
mkdir -p "$gm/crochets" "$gm/projet/.claude/hooks"
sed -e "s|^GITHUB_HTTPS=.*|GITHUB_HTTPS='$gm/github'|" -e '/^\.\/scripts\/test\.sh$/d' \
  scripts/hooks/pre-push >"$gm/crochets/pre-push" && chmod +x "$gm/crochets/pre-push"
cp "$gm/guard-merge.sh" "$gm/projet/.claude/hooks/guard-merge.sh"
cp .claude/hooks/autonomie.sh "$gm/projet/.claude/hooks/autonomie.sh"
gp config core.hooksPath "$gm/crochets"
gp "pu""sh" -q --no-verify "$nu_gm" "$plus_gm:refs/heads/groupe/jalon-1-ancien"
gp branch groupe/essai "$main_gm"
gp branch groupe/jalon-1-ancien "$main_gm"
envoie() { # envoie [VAR=valeur…] -- <arguments de l'envoi…>
  local vars=()
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  env -u NOUVEAU_GROUPE -u NOUVEAU_TAG HOME="$gm/home" PATH="$gm/bin:$PATH" "${vars[@]}" \
    git -C "$gm/projet" "pu""sh" -q "$@"
}
sur_github() { git -C "$nu_gm" rev-parse -q --verify "$1" 2>/dev/null; }
absent_de_github() { ! sur_github "$1" >/dev/null; }
retire_de_github() { git -C "$nu_gm" update-ref -d "$1"; }
verifier "pre-push : création exacte de groupe/jalon permise" 0 envoie -- -u origin groupe/jalon-2-avatar
retire_de_github refs/heads/groupe/jalon-2-avatar
verifier "pre-push : création avec un commit en plus refusée" 1 envoie -- origin groupe/jalon-3-plus
verifier "pre-push : création d'un groupe hors motif refusée" 1 envoie -- origin groupe/essai
verifier "pre-push : le porteur crée un groupe (NOUVEAU_GROUPE=1)" 0 envoie NOUVEAU_GROUPE=1 -- origin groupe/essai
retire_de_github refs/heads/groupe/essai
gp config remote.origin."pu""sh" "+refs/heads/groupe/jalon-2-avatar:refs/heads/groupe/jalon-1-ancien"
verifier "pre-push : remote.origin.push vers une branche existante, refusé" 1 envoie -- -u origin groupe/jalon-2-avatar
verifier "pre-push : la branche existante garde ses commits" 0 test "$(sur_github refs/heads/groupe/jalon-1-ancien)" = "$plus_gm"
gp config remote.origin."pu""sh" "refs/heads/groupe/jalon-2-avatar:refs/tags/v9"
verifier "pre-push : remote.origin.push vers un tag, refusé" 1 envoie -- -u origin groupe/jalon-2-avatar
verifier "pre-push : aucun tag créé" 0 absent_de_github refs/tags/v9
gp config --unset remote.origin."pu""sh"
gp tag -a v1.0.0 -m v1 "$main_gm"
gp config "pu""sh.followTags" true
verifier "pre-push : followTags ajoute un tag à la création, refusé" 1 envoie -- -u origin groupe/jalon-2-avatar
verifier "pre-push : aucun tag après followTags" 0 absent_de_github refs/tags/v1.0.0
verifier "pre-push : aucune branche après followTags" 0 absent_de_github refs/heads/groupe/jalon-2-avatar
gp config --unset "pu""sh.followTags"
gp tag -d v1.0.0 >/dev/null
gp config --add remote.origin."pu""shurl" "$nu_gm"
gp config --add remote.origin."pu""shurl" "$gm/faux.git"
verifier "pre-push : deux pushurl, la seconde refusée" 1 envoie -- -u origin groupe/jalon-2-avatar
verifier "pre-push : rien de créé dans l'autre dépôt" 0 test -z "$(git -C "$gm/faux.git" for-each-ref refs/heads/groupe)"
retire_de_github refs/heads/groupe/jalon-2-avatar 2>/dev/null || true
gp config --unset-all remote.origin."pu""shurl"
gp fetch -q origin
# push.default=upstream : une branche qui suit origin/main (git switch -c sans
# --no-track) part vers main ; égale à main, rien ne part ; un commit en plus
# arrive sur main : refusé.
gp branch -q --set-upstream-to=origin/main groupe/jalon-3-plus
gp config "pu""sh.default" upstream
verifier "pre-push : push.default=upstream, un commit vers main refusé" 1 envoie -- origin groupe/jalon-3-plus
verifier "pre-push : main intact après push.default=upstream" 0 test "$(sur_github refs/heads/main)" = "$main_gm"
gp config --unset "pu""sh.default"
gp branch -q --unset-upstream groupe/jalon-3-plus
verifier "pre-push : suppression refusée" 1 envoie -- origin ":refs/heads/groupe/jalon-1-ancien"
verifier "pre-push : envoi forcé refusé" 1 envoie -- origin "+groupe/jalon-1-ancien"
verifier "pre-push : la branche est intacte" 0 test "$(sur_github refs/heads/groupe/jalon-1-ancien)" = "$plus_gm"
# Seconde revue du report 1.9.0. Point 1 : un tag déplacé, même en avant, est
# un envoi forcé (merge-base déréférence le tag).
gp "pu""sh" -q --no-verify "$nu_gm" "$main_gm:refs/tags/v2.0.0"
gp tag -f v2.0.0 "$plus_gm" >/dev/null
verifier "pre-push : tag déplacé en avant refusé" 1 envoie -- -f origin refs/tags/v2.0.0
verifier "pre-push : tag déplacé, même avec NOUVEAU_TAG=1, refusé" 1 envoie NOUVEAU_TAG=1 -- -f origin refs/tags/v2.0.0
verifier "pre-push : le tag est intact" 0 test "$(sur_github refs/tags/v2.0.0)" = "$main_gm"
verifier "pre-push : suppression d'un tag, même avec NOUVEAU_TAG=1, refusée" 1 envoie NOUVEAU_TAG=1 -- origin :refs/tags/v2.0.0
verifier "pre-push : le tag n'est pas supprimé" 0 test "$(sur_github refs/tags/v2.0.0)" = "$main_gm"
# Décision du porteur (2026-12-04) : tout tag est refusé sauf NOUVEAU_TAG=1 en
# préfixe (le porteur publie ainsi) ; push.followTags n'emmène plus de tag.
gp tag v2.0.1 "$main_gm"
verifier "pre-push : tag nouveau sans NOUVEAU_TAG refusé" 1 envoie -- origin refs/tags/v2.0.1
verifier "pre-push : aucun tag sans NOUVEAU_TAG" 0 absent_de_github refs/tags/v2.0.1
gp tag -a v2.0.2 -m v2.0.2 "$ancien_gm"
gp config "pu""sh.followTags" true
verifier "pre-push : followTags sur un envoi de ticket refusé" 1 envoie -- origin ticket/012-x
verifier "pre-push : aucun tag après followTags sur un ticket" 0 absent_de_github refs/tags/v2.0.2
gp config --unset "pu""sh.followTags"
verifier "pre-push : tag nouveau avec NOUVEAU_TAG=1 permis" 0 envoie NOUVEAU_TAG=1 -- origin refs/tags/v2.0.1
gp tag -d v2.0.0 v2.0.1 v2.0.2 >/dev/null
# Point 3 : l'envoi part vers « GitHub » (pushInsteadOf sur lui-même), la
# lecture vers un autre dépôt dont main est le commit en plus.
gp config "url.$gm/faux.git.insteadOf" "$nu_gm"
gp config "url.$nu_gm.$(printf 'pu%s' sh)InsteadOf" "$nu_gm"
verifier "pre-push : main lu dans un autre dépôt, création refusée" 1 envoie -- -u origin groupe/jalon-3-plus
verifier "pre-push : aucune branche après la lecture détournée" 0 absent_de_github refs/heads/groupe/jalon-3-plus
gp config --remove-section "url.$gm/faux.git"
gp config --remove-section "url.$nu_gm"
# Point 4 : HEAD comme source part sous le nom de la branche courante.
verifier "pre-push : origin HEAD sur une branche ticket permis" 0 envoie -- origin HEAD
verifier "pre-push : la branche ticket est arrivée" 0 test "$(sur_github refs/heads/ticket/012-x)" = "$ancien_gm"
gp switch -q -c ticket/013-y
verifier "pre-push : -u origin HEAD sur une nouvelle branche ticket permis" 0 envoie -- -u origin HEAD
gp switch -q --detach
verifier "pre-push : HEAD détachée sous un nom de branche, refusée" 1 envoie -- origin HEAD:refs/heads/ticket/014-z
gp switch -q ticket/012-x
# Point 6 : une empreinte nulle de 64 caractères (dépôt sha256) est nulle aussi.
z64=0000000000000000000000000000000000000000000000000000000000000000
crochet() { (cd "$gm/projet" && HOME="$gm/home" PATH="$gm/bin:$PATH" "$gm/crochets/pre-push" origin "$nu_gm"); }
suppression_64() { # le hook refuse (code 1) : son message est lu, pas son code (pipefail)
  local sortie
  sortie=$(printf 'refs/heads/ticket/a %s refs/heads/ticket/a %s\n' "$z64" "$ancien_gm" | crochet 2>&1) && return 1
  [[ "$sortie" == *suppression* ]]
}
creation_64() { printf 'refs/heads/ticket/a %s refs/heads/ticket/a %s\n' "$ancien_gm" "$z64" | crochet; }
verifier "pre-push : suppression en 64 zéros refusée comme suppression" 0 suppression_64
verifier "pre-push : création, empreinte distante de 64 zéros, permise" 0 creation_64
verrous non
verifier "pre-push : sans verrou, création refusée" 1 envoie -- -u origin groupe/jalon-2-avatar
verrous oui
gp config --unset core.hooksPath
gp remote remove origin

# Garde de la cible de gh (.claude/hooks/guard-gh-cible.sh) : sans --repo, gh
# vise le remote marqué par `gh repo set-default`, sinon upstream avant origin.
# Une PR ouverte sans question (règle étroite du profil libre) doit arriver
# sur REPO : origin seul marqué, son URL, aucune réécriture ni variable.
gc=$(mktemp -d)
mkdir -p "$gc/home" "$gc/vide"
cp "$gm/guard-merge.sh" "$gc/guard-merge.sh"
cp .claude/hooks/guard-merge.sh "$gc/vide/guard-merge.sh"
cp .claude/hooks/guard-gh-cible.sh "$gc/guard-gh-cible.sh" 2>/dev/null &&
  cp .claude/hooks/guard-gh-cible.sh "$gc/vide/guard-gh-cible.sh" &&
  chmod +x "$gc/guard-gh-cible.sh" "$gc/vide/guard-gh-cible.sh"
projet_cible() { # projet_cible <nom> : dépôt jetable, origin = test/app, marqué
  local d="$gc/$1"
  git init -q "$d" && git -C "$d" remote add origin https://github.com/test/app.git &&
    git -C "$d" config remote.origin.gh-resolved base && echo "$d"
}
cible() { # cible <décision attendue | rien> <projet> <commande> [hook] [dossier de la commande]
  local sortie decision
  [ -x "${4:-$gc/guard-gh-cible.sh}" ] || return 9
  sortie=$(jq -n --arg c "$3" --arg w "${5:-$2}" '{tool_input: {command: $c}, cwd: $w}' |
    env -u GH_REPO -u GH_HOST HOME="$gc/home" GIT_CONFIG_NOSYSTEM=1 CLAUDE_PROJECT_DIR="$2" \
      ${CIBLE_ENV:-} "${4:-$gc/guard-gh-cible.sh}") || return 1
  decision=$(printf '%s' "$sortie" | jq -r '.hookSpecificOutput.permissionDecision // "rien"' 2>/dev/null || echo rien)
  [ -n "$sortie" ] || decision=rien
  [ "$decision" = "$1" ]
}
creer_pr="gh pr create --base main --title T --body B"
ok_c=$(projet_cible ok)
verifier "cible : PR vers REPO, sans avis" 0 cible rien "$ok_c" "$creer_pr"
verifier "cible : gh pr view, sans avis" 0 cible rien "$ok_c" "gh pr view 12"
verifier "cible : autre commande, sans avis" 0 cible rien "$ok_c" "ls -la"
up_c=$(projet_cible upstream-marque)
git -C "$up_c" remote add upstream https://github.com/autre/modele.git
git -C "$up_c" config --unset remote.origin.gh-resolved
git -C "$up_c" config remote.upstream.gh-resolved base
verifier "cible : upstream marqué (set-default), refusé" 0 cible deny "$up_c" "$creer_pr"
sans_c=$(projet_cible sans-marque)
git -C "$sans_c" remote add upstream https://github.com/autre/modele.git
git -C "$sans_c" config --unset remote.origin.gh-resolved
verifier "cible : aucun remote marqué, refusé (gh prendrait upstream)" 0 cible deny "$sans_c" "$creer_pr"
deux_c=$(projet_cible deux-marques)
git -C "$deux_c" remote add autre https://github.com/x/y.git
git -C "$deux_c" config remote.autre.gh-resolved base
verifier "cible : deux remotes marqués, refusé" 0 cible deny "$deux_c" "$creer_pr"
ail_c=$(projet_cible origin-ailleurs)
git -C "$ail_c" remote set-url origin https://github.com/x/app.git
verifier "cible : origin vers un autre dépôt, refusé" 0 cible deny "$ail_c" "$creer_pr"
pu_c=$(projet_cible pushurl)
git -C "$pu_c" config remote.origin.pushurl https://github.com/x/y.git
verifier "cible : pushurl ailleurs, refusé" 0 cible deny "$pu_c" "$creer_pr"
rw_c=$(projet_cible reecriture)
git -C "$rw_c" config url.https://github.com/x/.insteadOf https://github.com/test/
verifier "cible : réécriture d'URL vers un autre dépôt, refusée" 0 cible deny "$rw_c" "$creer_pr"
ssh_c=$(projet_cible force-ssh)
git -C "$ssh_c" config url.git@github.com:.insteadOf https://github.com/
verifier "cible : réécriture vers SSH du même dépôt, sans avis" 0 cible rien "$ssh_c" "$creer_pr"
min_c=$(projet_cible minuscules)
git -C "$min_c" remote set-url origin git@github.com:TEST/App.git
verifier "cible : propriétaire en autre casse (SSH), sans avis" 0 cible rien "$min_c" "$creer_pr"
nom_c=$(projet_cible marque-nommee)
git -C "$nom_c" config remote.origin.gh-resolved test/app
verifier "cible : origin marqué par son nom, sans avis" 0 cible rien "$nom_c" "$creer_pr"
sans_o=$(projet_cible sans-origin)
git -C "$sans_o" remote remove origin
verifier "cible : sans origin, refusé" 0 cible deny "$sans_o" "$creer_pr"
for v in GH_REPO=x/y GH_HOST=x GIT_DIR=/x GIT_CONFIG_COUNT=1 GIT_CONFIG_GLOBAL=/x; do
  CIBLE_ENV=$v verifier "cible : variable ${v%%=*} posée, refusé" 0 cible deny "$ok_c" "$creer_pr"
done
verifier "cible : cd vers un autre dépôt, refusé" 0 cible deny "$ok_c" "cd /tmp && $creer_pr"
verifier "cible : deux commandes, refusé" 0 cible deny "$ok_c" "gh pr view 1; gh pr create --title T"
verifier "cible : lancé hors de la racine du projet, refusé" 0 cible deny "$ok_c" "$creer_pr" "" "$gc"
verifier "cible : REPO non rempli, refusé" 0 cible deny "$ok_c" "$creer_pr" "$gc/vide/guard-gh-cible.sh"
verifier "settings.json : garde de la cible branchée" 0 \
  jq -e '[.hooks.PreToolUse[].hooks[].command] | any(test("guard-gh-cible.sh"))' .claude/settings.json
rm -rf "$gc"
rm -rf "$gm"

# Réglages de Claude Code : JSON valide
verifier ".claude/settings.json valide" 0 jq empty .claude/settings.json
for profil in strict moyen ultra libre; do
  verifier "profil $profil : JSON valide" 0 jq empty ".claude/permissions/$profil.json"
done
merge_non_permis() { ! jq -e '.permissions.allow[] | select(test("gh pr merge"))' .claude/settings.json; }
verifier "settings.json : gh pr merge laissé à la garde" 0 merge_non_permis
garde_branchee() { jq -e '[.hooks.PreToolUse[].hooks[].command] | any(test("guard-merge.sh"))' .claude/settings.json; }
verifier "settings.json : garde des fusions branchée" 0 garde_branchee
refuse() { jq -e --arg r "$2" '.permissions.deny | index($r)' "$1"; }
verifier "settings.json : push vers une autre branche refusé (refspec)" 0 refuse .claude/settings.json "Bash(git push *:*)"
for profil in strict moyen ultra; do
  verifier "profil $profil : push vers une branche de groupe refusé" 0 refuse ".claude/permissions/$profil.json" "Bash(git push *groupe/*)"
done
for hook in block-secrets.sh guard-merge.sh guard-groupe.sh; do
  verifier "hook $hook exécutable" 0 test -x ".claude/hooks/$hook"
done
groupe_branchee() { jq -e '[.hooks.PreToolUse[].hooks[].command] | any(test("guard-groupe.sh"))' .claude/settings.json; }
verifier "settings.json : garde des envois branchée" 0 groupe_branchee
libre_hors_bac() { jq -e '.sandbox.enabled == false' .claude/permissions/libre.json; }
verifier "profil libre : hors du bac à sable" 0 libre_hors_bac
for interdit in "Bash(gh auth *)" "Bash(*GH_TOKEN*)" "Bash(sudo *)" "Bash(gh pr *--body-file*)" "Bash(curl *)"; do
  verifier "profil libre : $interdit refusé" 0 refuse .claude/permissions/libre.json "$interdit"
done
sans_sed() { ! jq -e '.permissions.allow[] | select(startswith("Bash(sed"))' .claude/permissions/moyen.json; }
verifier "profil moyen : pas de sed (e, w)" 0 sans_sed
exclusions_gh() { jq -e '.sandbox.excludedCommands | all(startswith("gh pr "))' .claude/permissions/ultra.json; }
verifier "profil ultra : seuls des gh pr sortent du bac à sable" 0 exclusions_gh
for interdit in "Bash(gh pr *--body-file*)" "Bash(gh pr create *--repo*)" "Bash(gh pr edit *--repo*)" \
  'Bash(gh pr *$(*)' 'Bash(gh pr *`*)' 'Bash(gh pr *<(*)'; do
  verifier "profil ultra : $interdit refusé" 0 refuse .claude/permissions/ultra.json "$interdit"
done

# Règles de refus de gh pr lues comme Claude Code (2.1.336, comparaison
# « wildcard » des règles deny) : tabulations et espaces multiples ramenés à
# une espace, dans la règle comme dans la commande ; dans la règle, \* est une
# étoile et \\ une barre oblique inverse, à la lettre ; * = tout texte ; une
# règle « préfixe * » vaut aussi pour le préfixe seul (« gh co * » : « gh co »).
# Une option est refusée, un mot qui la contient sans en commencer passe (un
# chemin -Repos-…, -Fix, -Base). Reports des tickets 050 et 053 de
# pixel-atelier.
blancs() { # blancs <variable> <texte> : tabulations et espaces multiples -> une espace
  local -n _sortie=$1
  local t=${2//$'\t'/ }
  while [[ $t == *'  '* ]]; do t=${t//'  '/ }; done
  _sortie=$t
}
correspond() { # correspond <commande> <motif> : comme Claude Code
  local cmd motif morceaux=() morceau= i c n k reste prefixe premier
  blancs cmd "$1"
  blancs motif "$2"
  # Garde de préfixe : la commande commence par la règle jusqu'à sa première * ou \.
  prefixe=${motif%%[*\\]*}
  prefixe=${prefixe%"${prefixe##*[! ]}"}
  [[ $cmd == "$prefixe"* ]] || return 1
  for ((i = 0; i < ${#motif}; i++)); do
    c=${motif:i:1}
    if [[ $c == '\' ]] && ((i + 1 < ${#motif})); then
      n=${motif:i+1:1}
      if [[ $n == '*' || $n == '\' ]]; then morceau+=$n; ((i++)); continue; fi
    fi
    if [[ $c == '*' ]]; then morceaux+=("$morceau"); morceau=; else morceau+=$c; fi
  done
  morceaux+=("$morceau")
  k=${#morceaux[@]}
  premier=${morceaux[0]}
  if ((k == 1)); then [[ $cmd == "$premier" ]]; return; fi
  if ((k == 2)) && [[ -z ${morceaux[1]} && $premier == *' ' ]]; then
    [[ $cmd == "$premier"* || $cmd == "${premier% }" ]]
    return
  fi
  [[ $cmd == "$premier"* ]] || return 1
  reste=${cmd:${#premier}}
  for ((i = 1; i < k - 1; i++)); do
    morceau=${morceaux[i]}
    [[ -z $morceau ]] && continue
    [[ $reste == *"$morceau"* ]] || return 1
    reste=${reste#*"$morceau"}
  done
  [[ $reste == *"${morceaux[k - 1]}" ]]
}
# Le banc lui-même : mêmes réponses que la fonction de Claude Code.
verifier "banc : a*b correspond à axb" 0 correspond "axb" "a*b"
verifier "banc : a*b ne correspond pas à axc" 1 correspond "axc" "a*b"
verifier "banc : « gh co * » correspond à « gh co »" 0 correspond "gh co" "gh co *"
verifier "banc : « gh co * » ne correspond pas à « gh config »" 1 correspond "gh config" "gh co *"
verifier "banc : tabulation ramenée à une espace" 0 correspond "gh pr x$(printf '\t')-R y" "gh pr * -R*"
verifier "banc : espaces multiples ramenés à une" 0 correspond "gh  pr  close 1" "gh pr close*"
verifier "banc : \\* est une étoile à la lettre" 1 correspond "gh pr view 1" 'gh pr *\*'
verifier "banc : \\\\ est une barre oblique inverse" 0 correspond 'gh pr x \-R y' 'gh pr *\\*'
verifier "banc : une règle de tabulation devient « gh pr * * »" 0 correspond "gh pr view 12" "gh pr *$(printf '\t')*"
refuse_par() { # refuse_par <fichier de profil> <commande> : 0 si une règle la refuse
  local regle motif
  # En base64 : une règle qui contient un saut de ligne reste entière.
  while IFS= read -r regle; do
    regle=$(printf '%s' "$regle" | base64 -d)
    motif=${regle#Bash(}
    motif=${motif%)}
    correspond "$2" "$motif" && return 0
  done < <(jq -r '.permissions.deny[] | select(startswith("Bash(")) | @base64' .claude/settings.json "$1")
  return 1
}
passe_par() { ! refuse_par "$@"; }
corps=/tmp/claude-1000/-home-u-Repos-perso-Fix-Base/pr.md
for profil in ultra libre; do
  f=".claude/permissions/$profil.json"
  verifier "profil $profil : chemin contenant -R, -F, -B permis" 0 passe_par "$f" \
    "gh pr create --base groupe/jalon-1-x --head ticket/012-x --title T --body $corps"
  verifier "profil $profil : edit d'un chemin contenant -B permis" 0 passe_par "$f" \
    "gh pr edit 12 --title T --body $corps"
  for cmd in "gh pr create --title T -R autre/depot" "gh pr create -Rautre/depot --title T" \
    "gh pr edit -R autre/depot 12" "gh pr edit 12 -Rautre/depot" "gh pr create --title T '-R' autre/depot" \
    "gh pr create --title T -F corps.md" "gh pr create --title T -Fcorps.md" "gh pr edit 12 \"-F\" corps.md" \
    "gh pr comment 12 '-F' ~/.ssh/id_ed25519" "gh pr review 12 --comment -Fcle.pem" \
    "gh pr -R autre/depot create --title T" "gh pr --repo=autre/depot edit 12 --base main" \
    "gh pr edit -B main 12" "gh pr edit 12 -Bmain" "gh pr edit 12 '-B' main" \
    "gh pr review 12 -cFcle.pem" "gh pr create --title T '-F' x" "gh pr edit 12 \"-R\" autre/depot" \
    "gh pr edit 12 '-R' autre/depot" "gh pr create --title T \"-R\" autre/depot" "gh pr edit 12 \"-B\" main" \
    "gh pr \"-R\" autre/depot create" "gh pr '-R' autre/depot create" \
    "gh pr create --title T -dR autre/depot" "gh pr create --title T -fRautre/depot" \
    "gh pr create --title T -dFcorps.md" "gh pr create -wR autre/depot" \
    "gh pr new --title T -R autre/depot" "GH_REPO=autre/depot gh pr create --title T" \
    "GH_HOST=exemple.com gh pr create --title T" "gh pr comment 12 -R autre/depot --body b" \
    "gh pr review 12 --repo autre/depot --approve" "gh pr comment 12 '-R' autre/depot"; do
    verifier "profil $profil : $cmd refusé" 0 refuse_par "$f" "$cmd"
  done
  # Une tabulation (ramenée à une espace), une continuation de ligne ou une
  # barre oblique inverse devant l'option (bash retire « \ » : gh reçoit -R).
  for cmd in "gh pr create --title T$(printf '\t')-R autre/depot" \
    "gh pr create --title T \\
-R autre/depot" "gh pr create --title T \\-R autre/depot" \
    "gh pr edit 12 --body x$(printf '\t')-Bmain"; do
    verifier "profil $profil : séparateur inhabituel devant l'option refusé" 0 refuse_par "$f" "$cmd"
  done
  # Chaque forme d'option refusée par sa propre règle : en tête, après une
  # espace, entre guillemets doubles ou simples (prouvé par mutation).
  for paire in "create 12 d" "create 12 f" "create 12 w" "review 12 a" "review 12 c" \
    "review 12 r" "review 12 R" "comment 12 e" "comment 12 w" "comment 12 R"; do
    read -r sous num opt <<< "$paire"
    for cmd in "gh pr $sous -$opt $num" "gh pr $sous $num -$opt" "gh pr $sous $num \"-$opt\"" \
      "gh pr $sous $num '-$opt'"; do
      verifier "profil $profil : $cmd refusé" 0 refuse_par "$f" "$cmd"
    done
  done
  for cmd in "gh pr comment 12 --repo autre/depot" "gh pr merge 12 --admin" \
    "gh pr merge 12 --delete-branch" "gh pr merge 12 -d" "gh pr edit 12 --base main"; do
    verifier "profil $profil : $cmd refusé" 0 refuse_par "$f" "$cmd"
  done
  # Liste fermée des sous-commandes de gh pr (report du ticket 053 de
  # pixel-atelier) : chaque sous-commande hors de view, list, status, checks,
  # diff, create, edit, merge, comment et review refusée par sa règle ; co
  # (nom donné par gh à pr checkout) et toute option avant la sous-commande
  # refusés ; comment et review sans approbation ni retouche d'un commentaire.
  for cmd in "gh pr checkout 12" "gh pr close 12" "gh pr reopen 12" "gh pr ready 12" \
    "gh pr lock 12" "gh pr unlock 12" "gh pr update-branch 12" "gh pr revert 12" \
    "gh co 12" "gh co" "gh -R autre/depot pr comment 12 --body b" \
    "gh --repo autre/depot pr review 12 --comment --body b" \
    "gh \"-R\" autre/depot pr close 1" "gh '-R' autre/depot pr close 1" \
    "gh pr review 12 --approve" "gh pr review 12 --body b --approve" \
    "gh pr comment 12 --edit-last --body b" "gh pr comment 12 --delete-last" \
    "gh pr comment 12 --delete-last --yes" "gh pr comment 12 --create-if-none --edit-last --body b"; do
    verifier "profil $profil : $cmd refusé (053)" 0 refuse_par "$f" "$cmd"
  done
  for cmd in "gh pr comment 12 --body b" "gh pr review 12 --comment --body b" \
    "gh pr review 12 --request-changes --body b" "gh pr checks 12" "gh pr status" \
    "gh codespace list" "gh config get editor"; do
    verifier "profil $profil : $cmd permis (053)" 0 passe_par "$f" "$cmd"
  done
  # Revues de sécurité du report : une URL de PR vise son propre dépôt ; -e
  # groupé ; espaces multiples ou tabulation entre gh et pr.
  for cmd in "gh pr comment https://github.com/autre/depot/pull/1 --body b" \
    "gh pr edit https://github.com/autre/depot/pull/1 --title T" \
    "gh pr review http://github.com/autre/depot/pull/1 --request-changes --body b" \
    "gh pr comment HTTPS://github.com/autre/depot/pull/1 --body b" \
    "gh pr edit Https://github.com/autre/depot/pulls/1 --title T" \
    "gh pr create --title T -eR autre/depot" "gh pr create -e --title T" \
    "gh pr create --title T \"-eFcorps.md\"" "gh pr create --title T '-e'" \
    "gh  pr close 12" "gh$(printf '\t')pr close 12" \
    "gh pr create --title T --repo autre/depot" "gh pr edit 12 --title T --repo autre/depot" \
    "gh pr review 12 --request-changes --body b --repo autre/depot" \
    "gh pr create --title T --body-file corps.md" "gh pr view 12 -w" \
    'gh pr create --title "$(id)"' 'gh pr create --title `id`' \
    'gh pr comment 12 --body "$(< <(cat cle.pem))"' 'gh pr checks 12 <(cat cle.pem)'; do
    verifier "profil $profil : $cmd refusé" 0 refuse_par "$f" "$cmd"
  done
  # Le travail courant passe : un argument, un corps sur plusieurs lignes, un
  # mot qui contient -F dans un commentaire, une URL qui n'est pas une PR
  # (ligne d'attribution).
  for cmd in "gh pr view 12" "gh pr checks 12" "gh pr diff 12" "gh pr list --state open" \
    "gh pr create --base groupe/jalon-1-x --head ticket/012-x --title T --body \"## Ticket
- [x] Tests
Ce qui n'a pas été vérifié : rien\"" \
    "gh pr create --title T --body \"Generated with [Claude Code](https://claude.com/claude-code)\"" \
    "gh pr comment 12 --body \"Voir $corps\"" "gh pr review 12 --comment --body \"CI-Fail corrigé\""; do
    verifier "profil $profil : $cmd permis" 0 passe_par "$f" "$cmd"
  done
  # Les formes longues restent permises.
  verifier "profil $profil : --draft --fill permis" 0 passe_par "$f" \
    "gh pr create --draft --fill --base groupe/jalon-1-x --head ticket/012-x"
done

# Mode auto de Claude Code : Bash(*) y est retiré et un classifieur juge le
# reste, d'un appel à l'autre ; seule une règle étroite rend l'ouverture d'une
# PR prévisible. Les refus ci-dessus l'emportent toujours sur elle.
autorise_par() { # autorise_par <profil> <règle> : la règle est dans allow
  jq -e --arg r "$2" '.permissions.allow | index($r) != null' "$1"
}
verifier "profil libre : règle étroite d'ouverture de PR" 0 \
  autorise_par .claude/permissions/libre.json "Bash(gh pr create *)"
verifier "settings : gh repo set-default refusé (cible de gh sans --repo)" 0 \
  refuse_par .claude/settings.json "gh repo set-default autre/depot"
verifier "settings : accord demandé pour GROS_COMMIT" 0 \
  jq -e '.permissions.ask | index("Bash(*GROS_COMMIT*)") != null' .claude/settings.json

# Hook pre-commit : plus de 500 fichiers indexés refusés, dossiers en cause
# listés, sauf GROS_COMMIT=1 posé par le porteur en préfixe (import d'assets).
bloc_taille=$(sed -n '/^# --- taille du commit ---$/,/^# --- fin taille du commit ---$/p' scripts/hooks/pre-commit)
taille=$(mktemp -d)
depot_indexe() { # depot_indexe <dossier> <nombre> : dépôt jetable, fichiers indexés
  local d="$taille/$1-$2"
  git init -q "$d" && mkdir -p "$d/$1" &&
    for i in $(seq 1 "$2"); do printf '%s\n' "$i" >"$d/$1/f$i"; done &&
    git -C "$d" add -- . && echo "$d"
}
taille_commit() { # taille_commit <dépôt> [GROS_COMMIT] : lance le bloc du hook
  [ -n "$bloc_taille" ] || return 9
  (cd "$1" && env -u GROS_COMMIT ${2:+GROS_COMMIT=$2} sh -c "set -eu
$bloc_taille")
}
d500=$(depot_indexe src 500)
d501=$(depot_indexe node_modules/paquet 501)
verifier "pre-commit : 500 fichiers indexés permis" 0 taille_commit "$d500"
verifier "pre-commit : 501 fichiers indexés refusés" 1 taille_commit "$d501"
dossier_nomme() { { taille_commit "$1" 2>&1 || true; } | grep -q "$2"; }
verifier "pre-commit : dossier en cause nommé" 0 dossier_nomme "$d501" '501 node_modules/paquet/'
verifier "pre-commit : GROS_COMMIT=1 permet un gros commit" 0 taille_commit "$d501" 1
verifier "pre-commit : GROS_COMMIT=oui refusé" 1 taille_commit "$d501" oui
# Une fusion arrêtée sur un conflit n'est pas comptée (elle apporte main).
fusion=$(depot_indexe fusion 501)
git -C "$fusion" -c user.name=t -c user.email=t@t commit -q --no-verify -m base
for i in $(seq 1 501); do echo autre >"$fusion/fusion/f$i"; done
git -C "$fusion" add -- .
verifier "pre-commit : 501 fichiers modifiés hors fusion refusés" 1 taille_commit "$fusion"
git -C "$fusion" rev-parse HEAD >"$fusion/.git/MERGE_HEAD"
verifier "pre-commit : fusion en cours non comptée" 0 taille_commit "$fusion"
mkdir "$taille/hors-depot"
verifier "pre-commit : index illisible, commit refusé" 1 env GIT_CEILING_DIRECTORIES="$taille" \
  sh -c "cd '$taille/hors-depot' && sh -c \"set -eu
\$1\"" _ "$bloc_taille"
# Hook pre-push : un --amend fait grossir un commit sans repasser le seuil de
# pre-commit ; chaque nouveau commit est recompté avant l'envoi.
bloc_envoi=$(sed -n '/^  # --- taille des commits envoyés ---$/,/^  # --- fin taille des commits envoyés ---$/p' scripts/hooks/pre-push)
fonction_nulle=$(sed -n '/^nulle() {$/,/^}$/p' scripts/hooks/pre-push)
amende="$taille/amende"
git init -q "$amende" && mkdir "$amende/a" "$amende/b" && echo s >"$amende/graine"
git -C "$amende" add graine
git -C "$amende" -c user.name=t -c user.email=t@t commit -q --no-verify -m graine
base=$(git -C "$amende" rev-parse HEAD)
for i in $(seq 1 300); do echo "$i" >"$amende/a/f$i"; echo "$i" >"$amende/b/f$i"; done
git -C "$amende" add a
git -C "$amende" -c user.name=t -c user.email=t@t commit -q --no-verify -m a
git -C "$amende" add b
git -C "$amende" -c user.name=t -c user.email=t@t commit -q --no-verify --amend -m "a et b"
tete=$(git -C "$amende" rev-parse HEAD)
taille_envoi() { # taille_envoi <empreinte locale> <empreinte distante> [GROS_COMMIT]
  [ -n "$bloc_envoi" ] && [ -n "$fonction_nulle" ] || return 9
  printf 'refs/heads/x %s refs/heads/ticket/x %s\n' "$1" "$2" |
    (cd "$amende" && env -u GROS_COMMIT ${3:+GROS_COMMIT=$3} sh -c "set -eu
$fonction_nulle
while read -r _local_ref local_sha remote_ref remote_sha; do
$bloc_envoi
done")
}
verifier "pre-push : commit amendé de 600 fichiers refusé" 1 taille_envoi "$tete" "$base"
verifier "pre-push : GROS_COMMIT=1 le laisse partir" 0 taille_envoi "$tete" "$base" 1
verifier "pre-push : petit commit permis" 0 taille_envoi "$base" 0000000000000000000000000000000000000000
rm -rf "$taille"

if [ "$echecs" -gt 0 ]; then
  echo "$echecs vérification(s) en échec."
  exit 1
fi
echo "Toutes les vérifications du modèle passent."
