# CLAUDE.md — règles du projet

Ce fichier est lu par Claude Code à chaque session. Il fixe le contexte et les règles non négociables. Le compléter avant la première génération de code. Réponds en français.

**Rôles** : l'IA écrit le code, les tests et la documentation, signale ses doutes et ce qu'elle n'a pas vérifié. Le porteur décide du produit, valide les plans, teste l'app et relit les zones sensibles. L'IA ne décide jamais seule d'un choix de produit, d'architecture, de sécurité ou de dépense.

## Contexte

- **Application** : [nom] — [une phrase : ce qu'elle fait, pour qui]
- **Cahier des charges** : `docs/CADRAGE.md` (fait foi sur le périmètre, le vocabulaire et les zones sensibles)
- **Plateforme cible** : [PWA hors ligne | desktop (Tauri/Electron) | Android | CLI | extension navigateur]
- **Stack** : [langage, framework, version] — dépendances minimales, répandues et maintenues
- **Design** : `design/CHARTE.md` et `design/maquettes/` (validés avant le code ; la maquette fait foi, rien d'absent n'est ajouté sans validation)
- **Conventions et Definition of Done** : `docs/CONVENTIONS.md`
- **Glossaire de la méthode** (ADR, DoD, CI, jalon, zone sensible…) : `docs/GLOSSAIRE-METHODE.md` ; le vocabulaire de l'app est dans le cadrage

## Commandes

- Installer : `[commande]`, puis une fois par poste `./scripts/setup-hooks.sh`
- Lancer en développement : `[commande]`
- Tests : `./scripts/test.sh` (doit passer avant toute PR)
- CI locale (si « Lieu de la CI : local ») : `./scripts/ci-local.sh [--publish | --verify <sha>]`
- Build : `./scripts/build.sh` (doit produire les fichiers à publier dans `dist/`)

## Avant chaque session

1. Lis `ETAT.md` (ticket en cours, prochaines étapes, points d'attention).
2. Lis le ticket (`docs/tickets/`) et les documents qu'il cite.
3. Propose un plan court (fichiers, approche, tests prévus, risques) et **attends sa validation** avant de coder, sauf ticket marqué « trivial ».

## Règles non négociables

### 100 % local
- Aucun appel réseau nécessaire au fonctionnement : pas d'API distante, pas de CDN, pas de police ou script chargé depuis Internet, pas de télémétrie, pas d'analytics.
- Toutes les ressources (polices, icônes, modèles) sont embarquées dans le dépôt ou le build.
- Un LLM éventuel est un modèle open-weight dont la licence autorise la redistribution ; son empreinte SHA-256 est vérifiée au chargement ; taille et prérequis matériels sont indiqués dans le README.
- Si une fonctionnalité semble exiger un serveur : t'arrêter et me le signaler, ne pas contourner.

### Sécurité
- Aucun secret dans le code ni dans l'historique Git (clé, token, mot de passe). Ne lis jamais `.env`.
- Toute entrée est validée : saisies, fichiers importés, CSV, chemins, URL.
- Pas de `eval`, pas d'exécution de commande construite à partir d'une entrée, pas de `innerHTML` avec des données non échappées.
- Requêtes paramétrées pour toute base locale (SQLite, IndexedDB).
- Données personnelles : collecter le minimum, stocker localement, chiffrer au repos si elles sont sensibles, permettre l'export et la suppression.
- Principe du moindre privilège : permissions système, d'extension ou Android réduites au strict nécessaire, chacune justifiée dans le README.
- Avant d'ajouter une dépendance : me la proposer avec sa raison, sa licence et sa date de dernière mise à jour, après avoir vérifié qu'elle existe sous ce nom exact (une IA peut inventer un nom de paquet).
- Aucun script d'installation de paquet : `.npmrc` fixe `ignore-scripts=true` et `min-release-age=7` ; un paquet à script d'installation est revu (`scripts/scripts-installation-revus.txt`, relecture du porteur). `ignore-scripts` saute aussi les scripts `prepare`, `pre*` et `post*` du projet : le contrôle les refuse, les lancer explicitement. Python : préférer les wheels (`pip install --only-binary=:all:`).
- **Ne désactive ni n'affaiblis jamais un contrôle** pour faire passer du code : test, lint, typage, hook (`--no-verify` interdit), workflow de sécurité.

### Données
- Uniquement des données fictives dans le code, les tests, les captures et les démos. Jamais de vraies données d'utilisateurs.

## Arrête-toi et demande

- Spécification absente, ambiguë ou contradictoire avec un document.
- Besoin d'une nouvelle dépendance ou d'un nouveau terme (absent du glossaire du cadrage).
- Choix de produit, d'architecture, de sécurité ou de données non tranché dans les documents.
- Modification d'une zone sensible que le ticket ne prévoit pas.
- Test existant qui échoue sans rapport avec le ticket.
- Ticket plus gros que prévu (plus de 10 fichiers, fichiers générés non comptés, ou plus d'une session) : on le découpe **avant**. En mode autonome, découper ou garder d'un bloc est une décision automatique (avec l'option écartée et le nombre de fichiers) ; tu ne t'arrêtes que si le découpage change le périmètre produit (une exigence passe d'un ticket à un autre ou sort du jalon).
- Toute action irréversible ou extérieure au dépôt (publication, tag, réglages GitHub).

Pose chaque décision sous forme de choix (options, avec ta recommandation en premier). En mode autonome (`ticket` ou `jalon`), seules les décisions réservées te font t'arrêter ; le reste devient une décision automatique (section « Décisions réservées et décisions automatiques »).

## Mode de CI

Mode de ce projet : **par jalon** — [par ticket | par groupe | par jalon], choisi au cadrage. Un changement de mode est une décision datée du porteur, notée ici ; jamais une dérogation.

| Mode | La PR du ticket vise | La CI tourne sur |
| --- | --- | --- |
| Par ticket | `main` | chaque PR de ticket |
| Par groupe | `groupe/<n°>-<n°>-<intitulé>` (2 à 4 tickets liés, décidés au plan) | la PR du groupe vers `main` |
| Par jalon | `groupe/jalon-<n>-<intitulé>` (tous les tickets du jalon) | la PR du jalon vers `main`, une fois le dernier ticket fusionné |

Lieu de la CI : **[GitHub Actions | local]** ; lieu de la release : **[GitHub Actions | local]**, choisis au cadrage.

- **GitHub Actions** : `ci.yml` et `security.yml` tournent sur la PR vers `main`.
- **Local** (dépôt privé, pour ne pas payer de minutes) : `ci.yml` et `security.yml` sont supprimés ; `./scripts/ci-local.sh --publish` lance les mêmes contrôles sur `HEAD` (qui doit être poussé : c'est le dernier commit de la PR), dans un worktree propre, et dépose le statut de commit `ci-local` ; `./scripts/ci-local.sh --verify <sha>` le vérifie avant chaque fusion.
- **CodeQL** : gratuit sur un dépôt **public** seulement ; sur un dépôt privé, ses conditions l'interdisent sans licence GitHub Advanced Security (payante). Dépôt privé : ajouter à Semgrep les règles du langage (`regles_semgrep` dans `scripts/ci-local.sh` en CI locale ; l'étape Semgrep de `security.yml` si le dépôt garde GitHub Actions).
- **Release locale** : `release.yml` est supprimé ; `./scripts/release-local.sh vX.Y.Z` construit sur le poste et publie avec les SHA-256, **sans attestation de provenance**.

La branche de groupe ou de jalon part de `main` ; le porteur la crée (`NOUVEAU_GROUPE=1 git push -u origin groupe/<nom>`, en préfixe : `scripts/hooks/pre-push` refuse sinon toute création de `groupe/*` ; de même, il envoie un tag par `NOUVEAU_TAG=1 git push origin vX.Y.Z`), ou toi avec `creationJalon` `ia` (ci-dessous). Les workflows ne tournent que sur les PR vers `main`. En zone sensible, le ticket reste dans son groupe, avec `/security-review` et la relecture du porteur avant sa fusion dans le groupe.

## Permissions et mode autonome

Deux réglages du porteur, qu'il est seul à changer ; l'IA ne les modifie jamais.

- **Profil de permissions** : le porteur copie `.claude/permissions/strict.json`, `moyen.json` ou `ultra.json` dans `.claude/settings.local.json` (non versionné). Les interdits, les demandes d'accord et les hooks de `.claude/settings.json` restent actifs avec chaque profil. `ultra` (toute commande, dans le bac à sable) : remplacer `~/.config/app` par le dossier du réglage de cette app ; seuls des `gh pr` sortent du bac à sable (sans `--body-file`, `-F`, autre `--repo` ni substitution `$(…)`), car une commande exclue lance aussi ses hooks git hors du bac à sable ; `git commit` reste dedans ; les push, la CI locale et `git pull` reviennent au porteur (`!`). `libre` (toute commande, **hors du bac à sable**, choisi exprès, moins sûr) : mêmes interdits qu'`ultra`, plus `gh auth`, les jetons GitHub et `sudo` ; une règle étroite `Bash(gh pr create *)`, car le mode auto de Claude Code retire `Bash(*)` et confie le reste à un classifieur dont le verdict varie d'un appel à l'autre (les refus l'emportent toujours sur elle) ; `gh repo set-default` refusé dans tous les profils (sans `--repo`, `gh` vise le remote qu'il désigne : une PR partirait sans question vers un autre dépôt) ; `--body-file` reste interdit ; l'IA lance elle-même push, CI locale et PR ; remplacer `~/.config/app` comme pour `ultra`. Dans les règles de `gh pr`, `-R`, `-F` et `-B` sont refusés comme options (` -R x`, `-Rx`, `'-R'`, avant la sous-commande), jamais un mot qui les contient (un chemin `…-Repos-…`) ; les booléens courts qui pourraient les porter groupés (`-dR`, `-cF`) sont refusés : `--draft`, `--fill`, `--web`, `--approve`, `--comment` en toutes lettres ; `\` (continuation de ligne) et une URL de PR (`…://…/pull…`, en toute casse : elle impose son dépôt ; une autre URL reste permise dans un corps) refusés dans un `gh pr`, ainsi que `gh pr new`, `GH_REPO` et `GH_HOST` ; un corps sur plusieurs lignes reste permis. Claude Code ramène tabulations et espaces multiples à une espace avant de comparer une règle, et y lit `\*` et `\\` comme des échappements : une barre oblique inverse s'écrit `\\` dans une règle (`\\\\` en JSON), et une règle de tabulation refuserait tout `gh pr`. Liste fermée des sous-commandes : `checkout`, `close`, `reopen`, `ready`, `lock`, `unlock`, `update-branch` et `revert` refusées, comme `gh co` (nom donné par `gh` à `pr checkout`) et toute option avant la sous-commande (`gh -R x pr …`) ; `comment` et `review` sans `--approve`, `--edit-last` ni `--delete-last` (`--yes` et `--create-if-none` n'agissent qu'avec elles). Une sous-commande ajoutée par une version future de `gh` n'est pas refusée d'avance : relire la liste à chaque montée de `gh`. Hormis la cible (garde ci-dessous), le modèle n'a pas de hook qui lise les mots d'un `gh pr` : ces règles sont la seule barrière, testées par `tests-modele.sh`, qui les compare comme Claude Code 2.1.336 (à revoir si sa comparaison change).
- **Mode autonome** : lis `~/.config/[app]/autonomie.json` en début de session (absent : `manuel`). `niveau` : `manuel`, `ticket` (plan annoncé sans l'attendre, sauf zone sensible ou décision réservée ; décisions automatiques jusqu'à la PR) ou `jalon` (de plus, les tickets du jalon s'enchaînent, ou avancent par lots) ; `zoneSensible` : `pause`, `sans-pause` (deux revues de sécurité, relecture du porteur avant la fusion du jalon dans `main`) ou `sans-relecture` (deux revues de sécurité, sans relecture du porteur, même avant `main`) ; `fusionJalon` : `manuelle` ou `automatique`.
- **Options du profil `libre`**, facultatives, chacune oui ou non : `fusionMain` (`manuelle` ou `automatique`, avec `niveau` `jalon` : l'IA fusionne la branche du jalon dans `main` en `--squash`, après la recette du jalon, `ci-local` vert sur le commit exact et sans garde-fou touché ; un jalon sensible exige `sans-relecture`), `envoiGroupe` (`porteur` ou `ia` : l'IA envoie elle-même `git push origin groupe/<nom>`, commande seule, sur une branche distante qui existe) et `creationJalon` (`porteur` ou `ia`, avec `envoiGroupe` `ia` : l'IA crée la branche d'un jalon par `git push -u origin groupe/jalon-<n>-<nom>` seule, depuis la racine du projet, après `git fetch` et `git switch --no-track -c groupe/jalon-<n>-<nom> origin/main` (sans `--no-track`, la branche suit `main` et, avec `push.default` `upstream`, l'envoi viserait `main`) ; `scripts/hooks/pre-push` exige que la branche envoyée soit exactement le `main` de GitHub, lu par `git ls-remote`, sans commit en plus, seule dans l'envoi : à sa création, aucun commit de l'IA n'en est le départ ; ensuite, avec `envoiGroupe`, l'IA peut l'avancer). Elles ne comptent qu'avec `libre` en place et le réglage et `.claude/settings.local.json` verrouillés (`sudo chattr +i`, lu par `lsattr`) : hors du bac à sable, rien d'autre n'empêche de les réécrire (`.claude/hooks/autonomie.sh`). Limite, acceptée en choisissant `libre` : l'IA pourrait aussi réécrire les hooks ou placer un autre `lsattr` ; le verrou arrête les erreurs, pas un contournement.
- Restent toujours au porteur : la fusion dans `main` (sauf `fusionMain` ci-dessus), toute dépense (quota compris), une nouvelle dépendance, une action extérieure ou irréversible (sauf ce que permettent les options du profil `libre` ci-dessus), une décision réservée, le changement d'un réglage. Arrête-toi après deux échecs de suite d'une même vérification.
- **Gestes du porteur** : quand tu lui demandes un geste (`!`), cite le réglage qui l'éviterait (par exemple « `envoiGroupe: "ia"` dans `autonomie.json` »), ou dis qu'aucun ne le permet (règle absolue, demande d'accord, refus du classifieur du mode auto).
- **Autonomie complète** : aucun réglage unique. Préréglage, profil `libre` en place, réglage et `.claude/settings.local.json` verrouillés : `{"niveau": "jalon", "zoneSensible": "sans-relecture", "fusionJalon": "automatique", "fusionMain": "automatique", "envoiGroupe": "ia", "creationJalon": "ia"}`. Restent au porteur quoi qu'il arrive : la liste ci-dessus, une PR qui touche un garde-fou, un commit de plus de 500 fichiers et ce que le classifieur du mode auto refuse.
- **Mode auto de Claude Code** : `autoMode` ne se règle que dans `~/.claude/settings.json`, avec `"$defaults"` en tête de chaque liste modifiée ; un hook qui se tait n'autorise rien ; seule une règle d'autorisation étroite rend un geste prévisible. Le classifieur peut refuser une fusion sans relecture humaine ou une écriture dans les règles de permission : le geste revient alors au porteur.
- **Être averti** (prérequis du mode autonome, réglage du porteur au niveau utilisateur) : hook `Notification` dans `~/.claude/settings.json` qui lance `notify-send` (Linux, paquet `libnotify-bin`) sur `permission_prompt`, `idle_prompt` et `agent_needs_input`, message générique avec le nom du projet, sans contenu de la session ; et `/config` > « Push when actions required » pour le téléphone (Remote Control actif). Ni courriel ni service tiers.
- **Garde des fusions** (`.claude/hooks/guard-merge.sh`) : elle décide de chaque fusion. À la création de l'app, remplir `REPO` (`<propriétaire>/<app>`) et `SENSITIVE_PATHS` (chemins des zones sensibles du cadrage) ; tant que `REPO` est vide, toute fusion et tout `gh pr` sont refusés. Elle ne permet seule qu'une fusion dans une branche de groupe, si le réglage le dit, si le statut `ci-local` du commit exact est vert et si la PR ne touche aucun garde-fou ; dans `main`, seulement avec `fusionMain`. Elle refuse aussi les écritures par `gh api` (`-X`, `-f`, `-F`, y compris groupées : `-iX POST`, `-if`), qui pourraient fusionner, forger `ci-local` ou créer une release et son tag. Limite : c'est un fil d'alerte sur le texte de la commande ; elle arrête les erreurs, pas une fusion déguisée par le shell ; la vraie barrière serait un jeton `gh` hors de portée de l'IA ; la relecture du porteur en fin de jalon reste la garantie, sauf `sans-relecture`.
- **Garde de la cible de `gh`** (`.claude/hooks/guard-gh-cible.sh`) : sans `--repo`, `gh` vise le remote marqué par `gh repo set-default`, sinon `upstream` avant `origin`. Toute commande où `gh` et `pr` apparaissent comme mots est refusée, sauf si : elle est seule, sur une ligne, commence par `gh pr` et part de la racine du projet ; aucune variable ne déplace la cible (`GH_REPO`, `GH_HOST`, `GIT_CONFIG*`, `GIT_DIR`…) ; `origin` seul est marqué (`base` ou `REPO`) et chacune de ses URL, réécritures `url.*.insteadOf` comprises, est `REPO` sur github.com. `REPO` vient de la garde des fusions ; vide, tout `gh pr` est refusé. Un texte qui cite les deux mots (message de commit) passe par un fichier, `git commit -F`. Limite : une variable posée par le seul profil du shell lui échappe.
- **Garde des envois** (`.claude/hooks/guard-groupe.sh`) : l'IA n'envoie que par `git push [-u] origin ticket/<nom>` ou `git push origin groupe/<nom>`, commande seule sur une ligne ; tout autre envoi est refusé (sans branche nommée, `--all`, refspec, deux commandes ; un texte qui cite un envoi passe par un fichier, `git commit -F`). `groupe/<nom>` exige `envoiGroupe` `ia` et une branche distante qui existe déjà ; `-u origin groupe/jalon-<n>-<nom>` exige `creationJalon` `ia`, l'URL d'envoi d'`origin` sur ce dépôt (`REPO`), la même URL à la lecture (un `url.*.insteadOf` ne doit pas faire lire un autre dépôt) et la branche locale exactement sur le `main` de GitHub. Tout envoi, ticket compris, ne part que de la racine du projet (`cwd` de l'appel), avec les hooks branchés (`core.hooksPath` = `scripts/hooks`, posé par `scripts/setup-hooks.sh`) : un autre clone a d'autres branches, et pas de `pre-push` ; `scripts/hooks/pre-push` présent et exécutable (git saute sans rien dire un hook qui ne l'est pas), `scripts/hooks/` identique à `origin/main` (un hook changé est envoyé par le porteur) ; et, `REPO` rempli, vers ce dépôt sur GitHub, URL d'envoi et URL lue identiques. `git send-pack`, `receive-pack` et `http-push`, qui envoient sans `pre-push`, sont refusés. La garde ne lit que le texte de la commande, avant qu'elle tourne ; le contrôle qui compte est `scripts/hooks/pre-push`, qui voit les refs que git envoie vraiment, ligne par ligne et une fois par URL : jamais de suppression ni d'envoi forcé (un tag existant n'est jamais déplacé, même en avant), une branche part sous son propre nom (`HEAD` vaut sa branche, détachée elle est refusée ; une refspec, `remote.origin.push` ou `push.default` qui renomme est refusée), aucun tag sans `NOUVEAU_TAG=1` en préfixe, posé par le porteur (décision du 2026-12-04 : un `push.followTags` emmenait un tag local avec un envoi de ticket, et `release.yml` part des tags `v*.*.*`), une création de `groupe/*` revient au porteur (`NOUVEAU_GROUPE=1`) sauf la création bornée ci-dessus, qui part seule (ni tag de `push.followTags`, ni autre ref) vers `REPO` sur GitHub. Limites : d'autres réglages écrits exprès (`http.<url>.*`, `~/.ssh/config`) pourraient faire lire un autre dépôt ; les réglages forcés ne valent que pour la lecture, l'envoi peut partir vers un autre hôte comme tout envoi de ticket. Les profils `strict`, `moyen` et `ultra` l'interdisent aussi par une règle.

### Décisions réservées et décisions automatiques

En mode `ticket` ou `jalon` seulement ; en `manuel`, tout est posé au porteur.

- **Réservées au porteur**, toujours en QCM : cadrage et ses validations (maquettes comprises), niveau, mode et lieu de la CI ; sécurité, règles absolues, données personnelles, conformité ; dépendance nouvelle ou dépense ; contradiction avec un document validé ; zone sensible ; action irréversible ou extérieure ; choix sans recommandation nette.
- **Automatiques**, tout le reste quand ta recommandation est nette (spécification absente ou ambiguë, texte, affichage, découpage, cas limite, architecture interne) : applique-la, continue, ajoute une ligne à `docs/DECISIONS.md` et liste-la dans la PR sous « Décisions automatiques à relire ». En fin de jalon, dis combien ont été annulées.
- **Contradicteur** : avant la PR d'un ticket qui a des décisions automatiques, lance le sous-agent `contradicteur` (`.claude/agents/`) avec ses lignes de `docs/DECISIONS.md` et la branche, sans ton raisonnement. Argument convaincant : change, état « changée après contradiction » ; sinon garde, « contestée, maintenue : <raison> » ; « à réserver au porteur » : pose-lui la question. La PR liste les contestées en premier.
- **File du porteur** : une question réservée qui manque seulement de recommandation nette, ou qui ajuste une décision du porteur sur un cas limite, et qui est facile à défaire (aucune donnée effacée ni réécrite, pas de migration, pas de texte légal) : applique ton option, note-la dans `docs/QUESTIONS.md`, et pose la file en QCM en fin de jalon. Maquette, sécurité, règles absolues, données, conformité, dépendances et irréversible restent posés sur le moment.

### Travail par lot

Avec `niveau` `jalon`, 2 à 4 tickets sans dépendance entre eux. Séance de lancement : le sous-agent `pre-analyse` sort les questions prévisibles de chaque ticket, le porteur y répond en une fois. Puis au plus 3 sous-agents `codeur`, chacun dans son worktree (`npm ci && npm run prepare` pour les hooks), qui ne posent aucune question et n'écrivent que dans la fiche de leur ticket. Intégration par toi seule : `/code-review`, contradicteur, `/security-review`, PR fusionnées une par une dans la branche du jalon (garde des fusions), puis branche du jalon fusionnée dans les branches restantes par `git merge`. Séance de clôture : file du porteur, décisions à relire, vérifications sur le vrai support, ménage des worktrees avec son accord. Un cas réservé attend la séance suivante ; seul l'irréversible ou l'extérieur se pose sur le moment.

## Cycle d'un ticket

1. **Plan validé** (ci-dessus), puis une branche `ticket/<numéro>-<intitulé-court>`, partie de `main` (mode par ticket) ou de la branche de groupe. Jamais de commit sur `main`.
2. **Test d'abord** : écrire le test, le lancer, le voir échouer, puis coder jusqu'au vert. Un bogue corrigé commence par un test qui le reproduit.
3. **Vérifications** : `./scripts/test.sh` passe ; `/code-review` lancé, et `/security-review` en zone sensible.
4. **PR** avec le modèle : ce qui change, tests, zone sensible oui/non, Definition of Done cochée, **ce qui n'a pas été vérifié**.
5. **Fusion par l'IA** (jamais `--admin`, jamais de suppression de branche ; en zone sensible, seulement après la relecture du porteur) :
   - **vers une branche de groupe** : après `./scripts/test.sh` et `/code-review`, sans attendre la CI GitHub (CI locale : elle ne coûte rien, donc `./scripts/ci-local.sh --verify <sha>` doit passer aussi), en gardant les commits pour que gitleaks les parcoure tous : `gh pr merge <n> --repo <propriétaire>/<app> --merge --match-head-commit <sha>` ;
   - **vers `main`** (ticket seul ou groupe complet) : toujours avec l'**accord du porteur** (la garde des fusions le demande), et seulement quand **tous les travaux de la CI sont verts** sur le dernier commit (CI locale : `./scripts/ci-local.sh --verify <sha>` passe) et que la branche contient le `main` actuel (`git merge-base --is-ancestor origin/main <sha>` ; sinon `main` y est fusionné, jamais de rebase d'une branche poussée) : `gh pr merge <n> --repo <propriétaire>/<app> --squash --match-head-commit <sha>`. Un échec se corrige sur une branche de ticket ou sur la branche de groupe, puis la CI repart.
6. **Journal** : `ETAT.md` à jour ; entrée dans `PROMPTS.md` si l'étape est importante.

Messages de commit en français, « `Domaine : ce qui change` », 72 caractères au plus en première ligne (vérifié par le hook `commit-msg`). Plus de 500 fichiers dans un commit : refusé par `pre-commit` (fichiers indexés) et `pre-push` (chaque nouveau commit, pour un `--amend`) ; les fusions, qui apportent `main`, ne sont pas comptées : des fichiers ajoutés à une fusion y échappent ; exception rare (import d'assets) posée par le porteur seul, en préfixe : `GROS_COMMIT=1`.

## Écrire le code

- Un mot par notion : le terme du glossaire du cadrage, le même dans le code (en anglais) et les textes.
- Toute règle tirée d'une exigence cite son identifiant dans le code et dans le nom du test (`F-03`).
- Pas de code mort, pas de `TODO` sans numéro de ticket, fichiers de 300 lignes au plus.
- Écrire un code que je peux comprendre et expliquer.
- Ne pas modifier `.github/workflows/`, `.claude/` (profils de permissions compris), `scripts/hooks/`, `.semgrep-baseline`, `.npmrc`, `scripts/scripts-installation-revus.txt`, `LICENSE`, `SECURITY.md` ni ce fichier sans me le demander.
- Les idées hors périmètre vont dans `docs/IDEES.md`, jamais directement dans le code.

## Journal

- `ETAT.md` : l'état courant, **100 lignes au plus** ; on remplace, on n'empile pas. L'historique vit dans les PR.
- `PROMPTS.md` : après chaque étape importante, le prompt clé, ce qui a été fait, ce que j'ai dû corriger.
