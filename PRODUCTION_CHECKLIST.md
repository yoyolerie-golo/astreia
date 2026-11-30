# ASTREIA — Checklist de Mise en Production Roblox (V2 Launch-Ready)

Ce guide résume les étapes finales pour passer du développement local (**Arch Linux + Vinegar + Rojo**) à un lancement public sur Roblox.

---

## 1. Publication & DataStores Persistants (Obligatoire)
En place locale non publiée, tous les DataStores basculent automatiquement en **mode mémoire Studio** (0 crash). Pour activer la vraie persistance :
1. Compile si besoin : `./scripts/build.sh` (ou synchronise via `./scripts/dev.sh` + Rojo Connect).
2. Dans Roblox Studio : **File -> Publish to Roblox...** (crée l'expérience **ASTREIA**).
3. Ouvre **Game Settings -> Security** -> active **Enable Studio Access to API Services**.
4. Les **7 DataStores / OrderedDataStores** suivants s'activent automatiquement :
   - `ASTREIA_PlayerData_v1` — Profils joueurs (Schema v2, verrou de session, migration v1 -> v2)
   - `ASTREIA_TopStardust_v1` — `OrderedDataStore` (Top Stardust)
   - `ASTREIA_TopRarities_v1` — `OrderedDataStore` (Top Raretés)
   - `ASTREIA_TopIndex_v1` — `OrderedDataStore` (Top Index)
   - `ASTREIA_DailyRewards_v1` — Série quotidienne 7 jours (Coffre du Sanctuaire)
   - `ASTREIA_Receipts_v1` — Idempotence `MarketplaceService.ProcessReceipt`
   - `ASTREIA_RedeemedCodes_v1` — Codes promo utilisés (1 fois par joueur)

---

## 2. Configurer les IDs Robux (Gamepasses & Developer Products)
Crée tes Gamepasses et Developer Products sur le **Creator Dashboard** de ton expérience, puis renseigne leurs vrais IDs numériques dans `src/shared/Config.luau` :

### Gamepasses (`Config.Gamepasses`)
| Clé (`Key`) | Nom | Prix conseillé | Effet |
| --- | --- | --- | --- |
| `DoubleLuck` | Chance x2 | 249 R$ | Multiplicateur `x2.0` Chance |
| `VIPGolden` | VIP • Gardien Doré | 399 R$ | `x1.25` Chance, `+25` slots sac, titre *Gardien Doré* |
| `ExtraStorage50` | Sac Stellaire +50 | 149 R$ | `+50` slots d'inventaire (cumulable VIP -> 275) |
| `AutoRollGacha` | Auto-Roll Gacha | 199 R$ | Débloque le mode Auto-Roll Gacha |

### Developer Products (`Config.DevProducts`)
| Clé (`Key`) | Nom | Prix conseillé | Effet |
| --- | --- | --- | --- |
| `ServerMeteorShower` | Pluie de Météores (Serveur) | 99 R$ | Déclenche/met en file `MeteorShower` + Bénédiction Partagée + 1 tirage offert |
| `ServerAuroraBorealis` | Aurore Boréale (Serveur) | 149 R$ | Déclenche/met en file `AuroraBorealis` + Bénédiction Partagée + 1 tirage offert |
| `ServerBloodMoon` | Lune de Sang (Serveur) | 249 R$ | Déclenche/met en file `BloodMoon` + Bénédiction Partagée + 2 tirages offerts |
| `StardustPouchSmall` | Bourse de Stardust | 79 R$ | `+1 500` Stardust |
| `StardustPouchLarge` | Coffre de Stardust | 199 R$ | `+5 000` Stardust |

*(Tant qu'un ID reste à `0`, le serveur retourne proprement `ERR_PRODUCT_NOT_CONFIGURED` et le client affiche « Bientôt disponible ».)*

---

## 3. Assets Audio & Modèles Blender (3D)
- **Audio** : remplis tes `rbxassetid://...` (musiques par météo, ambiances vent/carillons, SFX) dans `src/client/Modules/SoundIds.luau` (géré par Claude Code).
- **Modèles Blender `.fbx`** : dans Roblox Studio -> **View -> Asset Manager -> Bulk Import** -> importe les 6 `.fbx` depuis `assets/blender/export/`.
- **Map 3D (`src/world/`)** : mappée automatiquement sur `ReplicatedStorage.AstreiaWorld` via `default.project.json` et construite au démarrage par `StarSpawner.server.luau` si `Workspace.FloatingIslands` est vide.

---

## 4. Codes Promotionnels & Analytics de Lancement
- **Codes promo actifs** dans `Config.PromoCodes` (testables dès maintenant dans le chat via `/code ASTREIA2026` ou via `RequestRedeemCode`) :
  - `ASTREIA2026` (`+500 Stardust`)
  - `TWILIGHT` (`+300 Stardust`)
  - `STARWATCHER` (`+250 Stardust`)
  - `METEOR` (`+400 Stardust`)
- **Analytics Roblox (`AnalyticsTracker.server.luau`)** : enregistre automatiquement les 7 étapes d'onboarding (`Joined` -> `FirstStarCaught` -> `FirstStarSold` -> `FirstGachaRoll` -> `FirstEquipmentPurchased` -> `FirstDailyQuestClaimed` -> `FirstIndexMilestoneClaimed`) dans `AnalyticsService` dès que l'expérience est publiée.

---

## 5. Sécurité & Anti-Cheat Production
- `StudioDevCommands.server.luau` est strictement désactivé hors Studio (`if not RunService:IsStudio() then return end`).
- Tous les **43 remotes** sont protégés côté serveur par `SecurityGuard` (rate-limiting burst global & par remote, validation stricte de types/longueurs/distances/durées) et par l'autorité serveur complète.
- Le Trading (`TradeManager.server.luau`) verrouille les items pendant l'échange, impose une double validation avec délai de 2 s, effectue un swap atomique synchrone et force une double sauvegarde immédiate (`[ASTREIA.TradeAudit]`).

---

## 6. Commandes Admin & Clips TikTok (`AdminCommands.server.luau`)
Actives en Studio **et en serveur live** exclusivement pour **le créateur de la place** (`game.CreatorId`) et les UserIds ajoutés dans `Config.AdminUserIds` (`src/shared/Config.luau`) :
- `/admindrop AstreiaHeart Celestial Gacha` — Déclenche la vraie cinématique Mythique + bannière globale sur commande.
- `/adminweather BloodMoon` (ou `AuroraBorealis`, `MeteorShower`, `TwilightCalm`) — Change immédiatement le ciel pour un plan vidéo.
- `/adminburst 10` — Fait pleuvoir jusqu'à 12 étoiles rares autour de toi d'un coup.
- `/admincomet SanctuaryIsle` — Fait tomber une Comète d'Astreia géante immédiatement.
- `/adminstardust 50000` — Crédite des Stardust instantanément.
- `/adminboost 3 300` — Applique un boost temporaire (`x3` Chance pendant 5 min).
- `/admintp CelestialSpire` — Téléportation instantanée entre les 3 îles.
- `/adminperf` — Lance un balayage d'orphelins et affiche les métriques serveur dans l'Output.
