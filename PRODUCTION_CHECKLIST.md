# ASTREIA — Checklist de Mise en Production Roblox (V5 Production-Ready)

Ce guide centralise **tous les identifiants, badges, assets audio/3D et vérifications** restants à remplir sur la branche **`feat/production-assets`** avant la publication publique sur Roblox (**Arch Linux + Vinegar + Rojo**).

> **État technique V5 vérifié :** **54 Remotes** (`33 RemoteFunctions` + `21 RemoteEvents`), **100 % câblés Serveur (`src/server/`) & Client (`src/client/`)** et documentés dans [`src/shared/NetworkContract.md`](./src/shared/NetworkContract.md).
>
> **Vérification automatique en 1 commande :**
> ```bash
> ./scripts/prelaunch-audit.sh          # Vérifie JSON, build Rojo, 54 remotes (Serveur + Client + Contrat), casts Luau, glyphes & liste les TODOs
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

## 2. IDs à remplir dans `src/shared/Config.luau`

### A. Gamepasses (`Config.Gamepasses` — 4 IDs actuellement à `AssetId = 0`)
Crée ces 4 Gamepasses sur le **Creator Dashboard** puis remplace `AssetId = 0` :

| Clé (`Key`) | Champ à remplir | Nom affiché | Prix conseillé | Effet serveur |
| --- | --- | --- | --- | --- |
| `DoubleLuck` | `AssetId` | Chance x2 | 249 R$ | Multiplicateur `x2.0` Chance (captures + Gacha) |
| `VIPGolden` | `AssetId` | VIP • Gardien Doré | 399 R$ | `x1.25` Chance, `+25` slots sac, titre *Gardien Doré* |
| `ExtraStorage50` | `AssetId` | Sac Stellaire +50 | 149 R$ | `+50` slots d'inventaire (cumulable VIP -> 275) |
| `AutoRollGacha` | `AssetId` | Auto-Roll Gacha | 199 R$ | Débloque le mode Auto-Roll Gacha continu |

### B. Developer Products (`Config.DevProducts` — 5 IDs actuellement à `ProductId = 0`)
Crée ces 5 Developer Products sur le **Creator Dashboard** puis remplace `ProductId = 0` :

| Clé (`Key`) | Champ à remplir | Nom affiché | Prix conseillé | Effet serveur |
| --- | --- | --- | --- | --- |
| `ServerMeteorShower` | `ProductId` | Pluie de Météores (Serveur) | 99 R$ | Déclenche/met en file `MeteorShower` + Bénédiction Partagée + 1 tirage offert |
| `ServerAuroraBorealis` | `ProductId` | Aurore Boréale (Serveur) | 149 R$ | Déclenche/met en file `AuroraBorealis` + Bénédiction Partagée + 1 tirage offert |
| `ServerBloodMoon` | `ProductId` | Lune de Sang (Serveur) | 249 R$ | Déclenche/met en file `BloodMoon` + Bénédiction Partagée + 2 tirages offerts |
| `StardustPouchSmall` | `ProductId` | Bourse de Stardust (1 500) | 79 R$ | `+1 500` Stardust immédiats |
| `StardustPouchLarge` | `ProductId` | Coffre de Stardust (5 000) | 199 R$ | `+5 000` Stardust immédiats |

*(Tant qu'un ID reste à `0`, le serveur retourne proprement `ERR_PRODUCT_NOT_CONFIGURED` et le client affiche « Bientôt disponible ».)*

### C. Badges Roblox (`Config.Badges` — 6 IDs actuellement à `BadgeId = 0`)
Crée ces 6 Badges dans le **Creator Dashboard** puis remplace `BadgeId = 0` dans `src/shared/Config.luau` :

| Clé (`Key`) | Champ à remplir | Nom affiché | Condition serveur (`BadgeManager.server.luau`) |
| --- | --- | --- | --- |
| `FirstStar` | `BadgeId` | Première Étoile | `TotalStarsCaught >= 1` |
| `FirstMythic` | `BadgeId` | Première Mythique | Rareté Mythique obtenue (`AstreiaHeart`) |
| `MutationHunter` | `BadgeId` | Chasseur de Mutations | 3 mutations distinctes OU 10 étoiles mutées |
| `Index100` | `BadgeId` | Index 100 % | 10/10 étoiles découvertes dans le Codex |
| `DawnKeeperDay7` | `BadgeId` | Gardien de l'Aube (Jour 7) | Série Daily Login Jour 7 atteinte |
| `ForgeMaster` | `BadgeId` | Maître de la Forge | `TotalForges >= 5` à la Forge Stellaire |

*(Tant qu'un `BadgeId` vaut `0`, `BadgeService:AwardBadge` est ignoré sans erreur tout en traçant `profile.UnlockedBadges` et en synchronisant rétroactivement dès que l'ID est rempli.)*

### D. Groupe Roblox, Événement de Lancement & Admins (`src/shared/Config.luau`)
| Paramètre | Valeur actuelle | Action avant publication |
| --- | --- | --- |
| `Config.Launch.RobloxGroupId` | `0` | Renseigner l'ID de ton groupe Roblox (active automatiquement `+10 %` Chance permanent + `500 Stardust` de bienvenue) |
| `Config.Launch.LaunchEventActive` | `true` | Laisser à `true` pour la Semaine de Lancement (`x1.5` Stardust global), passer à `false` après l'event |
| `Config.AdminUserIds` | `{}` | Optionnel : ton compte créateur (`game.CreatorId`) et Studio sont déjà autorisés ; ajoute ici les UserIds d'éventuels co-admins / modérateurs |

---

## 3. Assets Audio à remplir (`src/client/Modules/SoundIds.luau` — 22 slots vides)

Les 22 slots ci-dessous valent actuellement `""` (silencieusement ignorés tant qu'ils sont vides, donc 0 erreur). Remplis-les avec tes `rbxassetid://...` (les 9 autres SFX UI utilisent déjà des sons Roblox intégrés `rbxasset://sounds/...` que tu peux aussi remplacer à terme) :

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

## 4. Modèles 3D Blender & Auto-mount (`ReplicatedStorage.AstreiaAssets`)

Le pipeline `AssetModels.TryCloneImported` détecte automatiquement tout `Model` (ou `BasePart`) placé dans un dossier **`ReplicatedStorage.AstreiaAssets`** créé dans Roblox Studio (recherche récursive ; repli automatique sur la géométrie procédurale pour tout modèle absent).

### A. 6 modèles Blender `.fbx` existants dans `assets/blender/export/`
Prêts pour **View -> Asset Manager -> Bulk Import** dans Roblox Studio, puis à placer dans `ReplicatedStorage.AstreiaAssets` en conservant exactement leur nom :
1. `AstreiaCompanion.fbx` -> `AstreiaCompanion` *(compagnon générique de repli)*
2. `AstreiaLantern.fbx` -> `AstreiaLantern` *(lanterne d'équipement)*
3. `AstreiaNet_T1_Osier.fbx` -> `AstreiaNet_T1_Osier` *(filet Tier 1 — `StarterNet`)*
4. `AstreiaNet_T2_Soie.fbx` -> `AstreiaNet_T2_Soie` *(filet Tier 2 — `SilkweaveNet`)*
5. `AstreiaNet_T3_Aurore.fbx` -> `AstreiaNet_T3_Aurore` *(filets Tier 3/4 — `AuroraNet` & `AstreiaNet`)*
6. `AstreiaTelescope.fbx` -> `AstreiaTelescope` *(télescope de l'Observatoire, tagué `AstreiaTelescope`)*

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

### C. POIs 3D optionnels (`AstreiaForgeAnvil` & `AstreiaRitualAltar`) & Map (`src/world/`)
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
