# ASTREIA — Checklist de Mise en Production Roblox (V5 Launch-Ready)

Ce guide centralise **tous les identifiants, badges, assets audio/3D et vérifications** restants à remplir avant la publication publique sur Roblox (**Arch Linux + Vinegar + Rojo**).

> **Vérification automatique en 1 commande :**
> ```bash
> ./scripts/prelaunch-audit.sh          # Vérifie JSON, build Rojo, 53 remotes, casts Luau, glyphes & liste les TODOs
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

## 2. IDs à remplir dans `src/shared/Config.luau`

### A. Gamepasses (`Config.Gamepasses` — 4 IDs renseignés)
Créés sur l'univers `10780111314` (en vente, icônes dans `assets/icons/`) :

| Clé (`Key`) | Champ à remplir | Nom affiché | Prix conseillé | Effet serveur |
| --- | --- | --- | --- | --- |
| `DoubleLuck` | `2104774267` | Chance x2 | 249 R$ | Multiplicateur `x2.0` Chance (captures + Gacha) |
| `VIPGolden` | `2104966276` | VIP • Gardien Doré | 399 R$ | `x1.25` Chance, `+25` slots sac, titre *Gardien Doré* |
| `ExtraStorage50` | `2104696267` | Sac Stellaire +50 | 149 R$ | `+50` slots d'inventaire (cumulable VIP -> 275) |
| `AutoRollGacha` | `2105278260` | Auto-Roll Gacha | 199 R$ | Débloque le mode Auto-Roll Gacha continu |

### B. Developer Products (`Config.DevProducts` — 5 IDs renseignés)
Créés sur l'univers `10780111314` (en vente, icônes dans `assets/icons/`) :

| Clé (`Key`) | Champ à remplir | Nom affiché | Prix conseillé | Effet serveur |
| --- | --- | --- | --- | --- |
| `ServerMeteorShower` | `3737906847` | Pluie de Météores (Serveur) | 99 R$ | Déclenche/met en file `MeteorShower` + Bénédiction Partagée + 1 tirage offert |
| `ServerAuroraBorealis` | `3737906858` | Aurore Boréale (Serveur) | 149 R$ | Déclenche/met en file `AuroraBorealis` + Bénédiction Partagée + 1 tirage offert |
| `ServerBloodMoon` | `3737906870` | Lune de Sang (Serveur) | 249 R$ | Déclenche/met en file `BloodMoon` + Bénédiction Partagée + 2 tirages offerts |
| `StardustPouchSmall` | `3737906882` | Bourse de Stardust (1 500) | 79 R$ | `+1 500` Stardust immédiats |
| `StardustPouchLarge` | `3737906889` | Coffre de Stardust (5 000) | 199 R$ | `+5 000` Stardust immédiats |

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

## 3. Assets Audio (`src/client/Modules/SoundIds.luau` — 31 slots remplis)

Les 31 slots sont remplis avec des sons gratuits du Creator Store issus du catalogue sous licence Roblox (musiques `APMOfficial`, effets `ProSoundEffects`) : aucun upload n'est nécessaire. Le nom de chaque asset est en commentaire dans `SoundIds.luau` pour l'écouter ou le remplacer depuis la Toolbox. Roblox ne normalise pas le volume : mesure un son de remplacement avant de l'intégrer, et ajuste `SoundIds.MusicVolume` pour une musique plus forte que les autres. Rôle des 22 slots qui étaient vides :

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

## 4. Modèles 3D Blender & Map (`assets/blender/export/` & `src/world/`)

- **6 modèles Blender `.fbx`** importés (approuvés) et rangés dans `ReplicatedStorage.AstreiaMeshes` de la place publiée :
  1. `AstreiaCompanion` — asset `73776198514577`
  2. `AstreiaLantern` — asset `87967941535297` (pivot déplacé à l'anneau du haut dans la place)
  3. `AstreiaNet_T1_Osier` — asset `124112387655924`
  4. `AstreiaNet_T2_Soie` — asset `124337391632346`
  5. `AstreiaNet_T3_Aurore` — asset `110114913219080`
  6. `AstreiaTelescope` — asset `136183033309682`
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

## 6. Commandes de Test Studio V3/V4 & Clips TikTok (`AdminCommands.server.luau`)

### Test rapide V3/V4 dans Roblox Studio (`Play Solo`)
Exclusivement actif en Studio (`RunService:IsStudio()`) :
- `/testv3` *(ou `/testv3 all`)* — Enchaîne automatiquement :
  1. Reset du **Daily Login 7J** (réclamable immédiatement),
  2. Déclenchement de la **cinématique Mythique** (`AstreiaHeart Celestial`),
  3. Ouverture après 3 s d'un **échange simulé** avec `Orin (Bot Test)` (offre `BorealShard Prismatic` + `250 Stardust`, répond Prêt/Confirmer automatiquement pour tester le trading en solo).
- `/testv3 trade` — Ouvre directement le trade simulé avec `Orin (Bot Test)`.
- `/testv3 mythic` — Déclenche uniquement la cinématique Mythique + bannière globale.
- `/testv3 daily` — Réinitialise uniquement le timer Daily Login 7J.
- `/testv3 tutorial` — Réinitialise le tutoriel 3 étapes à `0/3`.

### Tester les auras sculptées (`/adminaura`)
Réservé au créateur, aux `Config.AdminUserIds` et à Studio. Marche aussi dans le jeu publié ; les autres joueurs voient l'aura de test. Rien n'est écrit dans le profil.
- `/adminaura` — Liste numérotée des auras sculptées (dans le chat).
- `/adminaura 5` ou `/adminaura comet` — Met l'aura par son numéro ou un bout de son nom (un `StarId` marche aussi).
- `/adminaura suivante` / `precedente` — Passe d'une aura à l'autre.
- `/adminaura moment` — Lance le grand moment tout de suite.
- `/adminaura qualite <high|medium|low|auto>` — Force le niveau de qualité (`low` = petit téléphone).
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

- `StudioDevCommands.server.luau` et `/testv3` sont strictement verrouillés sur `RunService:IsStudio()`.
- Tous les **53 remotes** (`32 RemoteFunctions` + `21 RemoteEvents`) sont protégés côté serveur par `SecurityGuard` (rate-limiting global & par remote, validation stricte de types/longueurs/distances/durées) et par l'autorité serveur complète.
- Le Trading (`TradeManager.server.luau`) verrouille les items pendant l'échange, impose une double validation avec délai de sécurité de 2 s, effectue un swap atomique synchrone et force une double sauvegarde immédiate (`[ASTREIA.TradeAudit]`).
