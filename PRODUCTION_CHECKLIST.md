# ASTREIA — Checklist de Mise en Production Roblox (V6 Production-Ready)

Ce guide centralise l'état de mise en production et les **derniers points restants** avant la publication publique sur Roblox (**Arch Linux + Vinegar + Rojo**).

> **État technique V6 vérifié :** **57 Remotes** (`33 RemoteFunctions` + `24 RemoteEvents`, incluant `RequestMarkIntroSeen`, `RequestSetEmote` et `PlayerEmoteChanged`), **100 % câblés Serveur (`src/server/`) & Client (`src/client/`)** et documentés dans [`src/shared/NetworkContract.md`](./src/shared/NetworkContract.md).
>
> **Déjà remplis & validés (merge `feat/production-assets`) :**
> - **4/4 Gamepasses** (`Config.Gamepasses`) et **5/5 Developer Products** (`Config.DevProducts`) renseignés et en vente.
> - **31/31 slots audio** (`src/client/Modules/SoundIds.luau`) remplis avec des sons du Creator Store sous licence Roblox.
> - **42 icônes illustrées + 9 icônes boutique**, **6 modèles Blender `.fbx`** approuvés, textures & meshes d'auras.
>
> **Derniers points à finaliser avant publication (7 IDs + pack compagnons 3D) :**
> 1. **6 Badges Roblox** dans `Config.Badges` (`FirstStar`, `FirstMythic`, `MutationHunter`, `Index100`, `DawnKeeperDay7`, `ForgeMaster` — encore à `BadgeId = 0`).
> 2. **1 Groupe Roblox** dans `Config.Launch.RobloxGroupId` (encore à `0`).
> 3. **Import Studio de `compagnons_astreia.zip`** dans `ReplicatedStorage.AstreiaAssets` *(optionnel / plug-and-play : repli silencieux garanti vers `AstreiaCompanion` puis Lumi procédural si un `.fbx` manque ou est invalide)*.
>
> **Vérification automatique en 1 commande :**
> ```bash
> ./scripts/prelaunch-audit.sh          # Vérifie JSON, build Rojo, 57 remotes (Serveur + Client + Contrat), casts Luau, glyphes & liste les 7 TODOs restants
> ./scripts/prelaunch-audit.sh --strict # Échoue tant qu'un ID Robux, BadgeId, GroupId ou slot audio reste vide
> ```

---

## 1. Publication & DataStores Persistants (5 DataStores actifs)

En place locale non publiée, tous les DataStores basculent automatiquement en **mode mémoire Studio** (0 crash). Pour activer la persistance réelle :
1. Compile l'expérience : `./scripts/build.sh` (génère `build/ASTREIA.rbxl`, 0 erreur).
2. Dans Roblox Studio : **File -> Publish to Roblox...** (crée l'expérience **ASTREIA**).
3. Ouvre **Game Settings -> Security** -> active **Enable Studio Access to API Services**.
4. Les **5 DataStores / OrderedDataStores** suivants s'activent automatiquement :
   - `ASTREIA_PlayerData_v1` — Profils joueurs **Schema v3** (verrou de session, migration auto v1 -> v2 -> v3, inclut Inventaire, Codex, Équipement, Quêtes, Série Daily Login 7J, Codes promo utilisés, Tutoriel 3 étapes)
   - `ASTREIA_TopStardust_v1` — `OrderedDataStore` (Monolithe 3D Top Stardust)
   - `ASTREIA_TopRarities_v1` — `OrderedDataStore` (Monolithe 3D Top Raretés)
   - `ASTREIA_TopIndex_v1` — `OrderedDataStore` (Monolithe 3D Top Index)
   - `ASTREIA_Receipts_v1` — `DataStore` (idempotence `MarketplaceService.ProcessReceipt`)

---

## 1 bis. Icônes illustrées du jeu

42 icônes au style « conte fantastique » (sources `assets/icons/game/<Clé>.svg`, rendu PNG 256x256), envoyées sur Roblox. Les identifiants sont dans `src/client/Modules/Icons.luau` ; toute icône du jeu passe par `Icons.new(parent, "<Clé>")`.

Pour changer une icône : modifier le SVG, le rendre (`rsvg-convert -w 256 -h 256`), envoyer le PNG, remplacer son identifiant dans `Icons.luau`.

Les 9 icônes de la page Roblox (`assets/icons/<Clé>.png`, 512x512) sont redessinées dans le même style et envoyées sur les 4 passes et les 5 produits.

## 2. État des IDs dans `src/shared/Config.luau`

### A. Gamepasses (`Config.Gamepasses` — 4/4 IDs remplis via `feat/production-assets`)
Déjà créés sur l'univers `10780111314`, en vente et branchés (icônes dans `assets/icons/`) :

| Clé (`Key`) | `AssetId` configuré | Nom affiché | Prix | Effet serveur |
| --- | --- | --- | --- | --- |
| `DoubleLuck` | `2104774267` | Chance x2 | 249 R$ | Multiplicateur `x2.0` Chance (captures + Gacha) |
| `VIPGolden` | `2104966276` | VIP • Gardien Doré | 399 R$ | `x1.25` Chance, `+25` slots sac, titre *Gardien Doré* |
| `ExtraStorage50` | `2104696267` | Sac Stellaire +50 | 149 R$ | `+50` slots d'inventaire (cumulable VIP -> 275) |
| `AutoRollGacha` | `2105278260` | Auto-Roll Gacha | 199 R$ | Débloque le mode Auto-Roll Gacha continu |

### B. Developer Products (`Config.DevProducts` — 5/5 IDs remplis via `feat/production-assets`)
Déjà créés sur l'univers `10780111314`, en vente et branchés (icônes dans `assets/icons/`) :

| Clé (`Key`) | `ProductId` configuré | Nom affiché | Prix | Effet serveur |
| --- | --- | --- | --- | --- |
| `ServerMeteorShower` | `3737906847` | Pluie de Météores (Serveur) | 99 R$ | Déclenche/met en file `MeteorShower` + Bénédiction Partagée + 1 tirage offert |
| `ServerAuroraBorealis` | `3737906858` | Aurore Boréale (Serveur) | 149 R$ | Déclenche/met en file `AuroraBorealis` + Bénédiction Partagée + 1 tirage offert |
| `ServerBloodMoon` | `3737906870` | Lune de Sang (Serveur) | 249 R$ | Déclenche/met en file `BloodMoon` + Bénédiction Partagée + 2 tirages offerts |
| `StardustPouchSmall` | `3737906882` | Bourse de Stardust (1 500) | 79 R$ | `+1 500` Stardust immédiats |
| `StardustPouchLarge` | `3737906889` | Coffre de Stardust (5 000) | 199 R$ | `+5 000` Stardust immédiats |

*(Sécurité active : si un ID repassait à `0`, le serveur retourne proprement `ERR_PRODUCT_NOT_CONFIGURED` et le client affiche « Bientôt disponible ».)*

### C. [A REMPLIR] Badges Roblox (`Config.Badges` — 6 IDs restants à `BadgeId = 0`)
Crée ces **6 Badges** dans le **Creator Dashboard** puis remplace `BadgeId = 0` dans `src/shared/Config.luau` :

| Clé (`Key`) | Champ à remplir | Nom affiché | Condition serveur (`BadgeManager.server.luau`) |
| --- | --- | --- | --- |
| `FirstStar` | `BadgeId` | Première Étoile | `TotalStarsCaught >= 1` |
| `FirstMythic` | `BadgeId` | Première Mythique | Rareté Mythique obtenue (`AstreiaHeart`) |
| `MutationHunter` | `BadgeId` | Chasseur de Mutations | 3 mutations distinctes OU 10 étoiles mutées |
| `Index100` | `BadgeId` | Index 100 % | 10/10 étoiles découvertes dans le Codex |
| `DawnKeeperDay7` | `BadgeId` | Gardien de l'Aube (Jour 7) | Série Daily Login Jour 7 atteinte |
| `ForgeMaster` | `BadgeId` | Maître de la Forge | `TotalForges >= 5` à la Forge Stellaire |

*(Tant qu'un `BadgeId` vaut `0`, `BadgeService:AwardBadge` est ignoré sans erreur tout en traçant `profile.UnlockedBadges` et en synchronisant rétroactivement dès que l'ID est rempli.)*

### D. [A REMPLIR] Groupe Roblox, Événement de Lancement & Admins (`src/shared/Config.luau`)
| Paramètre | Valeur actuelle | Action avant publication |
| --- | --- | --- |
| `Config.Launch.RobloxGroupId` | `0` (**7e point restant**) | Renseigner l'ID de ton groupe Roblox (active automatiquement `+10 %` Chance permanent + `500 Stardust` de bienvenue) |
| `Config.Launch.LaunchEventActive` | `true` | Laisser à `true` pour la Semaine de Lancement (`x1.5` Stardust global), passer à `false` après l'event |
| `Config.AdminUserIds` | `{}` | Optionnel : ton compte créateur (`game.CreatorId`) et Studio sont déjà autorisés ; ajoute ici les UserIds d'éventuels co-admins / modérateurs |

---

## 3. Assets Audio (`src/client/Modules/SoundIds.luau` — 31/31 slots remplis via `feat/production-assets`)

Les **31/31 slots** sont remplis grâce au merge `feat/production-assets` avec des sons gratuits du Creator Store issus du catalogue sous licence Roblox (musiques `APMOfficial`, effets `ProSoundEffects`) : aucun upload supplémentaire n'est nécessaire. Le nom de chaque asset est en commentaire dans `SoundIds.luau` pour l'écouter ou le remplacer depuis la Toolbox. Roblox ne normalise pas le volume : mesure un son de remplacement avant de l'intégrer, et ajuste `SoundIds.MusicVolume` pour une musique plus forte que les autres. Détail des 22 slots complétés lors du merge :

| Catégorie | Clé (`SoundIds.<Cat>.<Key>`) | Rôle |
| --- | --- | --- |
| `Music` (4) | `Music.TwilightCalm` | Boucle musicale principale — Crépuscule Calme |
| `Music` | `Music.MeteorShower` | Boucle musicale — Pluie de Météores |
| `Music` | `Music.AuroraBorealis` | Boucle musicale — Aurore Boréale |
| `Music` | `Music.BloodMoon` | Boucle musicale — Lune de Sang |
| `Ambience` (2) | `Ambience.Wind` | Boucle vent doux haute altitude |
| `Ambience` | `Ambience.Chimes` | Boucle carillons éoliens espacés |
| `World` (2) | `World.StarFall` | Whoosh 3D pendant la chute d'une étoile filante |
| `World` | `World.StarLand` | Tintement doux 3D à l'atterrissage d'une étoile |
| `Stingers` (3) | `Stingers.WeatherChange` | Jingle de transition météo |
| `Stingers` | `Stingers.RareDiscovery` | Stinger de découverte Rare / Épique / Légendaire |
| `Stingers` | `Stingers.MythicAwaken` | Montée cristalline épique de la cinématique Mythique |
| `UI` (11) | `UI.Hover` | Survol bouton UI |
| `UI` | `UI.Close` | Fermeture panneau UI |
| `UI` | `UI.Denied` | Action refusée / erreur UI |
| `UI` | `UI.Toast` | Apparition d'une notification toast |
| `UI` | `UI.CatchMiss` | Mini-jeu capture : essai raté |
| `UI` | `UI.CatchSeal` | Mini-jeu capture : scellement de l'étoile |
| `UI` | `UI.CatchSuccess` | Mini-jeu capture : victoire |
| `UI` | `UI.CatchFail` | Mini-jeu capture : échec |
| `UI` | `UI.GachaBuild` | Gacha : montée lumineuse de l'orbe avant révélation |
| `UI` | `UI.GachaRare` | Gacha : révélation Épique+ |
| `UI` | `UI.GachaLegendary` | Gacha : révélation Légendaire / Mythique |

---

## 4. Modèles 3D Blender, Textures d'Auras & Auto-mount (`ReplicatedStorage.AstreiaAssets` / `AstreiaMeshes`)

Le pipeline `AssetModels.TryCloneImported` détecte automatiquement tout `Model` (ou `BasePart`) placé dans **`ReplicatedStorage.AstreiaAssets`** (ou **`ReplicatedStorage.AstreiaMeshes`** dans la place publiée ; recherche récursive, repli automatique sur la géométrie procédurale pour tout modèle absent).

### A. 6 modèles Blender `.fbx` (`assets/blender/export/` — importés & approuvés)
Déjà importés (approuvés) et rangés dans `ReplicatedStorage.AstreiaMeshes` de la place publiée (aussi réimportables via **View -> Asset Manager -> Bulk Import** dans `ReplicatedStorage.AstreiaAssets` en conservant exactement leur nom) :
1. `AstreiaCompanion.fbx` -> `AstreiaCompanion` — asset `73776198514577` *(compagnon générique de repli)*
2. `AstreiaLantern.fbx` -> `AstreiaLantern` — asset `87967941535297` *(lanterne d'équipement ; pivot déplacé à l'anneau du haut dans la place)*
3. `AstreiaNet_T1_Osier.fbx` -> `AstreiaNet_T1_Osier` — asset `124112387655924` *(filet Tier 1 — `StarterNet`)*
4. `AstreiaNet_T2_Soie.fbx` -> `AstreiaNet_T2_Soie` — asset `124337391632346` *(filet Tier 2 — `SilkweaveNet`)*
5. `AstreiaNet_T3_Aurore.fbx` -> `AstreiaNet_T3_Aurore` — asset `110114913219080` *(filets Tier 3/4 — `AuroraNet` & `AstreiaNet`)*
6. `AstreiaTelescope.fbx` -> `AstreiaTelescope` — asset `136183033309682` *(télescope de l'Observatoire, tagué `AstreiaTelescope`)*

### B. Guide plug-and-play — Pack `compagnons_astreia.zip` (hors Git)
Les archives lourdes (`*.zip`, `*.rar`, `*.7z`, `*.blend1`, `*.blend2`) sont volontairement ignorées par `.gitignore` pour garder le dépôt léger. Pour intégrer les 10 compagnons uniques de `compagnons_astreia.zip` sans toucher au code :
1. Décompresse `compagnons_astreia.zip` localement (en dehors du suivi Git) puis importe les meshes dans Roblox Studio via **Asset Manager -> Bulk Import** (ou **Import 3D**).
2. Crée un dossier `Folder` nommé **`AstreiaAssets`** directement dans **`ReplicatedStorage`** (si ce n'est pas déjà fait).
3. Place chaque modèle compagnon dans **`ReplicatedStorage.AstreiaAssets`** en le nommant exactement **`AstreiaCompanion_<StarId>`** (chaque modèle dédié est **prioritaire** sur `AstreiaCompanion` et conserve ses couleurs/textures propres) :

| # | `StarId` | Nom exact dans `ReplicatedStorage.AstreiaAssets` | Nom affiché | Rareté |
| --- | --- | --- | --- | --- |
| 1 | `DawnSpark` | `AstreiaCompanion_DawnSpark` | Éclat d'Aube | Common |
| 2 | `TwilightMote` | `AstreiaCompanion_TwilightMote` | Luciole du Crépuscule | Common |
| 3 | `VesperaTear` | `AstreiaCompanion_VesperaTear` | Larme de Vespéra | Uncommon |
| 4 | `NimbusWhisper` | `AstreiaCompanion_NimbusWhisper` | Souffle de Nimbus | Uncommon |
| 5 | `BorealShard` | `AstreiaCompanion_BorealShard` | Éclat Boréal | Rare |
| 6 | `SolsticeFlame` | `AstreiaCompanion_SolsticeFlame` | Flamme du Solstice | Rare |
| 7 | `NebulaVeil` | `AstreiaCompanion_NebulaVeil` | Voile de Nébuleuse | Epic |
| 8 | `EclipseCrown` | `AstreiaCompanion_EclipseCrown` | Couronne d'Éclipse | Epic |
| 9 | `AstralSovereign` | `AstreiaCompanion_AstralSovereign` | Souveraine Astrale | Legendary |
| 10 | `AstreiaHeart` | `AstreiaCompanion_AstreiaHeart` | Cœur d'Astreia | Mythic |

### C. Auras (`AuraKit` / `AuraShows`), POIs 3D optionnels (`AstreiaForgeAnvil` & `AstreiaRitualAltar`) & Map (`src/world/`)
- **Textures & Meshes d'Auras** (`feat/production-assets`) : textures PNG tintables uploadées dans `src/client/Modules/AuraTextures.luau` (`assets/textures/auras/`), 8 meshes FBX uploadés dans `src/client/Modules/AuraMeshes.luau` (`assets/models/auras/`), et mises en scène dédiées `AuraKit` / `AuraShows` (*Loup du Firmament*, *Horloge des Astres*, *Baleine des Aurores*).
- **POIs optionnels dans `ReplicatedStorage.AstreiaAssets`** :
  - **`AstreiaForgeAnvil`** : remplace automatiquement l'enclume procédurale de la Forge Stellaire (`SocialHubBuilder.luau`), conserve le tag `AstreiaForgeAnvil` et réattache automatiquement `AstreiaForgePrompt`, `ForgePrism` et le billboard.
  - **`AstreiaRitualAltar`** : remplace automatiquement le podium de l'Autel du Rituel Coopératif (`SocialHubBuilder.luau`), conserve le tag `AstreiaRitualAltar` et réattache automatiquement `RitualCrystal`, `RitualRing1`, `RitualRing2` et `StatusLabel`.
- **Map 3D & Monolithes (`src/world/`)** : mappée automatiquement sur `ReplicatedStorage.AstreiaWorld`. L'ancienne stèle 3D de `LeaderboardBoard.server.luau` est automatiquement désactivée au profit des 3 monolithes `HubMonoliths` tout en conservant les `OrderedDataStore` et `GetLeaderboards` actifs.

---

## 5. Codes Promotionnels & Analytics de Lancement

- **Codes actifs dès le lancement** (`Config.PromoCodes`) :
  - `ASTREIA2026` — `+500 Stardust` + titre *Pionnier d'Astreia*
  - `TWILIGHT` — `+300 Stardust` + boost Chance `x1.25` (5 min)
  - `STARWATCHER` — `+250 Stardust` + boost Mutation `+15 %` (5 min)
  - `METEOR` — `+400 Stardust` + boost Chance `x1.50` (10 min)
- **Codes paliers de Likes prêts à activer** (passer `Active = true` quand le palier est atteint) :
  - `100LIKES` (`+400 Stardust`)
  - `500LIKES` (`+750 Stardust` + boost Chance `x1.50`, 10 min)
  - `1KLIKES` (`+1 500 Stardust` + boost Chance `x2.0`, 15 min)
- **Onboarding & Analytics (`TutorialManager.server.luau` + `AnalyticsTracker.server.luau`)** :
  - Tutoriel serveur en 3 étapes (*Première capture* -> *Premier tirage Gacha* -> *Première aura équipée*) avec récompense automatique de **`+150 Stardust`**.
  - 7 étapes d'onboarding tracées automatiquement dans `AnalyticsService` dès publication.

---

## 6. Commandes de Test Studio V3/V5 & Clips TikTok (`AdminCommands.server.luau`)

### Test rapide V3 & V5 dans Roblox Studio (`Play Solo`)
Exclusivement actif en Studio (`RunService:IsStudio()`) :
- `/testv3` *(ou `/testv3 all`)* — Enchaîne automatiquement :
  1. Reset du **Daily Login 7J** (réclamable immédiatement),
  2. Déclenchement de la **cinématique Mythique** (`AstreiaHeart Celestial`),
  3. Ouverture après 3 s d'un **échange simulé** avec `Orin (Bot Test)` (offre `BorealShard Prismatic` + `250 Stardust`, répond Prêt/Confirmer automatiquement pour tester le trading en solo).
- `/testv3 trade` — Ouvre directement le trade simulé avec `Orin (Bot Test)`.
- `/testv3 mythic` — Déclenche uniquement la cinématique Mythique + bannière globale.
- `/testv3 daily` — Réinitialise uniquement le timer Daily Login 7J.
- `/testv3 tutorial` — Réinitialise le tutoriel 3 étapes à `0/3`.
- **`/testv5 [all|forge|afk|ritual|badge]`** — Suite de test V5 clé-en-main :
  - `/testv5` *(ou `/testv5 all`)* — Enchaîne automatiquement : à `t = 0 s` kit d'étoiles & Stardust pour la **Forge Stellaire** + toast **Badge** (`ForgeMaster`), à `t = 1.5 s` déclenchement du **Rituel Coopératif** (*Bénédiction Cosmique x4 Chance*), à `t = 3.0 s` simulation d'un **tick Zone AFK** (*Feu du Crépuscule*).
  - `/testv5 forge` — Crédite un kit d'ingrédients de test pour tester la Forge Stellaire.
  - `/testv5 afk` — Simule immédiatement un tick `AfkRewardTick` du Feu du Crépuscule.
  - `/testv5 ritual` — Déclenche immédiatement la *Bénédiction Cosmique* (`x4` Chance, 3 min).
  - `/testv5 badge` — Émet un événement de démonstration `BadgeUnlocked` (`ForgeMaster`).

### Tester les auras sculptées (`/adminaura`)
Réservé au créateur, aux `Config.AdminUserIds` et à Studio. Marche aussi dans le jeu publié ; les autres joueurs voient l'aura de test. Rien n'est écrit dans le profil.
- `/adminaura` — Liste numérotée des auras sculptées (dans le chat).
- `/adminaura 5` ou `/adminaura comete` — Met l'aura par son numéro, un surnom (`comete`, `baleine`, `loup`, `horloge`, `phalene`, `lotus`, `manteau`) ou un bout de son nom (un `StarId` marche aussi).
- `/adminaura suivante` / `precedente` — Passe d'une aura à l'autre.
- `/adminaura moment` — Lance le grand moment tout de suite.
- `/adminaura qualite <high|medium|low|auto>` (ou `/adminauraquality`) — Force le niveau de qualité (`low` = petit téléphone).
- `/adminaura off` — Retire l'aura de test.

### Commandes Admin Live & Clips TikTok (Studio + Serveur Live pour `CreatorId` & `Config.AdminUserIds`)
- `/admindrop AstreiaHeart Celestial Gacha` — Cinématique Mythique + bannière globale sur commande.
- `/adminweather BloodMoon` *(ou `AuroraBorealis`, `MeteorShower`, `TwilightCalm`)* — Change immédiatement la météo.
- `/adminburst 10` — Fait pleuvoir jusqu'à 12 étoiles rares autour de toi.
- `/admincomet SanctuaryIsle` — Fait tomber une Comète d'Astreia géante immédiatement.
- `/adminstardust 50000` — Crédite des Stardust instantanément.
- `/adminboost 3 300` — Applique un boost temporaire (`x3` Chance pendant 5 min).
- `/admintp CelestialSpire` — Téléportation instantanée entre les 3 îles.
- `/adminperf` — Balayage des instances orphelines + métriques serveur dans l'Output.
- `/adminritual [1..100 | trigger]` — Ajoute des captures au Rituel Coopératif ou déclenche immédiatement la **Bénédiction Cosmique (x4 Chance, 3 min)**.
- `/admingoldenhour [durationSeconds=900]` — Déclenche immédiatement l'**Heure Dorée** (`MeteorShower` + `x2` Stardust pendant 15 min par défaut).

---

## 7. Sécurité & Anti-Cheat Production

- `StudioDevCommands.server.luau`, `/testv3` et `/testv5` sont strictement verrouillés sur `RunService:IsStudio()`.
- Tous les **54 remotes** (`33 RemoteFunctions` + `21 RemoteEvents`), **100 % câblés Serveur (`src/server/`) & Client (`src/client/`)**, sont protégés côté serveur par `SecurityGuard` (rate-limiting global & par remote, validation stricte de types/longueurs/distances/durées) et par l'autorité serveur complète.
- Le Trading (`TradeManager.server.luau`) verrouille les items pendant l'échange, impose une double validation avec délai de sécurité de 2 s, effectue un swap atomique synchrone et force une double sauvegarde immédiate (`[ASTREIA.TradeAudit]`).
