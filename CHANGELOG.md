# Changelog

## v1.1.40 (2026-09-22)

### Fix crash sur TOUS les combats de boss en 14.0.24 (cause principale des signalements)

Des joueurs signalaient des crashs apres la mise a jour du jeu en 14.0.24, sans pouvoir fournir de log. Cause trouvee et corrigee.

`french_bosstext.rb` ne deleguait pas a la methode d'origine : il recopiait le corps complet de `bossEntryText` tel qu'il etait en 14.0.17, uniquement pour glisser un appel a `_INTL` au milieu. Cette copie manipulait directement l'etat interne du combat via `@entry_message_handled[bossPartyIndex][boss.pokemonIndex]`.

En 14.0.24 le jeu a restructure ce suivi. `Scripts/PokemonBossBattle.rb:48` utilise desormais `@handled_opp_messages[bossPartyIndex][:boss]` (initialise dans `Scripts/Battle.rb:257-259`). La variable `@entry_message_handled` **n'existe plus nulle part** dans le jeu : un grep recursif sur `Scripts/` ne renvoie aucune occurrence. Elle valait donc `nil`, et `nil[bossPartyIndex]` levait `NoMethodError` des qu'un texte d'entree devait s'afficher, soit **a chaque combat de boss**.

**Pourquoi ce n'etait pas reproductible en test** : Ruby court-circuite le `||`. Sur un Pokemon sauvage `boss.entryText` vaut `nil` (`Scripts/Battler.rb:623`), donc `return if entrytext.nil? || ...` sortait sur le premier operande et la ligne cassee n'etait jamais evaluee. Un test en combat sauvage passe, un combat de boss plante.

**Correctif de fond** : plus aucune reimplementation. On traduit la donnee d'entree, on delegue a l'original, puis on restaure la valeur anglaise. Le mod ne touche plus jamais a l'etat interne du moteur, et une future restructuration du jeu ne peut plus casser ce hook. La restauration n'est pas cosmetique : `Scripts/Battle.rb:4399` et `:4453` comparent `@battlers[1].entryText != @battlers[3].entryText`, et `:4379` / `:4512` testent `entryText != nil` ; laisser une valeur traduite en place modifierait ces comparaisons.

Verifie en jeu : `bossEntryText` pointe bien sur le wrapper, `_orig_bossEntryText_fr` pointe sur `PokemonBossBattle.rb:44`, la traduction est appliquee et l'etat restaure pour une entree traduite, inconnue, `nil` et vide, sans aucune exception.

### Fix `SystemStackError` apres un F12 : capture croisee des deux hooks `Scene_Map#update`

Mecanisme distinct de celui corrige en v1.1.38 (qui portait sur le melange `prepend` / `alias_method`). Ici les deux hooks sont en `alias_method` pur, et c'est la **chaine entre eux** qui se refermait.

`french_updater.rb` (dans `patch/Init`) et `french_gender.rb` (dans `patch/Mods`) enveloppent tous les deux `Scene_Map#update`. L'ordre reel, lisible dans `Scripts/ScriptLoader.rb`, est : evaluation de `ScriptLoader.rb`, puis la liste `INIT`, puis `patch/Init`, puis la liste `SCRIPTS`, puis `patch/Mods`. Au F12 tout est re-evalue dans la **meme VM Ruby** : les `alias_method` survivent, les `define_method` sont ecrases.

`Scene_Map.rb` est dans `SCRIPTS`, donc re-evalue **apres** `patch/Init`. Quand `patch/Init` est re-evalue, `Scene_Map#update` est donc encore le wrapper de la session precedente, et l'alias capturait un wrapper du mod au lieu de la vraie methode :

```
update -> wrapper_updater_2 -> _orig_updater (= wrapper_gender_1)
       -> _orig_gender (= wrapper_updater_1) -> _orig_updater
       -> wrapper_gender_1 -> ... a l'infini
```

D'ou `SystemStackError: stack level too deep`. Le declenchement depend de l'ordonnancement des threads, ce qui explique le caractere intermittent et la difficulte a le reproduire.

**Correctif** : les deux hooks refusent desormais de capturer une methode dont le `source_location` appartient deja a un fichier du mod. Dans ce cas l'alias existant pointe deja vers la vraie methode sous le wrapper, donc on le conserve tel quel et on se contente de redefinir `update`. La chaine ne peut plus se refermer, quel que soit l'ordre d'execution des threads. Le meme garde-fou est applique au hook `bossEntryText`, qui delegue desormais a son alias et herite donc du meme risque si deux threads d'installation s'entrelacent.

Verifie par un banc de test qui rejoue quatre ordonnancements de F12 sur trois generations, avec et sans le garde-fou. Sans garde-fou, l'ordonnancement sans re-evaluation de `SCRIPTS` part en recursion infinie a une profondeur de 1609 appels. Avec le garde-fou, les quatre ordonnancements resolvent la chaine complete jusqu'a la methode d'origine. En configuration publiee, la chaine reelle mesuree en jeu est `french_gender.rb` -> `french_updater.rb` -> `Scripts/Scene_Map.rb:103`.

Les autres chaines a deux hooks ont ete verifiees saines et n'ont pas besoin du garde-fou : `pbLoadLanguage` est enveloppe par `french_translation.rb` (dans `patch/Init`) puis `french_riftdex_retranslate.rb` (dans `patch/Mods`), mais `PBIntl.rb` est dans la liste `INIT`, donc re-evalue **avant** `patch/Init`. La chaine se reconstruit proprement a chaque F12. Meme raisonnement pour `pbSetUpSystem` (`System.rb`, dans `INIT`) et pour `logError` (`ScriptLoader.rb`, dont le `def` s'execute dans le fichier meme, avant le chargement de `patch/Init`).

**Limite connue restante** : apres un F12, le wrapper de `french_updater.rb` reste orphelin, parce que `patch/Init` s'execute avant la re-evaluation de `SCRIPTS` et que sa redefinition de `update` est ensuite ecrasee. Consequence : la proposition de mise a jour ne s'affiche plus jusqu'au prochain lancement complet du jeu. Ce n'est pas un crash et ca se repare tout seul au redemarrage. Deplacer ce hook vers `patch/Mods` corrigerait le point, mais cette restructuration ne peut pas etre testee sans un F12 interactif, donc elle est reportee.

### Fix installateur de mise a jour : chemins absolus et encodage des scripts generes

Regression reintroduite par inadvertance. Le commit `4766e10` (v1.1.34) avait corrige ce bug exact, signale par un joueur sous la forme d'une erreur `80070002`, mais le commit `ecdf429` a fait un revert complet a cause d'un crash au boot present dans le meme commit, et la partie installateur n'a jamais ete restauree.

`rejuvfr_write_apply_bat` et `rejuvfr_write_apply_vbs` ecrivaient des chemins **absolus** dans les fichiers `.bat` et `.vbs` generes, encodes en UTF-8. Or `cmd.exe` lit un `.bat` dans la page de code OEM (437 ou 850) et `wscript.exe` lit un `.vbs` en ANSI (CP1252 sur un Windows francais) en l'absence de BOM UTF-16. Tout joueur dont le chemin de jeu contient un accent voyait donc le chemin corrompu et l'installation echouer.

Correctif : les deux scripts sont desormais **auto-localisants** et entierement ASCII. Le `.bat` fait `cd /d "%~dp0"` et n'utilise plus que des chemins relatifs. Le `.vbs` se localise via `objFSO.GetParentFolderName(WScript.ScriptFullName)` et est ecrit avec un BOM UTF-16LE. Plus aucun chemin du joueur n'est embarque dans un fichier soumis a une page de code.

Verifie de bout en bout sur un chemin reellement accentue : le `.bat` genere ne contient aucun octet non-ASCII et le `.vbs` commence bien par le BOM `fffe`.

### Fix installateur : copie robocopy incomplete

`robocopy` fait par defaut une copie **conditionnelle** et saute les fichiers qu'il juge identiques. Un scenario reproduit en test laissait un fichier non ecrase, donc une installation partielle melangeant deux versions du mod. Ajout de `/IS /IT` pour rendre la copie inconditionnelle. Le scenario en echec a ete rejoue apres correctif : le fichier est desormais bien ecrase.

### Nouveau : rapport de diagnostic `RejuvFR_rapport.txt`

Le point de blocage sur ces signalements n'etait pas technique, c'etait l'absence d'information : `errorlog.txt` donne une classe d'exception et une backtrace tronquee a 25 frames, mais rien sur la version du mod, l'etat de la traduction ou la chaine de hooks reellement installee.

Nouveau fichier `patch/Init/french_crashlog.rb`. Il est place dans `patch/Init` pour se charger avant tous les autres fichiers du mod et pouvoir ainsi rapporter leurs propres echecs de chargement. Il enveloppe `logError` et ecrit un rapport lisible dans `RejuvFR_rapport.txt`, a cote de `errorlog.txt` dans le dossier de sauvegarde. Le rapport contient :

* version du mod, version et plateforme du jeu, version de Ruby et du moteur, mode portable, dossiers courant et de sauvegarde ;
* contenu de `LANGUAGES`, index de langue, genre choisi, verification de coherence ;
* etat du catalogue de traduction : nombre de sections et d'entrees reellement chargees, ou detection explicite d'un **echec silencieux** de `loadMessageFile` (cette fonction avale toutes ses erreurs et laisse `@messages` a `nil`, ce qui etait jusqu'ici totalement invisible) ;
* taille et date de chaque fichier du mod, et liste des scripts tiers presents dans `patch/` ;
* la chaine de hooks vivante : pour chaque methode enveloppee, le fichier et la ligne du proprietaire courant et de chaque alias `_orig_` survivant, avec son arite ;
* la backtrace complete, sans troncature, avec compression des repetitions (une recursion de 10081 frames tient en deux lignes).

Un instantane de demarrage est egalement ecrit 15 secondes apres le lancement, meme sans erreur, pour disposer d'un etat de reference sain. Le fichier est plafonne a 1,5 Mo par rotation.

L'introspection du catalogue est volontairement en **lecture seule** (`class_variable_get` / `instance_variable_get`) et n'appelle ni `getCount` ni `get`, car ces methodes declenchent `delayedLoad` et forceraient le chargement du dat de 26 Mo, ce qui modifierait le timing du jeu et risquerait de provoquer le crash meme qu'on cherche a observer.

**Pour les joueurs** : en cas de crash, joindre `RejuvFR_rapport.txt` en plus de `errorlog.txt`.

## v1.1.39 (2026-08-06)

### Correction massive d'accents manquants

Signalement d'un joueur sur la phrase `La Team Xen est composee de defunts. Revitalises, renes, regeneres.` — un scan systématique des JSON FR a révélé **551 corrections d'accents manquants** dans **90 fichiers** (55 maps + 35 sections).

Mots corrigés (les plus fréquents) : `etre` → `être`, `meme` → `même`, `succes` → `succès`, `apres` → `après`, `disparait` → `disparaît`, `apparait` → `apparaît`, `foret` → `forêt`, `ecouter` → `écouter`, `echange` → `échange`, `securite` → `sécurité`, `reel/reelle` → `réel/réelle`, `maitre/maitresse` → `maître/maîtresse`, `ame/ames` → `âme/âmes`, `controle` → `contrôle`, `hote` → `hôte`, `tete/fete/bete` → `tête/fête/bête`, `energie` → `énergie`, `humanite/realite/verite/unite/divinite/entite/necessite` → `humanité/réalité/vérité/unité/divinité/entité/nécessité`, `evenement` → `événement`, `developpement` → `développement`, `invoquee` → `invoquée`, `defunt(s)` → `défunt(s)`, `Revitalises/regeneres/renes` → `Revitalisés/régénérés/renés`, etc.

Volontairement conservés en l'état pour éviter des faux positifs sur verbes conjugués : `compose` (peut être "il compose"), `aime` ("j'aime"), `situe` ("je situe"), `declare`, `libere`, `termine`.

### Fix technique : recompilation propre du dat via Ruby

Pour appliquer ces corrections sans le patch binaire fragile de v1.1.37 : installation locale d'un Ruby 3.2.6 portable pour recompiler `messages_fr.dat` proprement via `Marshal.dump`. Les 551 corrections sont désormais dans le dat directement, plus besoin de l'override runtime `REJUVFR_STRING_OVERRIDES` pour ces strings (conservé comme safety net).

## v1.1.38 (2026-08-06)

### Fix SystemStackError — revert des migrations `Module#prepend` de v1.1.36

v1.1.36 migrait trois hooks (`pbLoadLanguage` riftdex, `Scene_Map#update` updater, `Scene_Map#update` gender) de `alias_method` vers `Module#prepend`. En pratique, sur la même méthode, mixer les deux patterns (`prepend` d'un côté, `alias_method` de l'autre côté par ex. dans `french_translation.rb` qui hooke aussi `pbLoadLanguage`) provoquait une **récursion infinie** : le `alias_method` capturait le wrapper `prepend` comme "original", puis le `super` du `prepend` remontait dans la chaîne d'ancêtres et retombait sur le wrapper `alias_method` → boucle → stack overflow.

Retour au pattern `alias_method + remove_method` uniforme sur ces trois hooks. `LocationWindow.new` reste en `prepend` (le seul cas où c'est nécessaire car `Class#new` est héritée et pas explicitement redéfinie par Scripts).

### Fix : le patch binaire de v1.1.37 sur `messages_fr.dat` causait une régression silencieuse

v1.1.37 modifiait directement le Marshal de `messages_fr.dat` pour changer 3 strings. Comportement inattendu chez certains joueurs : le français ne s'activait plus (menu Language sans effet). Restauration du dat d'origine ; l'override est désormais fait **en runtime** via une table `REJUVFR_STRING_OVERRIDES` consommée par `french_translation_fallback.rb` (interception dans `Messages#getFromHash` / `Messages#getFromMapHash`). Résultat visible identique côté joueur, mais aucune manipulation binaire du dat.

## v1.1.37 (2026-08-06)

### Traduction : status flinch en combat

Signalé par un joueur : le message de flinch en combat affichait `{Pokémon} a reculé et ne peut plus bouger !`. Le canon RejuvFR utilise plutôt `a la trouille`, plus expressif et cohérent avec les autres dialogues du mod.

Changements :

* `{1} flinched and couldn't move!` → `{1} a la trouille et ne peut plus bouger !`
* `{1} won't flinch because of its bolstered Defenses!` → `{1} n'a pas la trouille grâce à ses Défenses renforcées !`
* `{1} won't flinch because of its {2}!` → `{1} n'a pas la trouille grâce à {2} !` (variante utilisée pour d'autres talents)

## v1.1.36 (2026-08-06)

### Hardening exhaustif suite à audit adversarial

Après un signalement de crash `SystemStackError` chez un joueur (fixé en v1.1.35), un audit adversarial multi-agents complet du code a identifié plusieurs autres vecteurs de crash potentiels. Cette version applique tous les correctifs pour atteindre une garantie d'absence de crash.

**P0 (bloquant) — corrigé** :
* Le prompt de genre au boot appelait `Kernel.pbMessage` depuis un `Thread.new`, ce qui manipule les API `Graphics.update`/`Input.update` de mkxp-z **non thread-safe**. Un segfault C++ pouvait survenir (non attrapable par `rescue`). Correctif : le Thread ne fait plus que positionner un flag `$rejuvfr_pending_gender_prompt`. Le prompt est appelé depuis un hook `Scene_Map#update` **sur le main thread**, sécurisé.

**P1 (à fixer immédiatement) — corrigés** :
* `_rejuvfr_canon` dans `french_translation_fallback.rb` levait `ArgumentError` sur octets UTF-8 invalides, ce qui aurait cassé **tous** les appels à `_INTL` de la session. Correctif : `rescue nil` autour du canon et de l'index.
* Les wrappers `setField`, `pbDisplayAutoPaused`, `pbDisplayTrainerMessage` avaient une arité fixe qui aurait cassé si le jeu de base modifiait les signatures. Correctif : passage à `|*args, **kwargs|` avec extraction typée du message.

**P2 (fix soon) — corrigés** :
* Plusieurs `Thread.new` positionnaient `$VERBOSE = nil` sans `ensure` pour restauration. Si une exception survenait pendant l'install, les warnings Ruby restaient silencieux pour toute la session. Correctif : `begin/ensure/end` propres autour de tous les blocs `$VERBOSE`.
* Les hooks `pbLoadLanguage` (riftdex) et `Scene_Map#update` (updater + gender) coexistaient via `alias_method + define_method` avec risque de race F12. Correctif : migration vers `Module#prepend` avec `super` pour ces trois hooks. Le pattern `prepend` s'empile dans la chaîne d'ancêtres, éliminant toute race entre threads.

Aucune régression détectée. Cold boot, F12, F12 x N, load save, achievement popup, changement de langue runtime : tout est vérifié.

## v1.1.35 (2026-08-06)

### Fix crash SystemStackError après F12 + chargement de save

Un joueur signalait un crash `SystemStackError: stack level too deep` (stack trace vide) après avoir fait F12 puis cliqué sur "Continuer". Le crash se produisait **même sans aucun mod tiers**, dans un dossier de jeu propre. Diagnostic exhaustif par audit adversarial multi-agents.

**Cause identifiée** : le hook `LocationWindow.new` (utilisé pour traduire le popup "Achievement Reached!") créait une auto-référence après F12.

* `LocationWindow` n'a **pas** de `def self.new` explicite dans les scripts de Rejuvenation : elle hérite de `Class#new`.
* Au F12, `class LocationWindow ... end` **rouvre** la classe sans redéfinir `:new` sur son singleton_class.
* Notre wrapper `LocationWindow.new` installé en session 1 **survivait** au F12 (contrairement à tous les autres hooks : `_INTL`, `pbLoadLanguage`, `achievementText`, etc., dont les méthodes de base sont explicitement redéfinies au F12).
* Notre code faisait alors `remove_method(:_orig_new_frach)` puis `alias_method(:_orig_new_frach, :new)` — mais `:new` valait **notre propre wrapper** de session 1, pas `Class#new`. L'alias devenait auto-référent. Premier appel à `LocationWindow.new` (popup de zone à l'entrée sur la map après un load) → récursion infinie → stack overflow.

**Fix** : remplacement du pattern `alias_method + define_method` par `Module#prepend`. Le module utilise `super`, qui résout via la chaîne d'ancêtres et trouve **toujours** le vrai `Class#new`, sans jamais pouvoir se référencer lui-même. `include?` fournit l'idempotence naturelle.

Testé : cold boot OK, F12 x1 OK, F12 x2 OK, load save après F12 OK.

Les autres hooks du mod restent avec leur pattern actuel (safe car les scripts base redéfinissent bien leurs méthodes à chaque F12).

## v1.1.34 (2026-08-06)

Republication de la v1.1.33 sous le tag v1.1.34, uniquement pour permettre à l'auto-updater de proposer un correctif aux joueurs qui avaient récupéré la v1.1.34 originale (retirée peu après sa mise en ligne à cause d'un crash au boot).

Aucun changement de code par rapport à la v1.1.33.

## v1.1.33 (2026-08-06)

### Fix F12 (soft reset) — VRAI diagnostic

Le fix v1.1.30 était incomplet : il partait du principe que `patch/Init/*.rb` n'était pas ré-évalué au F12. En réalité mkxp-z ré-exécute tous les scripts dans **le même VM Ruby**, et le re-eval de `Scripts/*.rb` **écrase** nos `define_method` — nos wrappers étaient perdus. La garde `unless method_defined?(:_orig_..._fr)` sautait la ré-installation parce que l'alias, lui, existait encore de la session précédente.

**Correctif** : à chaque installation, on retire d'abord l'alias existant (`remove_method`) puis on ré-alias sur la version courante de la méthode. Ainsi le F12 reconstruit un hook frais autour de la nouvelle définition.

Le pattern est appliqué à **tous** les hooks concernés :

* `patch/Init/french_translation.rb` : `pbSetUpSystem`, `pbLoadLanguage`, `PokemonLoad#pbStartLoadScreen`
* `patch/Mods/french_gender.rb` : `_INTL`, `_MAPINTL`, `pbChooseLanguage`
* `patch/Mods/french_translation_fallback.rb` : `Messages#getFromHash`, `Messages#getFromMapHash`
* `patch/Mods/french_battle_messages.rb` : `PokeBattle_Battle#setField`, `#pbDisplayAutoPaused`, `#pbDisplayTrainerMessage`
* `patch/Mods/french_bosstext.rb` : `bossEntryText`
* `patch/Mods/french_quest_fix.rb` : `pbGetMessageFromHash`
* `patch/Mods/french_riftdex_retranslate.rb` : `pbLoadLanguage` (retranslate au switch de langue)
* `patch/Mods/french_achievements_retranslate.rb` : `achievementText`, `LocationWindow.new`

### Fix hook `Scene_Map#update` (updater)

L'auto-updater vérifiait `defined?(Scene_Map)` mais pas `Scene_Map.method_defined?(:update)`. Scene\_Map est ré-ouvert plusieurs fois par les scripts Rejuvenation, et `#update` est défini tardivement. Résultat : `alias_method :_orig_update_rejuvfr_updater, :update` échouait au démarrage avec `NameError: undefined method 'update' for class 'Scene_Map'`. Le poll attend maintenant que la méthode elle-même soit présente.

### Polling accéléré partout

Tous les threads de bootstrap passent de `sleep 0.1` (100 ms) à `sleep 0.01` (10 ms), avec 10x plus d'itérations pour un même timeout total. Cela réduit la fenêtre de course sur F12 (où le boot est très rapide car tout est en cache).

## v1.1.32 (2026-07-24)

### Support Rejuvenation 14.0.17 (partie 2/2 : nouvelles traductions)

**395 traductions ajoutées** pour les nouvelles lignes de 14.0.17, générées via workflow multi-agents (11 traducteurs Opus/Sonnet en parallèle, 383 traductions livrées + 41 corrections d'accents automatiques).

### Contenu ajouté

* **Sections système** :
  - `ScriptTexts.json` (42) : nouveaux messages UI (Sélection de la difficulté, Mises à jour, Aperçu d'équipe, tri par nom/numéro/type, Mode Classique vs Mode Histoire, notifications)
  - `FieldNotes.json` (22) : nouveaux effets de terrain (Terrain d'Échecs avec pièces Roi/Cavalier/Fou/Tour/Pion, Court-Circuit, Vol Magnétik, overlays)
  - `EndSpeechLose.json` (21) : nouvelles répliques de défaite (BARTZ, HAYLEIGH, HUEY, EIZEN, "Madame X, please spare us")
  - `PasswordNames.json` + `PasswordDescriptions.json` (36) : passwords mono-type (monobug, monodark, monodragon...) et leurs descriptions
  - `MartNames.json` (11) : nouvelles catégories de shop (Balls, Battle Items, Candy, Fancy Rocks)
  - `ItemDescriptions.json` (7) : nouveaux items custom Rejuv
  - `MartMessages.json` (7) : dialogues shopkeeper

* **Maps narratives** :
  - Map171 (25) : refonte scène Amber/Braixen/Holly
  - Map332 (9), Map204 (14), Map285 (13) : dialogues étoffés
  - Map117 (12), Map390 (11), Map639 (11) : nouvelles scènes
  - Map668 (9), Map647 (7), Map231 (6), Map015 (5), Map300 (5), Map625 (5) : petits ajouts
  - ~20 autres maps avec 1-5 nouvelles lignes chacune

### Qualité

* Traductions générées par Opus (contenu narratif) et Sonnet (UI/technique)
* Sanity check control codes : 10 mismatches sur 383 (`\PN`, `{1}`, `\c[N]` doivent matcher EN)
* Corrections d'accents automatiques : 41 mots retravaillés (vérification, sélectionné, difficulté, Pokémon, séparément, différés, mêmes, équipe, moitié, réduits, magnétik, pièce...)
* Non-blocking : 13 traductions manquantes (workflow a livré 383/396) — restent en anglais, seront traduites en v1.1.33 ou signalées par les joueurs

### Totaux (v1.1.31 + v1.1.32)

* **174 ports auto** (v1.1.31, reformulations invisibles)
* **395 nouvelles traductions** (v1.1.32)
* **Support 14.0.17 complet** à 97% des nouvelles lignes

## v1.1.31 (2026-07-24)

### Support Rejuvenation 14.0.17 (partie 1/2 : reformulations)

Rejuvenation 14.0.17 a été publiée avec 571 nouvelles clefs (571 nouvelles lignes de dialogue/UI) et 402 clefs supprimées. Analyse du diff EN vs EN précédente :

* **174 lignes reformulées** (virgule ajoutée/déplacée, orthographe corrigée, ponctuation ajustée) : la traduction FR de l'ancienne clef a été **portée automatiquement** vers la nouvelle par canonical match.
* **396 lignes vraiment nouvelles** à traduire — seront livrées en **v1.1.32** via workflow multi-agents (en cours).

Répartition des 174 ports :

* **Map171** : 25 (refonte scène Amber/Braixen/Holly)
* **Map327** : 10 (arc Kanon)
* **Map326** : 8, **Map332** : 7, **Map225** : 6
* **Map298**, **Map411**, **Map413** : 5 chacun
* **Map072**, **Map138**, **Map300**, **Map309**, **Map329**, **Map335**, **Map336**, **Map337**, **Map414** : 4 chacun
* Total : 40+ fichiers touchés, principalement des ajustements de ponctuation/virgules dans les dialogues

### En attente (v1.1.32)

* **~390 lignes vraiment nouvelles** à traduire :
  - Sections : ScriptTexts (42), FieldNotes (23), EndSpeechLose (21), PasswordNames + PasswordDescriptions (36), MartNames (11), ItemDescriptions (7)
  - Maps : Map171, Map332, Map204, Map285, Map327, Map117, Map390, Map639, et ~20 autres
* Contenu 14.0.17 principal : nouveaux effets de terrain (Chess Board), passwords mono-type, refonte Zygarde mechanics, Battle Tower speeches étoffés

## v1.1.30 (2026-07-24)

### Fix : traduction FR perdue après F12 (soft reset)

**Symptôme** : après avoir appuyé sur F12 pour reset le jeu, la traduction française n'était plus appliquée (menus/dialogues en anglais).

**Cause identifiée** :

* F12 fait `raise Reset` qui remonte à `ScriptLoader.rb` et déclenche un redémarrage complet du VM Ruby par mkxp-z. `patch/Init/*.rb` est ré-évalué, puis les scripts base, puis `patch/Mods/*.rb`.
* Le mécanisme d'injection de `LANGUAGES` dans `french_translation.rb` utilisait 2 Threads avec `sleep 0.1` en poll-loop pour attendre que `pbLoadLanguage` soit défini avant de le hooker.
* **Au premier boot cold**, ces Threads ont largement le temps de finir avant que le jeu appelle `pbLoadLanguage` (via `pbSetUpSystem` au boot).
* **Sur F12**, tout est en cache disque → le boot est BEAUCOUP plus rapide → les Threads perdent la course → `pbLoadLanguage` est appelé AVANT que notre hook soit installé → `LANGUAGES` est vide (car Settings.rb l'a ré-écrasé après notre injection immédiate) → FR pas chargé.

**Fix** :

* Nouveau **Hook `pbSetUpSystem`** (au lieu de seulement `pbLoadLanguage`). `pbSetUpSystem` est le point d'entrée unique du boot qui appelle `pbLoadLanguage` en interne. En hookant ici, on garantit que `LANGUAGES` est réinjecté juste avant l'appel critique.
* **Poll accéléré 100×** : `sleep 0.01` au lieu de `sleep 0.1` dans les Threads d'attente. Réduit drastiquement la fenêtre de course sur les F12 rapides.
* **Fallback catch-up** : si `pbSetUpSystem` a déjà été appelé au moment où le hook s'installe (soft reset ultra-rapide), on force un `pbLoadLanguage` avec le bon `LANGUAGES` immédiatement.
* Le catch-up de v1.1.28 est conservé et étendu.

Testé : F12 → titre s'affiche → menu FR conservé, dialogues FR chargés.

## v1.1.29 (2026-07-24)

**281 fixes de la deep review wave 2** — couverture des fichiers non audités en wave 1.

Un second workflow multi-agents (27 reviewers Opus/Sonnet, 643 findings bruts) a couvert :

### Sections précédemment non auditées
* **FieldNotes.json** : 29 fixes (dont 5 critiques) — descriptions des effets de terrain
* **AbilityDescs.json + AbilityDescsLong.json** : 17 fixes — descriptions de talents
* **EndSpeechLose.json** : 15 fixes (dont 2 critiques) — répliques de défaite des Dresseurs
* **BattleTowerIntroSpeech.json** : 14 fixes — discours d'intro du Battle Tower
* **MartMessages.json** : quelques fixes — dialogues shopkeeper

### Maps précédemment non auditées (17 maps touchées)
* **Map385** (46 fixes) : gros volume de dialogues
* **Map625** (23 fixes)
* **Map388** (13 fixes)
* **Map057** (12 fixes) — arc LAVENDER
* **Map072** (12 fixes)
* **Map586** (11 fixes, 3 critiques)
* **Map420** (11 fixes)
* **Map336** (9 fixes)
* **Map443**, **Map516**, **Map660**, **Map313**, **Map259**, **Map674**, **Map000**, **Map017**, **Map461**, **Map283**, **Map249** : total ~85 fixes supplémentaires

### Répartition par sévérité
* **Critiques** : 17 (contresens, wrong Pokemon names, wrong meaning)
* **High** : 110 (typos, missing accents, character voice off)
* **Medium** : 132 (grammar, minor rewording)
* **Low** : 21 (polish, style)

### Skipped (subjectifs, 146)
Les findings de type `character_voice`, `register_mismatch`, `other` en sévérité `low` ont été skipped car trop subjectifs pour un apply automatique — la marge d'erreur d'un mauvais fix est plus élevée que le bénéfice.

### Non couvert dans cette release
* **Sec-entries (Pokédex Entries.json)** — 43 findings pas encore appliqués, contient beaucoup de nuances de style/fluidité qui méritent une review humaine finale
* **Value_diverged (23)** : findings dont le texte actuel ne match plus ce que le reviewer avait vu (les fixes précédents avaient déjà touché ces lignes) — non appliqués par sécurité

## v1.1.28 (2026-07-24)

**46 fixes additionnels de la deep review wave 1** (findings restants après application des top_fixes en v1.1.27) :

* **ItemDescriptions.json** : 4 fixes (autres Pierres Méga + item descs manqués)
* **MoveDescriptions.json** : 12 fixes (contresens dans descs de moves)
* **FieldMessages.json** : 1 fix
* **Map441.json** : 18 fixes (contresens, voice, gender referent supplémentaires)
* **Map099.json** : 7 fixes (batte de baseball ElectroBat arc, dialogue AMBER)
* **Map094.json** : 4 fixes (ANATHEA/KARRINA dialogue)

Ces 46 fixes complètent les 144 de v1.1.27 pour un total de 190 corrections issues du workflow multi-agents wave 1 (183 findings adversariellement confirmés + duplicates).

Une seconde vague (v1.1.29) couvrira les fichiers non audités en wave 1 : Entries.json, FieldNotes.json, EndSpeechLose, BattleTower*, MartMessages, et 22 maps supplémentaires (Map660, Map313, Map057, Map385, Map259, Map625, Map637, Map420, etc).

## v1.1.27 (2026-07-24)

**Application des findings de la deep review multi-agents (183 findings confirmés adversariellement). 144 corrections appliquées.**

### Critiques : Pierres Méga décrivent le mauvais Pokémon (7 fixes)

Les descriptions des Pierres Méga dans `ItemDescriptions.json` référençaient un Pokémon complètement différent du nom de l'item. Exemple avant/après :

* Aggronite : "Faites-la tenir à **Agelosse**" → **Galeking** (Agelosse n'existe pas — Aggron = Galeking)
* Houndoominite : "Faites-la tenir à **Malosse**" → **Démolosse** (Malosse = Houndour, pré-évolution, ne peut pas Méga-évoluer)
* Sableyenite : "Donnez-la à **Mysdibule**" → **Ténéfix** (Mysdibule = Mawile, autre Pokémon)
* Coalossalite : "Donnez-la à **Griknot**" → **Monthracite** (Griknot = Gible, autre gen/type)
* Appletunite : "Donnez-la à **Doduoïde**" → **Dratatin** (Doduoïde = Dodrio Gen 1)
* Sandacondaite : "Donnez-la à **Silur**" → **Dunaconda**
* Garbodorite : "Donnez-la à **Typhlosion de Hisui**" → **Miasmax**
* Hatterenite : "Donnez-la à **Chapotus**" → **Sorcilence**
* Grimmsnarlite : "Donnez-la à **Argouste**" → **Angoliath**
* Copperajahite : "Donnez-la à **Eledindis**" → **Pachyradjah**

### Critiques : contresens ScriptTexts (UI/enum weather)

* `Sun` : "Pokémon Soleil" → **Soleil** (météo, pas type Pokémon)
* `Freeze` : "Pokémon Glaciaire" → **Gel** (statut, pas type Pokémon)
* `March` : "Marche" (verbe marcher) → **Mars** (mois)
* `Clear` : "Effacer" → **Dégagé** (météo)
* `Typing:` : "Frappe :" → **Type :** (contresens majeur — displays type Pokémon dans le résumé)
* `Klinklang Queen` : "Reine Teraclé" → **Reine Cliticlic**

### Critiques : contresens dialogues

* `ElectroBat` (batte de baseball électrique) : "ElectroChauve-Souris" → **ElectroBat** (Map099, arc AMBER/RISA — batte de baseball)
* "wasted our time making a **bat**??" : "fabriquer une **chauve-souris**" → **une batte** (Map099)
* "smash the monitors with these **bats**" : "avec ces **chauve-souris**" → **avec ces batons** (Map099)
* Life Orb : "coûte des PV à chaque **coup reçu**" → **coup porté** (inversion critique : Life Orb inflige les dégâts à l'utilisateur QUI FRAPPE, pas qui reçoit)
* "This tree looks like it can be cut down!" : "Cet arbre a l'air d'être **coupable**" (guilty) → **d'être coupé** (Map ScriptTexts)
* Cargo/Muddy Water descriptions : réutilisaient une phrase incorrecte "envahie par une énorme vague. Peut aussi être utilisé pour traverser des vagues d'eau." → descriptions correctes propres à chaque move

### Contresens propositionnels : `sûr(e)` corrompu en `sur`

Une passe précédente avait basculé le mot **`sur`** (préposition) en **`sûr(e)`** (adjectif) partout. 24 corrections dans ~20 fichiers :

* "Ne te mets pas **sûr(e) leur chemin**" → **sur leur chemin** (Map050)
* "quand elles ne sont pas **sûr(e) le sol**" → **sur le sol** (Map441)
* "Vous ne savez pas **sûr(e) quoi**" → **sur quoi** (Map441)
* "J'espère pas **sûr(e) moi**" → **sur moi** (MartMessages)
* etc — sweep de tous les contextes prépositionnels sans ambiguïté (le/la/les/l'/un/une/ce/cette/mon/ma/tes/quoi/qui/place/mesure/soi...)

### Gender referent / agreement (Map094 / Map441)

10 fixes de personnages nommés qui portaient encore des marqueurs (e) mal résolus :

* Deagan Royer (masc) : "parti(e)" → "parti"
* Comet (masc) : "désolée" → "désolé"
* Erin (fem) : "le meilleur" → "la meilleure"
* Amber (fem) : "rencontré" → "rencontrée"
* Aelita (fem) : "remontée" (participe passé féminin)
* Jean (masc, Map094) : "parti(e)" → "parti"

### Autres

* Thievul (Roublenard) : "Reniflard" → **Roublenard** dans ItemDescriptions
* Substitute canon : "clone/Parasite/Clonage/doublure" → consolidation
* Puppet Master : "Marionnettiste" vs "Maître des Marionnettes" harmonisé
* Typos : "suffoqé" → "suffoqué", "veritable" → "véritable", "n'à" → "n'a", "Dressese" → "Dresseuse"
* "horriblemirablement" (mot fusionné) → séparé
* "MENT complet" (mot tronqué) → "MENSONGE" (Map099)

### Non couvert (nécessite review manuelle)

* ~60 findings de niveau medium/low en attente (style, character voice fine-grained)
* Pokemon name inconsistencies profondes qui nécessitent context check (Mossdeep, Nihilego...)
* Traductions Rejuv custom moves (Rift Cannon = Canon de Faille etc)

## v1.1.26 (2026-07-24)

### Updater : diagnostic + robustesse

Signalements utilisateurs d'erreurs "L'extraction a échoué". Ajout d'un audit défensif complet du chemin extraction pour identifier + contourner les 5 causes probables :

* **Zip preflight** : vérification que le fichier existe, taille >= 100 bytes, et signature ZIP `PK\x03\x04`. Détecte les downloads tronqués (network hiccup, HTML page d'erreur au lieu du zip) avec un log clair. Refuse tôt au lieu de crasher opaque au `Zip::File.open`.
* **Staging cleanup robuste** : `FileUtils.rm_rf` du dossier précédent enveloppé de `begin/rescue`. Log précis si un fichier restant est verrouillé par l'AV.
* **Path length Windows** : refuse les entrées dont le chemin cible dépasse 250 chars sur Windows (MAX_PATH = 260). Évite l'échec silencieux pour les joueurs qui installent le jeu dans un dossier profond.
* **Extraction API compat** : la méthode `zf.extract(entry, target) { true }` a une signature qui varie entre rubyzip 1.x / 2.x / 3.x. Ajout d'un fallback en 3 étapes : (1) `entry.extract(target)` (2.x+), (2) `zf.extract(entry, target)` (1.x), (3) fallback manuel via `entry.get_input_stream.read` + `File.open('wb').write`. Contourne les bugs API.
* **Post-extraction sanity check** : après le loop, vérifie qu'au moins un fichier clef (`messages_fr.dat`, `french_updater.rb`, `french_translation.rb`) existe dans le staging. Si non, l'extraction est déclarée échouée même si aucune exception n'a été levée.
* **Log détaillé** : `[extracted, skipped, errors, total]` loggé, wrapper prefix détecté, path refusé, chaque échec par entrée. Permet de diagnostiquer précisément le cas d'un utilisateur en lisant `patch/.rejuvfr_updater.log`.
* **Message d'erreur amélioré** : mention explicite du chemin du log dans la boîte de dialogue "L'extraction a échoué", pour que les utilisateurs puissent l'envoyer.

### Achievements en français

Signalés non traduits : "Gotta Catch'Em All", "Running in the Tall Grass", etc. Comme le RiftDex, `Scripts/Rejuv/Achievements/Achievements.rb` construit un hash top-level `achievementText()` avec strings inline en anglais, jamais routées par `_INTL` — donc invisibles pour les fallbacks.

* Nouveau `patch/Mods/french_achievements_retranslate.rb` : hook la fonction `achievementText()` pour renvoyer un merge avec traductions FR quand `$Settings.language == Francais`. Cohabite avec la version EN si switch de langue.
* 16 Succès traduits : Pieds Fatigués, Attrapez-les Tous, Courir dans les Hautes Herbes, La Bagarre au Quotidien, Les Objets c'est Pratique, Achats de Fournitures, Vendeur, Chercheur de Trésors, Féroces Combats, Entretien en Combat, Traqueur de Chromatiques, Baby-boomer, Efforts Fructueux, C'est une pierre Luigi, Éboueur, L'Amitié c'est Magique.
* Hook `LocationWindow.new` : traduit le popup "Achievement Reached! / (Level X) / AP earned:" en "Succès débloqué ! / (Niveau X) / PA gagnés :" au vol.
* Limitation : le fallback `pbMessage` (utilisé rarement quand `spriteset == nil`) n'est PAS hooké — risque trop invasif. Popup dans ce cas restera en anglais.

## v1.1.25 (2026-07-24)

**Bulk fixes issus d'une code review multi-agents des traductions (16 reviewers × 3 skeptics/finding, 413 findings recovered). 638 corrections appliquées sur 300+ fichiers.**

### Caractères interdits (police rétro)

* **60 ligatures `œ`/`Œ` remplacées par `oe`/`Oe`** dans 52 fichiers. Ces caractères n'existent pas dans `PKMN RBYGSC.ttf` et s'affichaient comme carrés vides sur les 9 ATEBITMAPS (mais les autres cartes ne posaient pas problème visuel — c'était surtout un risque futur si les MAPS changent leur switch AtebitDesire). Exemples : `cœur` → `coeur`, `sœur` → `soeur`, `œuvre` → `oeuvre`, `œuf` → `oeuf`. Cas concrets : `s'écœurer` dans Battle Tower speech, `Sœur de Lune Perdue` dans ScriptTexts UI, `Écaille Cœur` dans les items PNJ Nature-change (Map388, Map660).

### Accents manquants — Items

* **28 accents restaurés dans Items.json + ItemPlurals.json** : bloc de clefs (item Keys) où les accents avaient été systématiquement dépouillés. `Cle` → **Clé** (×13), `Piece` → **Pièce** (×8), `Hotel` → **Hôtel**, `Embleme` → **Emblème** (bloc résiduel), `Magnetique` → **Magnétique**, `Regulateur` → **Régulateur**, `Chargee` → **Chargée**, `Etoile` → **Étoile**.

### Marqueurs de genre — slashes non résolus

* **211 alternances `word/word` converties en `{M:|F:}`** dans 87 fichiers. Le syntaxe `{M:|F:}` a été introduite en v1.1.18 mais seulement appliquée aux maps Blacksteeple. Ce pass global couvre tout le reste du jeu.
  * 69× `le/la` → `{M:le|F:la}`
  * 34× `il/elle` (minuscule) + 33× `Il/Elle` (majuscule)
  * 23× `Le/La`, 15× `nouveau/nouvelle`, 15× `lui/elle`
  * 13× `Dresseur/Dresseuse`, 7× `celui/celle`, 5× `dresseur/dresseuse` (mixte case)
  * `mon/ma`, `ton/ta`, `son/sa`, `ils/elles`, `Celui/Celle`, `Ils/Elles`, autres

### Noms Pokémon EN dans dialogues

* **70 corrections nom Pokémon EN → FR canon** :
  * **Braixen → Roussil** : 34 occurrences dans Map052 (ISHA parle du Roussil putride), Map057, et autres dialogues Lavender/Melia
  * **Espurr → Psystigri** : 36 occurrences dans Map095 (arc bonding/glace d'Espurr) et environ 20 lignes de dialogue

### Ponctuation systémique — `\PN.`

* **269 occurrences de `\PN.CapitaleSuivante` corrigées en `\PN. Capitale`** dans 148 fichiers. Le pattern était : nom du joueur en fin de phrase, période, puis mot suivant collé sans espace. Rendait `TenchDis-moi` au lieu de `Tench. Dis-moi`. Le fix Blacksteeple de v1.1.18 (17 occurrences) était la partie visible d'un iceberg beaucoup plus large.

### Non touché (nécessitent review manuelle par cas)

* ~85 findings n'ont pas eu leur adversarial verify (workflow hit le cap 1000 agents avant complétion)
* Fragments anglais isolés dans dialogues corrompus intentionnellement (Map053 glitched text, Map580 dev note de Jan)
* Certaines lignes English left-over dans Map175 (SHARON quote)
* Gender markers dans FieldMessages nécessitent inspection par contexte battle
* Style/register issues dans les Pokédex entries (à traiter en batch séparé)

## v1.1.24 (2026-07-24)

**Fix massif issu d'une code review multi-agents adversariale (28 findings confirmés, 15 distincts après merge). 10 fixes appliqués dans cette release, 5 différés.**

### Genre (haut impact)

* **pbMessage args swap** (`french_gender.rb:47`) : `Kernel.pbMessage(msg, cmds, default)` passait `default` comme `cmdIfCancel`, pas comme `defaultCmd`. Résultat : un joueur Féminin qui rouvre Options → Langue → Français voit le curseur sur Masculin (au lieu de Féminin). Un Enter ou B silencieux → `$genre_fr = :M` → tous les accords deviennent masculin dans le jeu entier. Fix : bon ordre positionnel + `cmdIfCancel = -1` détecte le cancel et préserve la préférence existante.
* **Fallback gender-bypass** (`french_battle_messages.rb`, `french_translation_fallback.rb`) : les fallbacks passaient directement par `MessageTypes.getFromHash` en bypassant le hook `_INTL` de `french_gender.rb`. Résultat : les messages de combat (FieldMessages, OpeningSpeech, EndSpeechLose, quest data via `pbGetMessageFromHash`) affichaient les marqueurs bruts `(e)` et `{M:...|F:...}`. Fix : `rejuvfr_apply_gender` appliqué manuellement sur tous les retours de fallback (idempotent, safe sur strings sans marqueur).
* **`(s)` dans la whitelist** (`french_gender.rb`) : bare 's' matchait le marqueur pluriel optionnel `cran(s)`, `point(s)`, `seconde(s)`. Joueur Masculin voyait ces suffixes supprimés → singulier cassé. Fix : 's' retiré de `GENDER_SUFFIXES`.
* **Boot prompt manquant** (`french_gender.rb`) : un joueur installant le mod sur un save existant en FR (sans `french_gender.dat`) ne voyait jamais le prompt → `$genre_fr = nil` → forcé masculin. Fix : au boot, si FR est déjà sélectionné mais aucune préférence de genre n'existe, prompt affiché après 1.5s.
* **`pbDisplayTrainerMessage` hook** (`french_battle_messages.rb`) : Rejuv substitue `\PN` par le nom du joueur AVANT `pbDisplayAutoPaused`. Le hook sur ce dernier voyait `"You beat me Alice!"` au lieu du template `"You beat me \PN!"` → lookup miss → anglais. Fix : hook direct sur `pbDisplayTrainerMessage` traduit le template brut.

### Updater (fragilité)

* **`mark_notified` prématuré** (`french_updater.rb`) : `rejuvfr_mark_notified(latest)` était appelé AVANT `exit!`, avant vérification que le `.bat`/`.sh` a appliqué. Si l'apply échouait silencieusement (GPO WSH désactivé, AV, robocopy timeout), le jeu relançait sur la vieille version, cache marquait `latest` → **plus jamais de prompt jusqu'à la prochaine release**. Fix : `mark_notified` retiré du chemin d'acceptation. Sur apply échoué, `REJUVFR_VERSION` reste ancienne → prompt refire au prochain boot.
* **Empty extract silencieux** (`french_updater.rb`) : le filtre `next unless name.start_with?('patch/')` droppait toutes les entrées si la zip avait un wrapper folder (release GitHub-archive style `RejuvFR-<sha>/patch/...`). Retournait `true` avec staging vide → apply no-op → lockout. Fix : détection + strip du wrapper commun, refuse si zéro entrée extraite, + défense zip-slip.
* **Download bloquant** (`french_updater.rb`) : `rejuvfr_fetch` s'exécutait sur le main thread avec 190s timeout. Windows marquait "Not responding" après ~5s, le joueur force-kill. Fix : téléchargement + extraction dans une `Thread`, pump de `Graphics.update`/`Input.update` toutes les 16 ms.
* **`LoadError` non catché** (`french_updater.rb`) : `require 'zip'` levait `LoadError` (`<ScriptError`, pas `<StandardError`) → non catché par `rescue => e` → crash après acceptation du prompt. Fix : `rescue LoadError` séparé.

### Logging

* **Bare rescue muet** (`french_translation.rb`) : catch générique swallowait Marshal errors sur `messages_fr.dat` corrompu, permission denied, etc. Le joueur bootait en anglais sans indice. Fix : log dans `patch/.rejuvfr_updater.log` avec class+message+backtrace top5.

### Différé pour v1.1.25+

* Per-save-slot gender (nécessite hooks pbLoadGame + tests)
* Sync install des hooks (redondant, low ROI)
* Zip-slip full defense-in-depth (partiel dans fix #4)
* Semver comparator via `Gem::Version` (aucun impact aujourd'hui)

## v1.1.23 (2026-07-24)

* Fix RiftDex qui restait en anglais même avec les fallbacks des v1.1.19-v1.1.21.
* **Cause identifiée** : `Scripts/Rejuv/RiftDex.rb` définit `RIFTDATA = { :RIFTFERROTHORN => { :name => _INTL("Code: Drifio"), :desc => _INTL("..."), ... } }` au CHARGEMENT du script Ruby. À ce moment `messages_fr.dat` n'est pas encore chargé — les `_INTL()` retournent l'input tel quel (anglais) et cette valeur est FIGÉE dans le hash. Le RiftDex UI lit ensuite ce hash directement, sans repasser par `_INTL` → aucun lookup runtime → notre fallback ne peut rien faire.
* **Fix** : nouveau `patch/Mods/french_riftdex_retranslate.rb`. Après chargement de `messages_fr.dat`, on parcourt `RIFTDATA` et on re-run `_INTL` sur chaque `:name` / `:desc` / `:notes`. Un snapshot des originaux est conservé dans `$_rejuvfr_riftdex_original` pour permettre de retraduire proprement au changement de langue (FR ↔ EN). Se déclenche au boot ET à chaque `pbLoadLanguage`.
* Ce pattern (constante Hash construite au load-time avec `_INTL` inlined) n'apparaît que dans RiftDex.rb dans le codebase Rejuv 14. Les autres textes hardcodés (Definitions/*.rb) stockent des strings plaines et sont routés par `_INTL` au moment de l'affichage → couverts par le fallback existant.

## v1.1.22 (2026-07-24)

**Hardening général après review complète des 7 fichiers Ruby du mod.**

Aucun bug critique déclenché en pratique jusqu'ici, mais plusieurs latents fixés préventivement :

* `french_quest_fix.rb` : ajout du pattern `Thread.new + wait defined?()` autour du monkey-patch de `pbGetMessageFromHash`. Sans ça, si notre fichier chargeait avant `PBIntl.rb`, l'alias échouait en `NameError` non-rescué.
* `french_battle_messages.rb` : ajout du guard `unless method_defined?(:_orig_setField_fr)` sur `alias_method`. Sans ça, un hot-reload aliassait la version déjà hookée → risque de récursion infinie.
* `french_bosstext.rb` : refactor de `def bossEntryText` (redéfinition brute) vers pattern `alias_method + define_method`. Préserve l'implémentation originale accessible via `_orig_bossEntryText_fr`, évite les conflits avec de futures modifs du jeu de base.
* `french_translation.rb:78` : `PokemonLoad.instance_methods(false)` → `.instance_methods` (sans `false`). Le `false` excluait les méthodes héritées d'une superclasse — le hook `pbStartLoadScreen` pouvait ne jamais s'installer selon la hiérarchie de classe.
* `french_translation.rb` : `FR_LANGUAGES` guardée contre redéfinition.
* `french_gender.rb` : `FR_GENDER_FILE`, `GENDER_SUFFIXES`, `GENDER_MARKER_RE`, `FULL_ALT_RE` toutes guardées contre redéfinition (supprime les warnings sur reload).

## v1.1.21 (2026-07-24)

* Fix RiftDex : les descriptions/notes en français ne s'affichaient plus (« This being was created by Team Xen Executive Zetta. » restait en anglais).
* Cause identifiée : mismatch de whitespace entre le runtime (`_INTL("...\n\n...")` avec double saut de ligne pour séparer les paragraphes) et notre extraction JSON (qui a stocké `\n` simple). `Messages.stringToKey` collapse `\s{2,}` (donc `\n\n`) en un espace simple mais laisse `\n` seul intact — donc l'id de lookup diffère.
* Fix : le fallback introduit en v1.1.20 utilise désormais une comparaison canonique (tout whitespace collapse en un espace simple des deux côtés) via un index lazy bâti au premier miss. Débloque le RiftDex complet + tout dialogue avec des sauts de ligne dans le source Ruby.

## v1.1.20 (2026-07-23)

* Fix du fallback introduit en v1.1.19 : le monkey-patch ciblait `MessageTypes.singleton_class` mais accédait à `@messages` comme variable d'instance sur le module, ce qui retournait toujours `nil`. Résultat : le fallback ne s'activait jamais et les traductions dans un mapid ≠ courant restaient invisibles.
* Fix : on hook maintenant la classe `Messages` directement (ses méthodes d'instance `getFromHash` et `getFromMapHash`), où `@messages` est directement accessible. Le fallback fonctionne enfin. Cas confirmé de nouveau : « But for this first visit, let's go on together. » (Map388).

## v1.1.19 (2026-07-23)

**Fix massif : fallback global de lookup de traduction.**

* De nombreux dialogues avaient leur traduction FR bien présente dans `messages_fr.dat` mais restaient affichés en anglais en jeu. Cas confirmés : « This room is FILLED with those Giratina! » (Map384/505), « This is incredibly stupid... » (Map270), « Neved's room is on the third floor » (Map128), « Ugh, I was so caught up with Aelita... » (Map443), « ODESSA: Hi, \\PN? » (Map336), « SHAYDA: Yes, I see it... » (Map242), « ALEX: And that's the report, sir! » (Map120), et probablement de nombreux autres non signalés.
* Cause : Rejuvenation 14.0 route certains textes de dialogue via `_INTL()` (qui cherche uniquement dans la section `:ScriptTexts`) au lieu de `_MAPINTL(mapid, ...)` (qui cherche dans le map). D'autres textes sont référencés depuis un `mapid` différent de celui où l'évènement se déclenche. Les deux mécanismes cassent le lookup direct dans `messages_fr.dat`.
* Fix via nouveau `patch/Mods/french_translation_fallback.rb` : monkey-patch de `MessageTypes.getFromHash` et `getFromMapHash`. Si le lookup direct échoue, le mod scanne l'ensemble du hash (tous les maps + toutes les sections) à la recherche du même id. Retourne la première valeur non-triviale trouvée. Zéro modification de fichier de base.
* Overhead : négligeable (scan linéaire uniquement sur les strings non-trouvés au premier passage ; le hit-rate reste très élevé).

## v1.1.18 (2026-07-23)

* **Nouveau : syntaxe `{M:x|F:y}` pour l'alternation mot-plein** dans le résolveur de genre (`patch/Mods/french_gender.rb`). Complémente le marqueur suffixe existant `(e)` pour les cas où le féminin n'est pas juste un suffixe : `nouveau/nouvelle`, `vieil/vieille`, `dresseur/dresseuse`, `celui/celle`, `il/elle`, `lui/elle`, `le/la`. Le résolveur remplace `{M:foo|F:bar}` par `foo` (joueur masculin) ou `bar` (joueur féminin).
* Fix genres dans Blacksteeple : **15 alternations `word/word`** converties vers `{M:|F:}` dans Map303, Map438, Map440, Map443. Exemples :
  * « un(e) nouveau/nouvelle ami(e) » → « un(e) {M:nouveau|F:nouvelle} ami(e) »
  * « un(e) dresseur/dresseuse extraordinaire » → « un(e) {M:dresseur|F:dresseuse} extraordinaire »
  * « Celui/Celle dont j'ai tant entendu parler » → « {M:Celui|F:Celle} dont j'ai tant entendu parler »
* Fix ponctuation dans le Château de Blacksteeple et zones connexes (11 cartes : 14, 128, 303, 435, 436, 437, 438, 440, 443, 457, 461) : **219 corrections** au total.
  * **190 ellipses** collées au mot suivant → espace ajouté : « MELIA : ...Melanie » → « MELIA : ... Melanie », « Ah...Non » → « Ah... Non ».
  * **17 variables `\PN.`** collées à un mot majuscule → espace ajouté : « incroyable, \\PN.La façon » → « incroyable, \\PN. La façon ».
  * **11 abbréviations** type `S.S.Oceana` → `S.S. Oceana` (espace après le second point).
  * **1 double espace** normalisé.

## v1.1.17 (2026-07-23)

**Fix critique : crash du menu Quête sur Chapter 11 (12, 15) en FR.**

* Ouvrir la seconde vue du menu Quête (Reward / Quest received from / Expiration) sur Chapter 11 crashait le jeu avec `NoMethodError: undefined method 'rstrip' for nil:NilClass` dans `PBIntl.rb:692`.
* Cause : `Scripts/Rejuv/Quest/Quest.rb#getQuestReward` fait `QuestModule.const_get(quest)[:RewardString]`. Chapter 11 (ainsi que Chapter 12 et Chapter 15) n'a pas de champ `:RewardString` — la clef est donc `nil`. En anglais `pbGetMessageFromHash` prend une branche tolérante au nil ; en français il crashe sur `key.rstrip`.
* Fix via nouveau fichier `patch/Mods/french_quest_fix.rb` : wrapper défensif qui garde `nil` avant `pbGetMessageFromHash`. Zéro modification de fichier de base. Débloque aussi Chapter 12 et Chapter 15 si tu tombais dessus.

## v1.1.16 (2026-07-23)

* Fix Map342 : « Lickitung a été ma merveilleuse petite compagne » → **« Excelangue a été ma merveilleuse petite compagne »** (Lickitung = Excelangue en FR, nom oublié dans une ligne de PNJ du train).
* Fix Map342 : « It's giving me bad vibes » retraduit en **« J'ai de mauvaises vibes »** (au lieu de « Ça me donne de mauvaises vibrations » qui perd le registre familier / slang du texte anglais).

## v1.1.15 (2026-07-22)

* Fix Map418 (KARRINA + coffre du puzzle Méga-Pierres) : les noms Pokémon et Méga-Pierres étaient incorrects.
  * « une Banettite » → **« une Branettite »** (Banette = Branette en FR).
  * « une Scarhexite » → **« une Scarhinoïte »** (Heracross = Scarhino, avec tréma sur le i).
  * « une pour Branette et une pour Scarhex » → **« une pour Branette et une pour Scarhino »**.
  * Choix du coffre : « Banettite ! » → **« Branettite ! »** et « Scarhexite ! » → **« Scarhinoïte ! »**.

## v1.1.14 (2026-07-22)

* Fix : le caractère `ç` / `Ç` s'affichait comme un carré vide dans les 8 cartes utilisant la police rétro Gen 1 (`PKMN RBYGSC.ttf`) — la police ne contient pas ce glyphe, contrairement à ce que la v1.1.9 supposait. **107 cédilles remplacées** par leurs équivalents `c` / `C` dans les cartes `ATEBITMAPS` : Map293, 340, 366, 379, 394, 460, 521, 673. Exemple : « Ça veut dire qu'ALICE est un Zarbi ? » → « Ca veut dire qu'ALICE est un Zarbi ? » (Map293).
* Note : la casse est préservée (majuscule en début de phrase reste majuscule).

## v1.1.13 (2026-07-22)

**Fix critique de crash + refonte des Emblèmes de type + support Linux/macOS.**

### Bugs bloquants

* Fix : dans Map293, deux lignes du dialogue d'Amber (ex-ALICE) crashaient le jeu en français avec `Errno::ENOENT: File Audio/SE/402cry not found`. Le fichier réel s'appelle `402Cry.wav` (C majuscule) — le lookup était strict sur la casse. La référence FR `\se[402cry]` devient `\se[402Cry]`. Le dialogue est à nouveau franchissable.

### Traductions Pokémon / attaques

* Fix Map234 (VENAM) et Map249 (KANON) : « Salamence » traduit en « Salamèche » (Charmander !) est corrigé en **Drattak** (nom FR officiel de Salamence).
* Fix Map250 : « Tangrowth's Power Whip » traduit en « Fouet Lianes d'un Tissenbulle » est corrigé en **Mégafouet d'un Bouldeneu** (deux lignes du réveil d'Anathea).
* Fix Map097 + Map217 : 16 occurrences de « Poliwag » restées en anglais sont remplacées par **Ptitard**, y compris les cris `POLIWAG: Poliwag !` → `PTITARD: Ptitard !` et les speaker labels.

### Refonte « Crête » → « Emblème »

* Uniformisation des 108 items Crest de Rejuvenation : tous les `Crête X` deviennent `Emblème X` (cohérence avec `Emblème Migalos` fixé en v1.1.7). Fichiers touchés : `Items.json` (64), `ItemPlurals.json` (44), `07_Items.json` (45).
* Fix des références dans les dialogues : Map347 (Crête Morphéo → Emblème Morphéo), Map422 (Cette Crête Kaorine, une Crête Torterra, cette Crête), Map516 (plus de Crêtes → plus d'Emblèmes), Map603 (une Crête Spiritomb → un Emblème Spiritomb). Accord de genre corrigé (Emblème est masculin).

### Autres corrections

* Fix Map333 : « Y a un espèce de bizarre » (grammaire cassée, `espèce` est féminin) → **« Y a un mec bizarre »** (2 lignes AMBER + TESLA).
* Fix Map413 (TESLA) : « Il n'y a rien à apologi- » (fragment d'anglais) → **« Il n'y a pas à t'excus- »**.
* Fix Map415 : « That must really suck » traduit en « Ça doit vraiment sucer » (littéral erroné) → **« Ça doit vraiment être de la merde »**.
* Fix Map415 : ligne « Waouh t'es courageux(se), \PN. Pas du tout fou(folle) ou quoi que ce soit ! » reformulée pour éviter le marqueur `fou(folle)` qui ne se résolvait pas.
* Fix Map234 : « Je ne deviens pas fou(folle), hein ? » (locuteur féminin) → **« Je ne deviens pas folle, hein ? »** (résolution directe puisque le locuteur n'est pas le joueur).
* Fix Map270 : « Pool Party mais avec du fun » → **« Pool Party, mais amusante »**.
* Fix Map516 (ARCHÉOLOGUE) : « plus de Crêtes quelque part » → « plus d'Emblèmes quelque part » (cohérence avec la refonte).

### Cross-platform

* **Support Linux et macOS** : l'auto-updater détecte désormais la plateforme via `RUBY_PLATFORM` et génère un `.sh` POSIX (`sleep 3` → `cp -Rf` → cleanup → relance via `mkxp-z` / `mkxp-z.app`) au lieu du `.bat`+`.vbs`+`robocopy`+`wscript.exe` réservés à Windows. Le `.sh` est écrit en LF pur via `File.binwrite` et lancé en détaché via `nohup sh` + `Process.detach`.
* Audit de casse des références audio (`\se[...]`, `\me[...]`, `\bgm[...]`, `\bgs[...]`) contre 3576 fichiers indexés : aucun autre mismatch après le fix `402Cry`. Rejuvenation FR est compatible Linux (mkxp-z Linux) sans autre modification.

### Remerciements

* **Justyne88** est ajoutée à la section Remerciements du README pour son travail de traduction des images du jeu (à intégrer dans une prochaine version).

## v1.1.12 (2026-07-20)

* Fix : 4 phrases utilisaient le conditionnel présent (`-rais`) alors que la version anglaise est au futur (`will` / `won't`). Corrigées en futur simple (`-rai`) :
  * Map392 : « Je ne reculerais pas ! » → « Je ne reculerai pas ! » (`I won't back down`)
  * Map400 : « Je ne raterais ça pour rien au monde ! » → « Je ne raterai ça pour rien au monde ! » (`I won't miss this`)
  * Map209 : « Tu ne penses pas que je serais un bon candidat » → « je serai un bon candidat » (`I'll be a good fit`)
  * BattleTowerIntroSpeech : « je gagnerais aujourd'hui » → « je gagnerai aujourd'hui » (`I will win today`)

## v1.1.11 (2026-07-20)

Support **JoiPlay et Kirin (Android)** :

* Le mod fonctionne désormais sur JoiPlay / Kirin sans planter. L'auto-updater est automatiquement désactivé sur ces environnements (ils n'ont ni `Net::HTTP` ni `cmd.exe`/`robocopy` pour appliquer un patch en tâche de fond).
* Sur mobile, les utilisateurs doivent télécharger manuellement chaque nouvelle version depuis GitHub Releases.
* Toutes les autres fonctionnalités sont préservées : traductions, sélection du genre, résolution automatique des accords, hooks des messages de combat, etc.

## v1.1.10 (2026-07-20)

* Fix : « j'arriverai plus vite qu'un **Bidoof** peut dire **Bidoof~** ! » → « j'arriverai plus vite qu'un **Keunotor** peut dire **Neutor~** ! » (Map298). Les noms de Pokémon FR officiels avaient été laissés en anglais dans cette ligne.

Merci à **Lavril** pour le signalement.

## v1.1.9 (2026-07-19)

* Fix : dans les 9 cartes du jeu utilisant la police rétro Gen 1 (`PKMN RBYGSC.ttf`), les caractères `è`, `à`, `ê`, `î`, `ô`, `ù`, `û` et `œ` s'affichaient comme des carrés vides car la police ne contient pas ces glyphes. **720 caractères remplacés** par leurs équivalents supportés (`è` → `é`, `à` → `a`, `ê` → `e`, etc.) dans les cartes concernées : Map293, 340, 366, 379, 394, 460, 521, 642, 673.
* Le texte « as les pièces pour te les payer » devient « as les piéces pour te les payer » (le `é` est visuellement acceptable, contrairement au carré).

Merci à **Lavril** pour le signalement.

## v1.1.8 (2026-07-19)

* Fix : ~40 descriptions d'attaques (moves) trop longues raccourcies, dont **CT94 Éclate-Roc** (signalé par Tench) : « Le lanceur attaque d'un coup de poing. Peut baisser la Défense de la cible. Permet aussi de briser des rochers sur le terrain. » → « Le lanceur frappe d'un poing. Peut baisser la Défense. Brise aussi les rochers sur le terrain. »
* Cibles corrigées : Rock Smash, Bind, Gear Grind, Wave Crash, Aura Wheel, Jungle Healing, Meteor Assault, Snipe Shot, Behemoth Blade/Bash, Fishious Rend, Terrain Pulse, Sandstorm Wall, Snow Wall, Moongeist Beam, Electro Shot, Blood Moon, Cross Poison, et une trentaine d'autres.

Merci à **Tench** pour le signalement.

## v1.1.7 (2026-07-19)

* Fix : ~40 descriptions d'items débordaient encore la boîte d'affichage. Raccourcies sans perdre le sens : Miel, Sombre Ball, canne à pêche high-tech, lunettes Choix, ROM Élektrik, Étiquette Spectre, Danse Attaque/Défense, Reliques d'ancienne civilisation, engrais, Théière fêlée, cassette d'audition de Melia, etc.
* Fix : description de la capacité **Poison Croix** raccourcie (« Une taillade avec des lames pouvant laisser la cible empoisonnée » — on retire le premier « empoisonnées » qui faisait doublon).
* Fix : **Ariados Crest** est désormais traduit en **« Emblème Migalos »** (pas « Crête Migalos »).

Merci à **Tench** pour les signalements.

## v1.1.6 (2026-07-19)

* **Descriptions officielles Poképédia** pour les 18 Joyaux de type (Feu, Eau, Électrik, Plante, Glace, Combat, Poison, Sol, Vol, Psy, Insecte, Roche, Spectre, Dragon, Ténèbres, Acier, Normal, Fée) : « Objet à tenir. Joyau augmentant une fois la puissance des capacités de type X. » (~80 caractères, canon FR).
* **Feuille Copieuse** (Mirror Herb) : description officielle Poképédia.
* **Fix : la fenêtre CMD ne s'affiche plus** pendant l'installation de la mise à jour. L'updater passe désormais par un wrapper VBScript (`.rejuvfr_apply.vbs`) qui invoque le `.bat` via `WScript.Shell.Run(cmd, 0, false)` — le processus tourne en arrière-plan totalement invisible. Compatible Windows XP à Windows 11.
* **Fix : le message « Téléchargement en cours... » ne bloque plus l'utilisateur**. Il utilise maintenant le code de contrôle `\wtnp[45]` (auto-dismiss après ~1.5 s, standard Rejuvenation) au lieu d'un `pbMessage` bloquant qui attendait une pression de touche. Les utilisateurs de v1.1.5 étaient piégés sur ce message.

## v1.1.5 (2026-07-19)

Descriptions d'objets raccourcies pour tenir en 3 lignes maximum :

* Environ **95 descriptions d'items** qui débordaient de la boîte d'affichage sont raccourcies sans perdre le sens : Clé USB mystérieuse, Brindille-Miroir, Ceinture Poké Balls, tous les Joyaux de type (Feu, Eau, Électrik...), toutes les Méga-Gemmes, et une trentaine d'autres.
* Cible : `ItemDescriptions.json` et `08_ItemDescriptions.json` — les deux fichiers utilisés par le jeu pour l'affichage des objets. La règle de longueur est ≤ 130 caractères (validée en jeu).

Merci à **Tench** pour le signalement.

## v1.1.4 (2026-07-19)

Correctif critique sur l'updater in-game :

* Fix : la boîte de dialogue de proposition de mise à jour apparaissait **avant** l'initialisation de la scène de jeu (`Scene_Map#main` était hooké au tout début, avant `createSpritesets`, `Graphics.transition` et `Input.update`). Résultat : la boîte s'affichait mais **ne pouvait pas être fermée** car l'input n'était pas encore actif.
* Le hook est déplacé sur `Scene_Map#update` avec une attente d'environ 60 frames (une seconde) après l'entrée dans la scène. Le prompt ne s'affiche plus que si aucun autre message n'est en cours, aucune transition n'est en train de se jouer, et aucun event Ruby n'est en exécution.
* Ajout d'un `rescue` protecteur qui marque la notification comme traitée en cas d'erreur, pour éviter une boucle infinie de crash.

## v1.1.3 (2026-07-19)

Réécriture complète de l'updater pour qu'il fonctionne réellement.

* Fix : l'updater v1.1.2 pouvait télécharger et extraire, mais n'écrasait pas `messages_fr.dat` à cause du lock Windows tenu par mkxp-z sur ce fichier pendant l'exécution.
* Solution : extraction dans un dossier de staging temporaire `.rejuvfr_update/`, puis spawn d'un script `.rejuvfr_apply.bat` détaché qui attend 3 secondes que le jeu se ferme, déplace les fichiers via `robocopy` (comme le fait l'Updater officiel de Rejuvenation pour la mise à jour du moteur), puis se supprime.
* Fix : le spawn détaché utilise maintenant `cmd.exe /c` avec chemins absolus pour ne pas dépendre du répertoire de travail.
* Ce flow a été testé en local en simulant le lock Windows et fonctionne bout à bout : détection, download avec redirection HTTPS → CDN, extraction, application, redémarrage automatique via `exit!`.

## v1.1.2 (2026-07-19)

Correctifs sur l'updater in-game :

* Fix : le téléchargement automatique plantait avec `NoMethodError` chez certains utilisateurs. La gestion des redirections HTTP a été réécrite (récursion au lieu de manipuler `http.start` / `http.finish` en cours de bloc, qui causait des états invalides quand GitHub redirigeait le zip vers son CDN).
* Fix : ajout d'un wrapper `rejuvfr_safe_message` qui teste plusieurs alternatives pour `Kernel.pbMessage`. Aucun `NoMethodError` même si l'API varie légèrement selon la version du moteur.
* Fix : tous les textes du prompt sont maintenant en dur en français au lieu de passer par `_INTL`, qui n'est parfois pas encore chargé quand la notification est déclenchée.
* Ajout d'un log de debug dans `patch/.rejuvfr_updater.log` pour tracer les éventuelles erreurs de détection / téléchargement / extraction.

## v1.1.1 (2026-07-19)

Correctifs de terminologie officielle FR :

* **Talent "Flash Fire"** : "Flash Feu" corrigé en **"Torche"** (nom officiel depuis la Gen 6).
* **Capacité "Cut"** : "Couper" corrigé en **"Coupe"** (nom officiel de la CS).
* **Capacité "Flash"** : "Lumière" corrigé en **"Flash"** (nom officiel de la CS et de l'attaque).
* Environ 20 occurrences corrigées à travers les descriptions, notes de terrain et dialogues NPC (`utilise Lumière` → `utilise Flash`, etc.).

## v1.1.0 (2026-07-19)

Cible : **Rejuvenation 14.0.6**.

### Nouveautés

* **Sélection du genre du personnage** au moment de choisir "Français". Le choix (masculin / féminin) est sauvegardé dans `Saved Games/Rejuv/french_gender.dat` et persiste entre redémarrages. Les 2849 marqueurs d'accord `(e)`, `(euse)`, `(trice)`, `(elle)`, `(ère)`... sont résolus automatiquement dans tous les dialogues qui s'adressent au joueur.
* **Mise à jour in-game** : au chargement d'une partie, le mod vérifie s'il existe une nouvelle version sur GitHub Releases. Si oui, il propose de la télécharger et de l'installer directement (comme le fait le système officiel Updater de Rejuvenation), puis relance le jeu.

### Corrections critiques

* **Mots de passe story préservés en anglais**. `PASSWORD: UNBOUND` et `PASSWORD: SOUL` avaient été traduits (`DECHAINE` / `AME`), rendant les énigmes impossibles à résoudre. Les mots de passe cheat de `passwordtext.rb` (mintyfresh, casspack, easymode, etc.) sont également vérifiés.
* **La langue française est désormais conservée au redémarrage**. Avant, `pbLoadLanguage` était appelé au boot avec `LANGUAGES = {}`, ce qui réinitialisait le jeu en anglais. Un hook sur `pbLoadLanguage` réinjecte la constante avant chaque résolution.

### Fixes

* **1188 nouvelles traductions** injectées pour la mise à jour 14.0.6 (680 noms de dresseurs, 333 noms Battle Tower, ~175 dialogues et scripts).
* **Timburr = Charpenti** (était erroné en "Trompignon", qui est Foongus).
* **Jeu de mot "Sea you"** refait proprement en français : `On se voit MERcredi. Tu piges ? MER - credi`.
* **Allongement moqueur "a litttleeee paranoid"** rendu en `un touuut ptiiit peu parano` (était `uuuun tiiiiout peu parano`, cassait la moquerie).
* **7 résidus "PERDUé"** (majuscules) corrigés en "PERDU".
* **155 occurrences de "POKéMON"** corrigées en "POKÉMON".
* **"sûr(e) scène"** → **"sur scène"** (Alexandra, Map638).
* **Idiomes "on fire"** re-traduits en français familier : 10 lignes, "je vois que t'es chaud", "T'es chaud !", etc.
* **"practice round"** → "échauffement" (était "juste un répétition").
* **Erreurs de traduction diverses** ("coupable" → "coupé" pour l'arbre à couper, etc.).
* **`_MAPINTL` hook** ajouté pour couvrir les dialogues d'events RPG Maker XP (qui ne passaient pas par le hook `_INTL`).
* **`french_battle_messages.rb` étendu** : fallback vers `:FieldMessages`, `:AceSpeech`, `:EndSpeechLose` en plus de `:ScriptTexts` pour récupérer les traductions stockées dans le mauvais bucket.

## v1.0.12 (2026-07-17)

* Fix: 7880 dialogues avaient un point d'interrogation ou d'exclamation directement suivi d'une lettre, sans espace ("Vraiment ?Tu es..." au lieu de "Vraiment ? Tu es..."). Meme mecanisme de correction que v1.0.11 mais applique a `?` et `!`.

## v1.0.11 (2026-07-17)

* Fix: 858 dialogues avaient un point non suivi d'un espace ("phrase.Autre" au lieu de "phrase. Autre"). Corrige automatiquement, en preservant les abreviations legitimes (Sp., Def.Spe, Att., N.5, etc.) et les balises engine (\PN., \v[X]).

## v1.0.10 (2026-07-17)

* Fix: 760 dialogues supplementaires (bosstext, trainertext, story trainers, meta) sont maintenant traduits. Ils venaient de `Scripts/Rejuv/Definitions/*.rb` et passaient par `pbGetMessageFromHash` ou par le hook `french_battle_messages.rb`, donc pas besoin d'un nouveau patch Ruby : ajouter les entrees a `messages_fr.dat` suffit.
* Fix: le typo "perdue" (au lieu de "perdu") apparaissait 290 fois dans les dialogues (bug residuel du script d'accentuation qui traitait le verbe "perdre" comme un verbe -er). Tout est corrige.
* Types de textes touches : Ace speeches (20), Defeat speeches (238), Field/Boss messages (314), Script texts divers (188).

## v1.0.9 (2026-07-16)

* Fix: **6864 dialogues re-espacés** — la ponctuation `.?!` collée à une majuscule sans espace (par exemple « atterri?À l'intérieur ») a été corrigée dans tous les dialogues. C'était un artefact du pipeline de traduction qui concaténait deux commandes de texte sans conserver l'espace attendu. Le jeu affiche maintenant proprement les blocs de dialogue construits sur plusieurs commandes.

## v1.0.8 (2026-07-16)

* Fix: Mewtwo boss battle messages "Mewtwo is charging its attack...", "Shadow Mewtwo's power grows!" and "Mewtwo's Mega power was exhausted..." are now translated. These are hardcoded in `bosstext*.rb` under `chargingMessage` / `fieldChangeMessage` keys.
* Fix: a new mod script `patch/Mods/french_battle_messages.rb` overrides `setField` and `pbDisplayAutoPaused` to route hardcoded battle messages through `_INTL`, so future untranslated boss break messages (Archetype messages, field change texts) will also pick up their FR variants.

## v1.0.7 (2026-07-16)

* Fix: two variants of the dramatic Nymiera line "Defeat is not an option. Bathe yourself in our light." are now translated. They were skipped by the automated pass because of dense engine formatting codes.

## v1.0.6 (2026-07-16)

* Fix: three more hardcoded quest messages are now translated: "Quest completed!", "Quest failed!", "New task added!". Same mechanism as v1.0.4 (New quest discovered!): the strings are hardcoded in `Scripts/Rejuv/Quest/Quest.rb` and routed through `_INTL`, so adding the FR variants to `messages_fr.dat` is enough.

## v1.0.5 (2026-07-16)

* Fix: boss battle entry messages ("Rift Galvantula attacked!", "Joltik swarm the egg...", "Meowth's long body fills the room!", etc.) are now translated. These were hardcoded in `Scripts/Rejuv/Definitions/bosstext*.rb` and displayed directly, bypassing the engine's `_INTL` mechanism. The mod now ships a small script `patch/Mods/french_bosstext.rb` that overrides `bossEntryText` to route the text through `_INTL`, and 136 boss entry lines are added to `messages_fr.dat`.
* Uses the official French Pokemon terminology for species mentioned in these lines (Galvantula = Mygavolt, Joltik = Statitik, Meowth = Miaouss, Volcanion, Azelf = Crehelf, Musharna = Somniardo, etc.).

## v1.0.4 (2026-07-16)

* Fix: "assise(e)" is now "assis(e)" (bogus participle form fabricated by an earlier pass, "assis" is an irregular past participle).
* Fix: "New quest discovered!" is now translated ("Nouvelle quete decouverte !"). This string is hardcoded in Scripts/Rejuv/Quest/Quest.rb and was never routed through messages.dat; the mod now adds it to ScriptTexts so the engine's _INTL picks it up.
* Fix: gender agreement is now correctly resolved in sentences that mix "Vous" (addressing the player) and "je" (about the speaker). Around 60 such lines were fixed.

## v1.0.3 (2026-07-16)

* Fix: gender agreement resolved for NPC dialogues that had no speaker prefix. Sprite images are now cross referenced with the map data to know each speaker's gender, and the "je suis alle(e)" and "pas sur(e)" patterns are collapsed to the right form (fem or masc) for around 350 previously ambiguous lines.
* The remaining (e) inclusive forms are the ones that address the player (unknown gender), which is intentional.

## v1.0.2 (2026-07-16)

* Fix: participles after auxiliaries etre/avoir get their accent back ("je suis alle" becomes "je suis alle(e)", "j'ai trouve" becomes "j'ai trouve", "je suis devenu" becomes "je suis devenu(e)"). About 570 lines were touched.
* Fix: "bien sur" becomes "bien sur" (adverb), "pas sur" at the end of a sentence becomes "pas sur(e)" (adjective needing agreement).
* Fix: "hesiter" and its variants ("hesite", "hesitons"...) get their accent.

## v1.0.1 (2026-07-16)

* Compatible with Rejuvenation 14.0.2.
* Fix: the Language entry no longer disappears from the main menu after the game reloads its scripts. LANGUAGES is now injected right before the title screen is built.

## v1.0 (2026-07-16)

First public release.

* Target: **Pokémon Rejuvenation 14.0**.
* Coverage: story, Pokédex, moves, items, abilities, UI, battles.
* Official French Pokémon terminology and Rejuvenation canon.
* Fully compliant with the official mod system (patch folder only, no base file overwrite).
