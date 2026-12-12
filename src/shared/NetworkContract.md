# ASTREIA — Contrat Réseau Officiel (`NetworkContract.md`)

> **Public cible :** Claude Code (développement exclusif dans `src/client/`) et Antigravity (développement serveur dans `src/server/`).
> **Source de vérité :** Ce document est strictement synchronisé avec [`default.project.json`](../../default.project.json), [`Types.luau`](./Types.luau), [`Config.luau`](./Config.luau) et [`Remotes.luau`](./Remotes.luau).

---

## 1. Hiérarchie Rojo & `ReplicatedStorage`

Tous les modules partagés et tous les Remotes sont créés automatiquement par Rojo (`default.project.json`). **Aucune création dynamique de Remote n'est nécessaire au runtime** (zéro race condition).

```text
ReplicatedStorage
├── Shared                         # -> src/shared/
│   ├── Types                      # ModuleScript (--!strict)
│   ├── Config                     # ModuleScript (--!strict, table.freeze profond)
│   └── Remotes                    # ModuleScript (--!strict, registre + getters typés)
├── AstreiaWorld                   # -> src/world/ (optionnel : Rojo 7.4+ "$path": { "optional": "src/world" })
└── Remotes                        # Folder (34 RemoteFunctions + 25 RemoteEvents = 59 Remotes)
    ├── [RemoteFunction] GetPlayerProfile
    ├── [RemoteFunction] GetWorldState
    ├── [RemoteFunction] RequestCatchStart
    ├── [RemoteFunction] RequestCatchComplete
    ├── [RemoteFunction] RequestGachaRoll
    ├── [RemoteFunction] RequestBuyEquipment
    ├── [RemoteFunction] RequestEquipItem
    ├── [RemoteFunction] RequestEquipAura
    ├── [RemoteFunction] RequestSellStars
    ├── [RemoteFunction] RequestToggleStarLock
    ├── [RemoteFunction] RequestClaimDailyQuest
    ├── [RemoteFunction] RequestClaimIndexMilestone
    ├── [RemoteFunction] RequestEquipTitle
    ├── [RemoteFunction] RequestEquipCompanion
    ├── [RemoteFunction] GetLeaderboards
    ├── [RemoteFunction] GetSocialRoster
    ├── [RemoteFunction] GetMonetizationState
    ├── [RemoteFunction] RequestPromptPurchase
    ├── [RemoteFunction] RequestRedeemCode
    ├── [RemoteFunction] GetDailyLoginState
    ├── [RemoteFunction] RequestClaimDailyLogin
    ├── [RemoteFunction] RequestTradeInvite
    ├── [RemoteFunction] RequestTradeRespond
    ├── [RemoteFunction] RequestTradeUpdateOffer
    ├── [RemoteFunction] RequestTradeSetReady
    ├── [RemoteFunction] RequestTradeConfirm
    ├── [RemoteFunction] RequestTradeCancel
    ├── [RemoteFunction] GetTutorialState
    ├── [RemoteFunction] RequestSkipTutorial
    ├── [RemoteFunction] GetForgeCatalog
    ├── [RemoteFunction] RequestForgeCraft
    ├── [RemoteFunction] GetRitualState
    ├── [RemoteFunction] RequestAfkTeleport
    ├── [RemoteFunction] GetPlayerInspect
    ├── [RemoteFunction] RequestEquipCelestialAura
    ├── [RemoteFunction] RequestAdminAction
    ├── [RemoteEvent]    ProfileUpdated
    ├── [RemoteEvent]    StarSpawned
    ├── [RemoteEvent]    StarDespawned
    ├── [RemoteEvent]    WeatherChanged
    ├── [RemoteEvent]    RareDiscoveryAnnounced
    ├── [RemoteEvent]    PlayerAuraChanged
    ├── [RemoteEvent]    CatchCancelled
    ├── [RemoteEvent]    DailyQuestUpdated
    ├── [RemoteEvent]    IndexMilestoneUnlocked
    ├── [RemoteEvent]    PlayerTitleChanged
    ├── [RemoteEvent]    PlayerCompanionChanged
    ├── [RemoteEvent]    GlobalAnnouncement
    ├── [RemoteEvent]    MonetizationUpdated
    ├── [RemoteEvent]    ActiveBoostsUpdated
    ├── [RemoteEvent]    TradeInviteReceived
    ├── [RemoteEvent]    TradeStateChanged
    ├── [RemoteEvent]    TutorialUpdated
    ├── [RemoteEvent]    ForgeCompleted
    ├── [RemoteEvent]    AfkRewardTick
    ├── [RemoteEvent]    RitualStateChanged
    ├── [RemoteEvent]    BadgeUnlocked
    ├── [RemoteEvent]    RequestMarkIntroSeen
    ├── [RemoteEvent]    RequestSetEmote
    ├── [RemoteEvent]    PlayerEmoteChanged
    ├── [RemoteEvent]    PodiumUpdated
    └── [RemoteEvent]    AuraUnlocked

Workspace
├── FloatingIslands                # Folder (modèles d'îles créés dans Studio)
└── SpawnedStars                   # Folder (ancres/instances d'étoiles générées par le serveur)
```

---

## 2. Règles d'import des modules partagés côté Client

Dans `src/client/`, importe toujours les modules partagés via `ReplicatedStorage:WaitForChild("Shared")` et accède aux remotes via `Remotes.GetFunction(...)` / `Remotes.GetEvent(...)` (ou `GetAllFunctions()` / `GetAllEvents()`).

```luau
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Types = require(Shared:WaitForChild("Types"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local GetPlayerProfile = Remotes.GetFunction("GetPlayerProfile")
local ProfileUpdated = Remotes.GetEvent("ProfileUpdated")
```

> **Interdiction :** Ne jamais modifier les tables retournées par `Config` (elles sont gelées récursivement via `table.freeze`). Ne jamais faire `FindFirstChild` sans vérifier ou utiliser `Remotes.GetFunction`/`GetEvent`.

---

## 3. Enveloppe de réponse standardisée (`ApiResponse<T>`)

**Toutes** les `RemoteFunction` retournent systématiquement une table conforme à `Types.ApiResponse<T>` :

```luau
export type ApiResponse<T> = {
	ok: boolean,
	data: T?,
	errorCode: ErrorCode?,
	message: string?,
}
```

- Si `ok == true` : `data` contient le résultat typé `T`, `errorCode` est `nil`.
- Si `ok == false` : `data` est `nil`, `errorCode` contient l'un des codes standardisés `ERR_*` (voir Section 5) et `message` fournit un texte lisible en français exploitable directement pour un toast UI.

---

## 4. Spécification complète des Remotes

### Domaine A — Profil Joueur & État Initial du Monde

#### A1. `GetPlayerProfile`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.PlayerProfile>` (**Schema v3** : `Config.Gameplay.SchemaVersion = 3`)
  ```luau
  {
      SchemaVersion: number,                                        -- 3 (V3 Phase 7)
      Stardust: number,
      PityCounter: number,
      HardPityCounter: number,
      EquippedAura: Types.StarId?,
      EquippedCompanion: Types.StarId?,                             -- compagnon étoile orbital équipé (V2 Phase 5, optionnel) ou nil
      UnlockedAuras: { [Types.StarId]: number },
      DiscoveredMutations: { [Types.MutationId]: number },
      StarInventory: { Types.CaughtStarEntry },
      Equipment: Types.PlayerEquipmentState,
      Stats: Types.PlayerStats,
      -- Champs ajoutés en Schema v2 (100 % rétrocompatibles avec V1) :
      EquippedTitle: Types.TitleId?,                                -- titre équipé (ex: "NoviceWatcher") ou nil
      UnlockedTitles: { [Types.TitleId]: boolean },                 -- titres débloqués par le joueur
      ClaimedIndexMilestones: { [Types.IndexMilestoneId]: boolean }, -- paliers Codex réclamés ("Index25" | "Index50" | "Index100")
      DailyQuests: Types.PlayerDailyQuestState,                     -- { DayKey: string, Quests: { DailyQuestProgress }, AllCompletedBonusClaimed: boolean }
      -- Champs ajoutés en Schema v3 (100 % rétrocompatibles avec V1/V2) :
      RedeemedCodes: { [string]: boolean },                         -- codes promo déjà utilisés (clés en MAJUSCULES)
      DailyLogin: Types.PlayerDailyLoginState,                      -- { LastClaimAt: number, StreakDay: number, TotalClaims: number }
      ActiveBoosts: { Types.ActiveBoostEntry },                     -- boosts temporaires actifs ({ Id, Label, LuckMultiplier, MutationBonus, ExpiresAt })
      GroupWelcomeClaimed: boolean?,                                -- true une fois le bonus de bienvenue Groupe Roblox (+500 Stardust) crédité (V3 Phase 8, optionnel)
      -- Champ ajouté en V4 Phase 10 (100 % rétrocompatible, optionnel) :
      Tutorial: Types.PlayerTutorialState?,                         -- { Steps: { [TutorialStepId]: boolean }, Completed: boolean, Skipped: boolean, RewardClaimed: boolean }
      -- Champ ajouté en V5 Phase 13 (100 % rétrocompatible, optionnel) :
      UnlockedBadges: { [Types.BadgeKey]: boolean }?,               -- badges Roblox débloqués par le joueur
      -- Champ ajouté en V6 Phase 1 (100 % rétrocompatible, optionnel) :
      IntroSeen: boolean?,                                          -- true une fois l'intro cinématique vue (migration douce : true si TotalStarsCaught > 0 ou TotalGachaRolls > 0)
      -- Champ planifié en V7 Phase 4 (100 % rétrocompatible, optionnel) :
      FoundLoreFragments: { [Types.LoreFragmentId]: boolean }?,     -- fragments d'histoire découverts ("Lore_01" .. "Lore_10")
  }
  ```
- **Validation & Cooldown :** Attend jusqu'à 10 s que le DataStore termine le chargement au join ; retourne `ERR_PROFILE_NOT_LOADED` sinon. Cooldown : `1.0 s`.
- **Exemple client :**
```luau
local res = Remotes.GetFunction("GetPlayerProfile"):InvokeServer() :: Types.ApiResponse<Types.PlayerProfile>
if res.ok and res.data then
	local profile = res.data
	print("Stardust:", profile.Stardust, "Filet:", profile.Equipment.EquippedNet, "Titre:", profile.EquippedTitle)
end
```

#### A2. `GetWorldState`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.WorldStateData>`
  ```luau
  {
      ServerTime: number,                -- workspace:GetServerTimeNow()
      Weather: Types.WeatherState,       -- météo globale active
      ActiveStars: { Types.ActiveStarData }, -- étoiles déjà présentes sur les îles
  }
  ```
- **Validation & Cooldown :** Cooldown `1.0 s`. À appeler une fois au démarrage pour éviter de manquer les étoiles spawnées avant la connexion du joueur.
- **Exemple client :**
```luau
local worldRes = Remotes.GetFunction("GetWorldState"):InvokeServer() :: Types.ApiResponse<Types.WorldStateData>
if worldRes.ok and worldRes.data then
	-- Appliquer la météo initiale et afficher toutes les étoiles actives
end
```

#### A3. `ProfileUpdated`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)`
- **Payload :** `Types.ProfileUpdatedPayload`
  ```luau
  {
      reason: string,              -- ex: "CatchComplete", "GachaRoll", "BuyEquipment", "SellStars", "AdminGrant"
      profile: Types.PlayerProfile,
  }
  ```
- **Notes :** Émis après toute modification persistante du profil. Le client doit mettre à jour son store UI local depuis cet événement comme source autoritaire.
- **Exemple client :**
```luau
Remotes.GetEvent("ProfileUpdated").OnClientEvent:Connect(function(payload: Types.ProfileUpdatedPayload)
	-- Mettre à jour HUD Stardust, inventaire, équipement, compteur de pity
end)
```

---

### Domaine B — Capture d'Étoiles Filantes

#### B1. `StarSpawned`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.ActiveStarData`
  ```luau
  {
      InstanceId: string,        -- UUID unique de l'instance spawnée
      StarId: Types.StarId,      -- clé dans Config.StarsById
      IslandId: Types.IslandId,  -- clé dans Config.IslandsById
      Position: Vector3,         -- position monde sur l'île flottante
      SpawnedAt: number,         -- server timestamp (s)
      ExpiresAt: number,         -- server timestamp (s)
      IsReserved: boolean,       -- false au spawn
  }
  ```
- **Notes :** Permet au client de jouer la traînée d'étoile filante tombant du ciel vers `Position`, créer les particules/lumières locales et le marqueur d'interaction.
- **Exemple client :**
```luau
Remotes.GetEvent("StarSpawned").OnClientEvent:Connect(function(star: Types.ActiveStarData)
	local cfg = Config.StarsById[star.StarId]
	-- Lancer VFX de chute vers star.Position avec cfg.AuraColor
end)
```

#### B2. `StarDespawned`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.StarDespawnedPayload`
  ```luau
  {
      starInstanceId: string,
      reason: "Caught" | "Expired" | "ServerCleanup",
      caughtByUserId: number?,
  }
  ```
- **Notes :** Si `reason == "Caught"`, le client peut déclencher une animation d'éclatement stellaire vers le joueur `caughtByUserId`. Si `reason == "Expired"`, faire fondre doucement l'étoile.

#### B3. `RequestCatchStart`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.CatchStartPayload`
  ```luau
  {
      starInstanceId: string,
  }
  ```
- **Réponse :** `ApiResponse<Types.CatchSessionData>`
  ```luau
  {
      sessionId: string,
      starInstanceId: string,
      starId: Types.StarId,
      difficulty: number,              -- 0.15 .. 0.95 (depuis Config.StarsById)
      minDuration: number,             -- durée minimale autorisée côté serveur (s)
      maxDuration: number,             -- durée maximale autorisée côté serveur (s)
      effectiveCatchBonus: number,     -- bonus cumulé Net + Lantern (0.0 .. 0.60)
      serverStartTime: number,
      -- Champs additifs V2 (statistiques temps réel des outils équipés) :
      timingZoneBonus: number?,        -- élargissement cumulé de la zone verte (Net + Lantern, 0.0 .. 0.50)
      catchSpeedMultiplier: number?,   -- vitesse cumulée de remplissage (Net * Lantern, 1.0 .. 1.74)
      equippedNet: Types.EquipmentId?, -- filet actif pour adapter VFX/animations du mini-jeu
      equippedLantern: Types.EquipmentId?, -- lanterne active pour adapter VFX/animations du mini-jeu
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie que le joueur n'a pas déjà une session de capture active (`ERR_ALREADY_CATCHING`).
  - Vérifie le cooldown `Config.Gameplay.CatchCooldownSeconds` (`1.0 s`) (`ERR_COOLDOWN_ACTIVE`).
  - Vérifie que l'inventaire d'étoiles n'est pas plein (`< Config.Gameplay.MaxInventoryStars`) (`ERR_INVENTORY_FULL`).
  - Vérifie que l'étoile existe encore (`ERR_STAR_NOT_FOUND`) et n'est pas réservée/expirée (`ERR_STAR_UNAVAILABLE`).
  - Vérifie la distance 3D entre le `HumanoidRootPart` du joueur et `star.Position` `<= CatchRange + 4 studs` de tolérance latence (`ERR_OUT_OF_RANGE`).
  - Réserve l'étoile pour le joueur et crée un `sessionId` serveur horodaté.
- **Exemple client :**
```luau
local startRes = Remotes.GetFunction("RequestCatchStart"):InvokeServer({
	starInstanceId = star.InstanceId,
}) :: Types.ApiResponse<Types.CatchSessionData>

if startRes.ok and startRes.data then
	-- Ouvrir le mini-jeu de capture avec startRes.data.difficulty et effectiveCatchBonus
end
```

#### B4. `RequestCatchComplete`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.CatchCompletePayload`
  ```luau
  {
      sessionId: string,
      success: boolean,  -- résultat du mini-jeu côté client
      accuracy: number,  -- précision normalisée dans [0, 1]
  }
  ```
- **Réponse :** `ApiResponse<Types.CatchResultData>`
  ```luau
  {
      caught: boolean,
      starId: Types.StarId,
      mutationId: Types.MutationId?,
      stardustEarned: number,       -- bonus immédiat à la capture (ou 0 si échec)
      entry: Types.CaughtStarEntry?, -- entrée ajoutée au sac d'étoiles si caught == true
      isNewDiscovery: boolean,      -- true si première découverte de cette étoile
      perfectBonusApplied: boolean, -- true si accuracy >= Config.Gameplay.PerfectAccuracyThreshold
      newStardustTotal: number,
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie que `sessionId` existe et appartient au joueur appelant (`ERR_SESSION_NOT_FOUND`).
  - Vérifie que `accuracy` est un nombre fini dans `[0, 1]` (`ERR_INVALID_ACCURACY`).
  - Calcule `elapsed = serverNow - session.serverStartTime`.
  - Si `success == true`, vérifie `elapsed >= session.minDuration - 0.15` (`ERR_INVALID_DURATION` — empêche l'auto-catch instantané) et `elapsed <= session.maxDuration + Config.Gameplay.CatchDurationToleranceSeconds` (`ERR_SESSION_EXPIRED`).
  - Le serveur tire lui-même la mutation (en fonction de la météo active et de l'équipement), calcule la valeur en Stardust, débloque l'aura correspondante dans `UnlockedAuras`, met à jour `ProfileUpdated` et diffuse `StarDespawned` (et `RareDiscoveryAnnounced` si `Legendary` ou `Mythic`).
- **Exemple client :**
```luau
local completeRes = Remotes.GetFunction("RequestCatchComplete"):InvokeServer({
	sessionId = session.sessionId,
	success = true,
	accuracy = 0.94,
}) :: Types.ApiResponse<Types.CatchResultData>
```

#### B5. `CatchCancelled`
- **Type :** `RemoteEvent`
- **Direction :** `Client -> Server`
- **Payload :** `Types.CatchCancelledPayload`
  ```luau
  {
      sessionId: string,
  }
  ```
- **Notes :** À envoyer si le joueur ferme le mini-jeu, meurt ou s'éloigne. Libère immédiatement la réservation de l'étoile côté serveur.

---

### Domaine C — Gacha / Tirages d'Auras & Équipement d'Aura

#### C1. `RequestGachaRoll`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.GachaRollPayload`
  ```luau
  {
      count: number, -- UNIQUEMENT 1 ou 10 (Config.Gacha.MultiRollCount)
  }
  ```
- **Réponse :** `ApiResponse<Types.GachaRollData>`
  ```luau
  {
      results: { Types.GachaRollOutcome },
      stardustSpent: number,        -- 100 (x1) ou 900 (x10)
      stardustRefunded: number,     -- remboursement cumulé des auras doublons
      newStardustTotal: number,
      pityCounter: number,          -- 0 .. 49 (garantit Epic+ à 50)
      hardPityCounter: number,      -- 0 .. 199 (garantit Legendary+ à 200)
  }
  ```
- **Validation serveur & Anti-triche :**
  - `count` doit valoir exactement `1` ou `10` (`ERR_INVALID_COUNT`).
  - Cooldown : `Config.Gacha.RollCooldownSeconds` (`1.2 s`) (`ERR_COOLDOWN_ACTIVE`).
  - Solde `Stardust >= cost` (`ERR_INSUFFICIENT_STARDUST`).
  - Tout le RNG (poids de `Config.Stars`, multiplicateur de chance météo + équipement, mutations, pity `50`, hard pity `200`) est calculé **100 % côté serveur**.
  - Si un tirage donne une aura déjà possédée, le serveur rembourse `math.floor(BaseStardust * DuplicateAuraStardustRefundRatio)`.
  - Déclenche `RareDiscoveryAnnounced` si au moins un tirage est `Legendary` ou `Mythic`.
- **Exemple client :**
```luau
local rollRes = Remotes.GetFunction("RequestGachaRoll"):InvokeServer({
	count = 10,
}) :: Types.ApiResponse<Types.GachaRollData>

if rollRes.ok and rollRes.data then
	-- Jouer l'animation de tirage pour chaque outcome dans rollRes.data.results
end
```

#### C2. `RequestEquipAura`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.EquipAuraPayload`
  ```luau
  {
      starId: Types.StarId?, -- nil pour déséquiper l'aura active
  }
  ```
- **Réponse :** `ApiResponse<Types.EquipAuraResultData>` (`{ equippedAura: Types.StarId? }`)
- **Validation serveur :** Si `starId ~= nil`, vérifie son existence dans `Config.StarsById` (`ERR_INVALID_AURA`) et sa possession dans `profile.UnlockedAuras[starId]` (`ERR_NOT_OWNED`). Cooldown `0.5 s`. Diffuse ensuite `PlayerAuraChanged` à tous les clients et met à jour l'attribut `EquippedAura` sur l'instance `Player`.

#### C3. `PlayerAuraChanged`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.PlayerAuraChangedPayload`
  ```luau
  {
      userId: number,
      auraStarId: Types.StarId?, -- nil si déséquipée
  }
  ```
- **Notes :** Le client écoute cet événement (et lit l'attribut `Player:GetAttribute("EquippedAura")` à l'apparition d'un personnage) pour attacher les VFX 3D de l'aura correspondante.

#### C4. `RareDiscoveryAnnounced`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.RareDiscoveryPayload`
  ```luau
  {
      userId: number,
      displayName: string,
      starId: Types.StarId,
      rarity: Types.RarityId,
      mutationId: Types.MutationId?,
      source: "Catch" | "Gacha",
  }
  ```
- **Notes :** Diffusé globalement à tous les joueurs du serveur pour toute étoile `Legendary` ou `Mythic` (ou toute mutation `Celestial`). Parfait pour une bannière céleste cozy et un carillon global.

---

### Domaine D — Boutique, Équipements & Sac d'Étoiles

#### D1. `RequestBuyEquipment`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.BuyEquipmentPayload` (`{ equipmentId: Types.EquipmentId }`)
- **Réponse :** `ApiResponse<Types.BuyEquipmentResultData>`
  ```luau
  {
      equipmentId: Types.EquipmentId,
      category: Types.EquipmentCategory, -- "Net" | "Lantern"
      stardustSpent: number,
      newStardustTotal: number,
      autoEquipped: boolean,             -- true : équipé automatiquement à l'achat
  }
  ```
- **Validation serveur :** Vérifie `Config.EquipmentById[equipmentId]` (`ERR_INVALID_EQUIPMENT`), non déjà possédé (`ERR_ALREADY_OWNED`), `Stardust >= Cost` (`ERR_INSUFFICIENT_STARDUST`). Cooldown `0.5 s`.

#### D2. `RequestEquipItem`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.EquipItemPayload`
  ```luau
  {
      category: "Net" | "Lantern",
      equipmentId: Types.EquipmentId,
  }
  ```
- **Réponse :** `ApiResponse<Types.EquipItemResultData>`
- **Validation serveur :** Vérifie cohérence `equipment.Category == category` (`ERR_INVALID_EQUIPMENT`) et possession (`ERR_NOT_OWNED`). Cooldown `0.4 s`. Met à jour les attributs `EquippedNet` / `EquippedLantern` sur `Player`.

#### D3. `RequestSellStars`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.SellStarsPayload`
  ```luau
  {
      entryIds: { string }?,     -- liste précise d'EntryId à vendre
      sellAllUnlocked: boolean?, -- true pour vendre toutes les étoiles non verrouillées
  }
  ```
- **Réponse :** `ApiResponse<Types.SellStarsResultData>`
  ```luau
  {
      soldCount: number,
      stardustEarned: number,
      newStardustTotal: number,
  }
  ```
- **Validation serveur :** Refuse de vendre une étoile verrouillée (`Locked == true`, retourne `ERR_STAR_LOCKED` si ciblée explicitement). Retourne `ERR_NO_STARS_TO_SELL` si aucune étoile éligible. Cooldown `0.5 s`.

#### D4. `RequestToggleStarLock`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.ToggleStarLockPayload` (`{ entryId: string, locked: boolean }`)
- **Réponse :** `ApiResponse<Types.ToggleStarLockResultData>` (`{ entryId: string, locked: boolean }`)
- **Validation serveur :** Vérifie que `entryId` existe dans `profile.StarInventory` (`ERR_STAR_NOT_FOUND`). Cooldown `0.25 s`.

---

### Domaine E — Météo & Événements Globaux

#### E1. `WeatherChanged`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.WeatherState`
  ```luau
  {
      WeatherId: Types.WeatherId, -- "TwilightCalm" | "MeteorShower" | "AuroraBorealis" | "BloodMoon"
      StartedAt: number,          -- server timestamp (s)
      EndsAt: number,             -- server timestamp (s)
      LuckMultiplier: number,
      SpawnRateMultiplier: number,
      MutationMultiplier: number,
  }
  ```
- **Notes :** Émis à chaque transition météo du serveur. Le client peut lire `Config.WeathersById[state.WeatherId]` pour obtenir `DisplayName`, `AtmosphereColor`, `AmbientColor`, `Description` et interpoler doucement `Lighting` / `Atmosphere` / effets de ciel.

---

### Domaine F — Quêtes Journalières, Paliers d'Index & Titres (V2)

#### F1. `RequestClaimDailyQuest`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.ClaimDailyQuestPayload`
  ```luau
  {
      questId: string?,       -- ID de la quête du jour à réclamer (ex: "DailyCatch5")
      claimAllBonus: boolean?, -- true pour réclamer le bonus global (+500 Stardust) une fois les 3 quêtes terminées
  }
  ```
- **Réponse :** `ApiResponse<Types.ClaimDailyQuestResultData>`
  ```luau
  {
      questId: string?,                     -- quête réclamée (nil si claimAllBonus == true)
      claimedAllBonus: boolean,             -- true si le bonus de complétion totale a été attribué
      stardustEarned: number,               -- Stardust gagnés sur cette réclamation
      newStardustTotal: number,             -- nouveau solde total de Stardust
      dailyQuests: Types.PlayerDailyQuestState, -- état mis à jour des quêtes journalières
  }
  ```
- **Validation serveur & Anti-triche :**
  - Si `claimAllBonus == true` : vérifie que toutes les quêtes du jour (`Config.Gameplay.DailyQuestsPerDay = 3`) ont atteint `Progress >= Target` (`ERR_QUEST_INCOMPLETE`) et que `AllCompletedBonusClaimed == false` (`ERR_QUEST_ALREADY_CLAIMED`). Attribue `Config.Gameplay.DailyAllCompletedBonusStardust` (`500`).
  - Sinon, vérifie que `questId` fait partie des quêtes actives du jour (`ERR_QUEST_NOT_FOUND`), que `Progress >= Target` (`ERR_QUEST_INCOMPLETE`) et que `Claimed == false` (`ERR_QUEST_ALREADY_CLAIMED`).
  - Cooldown : `0.5 s`. Émet `ProfileUpdated` (`reason = "ClaimDailyQuest"`) et `DailyQuestUpdated`.
- **Exemple client :**
```luau
local claimRes = Remotes.GetFunction("RequestClaimDailyQuest"):InvokeServer({
	questId = "DailyCatch5",
}) :: Types.ApiResponse<Types.ClaimDailyQuestResultData>

if claimRes.ok and claimRes.data then
	print("Récompense quête :", claimRes.data.stardustEarned)
end
```

#### F2. `RequestClaimIndexMilestone`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.ClaimIndexMilestonePayload`
  ```luau
  {
      milestoneId: Types.IndexMilestoneId, -- "Index25" | "Index50" | "Index100"
  }
  ```
- **Réponse :** `ApiResponse<Types.ClaimIndexMilestoneResultData>`
  ```luau
  {
      milestoneId: Types.IndexMilestoneId,
      stardustEarned: number,       -- 350 / 1000 / 3500 selon Config.IndexMilestonesById
      unlockedTitleId: Types.TitleId, -- "TwilightObserver" | "AstralCartographer" | "CelestialArchivist"
      newStardustTotal: number,
      luckMultiplier: number,       -- 1.10 / 1.25 / 1.50 (bonus permanent actif)
      mutationBonus: number,        -- 0.0 / 0.08 / 0.20 (bonus permanent actif)
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie que `milestoneId` existe dans `Config.IndexMilestonesById` (`ERR_MILESTONE_NOT_FOUND`).
  - Vérifie que le nombre d'étoiles distinctes découvertes dans `profile.UnlockedAuras` est `>= milestone.RequiredStars` (`3`, `5` ou `10`) (`ERR_MILESTONE_LOCKED`).
  - Vérifie que `profile.ClaimedIndexMilestones[milestoneId]` n'est pas déjà `true` (`ERR_MILESTONE_ALREADY_CLAIMED`).
  - Crédite `RewardStardust`, débloque `RewardTitleId` dans `profile.UnlockedTitles`, met à jour les attributs Codex du joueur et émet `ProfileUpdated` (`reason = "ClaimIndexMilestone"`). Cooldown : `0.5 s`.
- **Exemple client :**
```luau
local msRes = Remotes.GetFunction("RequestClaimIndexMilestone"):InvokeServer({
	milestoneId = "Index25",
}) :: Types.ApiResponse<Types.ClaimIndexMilestoneResultData>
```

#### F3. `RequestEquipTitle`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.EquipTitlePayload`
  ```luau
  {
      titleId: Types.TitleId?, -- nil pour retirer le titre affiché au-dessus du personnage
  }
  ```
- **Réponse :** `ApiResponse<Types.EquipTitleResultData>` (`{ equippedTitle: Types.TitleId? }`)
- **Validation serveur :**
  - Si `titleId ~= nil`, vérifie son existence dans `Config.TitlesById` (`ERR_INVALID_TITLE`) et sa possession dans `profile.UnlockedTitles[titleId]` (`ERR_NOT_OWNED`).
  - Met à jour `profile.EquippedTitle`, l'attribut `EquippedTitle` sur `Player`, émet `ProfileUpdated` (`reason = "EquipTitle"`) et diffuse `PlayerTitleChanged` à tous les clients. Cooldown : `0.4 s`.
- **Exemple client :**
```luau
local titleRes = Remotes.GetFunction("RequestEquipTitle"):InvokeServer({
	titleId = "AstralCartographer",
}) :: Types.ApiResponse<Types.EquipTitleResultData>
```

#### F4. `DailyQuestUpdated`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)`
- **Payload :** `Types.DailyQuestUpdatedPayload`
  ```luau
  {
      dailyQuests: Types.PlayerDailyQuestState, -- état complet des quêtes du jour
      newlyCompletedQuestIds: { string },       -- IDs des quêtes venant tout juste d'atteindre Target (pour toast/notification)
  }
  ```
- **Notes :** Émis dès qu'une action joueur (capture, capture parfaite, étoile Rare+, étoile mutée, tirage Gacha, récolte de comète) fait progresser au moins une quête journalière, ou lors d'une rotation de jour UTC (`DayKey`).

#### F5. `IndexMilestoneUnlocked`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)`
- **Payload :** `Types.IndexMilestoneUnlockedPayload`
  ```luau
  {
      milestoneId: Types.IndexMilestoneId, -- palier nouvellement éligible à la réclamation
      discoveredCount: number,             -- nombre d'étoiles distinctes découvertes
      totalStars: number,                  -- nombre total d'étoiles dans Config.Stars (10)
  }
  ```
- **Notes :** Émis au joueur dès qu'une nouvelle découverte lui fait franchir le seuil d'un palier du Codex non encore réclamé, afin d'afficher un badge de notification sur le bouton Codex/Index.

#### F6. `PlayerTitleChanged`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.PlayerTitleChangedPayload`
  ```luau
  {
      userId: number,
      titleId: Types.TitleId?, -- nil si le joueur a retiré son titre
  }
  ```
- **Notes :** Diffusé à tous les clients lorsqu'un joueur équipe ou retire un titre. Le client lit `Config.TitlesById[payload.titleId]` (ainsi que `player:GetAttribute("EquippedTitle")` au chargement initial) pour afficher/mettre à jour le `BillboardGui` au-dessus de la tête du personnage.

---

### Domaine G — Social, Flex, Leaderboards & Annonces Globales (V2 Phase 5)

#### G1. `RequestEquipCompanion`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.EquipCompanionPayload`
  ```luau
  {
      starId: Types.StarId?, -- nil pour retirer le compagnon étoile orbital actif
  }
  ```
- **Réponse :** `ApiResponse<Types.EquipCompanionResultData>`
  ```luau
  {
      equippedCompanion: Types.StarId?, -- StarId équipé ou nil si déséquipé
  }
  ```
- **Validation serveur & Anti-triche :**
  - Si `starId ~= nil`, vérifie son existence dans `Config.StarsById` (`ERR_INVALID_AURA`) et que le joueur a déjà découvert/débloqué cette étoile dans `profile.UnlockedAuras[starId]` (`ERR_NOT_OWNED`).
  - Cooldown : `0.4 s` (`ERR_COOLDOWN_ACTIVE`).
  - Met à jour `profile.EquippedCompanion`, met à jour l'attribut `EquippedCompanion` sur l'instance `Player` (`string?`), émet `ProfileUpdated` (`reason = "EquipCompanion"`) au joueur et diffuse `PlayerCompanionChanged` à tous les clients.
- **Exemple client :**
```luau
local compRes = Remotes.GetFunction("RequestEquipCompanion"):InvokeServer({
	starId = "AstreiaHeart",
}) :: Types.ApiResponse<Types.EquipCompanionResultData>

if compRes.ok and compRes.data then
	print("Compagnon actif :", compRes.data.equippedCompanion)
end
```

#### G2. `PlayerCompanionChanged`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.PlayerCompanionChangedPayload`
  ```luau
  {
      userId: number,
      companionStarId: Types.StarId?, -- nil si le compagnon est retiré
  }
  ```
- **Notes :** Diffusé à tous les clients lorsqu'un joueur équipe ou retire un compagnon étoile. Le client écoute cet événement (et lit `player:GetAttribute("EquippedCompanion")` ou `GetSocialRoster` à la connexion) pour faire orbiter l'étoile compagnon lumineuse autour de l'épaule du personnage correspondant à `userId`.

#### G3. `GetSocialRoster`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.SocialRosterData>`
  ```luau
  {
      players: {
          {
              userId: number,
              displayName: string,
              auraStarId: Types.StarId?,      -- aura équipée ou nil
              companionStarId: Types.StarId?, -- compagnon orbital équipé ou nil
              titleId: Types.TitleId?,        -- titre équipé ou nil
              discoveredCount: number,        -- nombre d'étoiles distinctes découvertes dans le Codex
              bestRarityOrder: number,        -- meilleure rareté atteinte (1 = Common .. 6 = Mythic)
          }
      },
  }
  ```
- **Validation & Cooldown :** Cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`). Retourne un instantané autoritaire de tous les joueurs actuellement connectés sur le serveur (pratique pour hydrater d'un coup les badges/auras/compagnons/titres et le panneau Social/Flex).
- **Exemple client :**
```luau
local rosterRes = Remotes.GetFunction("GetSocialRoster"):InvokeServer() :: Types.ApiResponse<Types.SocialRosterData>
if rosterRes.ok and rosterRes.data then
	for _, entry in rosterRes.data.players do
		-- Hydrater aura, compagnon, titre et progression Codex du joueur entry.userId
	end
end
```

#### G4. `GetLeaderboards`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.LeaderboardsSnapshotData>`
  ```luau
  {
      updatedAt: number, -- timestamp serveur du dernier rafraîchissement OrderedDataStore / cache
      stardust: { Types.LeaderboardEntryData }, -- catégorie "Stardust" (TotalStardustEarned)
      rarity: { Types.LeaderboardEntryData },   -- catégorie "Rarity" (meilleure rareté / score rareté)
      index: { Types.LeaderboardEntryData },    -- catégorie "Index" (nombre d'étoiles découvertes)
  }
  ```
  Chaque entrée `Types.LeaderboardEntryData` suit le schéma :
  ```luau
  {
      rank: number,        -- 1 .. N
      userId: number,
      displayName: string,
      score: number,       -- valeur numérique triée décroissante
      label: string,       -- texte formaté prêt pour l'UI (ex: "12 450 ✨", "Mythic", "10/10")
  }
  ```
- **Validation & Cooldown :** Cooldown `2.0 s` (`ERR_COOLDOWN_ACTIVE`). Servi depuis le cache serveur rafraîchi périodiquement depuis les `OrderedDataStore` (avec repli automatique sur les profils actifs du serveur en Studio si les DataStores sont indisponibles).
- **Exemple client :**
```luau
local lbRes = Remotes.GetFunction("GetLeaderboards"):InvokeServer() :: Types.ApiResponse<Types.LeaderboardsSnapshotData>
if lbRes.ok and lbRes.data then
	-- Afficher les onglets "Stardust", "Rarity" et "Index" (Types.LeaderboardCategory)
end
```

#### G5. `GlobalAnnouncement`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.GlobalAnnouncementPayload`
  ```luau
  {
      kind: Types.GlobalAnnouncementKind, -- "MythicDrop" | "LegendaryDrop" | "CelestialMutation" | "IndexComplete" | "CometSpawned" | "WeatherEvent"
      title: string,                      -- titre court de la bannière (ex: "★ DÉCOUVERTE MYTHIQUE ★")
      message: string,                    -- message lisible en français prêt à afficher
      accentColor: Color3,                -- couleur d'accentuation de la bannière/particules
      crossServer: boolean,               -- true si relayé depuis un autre serveur via MessagingService
      userId: number?,                    -- joueur à l'origine de l'exploit (nil pour CometSpawned / WeatherEvent)
      displayName: string?,               -- nom affiché du joueur concerné
      starId: Types.StarId?,              -- étoile concernée si applicable
      mutationId: Types.MutationId?,      -- mutation concernée si applicable (ex: "Celestial")
      rarity: Types.RarityId?,            -- rareté concernée si applicable (ex: "Mythic" | "Legendary")
  }
  ```
- **Notes & Cross-Serveur (`MessagingService`) :**
  - Émis à tous les joueurs du serveur pour les moments majeurs : captures/tirages `Mythic` (`"MythicDrop"`), `Legendary` (`"LegendaryDrop"`), mutations `Celestial` (`"CelestialMutation"`), complétion 100 % du Codex (`"IndexComplete"`), apparition de comète (`"CometSpawned"`) et événements météo majeurs (`"WeatherEvent"`).
  - Les annonces **Mythiques** (`"MythicDrop"`, ainsi que les exploits globaux éligibles) sont publiées sur un topic `MessagingService` afin d'être relayées en temps réel sur **tous les serveurs actifs** avec `crossServer = true` (un identifiant de serveur source empêche tout doublon sur le serveur émetteur).
  - Rétrocompatibilité : `RareDiscoveryAnnounced` reste émis normalement pour les clients V1/V2 existants ; le client Phase 5 peut afficher une bannière céleste unifiée depuis `GlobalAnnouncement` (avec badge « Inter-Serveurs » lorsque `payload.crossServer == true`).
- **Exemple client :**
```luau
Remotes.GetEvent("GlobalAnnouncement").OnClientEvent:Connect(function(payload: Types.GlobalAnnouncementPayload)
	-- Afficher la bannière céleste avec payload.title, payload.message et payload.accentColor
	-- Jouer un carillon spécial si payload.kind == "MythicDrop" ou payload.crossServer == true
end)
```

---

### Domaine H — Monétisation, Gamepasses, DevProducts & Bonus d'Amis (V2 Phase 6)

Les catalogues immuables sont définis dans `Config.Gamepasses` / `Config.GamepassesByKey` (`Types.GamepassKey`) et `Config.DevProducts` / `Config.DevProductsByKey` (`Types.DevProductKey`), et les constantes sociales dans `Config.Social` (`FriendLuckPerFriend = 0.05`, `MaxFriendLuckBonus = 0.20`, `MaxQueuedWeatherEvents = 5`).

- **Gamepasses (`Types.GamepassKey`) :** `"DoubleLuck"` (`249 R$`, chance x2), `"VIPGolden"` (`399 R$`, chance x1,25, +25 slots, titre `"GoldenVIP"`), `"ExtraStorage50"` (`149 R$`, +50 slots), `"AutoRollGacha"` (`199 R$`, débloque l'Auto-Roll Gacha).
- **Developer Products (`Types.DevProductKey`) :** `"ServerMeteorShower"` (`99 R$`, météo `MeteorShower` + 1 tirage gratuit), `"ServerAuroraBorealis"` (`149 R$`, météo `AuroraBorealis` + 1 tirage gratuit), `"ServerBloodMoon"` (`249 R$`, météo `BloodMoon` + 2 tirages gratuits), `"StardustPouchSmall"` (`79 R$`, +1 500 Stardust), `"StardustPouchLarge"` (`199 R$`, +5 000 Stardust).
- Tous les `AssetId` / `ProductId` valent `0` par défaut avant publication Roblox ; tenter un achat sur un produit non configuré (`<= 0`) retourne `ERR_PRODUCT_NOT_CONFIGURED`.

#### H1. `GetMonetizationState`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.PlayerMonetizationState>`
  ```luau
  {
      OwnedGamepasses: { [Types.GamepassKey]: boolean }, -- état de possession par GamepassKey
      EffectiveMaxInventory: number,                     -- capacité effective du sac (200 + bonus VIP/ExtraStorage50)
      GamepassLuckMultiplier: number,                    -- multiplicateur combiné des Gamepasses (DoubleLuck * VIPGolden)
      FriendLuckMultiplier: number,                      -- 1.0 .. 1.20 (+0.05 par ami présent, plafonné à +0.20)
      FriendCountOnServer: number,                       -- nombre d'amis Roblox présents sur ce serveur
      HasAutoRoll: boolean,                              -- true si le Gamepass AutoRollGacha est possédé
      IsVIP: boolean,                                    -- true si le Gamepass VIPGolden est possédé
      QueuedWeatherCount: number,                        -- nombre d'événements météo serveur actuellement en file (0 .. 5)
  }
  ```
- **Validation & Cooldown :** Cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`) et protection anti-spam globale (`ERR_RATE_LIMITED`). Retourne l'état autoritaire synchronisé avec `MarketplaceService` et le graphe d'amis du serveur.
- **Exemple client :**
```luau
local monRes = Remotes.GetFunction("GetMonetizationState"):InvokeServer() :: Types.ApiResponse<Types.PlayerMonetizationState>
if monRes.ok and monRes.data then
	local state = monRes.data
	print("Capacité sac:", state.EffectiveMaxInventory, "Amis:", state.FriendCountOnServer, "AutoRoll:", state.HasAutoRoll)
end
```

#### H2. `RequestPromptPurchase`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.PromptPurchasePayload`
  ```luau
  {
      kind: "Gamepass" | "Product", -- type de produit Roblox à ouvrir
      key: string,                  -- Types.GamepassKey ou Types.DevProductKey dans Config
  }
  ```
- **Réponse :** `ApiResponse<Types.PromptPurchaseResultData>`
  ```luau
  {
      prompted: boolean,            -- true si le prompt MarketplaceService a bien été déclenché côté serveur
      kind: "Gamepass" | "Product", -- type validé
      key: string,                  -- clé produit validée
      assetId: number,              -- AssetId (Gamepass) ou ProductId (DevProduct) utilisé
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie `kind == "Gamepass" or kind == "Product"` et que `key` existe dans `Config.GamepassesByKey` ou `Config.DevProductsByKey` (`ERR_INVALID_PRODUCT`).
  - Si `kind == "Gamepass"` et le joueur possède déjà le Gamepass, retourne `ERR_ALREADY_OWNED`.
  - Si `AssetId <= 0` ou `ProductId <= 0`, retourne `ERR_PRODUCT_NOT_CONFIGURED` (sans appeler `MarketplaceService`).
  - Pour un DevProduct météo serveur, vérifie que la file d'attente n'excède pas `Config.Social.MaxQueuedWeatherEvents` (`5`).
  - Cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`) + rate-limit serveur (`ERR_RATE_LIMITED`).
  - Le serveur ouvre le prompt via `MarketplaceService:PromptGamePassPurchase` / `PromptProductPurchase` et valide toutes les récompenses exclusivement via `ProcessReceipt` (idempotent par `PurchaseId`) et `PromptGamePassPurchaseFinished` (vérifié via `UserOwnsGamePassAsync`).
- **Exemple client :**
```luau
local buyRes = Remotes.GetFunction("RequestPromptPurchase"):InvokeServer({
	kind = "Gamepass",
	key = "DoubleLuck",
}) :: Types.ApiResponse<Types.PromptPurchaseResultData>

if not buyRes.ok then
	-- Afficher buyRes.message (ex: ERR_PRODUCT_NOT_CONFIGURED ou ERR_ALREADY_OWNED)
end
```

#### H3. `MonetizationUpdated`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)`
- **Payload :** `Types.PlayerMonetizationState`
  ```luau
  {
      OwnedGamepasses: { [Types.GamepassKey]: boolean },
      EffectiveMaxInventory: number,
      GamepassLuckMultiplier: number,
      FriendLuckMultiplier: number,
      FriendCountOnServer: number,
      HasAutoRoll: boolean,
      IsVIP: boolean,
      QueuedWeatherCount: number,
  }
  ```
- **Notes :** Émis au joueur après l'achat confirmé d'un Gamepass ou DevProduct, lorsque le nombre d'amis présents sur le serveur change (`PlayerAdded` / `PlayerRemoving`), ou lorsque la file météo serveur (`QueuedWeatherCount`) évolue. Le client met à jour la boutique Robux, le bouton Auto-Roll Gacha, le badge Bonus d'Amis et la capacité du sac d'étoiles depuis cet événement.
- **Exemple client :**
```luau
Remotes.GetEvent("MonetizationUpdated").OnClientEvent:Connect(function(state: Types.PlayerMonetizationState)
	-- Mettre à jour les badges Gamepasses, le bonus d'amis et la file d'événements météo
end)
```

---

### Domaine I — Codes Promotionnels, Daily Login 7 Jours & Boosts Temporaires (V3 Phase 7)

Les codes promo actifs sont définis dans `Config.PromoCodes` / `Config.PromoCodesByCode` :
- `ASTREIA2026` : `+500 Stardust` + titre `"LaunchPioneer"` (*Pionnier d'Astreia*).
- `TWILIGHT` : `+300 Stardust` + boost `1.25x` Luck pendant `300 s` (5 min).
- `STARWATCHER` : `+250 Stardust` + boost `+0.15` Mutation pendant `300 s` (5 min).
- `METEOR` : `+400 Stardust` + boost `1.50x` Luck pendant `600 s` (10 min).

Trois codes paliers de Likes sont également pré-configurés dans `Config.PromoCodes` avec `Active = false` par défaut (prêts à activer dès qu'un palier est atteint) :
- `100LIKES` : `+400 Stardust` (`Active = false`).
- `500LIKES` : `+750 Stardust` + boost `1.50x` Luck pendant `600 s` (`Active = false`).
- `1KLIKES` : `+1 500 Stardust` + boost `2.0x` Luck pendant `900 s` (`Active = false`).

Chaque code est utilisable **1 seule fois par joueur** (persisté dans `profile.RedeemedCodes`, avec rétrocompatibilité DataStore). En plus du remote ci-dessous, les joueurs peuvent aussi taper `/code ASTREIA2026` directement dans le chat.

Les récompenses de connexion 7 jours sont définies dans `Config.DailyLoginRewards` / `Config.DailyLoginRewardsByDay` (J1 `150`, J2 `250`, J3 `400`, J4 `600` + boost `1.25x` Luck `600 s`, J5 `850`, J6 `1100`, **J7 Spécial** `1500 Stardust` + titre `"DawnKeeper"` + boost `1.50x` Luck & `+0.15` Mutation `1200 s`), avec cooldown `Config.Gameplay.DailyLoginCooldownSeconds` (`72000 s` = 20 h) et fenêtre de série `Config.Gameplay.DailyLoginStreakWindowSeconds` (`172800 s` = 48 h).

#### I1. `RequestRedeemCode`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.RedeemCodePayload` (`{ code: string }`)
- **Réponse :** `ApiResponse<Types.RedeemCodeResultData>`
  ```luau
  {
      code: string,                       -- code normalisé en majuscules
      stardustEarned: number,             -- Stardust crédités
      newStardustTotal: number,           -- nouveau solde total
      description: string,                -- description du code dans Config.PromoCodes
      unlockedTitleId: Types.TitleId?,    -- titre débloqué si le code en accorde un (ex: "LaunchPioneer")
      grantedBoost: Types.ActiveBoostEntry?, -- boost temporaire accordé si le code en contient un
  }
  ```
- **Validation & Cooldown :** Cooldown `1.0 s`, rate-limit serveur (`ERR_RATE_LIMITED`), trim + majuscules automatiques, vérification d'existence (`ERR_INVALID_CODE`), d'activité (`ERR_CODE_EXPIRED`) et d'unicité par joueur dans `profile.RedeemedCodes` (`ERR_CODE_ALREADY_REDEEMED`). Émet `ProfileUpdated` (`reason = "RedeemCode"`) et, si un boost est accordé, `ActiveBoostsUpdated`.
- **Exemple client :**
```luau
local redeemRes = Remotes.GetFunction("RequestRedeemCode"):InvokeServer({
	code = "ASTREIA2026",
}) :: Types.ApiResponse<Types.RedeemCodeResultData>

if redeemRes.ok and redeemRes.data then
	print("Stardust:", redeemRes.data.stardustEarned, "Titre:", redeemRes.data.unlockedTitleId, "Boost:", redeemRes.data.grantedBoost)
end
```

#### I2. `GetDailyLoginState`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.DailyLoginStateData>`
  ```luau
  {
      CurrentDay: number,                         -- dernier jour réclamé de la série en cours (0 si aucun ou série expirée)
      NextRewardDay: number,                      -- prochain jour à réclamer (1 .. 7)
      CanClaim: boolean,                          -- true si le joueur peut réclamer immédiatement
      ClaimedToday: boolean,                      -- true si le cooldown de 20 h est encore en cours
      NextClaimAt: number,                        -- timestamp serveur (s) de disponibilité de la prochaine réclamation (0 si prêt)
      StreakExpiresAt: number,                    -- timestamp serveur (s) d'expiration de la série (48 h après LastClaimAt, 0 si aucune)
      TotalClaims: number,                        -- nombre total de récompenses journalières réclamées à vie
      Rewards: { Types.DailyLoginRewardConfig },  -- calendrier complet des 7 jours (Config.DailyLoginRewards)
  }
  ```
- **Validation & Cooldown :** Cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`) + rate-limit serveur (`ERR_RATE_LIMITED`). Attend le chargement du profil (`ERR_PROFILE_NOT_LOADED` sinon).
- **Exemple client :**
```luau
local dailyRes = Remotes.GetFunction("GetDailyLoginState"):InvokeServer() :: Types.ApiResponse<Types.DailyLoginStateData>
if dailyRes.ok and dailyRes.data then
	local state = dailyRes.data
	print("Jour suivant:", state.NextRewardDay, "Prêt:", state.CanClaim, "Expire à:", state.StreakExpiresAt)
end
```

#### I3. `RequestClaimDailyLogin`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.ClaimDailyLoginResultData>`
  ```luau
  {
      claimedDay: number,                    -- jour réclamé (1 .. 7)
      stardustEarned: number,                -- Stardust crédités (150 .. 1500)
      newStardustTotal: number,              -- nouveau solde total de Stardust
      unlockedTitleId: Types.TitleId?,       -- "DawnKeeper" au Jour 7 (ou nil)
      grantedBoost: Types.ActiveBoostEntry?, -- boost temporaire accordé (J4 ou J7) ou nil
      nextClaimAt: number,                   -- timestamp serveur (s) de la prochaine réclamation (+72000 s)
      isSpecialDay7: boolean,                -- true si la récompense spéciale Jour 7 vient d'être réclamée
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie le chargement du profil (`ERR_PROFILE_NOT_LOADED`), cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`) et rate-limit (`ERR_RATE_LIMITED`).
  - Vérifie `serverNow - profile.DailyLogin.LastClaimAt >= Config.Gameplay.DailyLoginCooldownSeconds` (`72000 s`) ; sinon retourne `ERR_DAILY_NOT_READY`.
  - Si `serverNow - profile.DailyLogin.LastClaimAt > Config.Gameplay.DailyLoginStreakWindowSeconds` (`172800 s`) ou si le précédent cycle atteignait le Jour 7, réinitialise le jour à `1` ; sinon incrémente `StreakDay` (`1..7`).
  - Crédite les Stardust, débloque `RewardTitleId` si présent (`"DawnKeeper"`), ajoute l'éventuel boost dans `profile.ActiveBoosts`, met à jour les attributs Daily Login & Active Boosts sur `Player`, émet `ProfileUpdated` (`reason = "DailyReward"`) et `ActiveBoostsUpdated` si un boost est actif.
- **Exemple client :**
```luau
local claimDailyRes = Remotes.GetFunction("RequestClaimDailyLogin"):InvokeServer() :: Types.ApiResponse<Types.ClaimDailyLoginResultData>
if claimDailyRes.ok and claimDailyRes.data then
	print("Jour réclamé:", claimDailyRes.data.claimedDay, "Spécial J7:", claimDailyRes.data.isSpecialDay7)
end
```

#### I4. `ActiveBoostsUpdated`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)`
- **Payload :** `Types.ActiveBoostsUpdatedPayload`
  ```luau
  {
      activeBoosts: { Types.ActiveBoostEntry }, -- liste des boosts encore valides ({ Id, Label, LuckMultiplier, MutationBonus, ExpiresAt })
      combinedLuckMultiplier: number,           -- multiplicateur de chance cumulé des boosts actifs (1.0 si aucun)
      combinedMutationBonus: number,            -- bonus additif de mutation cumulé des boosts actifs (0.0 si aucun)
  }
  ```
- **Notes :** Émis au joueur à la connexion (s'il possède des boosts persistés non expirés), lors de l'activation d'un boost (code promo, Daily Login J4/J7, etc.) et dès qu'un boost expire côté serveur. Synchronisé avec les attributs répliqués `ActiveBoostLuckMultiplier`, `ActiveBoostMutationBonus` et `ActiveBoostExpiresAt` sur `Player`.
- **Exemple client :**
```luau
Remotes.GetEvent("ActiveBoostsUpdated").OnClientEvent:Connect(function(payload: Types.ActiveBoostsUpdatedPayload)
	-- Afficher la barre/les badges de boosts actifs avec compte à rebours jusqu'à boost.ExpiresAt
end)
```

---

### Domaine J — Trading Joueur-à-Joueur Sécurisé, Bonus Groupe Roblox & Semaine de Lancement (V3 Phase 8)

Les constantes immuables sont centralisées dans `Config.Trading` et `Config.Launch` :
- **`Config.Trading`** : `MaxItemsPerSide = 6`, `MaxStardustOffer = 50000`, `InviteTimeoutSeconds = 30`, `ConfirmSafetyDelaySeconds = 2.0`, `TradeCooldownSeconds = 5.0`.
- **`Config.Launch`** : `RobloxGroupId = 0`, `GroupMemberLuckMultiplier = 1.10`, `GroupWelcomeStardust = 500`, `LaunchEventActive = true`, `LaunchEventStardustMultiplier = 1.50`, `LaunchEventLabel = "Semaine de Lancement (x1.5 Stardust)"`.

#### Règles Anti-Duplication & Intégrité du Trading
1. **Verrouillage des `EntryId`** : dès qu'une étoile (`CaughtStarEntry.EntryId`) est incluse dans l'offre d'une session active, son `EntryId` est verrouillé côté serveur pour toute la durée du trade : impossible de la vendre via `RequestSellStars`, de modifier son état `Locked` ou de l'engager dans un autre échange. Toute étoile déjà marquée `Locked == true` dans l'inventaire ou verrouillée par un trade actif est refusée avec `ERR_TRADE_ITEM_LOCKED`.
2. **Double validation + délai de sécurité de 2,0 s** :
   - La session démarre en `status = "Negotiating"`.
   - Chaque modification d'offre (`RequestTradeUpdateOffer`) réinitialise immédiatement `isReady = false` et `isConfirmed = false` pour les **deux** participants, remet `status = "Negotiating"` et met à jour `lastOfferUpdatedAt`.
   - Lorsque les deux participants ont appelé `RequestTradeSetReady({ tradeId, ready = true })`, la session passe à `status = "Confirming"` et fixe `confirmUnlockAt = serverNow + Config.Trading.ConfirmSafetyDelaySeconds` (`2.0 s`).
   - Un appel à `RequestTradeConfirm` avant `confirmUnlockAt` est rejeté avec `ERR_TRADE_SAFETY_DELAY`. L'échange n'est finalisé que lorsque les **deux** participants ont confirmé (`isConfirmed == true`).
3. **Échange atomique côté serveur** : au moment où le second joueur confirme, le serveur re-vérifie de façon atomique que les deux joueurs sont toujours connectés, ne sont pas en cours de capture, possèdent toujours l'intégralité des `EntryId` offerts (sans doublons et non verrouillés), disposent d'un solde `Stardust >= stardustOffer`, et que la capacité effective du sac (`EffectiveMaxInventory`) de chaque joueur après échange reste suffisante (`ERR_INVENTORY_FULL` sinon). Les étoiles et les Stardust sont alors échangés de manière atomique en une seule transition mémoire.
4. **Sauvegarde immédiate des 2 profils** : immédiatement après le transfert atomique, le serveur déclenche une sauvegarde DataStore immédiate des **deux** profils (`sideA` et `sideB`) afin d'empêcher toute duplication par rollback/déconnexion. En cas de déconnexion (`PlayerRemoving`) avant finalisation, la session passe immédiatement à `status = "Cancelled"` et tous les `EntryId` verrouillés sont libérés.
5. **Index / Codex non cheesable** : les étoiles reçues par échange sont ajoutées au `StarInventory` du destinataire (en conservant leur `StarId`, `MutationId`, `StardustValue`, `CaughtAt` et un nouvel `EntryId` ou transfert unique) **sans** modifier `UnlockedAuras`, `DiscoveredMutations`, `Stats.TotalStarsCaught`, `Stats.BestRarityOrder`, les quêtes journalières ni les paliers d'Index/Codex.
6. **Bonus Groupe Roblox & Semaine de Lancement** : si `Config.Launch.RobloxGroupId > 0` et que le joueur est membre du groupe, il reçoit le multiplicateur permanent `GroupMemberLuckMultiplier` (`1.10`) et, une seule fois par compte (persisté dans `profile.GroupWelcomeClaimed`), `GroupWelcomeStardust` (`+500 Stardust`). Lorsque `Config.Launch.LaunchEventActive == true`, les gains de Stardust éligibles reçoivent le multiplicateur `LaunchEventStardustMultiplier` (`1.50`).

#### J1. `RequestTradeInvite`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.TradeInvitePayload`
  ```luau
  {
      targetUserId: number, -- UserId du joueur cible présent sur le même serveur
  }
  ```
- **Réponse :** `ApiResponse<Types.TradeInviteResultData>`
  ```luau
  {
      inviteId: string,     -- identifiant unique de l'invitation serveur
      targetUserId: number, -- UserId du destinataire
      expiresAt: number,    -- timestamp serveur (s) d'expiration (+Config.Trading.InviteTimeoutSeconds = +30 s)
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie que `targetUserId ~= player.UserId` (`ERR_TRADE_SELF`).
  - Vérifie que le joueur cible est bien connecté sur ce serveur (`ERR_TARGET_NOT_FOUND`).
  - Vérifie que ni l'expéditeur ni le destinataire n'est déjà en session de trade active ou en capture, et que le cooldown post-trade (`Config.Trading.TradeCooldownSeconds = 5.0 s`) est écoulé (`ERR_TRADE_BUSY` ou `ERR_COOLDOWN_ACTIVE`).
  - Vérifie le chargement des profils (`ERR_PROFILE_NOT_LOADED`) et le rate-limit (`ERR_RATE_LIMITED`).
  - Envoie l'événement `TradeInviteReceived` au joueur cible.
- **Exemple client :**
```luau
local inviteRes = Remotes.GetFunction("RequestTradeInvite"):InvokeServer({
	targetUserId = targetPlayer.UserId,
}) :: Types.ApiResponse<Types.TradeInviteResultData>

if inviteRes.ok and inviteRes.data then
	print("Invitation envoyée, expire à :", inviteRes.data.expiresAt)
end
```

#### J2. `RequestTradeRespond`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.TradeRespondPayload`
  ```luau
  {
      inviteId: string, -- ID de l'invitation reçue via TradeInviteReceived
      accept: boolean,  -- true pour accepter et ouvrir la session, false pour refuser
  }
  ```
- **Réponse :** `ApiResponse<Types.TradeRespondResultData>`
  ```luau
  {
      accepted: boolean,
      trade: Types.TradeSessionSnapshot?, -- non-nil uniquement si accepted == true
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie que `inviteId` existe, appartient au destinataire appelant et n'a pas expiré (`ERR_INVITE_NOT_FOUND`).
  - Si `accept == true`, vérifie que les deux joueurs sont toujours disponibles (`ERR_TRADE_BUSY`), crée la session en `status = "Negotiating"`, place l'attribut `IsInTrade = true` sur les deux joueurs et émet `TradeStateChanged` aux deux participants.
  - Si `accept == false`, supprime l'invitation proprement.

#### J3. `RequestTradeUpdateOffer`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.TradeUpdateOfferPayload`
  ```luau
  {
      tradeId: string,
      entryIds: { string },    -- liste des EntryId proposés (0 .. Config.Trading.MaxItemsPerSide = 6)
      stardustOffer: number?,  -- montant de Stardust proposé (0 .. Config.Trading.MaxStardustOffer = 50000, défaut 0)
  }
  ```
- **Réponse :** `ApiResponse<Types.TradeActionResultData>` (`{ trade: Types.TradeSessionSnapshot }`)
- **Validation serveur & Anti-triche :**
  - Vérifie que `tradeId` existe et inclut l'appelant (`ERR_TRADE_NOT_FOUND`), et que `status == "Negotiating" or status == "Confirming"` (`ERR_TRADE_INVALID_STATE`).
  - Vérifie `#entryIds <= Config.Trading.MaxItemsPerSide` (`6`) (`ERR_TRADE_TOO_MANY_ITEMS`) et absence de doublons dans `entryIds` (`ERR_INVALID_PAYLOAD`).
  - Vérifie que chaque `entryId` appartient à `profile.StarInventory` (`ERR_STAR_NOT_FOUND`) et n'est pas verrouillé (`Locked == true` -> `ERR_TRADE_ITEM_LOCKED`).
  - Vérifie que `stardustOffer` est un entier fini compris dans `[0, Config.Trading.MaxStardustOffer]` (`ERR_INVALID_PAYLOAD`) et `<= profile.Stardust` (`ERR_INSUFFICIENT_STARDUST`).
  - Met à jour le verrouillage des `EntryId`, remet `isReady = false` et `isConfirmed = false` pour les **deux** côtés, repasse `status = "Negotiating"`, met à jour `lastOfferUpdatedAt` et diffuse `TradeStateChanged` aux deux participants.

#### J4. `RequestTradeSetReady`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.TradeSetReadyPayload`
  ```luau
  {
      tradeId: string,
      ready: boolean, -- true pour marquer l'offre prête, false pour revenir en négociation
  }
  ```
- **Réponse :** `ApiResponse<Types.TradeActionResultData>` (`{ trade: Types.TradeSessionSnapshot }`)
- **Validation serveur & Anti-triche :**
  - Vérifie l'appartenance à la session (`ERR_TRADE_NOT_FOUND`) et l'état autorisé (`Negotiating` ou `Confirming`, sinon `ERR_TRADE_INVALID_STATE`).
  - Si `ready == false`, réinitialise `isReady = false` et `isConfirmed = false` et repasse la session en `"Negotiating"`.
  - Si les deux côtés ont `isReady == true`, fait passer `status = "Confirming"` et positionne `confirmUnlockAt = serverNow + Config.Trading.ConfirmSafetyDelaySeconds` (`2.0 s`). Diffuse `TradeStateChanged` aux deux participants.

#### J5. `RequestTradeConfirm`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.TradeConfirmPayload` (`{ tradeId: string }`)
- **Réponse :** `ApiResponse<Types.TradeActionResultData>` (`{ trade: Types.TradeSessionSnapshot }`)
- **Validation serveur & Anti-triche :**
  - Vérifie la session (`ERR_TRADE_NOT_FOUND`) et `status == "Confirming"` (`ERR_TRADE_INVALID_STATE`).
  - Vérifie `serverNow >= session.confirmUnlockAt` (`ERR_TRADE_SAFETY_DELAY` si appelé pendant le délai anti-arnaque de `2.0 s`).
  - Positionne `isConfirmed = true` pour le côté appelant. Si les deux côtés ont confirmé : exécute l'échange atomique, sauvegarde immédiatement les 2 profils DataStore, réinitialise `IsInTrade = false`, applique le cooldown post-trade (`5.0 s`), passe `status = "Completed"`, émet `ProfileUpdated` (`reason = "TradeComplete"`) et `TradeStateChanged` aux deux joueurs.

#### J6. `RequestTradeCancel`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.TradeCancelPayload` (`{ tradeId: string }`)
- **Réponse :** `ApiResponse<Types.TradeActionResultData>` (`{ trade: Types.TradeSessionSnapshot }`)
- **Validation serveur :**
  - Vérifie que `tradeId` existe et appartient à l'appelant (`ERR_TRADE_NOT_FOUND`) et que la session n'est pas déjà `Completed` ou `Cancelled` (`ERR_TRADE_INVALID_STATE`).
  - Libère immédiatement tous les `EntryId` verrouillés, remet `IsInTrade = false` sur les deux joueurs, passe `status = "Cancelled"` avec `cancelReason` renseigné, et diffuse `TradeStateChanged` aux deux participants.

#### J7. `TradeInviteReceived`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)`
- **Payload :** `Types.TradeInviteReceivedPayload`
  ```luau
  {
      inviteId: string,
      fromUserId: number,
      fromDisplayName: string,
      expiresAt: number, -- timestamp serveur (s) d'expiration de l'invitation
  }
  ```
- **Notes :** Émis uniquement au destinataire d'une invitation valide. Permet au client d'afficher une notification cozy « `<fromDisplayName>` souhaite échanger avec toi » avec boutons Accepter / Refuser et compte à rebours jusqu'à `expiresAt`.

#### J8. `TradeStateChanged`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)` *(envoyé individuellement aux 2 participants de la session)*
- **Payload :** `Types.TradeSessionSnapshot`
  ```luau
  {
      tradeId: string,
      status: Types.TradeStatus,         -- "Negotiating" | "Confirming" | "Completed" | "Cancelled"
      sideA: Types.TradeSideSnapshot,    -- { userId, displayName, offeredStars, stardustOffer, isReady, isConfirmed }
      sideB: Types.TradeSideSnapshot,    -- { userId, displayName, offeredStars, stardustOffer, isReady, isConfirmed }
      lastOfferUpdatedAt: number,        -- timestamp serveur de la dernière modification d'offre
      confirmUnlockAt: number,           -- timestamp serveur à partir duquel RequestTradeConfirm est autorisé
      cancelReason: string?,             -- motif lisible en français si status == "Cancelled"
  }
  ```
- **Notes :** Source autoritaire unique pour l'interface d'échange. Le client ouvre la fenêtre de trade dès réception d'un snapshot `"Negotiating"`, affiche le compte à rebours de 2 s jusqu'à `confirmUnlockAt` en état `"Confirming"`, et ferme proprement la fenêtre avec un récapitulatif ou motif sur `"Completed"` / `"Cancelled"`.
- **Exemple client :**
```luau
Remotes.GetEvent("TradeStateChanged").OnClientEvent:Connect(function(snapshot: Types.TradeSessionSnapshot)
	-- Mettre à jour l'interface d'échange (sideA, sideB, status, compte à rebours confirmUnlockAt)
end)
```

---

### Domaine K — Tutoriel d'Onboarding (V4 Phase 10)

La configuration immuable du tutoriel 3 étapes est centralisée dans `Config.Tutorial` (`CompletionRewardStardust = 150`, `Steps: { Types.TutorialStepConfig }`) :
1. **`"FirstCatch"`** (*Order = 1*, *Première capture*) : « Approche-toi d'une étoile filante sur une île et capture-la avec ton filet. »
2. **`"FirstGacha"`** (*Order = 2*, *Premier tirage Gacha*) : « Ouvre l'onglet Vœux (G) et effectue ton premier tirage stellaire. »
3. **`"FirstEquipAura"`** (*Order = 3*, *Première aura équipée*) : « Ouvre ton Codex (C) ou ton Sac et équipe une aura débloquée. »

La progression est **100 % autoritaire côté serveur** (déclenchée automatiquement lors d'une capture réussie, d'un tirage Gacha et de l'équipement d'une aura) et persistée dans `profile.Tutorial` (`Types.PlayerTutorialState?`, champ optionnel 100 % rétrocompatible avec les profils existants). Une fois les 3 étapes complétées (sans passer le tutoriel), le serveur crédite automatiquement la récompense unique `Config.Tutorial.CompletionRewardStardust` (`150` Stardust).

#### K1. `GetTutorialState`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.TutorialStateData>`
  ```luau
  {
      Steps: { [Types.TutorialStepId]: boolean }, -- état de validation de chaque étape ("FirstCatch", "FirstGacha", "FirstEquipAura")
      CompletedCount: number,                     -- nombre d'étapes complétées (0 .. 3)
      TotalSteps: number,                         -- nombre total d'étapes (#Config.Tutorial.Steps = 3)
      CurrentStepId: Types.TutorialStepId?,       -- prochaine étape à accomplir, ou nil si terminé/passé
      Completed: boolean,                         -- true lorsque toutes les étapes sont validées (ou tutoriel terminé)
      Skipped: boolean,                           -- true si le joueur a passé le tutoriel via RequestSkipTutorial
      RewardClaimed: boolean,                     -- true une fois la récompense de 150 Stardust créditée
      RewardStardust: number,                     -- récompense de complétion (Config.Tutorial.CompletionRewardStardust = 150)
  }
  ```
- **Validation & Cooldown :** Cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`) + rate-limit serveur (`ERR_RATE_LIMITED`). Attend le chargement du profil (`ERR_PROFILE_NOT_LOADED` sinon). Pour les joueurs existants ayant déjà accompli ces actions avant la V4 Phase 10, le serveur peut pré-synchroniser l'état depuis le profil.
- **Exemple client :**
```luau
local tutRes = Remotes.GetFunction("GetTutorialState"):InvokeServer() :: Types.ApiResponse<Types.TutorialStateData>
if tutRes.ok and tutRes.data then
	local state = tutRes.data
	if not state.Completed and not state.Skipped and state.CurrentStepId then
		print("Étape active :", state.CurrentStepId, state.CompletedCount, "/", state.TotalSteps)
	end
end
```

#### K2. `RequestSkipTutorial`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** aucune (`nil`)
- **Réponse :** `ApiResponse<Types.TutorialStateData>`
  ```luau
  {
      Steps: { [Types.TutorialStepId]: boolean },
      CompletedCount: number,
      TotalSteps: number,
      CurrentStepId: Types.TutorialStepId?, -- nil après skip
      Completed: boolean,
      Skipped: boolean,                     -- true
      RewardClaimed: boolean,
      RewardStardust: number,
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie le chargement du profil (`ERR_PROFILE_NOT_LOADED`), cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`) et rate-limit serveur (`ERR_RATE_LIMITED`).
  - Idempotent : si le tutoriel est déjà terminé ou passé, retourne simplement l'état courant sans erreur ni double crédit.
  - Passer le tutoriel positionne `Skipped = true` et `CurrentStepId = nil` (sans attribuer la récompense de complétion si non encore obtenue), met à jour les attributs répliqués (`TutorialCompleted = true`, `TutorialCurrentStep = 4`), émet `ProfileUpdated` (`reason = "TutorialSkip"`) et `TutorialUpdated`.
- **Exemple client :**
```luau
local skipRes = Remotes.GetFunction("RequestSkipTutorial"):InvokeServer() :: Types.ApiResponse<Types.TutorialStateData>
if skipRes.ok and skipRes.data then
	-- Masquer le widget d'onboarding
end
```

#### K3. `TutorialUpdated`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (Single)`
- **Payload :** `Types.TutorialUpdatedPayload`
  ```luau
  {
      state: Types.TutorialStateData,          -- nouvel état complet du tutoriel
      newlyCompletedStepId: Types.TutorialStepId?, -- étape venant tout juste d'être validée (nil si skip ou synchro initiale)
      justCompletedTutorial: boolean,          -- true uniquement sur la transition qui achève les 3 étapes
      stardustRewarded: number,                -- 150 si la récompense vient d'être créditée, 0 sinon
  }
  ```
- **Notes :** Émis au joueur dès qu'une étape progresse (`FirstCatch`, `FirstGacha`, `FirstEquipAura`), lors de la complétion finale (avec `justCompletedTutorial = true` et `stardustRewarded = 150`) ou après un `RequestSkipTutorial`. Synchronisé avec les attributs répliqués `TutorialCompleted` et `TutorialCurrentStep` sur l'instance `Player`.
- **Exemple client :**
```luau
Remotes.GetEvent("TutorialUpdated").OnClientEvent:Connect(function(payload: Types.TutorialUpdatedPayload)
	if payload.newlyCompletedStepId then
		print("Étape tutoriel validée :", payload.newlyCompletedStepId)
	end
	if payload.justCompletedTutorial then
		print("Tutoriel terminé ! Récompense :", payload.stardustRewarded, "Stardust")
	end
end)
```

#### K4. `RequestMarkIntroSeen`
- **Type :** `RemoteEvent`
- **Direction :** `Client -> Server`
- **Payload :** aucun (`nil`)
- **Validation serveur & Idempotence :**
  - Protégé par `SecurityGuard.CheckRateLimit(player, "RequestMarkIntroSeen", 5)`.
  - Idempotent : si `profile.IntroSeen == true`, l'événement est ignoré silencieusement ; sinon le serveur appelle `MutateProfile(player, "IntroSeen", ...)` pour persister `profile.IntroSeen = true`, réplique l'attribut `Player.IntroSeen = true` et émet `ProfileUpdated` (`reason = "IntroSeen"`).
  - Migration douce des profils existants (sans champ `IntroSeen`) : initialisé automatiquement à `true` si `profile.Stats.TotalStarsCaught > 0` ou `profile.Stats.TotalGachaRolls > 0`, sinon `false`.
  - En Studio, `/testv3 tutorial` réinitialise également `profile.IntroSeen = false` (et l'attribut `Player.IntroSeen = false`) afin de permettre de retester l'intro cinématique avec le tutoriel.
- **Exemple client :**
```luau
Remotes.GetEvent("RequestMarkIntroSeen"):FireServer()
```

---

### Domaine L — Forge Stellaire & Zone AFK (V5 Phase 12)

La **Forge Stellaire** (`StarForgeManager.server.luau`) permet aux joueurs de sacrifier des doublons d'étoiles déverrouillés (ou de la Stardust) pour forger soit une étoile de rareté supérieure (**Ascension**, 5 doublons + catalyseur Stardust + bonus de mutation), soit un **Élixir temporaire** persisté dans `profile.ActiveBoosts` (Chance, Vitesse de capture/marche, Mutation, ou Crépuscule Pur).
La **Zone AFK** (`AfkZoneManager.server.luau`) détecte les joueurs assis sur les bancs ou présents autour du **Feu du Crépuscule** (`SanctuaryCampfire`) et verse un gain passif de Stardust toutes les 60 secondes avec multiplicateur progressif plafonné (`x1.50` max, plafond de session `2 500` Stardust réinitialisé dès que le joueur capture une étoile).

#### L1. `GetForgeCatalog`
- **Type :** `RemoteFunction` (`Client -> Server`)
- **Paramètres :** aucun
- **Réponse :** `ApiResponse<Types.ForgeCatalogData>`
  ```luau
  {
      Recipes: { Types.ForgeRecipeConfig },      -- les 9 recettes configurées dans Config.ForgeRecipes
      TotalForges: number,                       -- compteur cumulé sauvegardé dans profile.Stats.TotalForges
      ActiveBoosts: { Types.ActiveBoostEntry },  -- boosts & élixirs actifs
      CombinedLuckMultiplier: number,
      CombinedMutationBonus: number,
      CombinedSpeedMultiplier: number,
      PityThreshold: number?,                    -- seuil de pity mutation sur les Ascensions (optionnel, rétrocompatible)
      ForgesUntilGuaranteedMutation: number?,    -- nombre de forges restantes avant la prochaine mutation garantie (optionnel, rétrocompatible)
  }
  ```

#### L2. `RequestForgeCraft`
- **Type :** `RemoteFunction` (`Client -> Server`)
- **Paramètres :** `Types.ForgeCraftPayload`
  ```luau
  {
      recipeId: Types.ForgeRecipeId,             -- ex: "AscendRare", "ElixirLuck", "ElixirSpeed", "ElixirTwilight"
      sacrificedEntryIds: { string }?,           -- liste exacte des EntryId choisis par le joueur (optionnel si autoSelect = true ou recette 0 étoile)
      autoSelect: boolean?,                      -- si true et sacrificedEntryIds absent, sélectionne automatiquement les N étoiles déverrouillées de moindre valeur (non mutées en priorité)
  }
  ```
- **Réponse :** `ApiResponse<Types.ForgeCraftResultData>`
  ```luau
  {
      recipeId: Types.ForgeRecipeId,
      category: "Ascension" | "Elixir",
      stardustSpent: number,
      newStardustTotal: number,
      sacrificedCount: number,
      forgedEntry: Types.CaughtStarEntry?,       -- présent si category == "Ascension"
      isNewDiscovery: boolean,
      grantedBoost: Types.ActiveBoostEntry?,     -- présent si category == "Elixir"
      totalForges: number,
      triggeredMutationPity: boolean?,           -- true si la pity mutation de la Forge a garanti la mutation (optionnel, rétrocompatible)
  }
  ```
- **Validation serveur & Anti-duplication :**
  - Vérifie rate-limit (`ERR_RATE_LIMITED`), cooldown `1.0 s` (`ERR_COOLDOWN_ACTIVE`), validité de la recette (`ERR_INVALID_RECIPE`), fonds suffisants (`ERR_INSUFFICIENT_STARDUST`), absence de doublons d'`EntryId`, possession réelle, rareté exacte (`ERR_INVALID_STAR_RARITY`), non-verrouillage (`ERR_STAR_LOCKED`) et absence d'engagement dans un trade actif (`ERR_TRADE_ITEM_LOCKED`).
  - Mutation atomique dans `DataStoreManager.MutateProfile(..., "ForgeCraft", ...)`. Sauvegarde DataStore immédiate sur les Ascensions Épique / Légendaire / Mythique.
  - Si un Élixir est forgé, émet également `ActiveBoostsUpdated` ; si une étoile Légendaire / Mythique / Céleste est forgée, diffuse `RareDiscoveryAnnounced` + `GlobalAnnouncement`.

#### L3. `ForgeCompleted`
- **Type :** `RemoteEvent` (`Server -> Client`, Single)
- **Payload :** `Types.ForgeCompletedPayload`
  ```luau
  {
      recipeId: Types.ForgeRecipeId,
      category: "Ascension" | "Elixir",
      displayName: string,
      forgedEntry: Types.CaughtStarEntry?,
      isNewDiscovery: boolean,
      grantedBoost: Types.ActiveBoostEntry?,
      totalForges: number,
      triggeredMutationPity: boolean?,           -- true si la pity mutation de la Forge s'est déclenchée (optionnel, rétrocompatible)
  }
  ```
- **Notes :** Émis au joueur immédiatement après une forge réussie pour déclencher les VFX/sons de célébration.

#### L4. `AfkRewardTick`
- **Type :** `RemoteEvent` (`Server -> Client`, Single)
- **Payload :** `Types.AfkRewardTickPayload`
  ```luau
  {
      stardustEarned: number,        -- Stardust créditée sur ce tick (12 base / 18 assis, x1.0..x1.50, bonus VIP applicable)
      newStardustTotal: number,
      minutesPresent: number,        -- temps continu passé au Feu du Crépuscule
      multiplier: number,            -- multiplicateur actuel (1.00 .. 1.50, +0.10 toutes les 10 min)
      isSeated: boolean,             -- true si assis sur un banc du Feu du Crépuscule
      nextTickAt: number,            -- timestamp serveur du prochain versement (+60 s)
      sessionStardustEarned: number, -- cumul de la session AFK courante
      sessionStardustCap: number,    -- plafond de session (2 500 Stardust)
      sessionCapReached: boolean,    -- true si le plafond est atteint (réinitialisé dès qu'une étoile est capturée)
      vipBonusApplied: boolean?,     -- true si le bonus VIP Golden a été appliqué sur ce tick AFK (optionnel, rétrocompatible)
  }
  ```

#### L5. `RequestAfkTeleport`
- **Type :** `RemoteFunction` (`Client -> Server -> Client`)
- **Paramètres :** `Types.AfkTeleportPayload`
  ```luau
  {
      action: Types.AfkTeleportAction, -- "Enter" pour se téléporter vers le Feu du Crépuscule (Zone AFK), "Leave" pour revenir au sanctuaire / point de sortie
  }
  ```
- **Réponse :** `ApiResponse<Types.AfkTeleportResultData>`
  ```luau
  {
      action: Types.AfkTeleportAction, -- "Enter" | "Leave"
      teleported: boolean,             -- true si le personnage a bien été repositionné côté serveur
  }
  ```
- **Validation serveur & Anti-triche :**
  - Vérifie `action == "Enter" or action == "Leave"` (`ERR_INVALID_PAYLOAD`), le rate-limit (`ERR_RATE_LIMITED`) et le cooldown (`ERR_COOLDOWN_ACTIVE`).
  - Vérifie que le joueur n'est pas engagé dans une capture active (`ERR_ALREADY_CATCHING`) ou une session de trade (`ERR_TRADE_BUSY`) et possède un `HumanoidRootPart` valide.
  - Repositionne le personnage de façon autoritaire côté serveur autour du Feu du Crépuscule (`"Enter"`) ou vers sa position de retour / point de spawn (`"Leave"`).
- **Exemple client :**
```luau
local tpRes = Remotes.GetFunction("RequestAfkTeleport"):InvokeServer({
	action = "Enter",
}) :: Types.ApiResponse<Types.AfkTeleportResultData>
if tpRes.ok and tpRes.data and tpRes.data.teleported then
	print("Téléportation Zone AFK effectuée :", tpRes.data.action)
end
```

---

### Domaine M — Badges Roblox & Rituel Coopératif Serveur (V5 Phase 13)

- **Badges Roblox (`BadgeManager.server.luau`)** : évalue automatiquement les 6 badges configurés dans `Config.Badges` (`FirstStar`, `FirstMythic`, `MutationHunter`, `Index100`, `DawnKeeperDay7`, `ForgeMaster`) à chaque chargement ou mutation de profil, les enregistre dans `profile.UnlockedBadges`, appelle `BadgeService:AwardBadge` dès que `BadgeId > 0` (ignoré sans erreur quand `BadgeId == 0`) et notifie le client via `BadgeUnlocked`.
- **Rituel Coopératif (`RitualEventManager.server.luau`)** : jauge serveur globale à **Co-op Scaling** (`60` captures si `< 4` joueurs, `100` captures si `>= 4` joueurs). Chaque capture ajoute `+1`. À `100 %`, déclenche **3 minutes (`180 s`) de *Bénédiction Cosmique (x4 Chance)*** pour tout le serveur (`GachaSystem` + `StarSpawner`), met en avant le **Top Contributeur** et lui offre **`+1` tirage Gacha gratuit** (`+100 Stardust`).
- **Heure Dorée planifiée (`GoldenHourManager.server.luau`)** : chaque heure pile UTC (`minute == 0`), déclenche automatiquement `MeteorShower` + **`x2.0` Stardust** pendant 15 minutes (avec pré-alerte 5 min avant à `minute == 55`).

#### M1. `GetRitualState`
- **Type :** `RemoteFunction` (`Client -> Server`)
- **Paramètres :** aucun
- **Réponse :** `ApiResponse<Types.RitualStateData>`
  ```luau
  {
      Progress: number,              -- captures actuelles (0..Target)
      Target: number,                -- objectif serveur dynamique (60 si < 4 joueurs, 100 sinon)
      IsActive: boolean,             -- true pendant les 3 min de Bénédiction Cosmique
      LuckMultiplier: number,        -- 4.0 si actif, 1.0 sinon
      StartedAt: number,             -- timestamp serveur (0 si inactif)
      EndsAt: number,                -- timestamp serveur de fin (0 si inactif)
      Label: string,                 -- "Bénédiction Cosmique (x4 Chance)"
      LastContributorName: string?,  -- dernier joueur ayant contribué
      TopContributorName: string?,   -- joueur en tête / vainqueur du cycle courant
      TopContributorCount: number?,  -- nombre de captures du Top Contributeur
  }
  ```

#### M2. `RitualStateChanged`
- **Type :** `RemoteEvent` (`Server -> Client`, Broadcast `FireAllClients`)
- **Payload :** `Types.RitualStateData` (identique à `GetRitualState`).
- **Notes :** Émis à tous les clients dès qu'une capture incrémente la jauge, lors du déclenchement de la *Bénédiction Cosmique (x4 Chance)* et lors de sa remise à zéro après 3 minutes.

#### M3. `BadgeUnlocked`
- **Type :** `RemoteEvent` (`Server -> Client`, Single)
- **Payload :** `Types.BadgeUnlockedPayload`
  ```luau
  {
      badgeKey: Types.BadgeKey,      -- "FirstStar" | "FirstMythic" | "MutationHunter" | "Index100" | "DawnKeeperDay7" | "ForgeMaster"
      badgeId: number,               -- ID numérique Roblox (0 si pas encore configuré)
      displayName: string,           -- nom français du badge
      description: string,           -- condition du badge
      awardedViaRoblox: boolean,     -- true si BadgeService:AwardBadge a réussi
  }
  ```

---

### Domaine N — Emotes Cozy (V6 Phase 2)

Le système d'**Emotes Cozy synchronisées** (`EmoteManager.server.luau`) gère 4 attitudes contemplatives (`Types.EmoteId`) répliquées à tous les clients :
- `"SitSky"` : s'asseoir et contempler le ciel (boucle continue jusqu'à annulation).
- `"RaiseLantern"` : lever sa lanterne stellaire (boucle continue jusqu'à annulation).
- `"Celebrate"` : célébrer une capture/découverte (one-shot, remise automatiquement à `nil` après `2.6 s` via un compteur de génération serveur).
- `"Meditate"` : méditer / flotter en apesanteur — **débloqué côté serveur** si le joueur a découvert au moins **5 étoiles distinctes** dans le Codex (`CodexRewards.CountDiscoveredStars(profile) >= 5`, palier 50 % Index) **OU** possède le Gamepass VIP (`MonetizationManager.GetPlayerState(player).IsVIP == true`).

#### N1. `RequestSetEmote`
- **Type :** `RemoteEvent`
- **Direction :** `Client -> Server`
- **Payload :** `Types.SetEmotePayload`
  ```luau
  {
      emoteId: Types.EmoteId?, -- "SitSky" | "RaiseLantern" | "Celebrate" | "Meditate", ou nil pour arrêter l'emote active
  }
  ```
- **Validation serveur & Anti-spam :**
  - Protégé par `SecurityGuard.CheckRateLimit(player, "RequestSetEmote", 12)` (12 requêtes / 5 s) et un cooldown par joueur de `0.45 s` (`ServerUtils.CreateCooldownTracker()`) sur le déclenchement d'une emote.
  - Valide que le payload est une table (`SecurityGuard.ValidateTable`) et que `emoteId` est soit `nil` (arrête immédiatement l'emote active), soit l'une des 4 valeurs de `Types.EmoteId`.
  - Vérifie que le personnage du joueur est vivant (`Humanoid.Health > 0`) lors d'une activation.
  - Vérifie côté serveur la condition de déblocage pour `"Meditate"` (`>= 5` étoiles découvertes au Codex ou `IsVIP == true`) ; si verrouillé, la requête est ignorée silencieusement sans modifier l'état.
  - Réinitialise automatiquement `ActiveEmote = nil` sur `player.CharacterRemoving` et nettoie toutes les tables internes sur `Players.PlayerRemoving`.
- **Exemple client :**
```luau
-- Démarrer une emote
Remotes.GetEvent("RequestSetEmote"):FireServer({
	emoteId = "SitSky",
})

-- Arrêter l'emote active
Remotes.GetEvent("RequestSetEmote"):FireServer({
	emoteId = nil,
})
```

#### N2. `PlayerEmoteChanged`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client (All)`
- **Payload :** `Types.PlayerEmoteChangedPayload`
  ```luau
  {
      userId: number,
      emoteId: Types.EmoteId?, -- emote active ou nil si arrêtée / expirée
  }
  ```
- **Notes :** Diffusé à tous les clients via `FireAllClients` dès que l'emote active d'un joueur change (activation, arrêt manuel, expiration automatique de `"Celebrate"` après `2.6 s`, mort/respawn ou déconnexion). Synchronisé avec l'attribut répliqué `Player.ActiveEmote` (`string?`) pour permettre aux clients rejoignant en cours de session d'hydrater immédiatement la pose des joueurs déjà en emote.
- **Exemple client :**
```luau
Remotes.GetEvent("PlayerEmoteChanged").OnClientEvent:Connect(function(payload: Types.PlayerEmoteChangedPayload)
	-- Appliquer ou arrêter l'animation / les particules d'emote sur le personnage de payload.userId
end)
```

---

### Domaine O — V6.5 : Game Feel (Catch Streak), Flex Social (Inspection & Podiums 3D) & Rétention Météo

> **Statut de déploiement (Phase 1 — Architecture) :** Cette section fige le contrat réseau de la mise à jour **V6.5**.
> Les **extensions non-cassantes** de payloads existants (`RequestCatchComplete`, `GetWorldState`, `WeatherChanged`, `GetLeaderboards`) ne créent aucun Remote supplémentaire. Les **2 nouveaux Remotes dédiés** (`GetPlayerInspect`, `PodiumUpdated`) seront déclarés dans `default.project.json` et `Remotes.luau` simultanément à leur branchement serveur/client en **Phase 3** (garantissant 0 erreur sur `scripts/prelaunch-audit.sh` à chaque étape).

#### O1. Extension `RequestCatchComplete` — Catch Streak & Bonus de Chance (V6.5 Phase 2)
- **Remote étendu :** `RequestCatchComplete` (`RemoteFunction`, Domaine B4) — **0 nouveau Remote**.
- **Champs additifs optionnels dans `Types.CatchResultData` (100 % rétrocompatibles) :**
  ```luau
  {
      -- Champs existants inchangés :
      caught: boolean,
      starId: Types.StarId,
      mutationId: Types.MutationId?,
      stardustEarned: number,
      entry: Types.CaughtStarEntry?,
      isNewDiscovery: boolean,
      perfectBonusApplied: boolean,
      newStardustTotal: number,
      -- Champs additifs V6.5 Phase 2 :
      streak: number?,          -- série actuelle de captures réussies consécutives (0 si échec)
      streakLuckBonus: number?, -- bonus additif de Chance actif issu du streak (0.0 .. 0.50, soit +0 % à +50 %)
      streakTierUp: boolean?,   -- true si un palier visuel/sonore vient d'être atteint (ex: 3, 5, 10)
  }
  ```
- **Attributs `Player` répliqués en miroir (pour synchronisation immédiate HUD & `CatchCancelled` / timeout) :**
  - `Player.CatchStreak: number` (`0..N`, remis à `0` sur échec, annulation ou expiration de session)
  - `Player.CatchStreakLuckBonus: number` (`0.0 .. 0.50`, ex: `+0.05` par capture réussie consécutive, plafonné à `+0.50` à `10` captures)
- **Autorité serveur :**
  - `CatchValidator.server.luau` incrémente `CatchStreak` sur chaque capture réussie (`caught == true`) et le réinitialise à `0` sur échec (`success == false`), timeout (`ERR_SESSION_EXPIRED`) ou `CatchCancelled`.
  - Le bonus `1 + streakLuckBonus` (en plus du bonus de série parfaite existant `PerfectCatchStreak`) est exposé via `Services.Register("CatchValidator", ...)` afin que `GachaSystem.server.luau` et `CatchValidator.server.luau` l'appliquent de façon autoritaire.
  - Le client (`CatchMinigame.client.luau`, `CatchBar.luau`, `ProgressHUD.client.luau`) utilise `result.streak`, `result.streakLuckBonus`, `result.streakTierUp` et les attributs `Player` pour le pitch-shifting audio progressif, l'affichage combo et les particules de palier.

#### O2. `GetPlayerInspect` *(Planifié V6.5 Phase 3 — à déclarer dans `default.project.json` en Phase 3)*
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.PlayerInspectPayload`
  ```luau
  {
      targetUserId: number, -- UserId du joueur à inspecter (en ligne ou présent dans le cache Top Podium)
  }
  ```
- **Réponse :** `ApiResponse<Types.PlayerInspectData>`
  ```luau
  {
      userId: number,
      displayName: string,
      username: string,
      titleId: Types.TitleId?,          -- titre équipé ou nil
      titleName: string?,               -- nom affiché français du titre (depuis Config.TitlesById)
      auraStarId: Types.StarId?,        -- aura équipée (lecture seule) ou nil
      companionStarId: Types.StarId?,   -- compagnon orbital équipé ou nil
      rarestStarId: Types.StarId?,      -- étoile la plus rare possédée (sac / Codex) ou nil
      rarestStarName: string?,          -- nom affiché de l'étoile la plus rare
      rarestRarity: Types.RarityId?,    -- rareté de cette étoile
      rarestMutationId: Types.MutationId?, -- meilleure mutation associée dans le sac (si présente)
      discoveredCount: number,          -- nombre d'étoiles distinctes découvertes au Codex
      totalCaught: number,              -- profile.Stats.TotalStarsCaught
      totalStardustEarned: number,      -- profile.Stats.TotalStardustEarned
      isOnline: boolean,                -- true si la cible est actuellement connectée sur ce serveur
      canTrade: boolean,                -- true si isOnline, cible ~= appelant, et aucun des deux n'est en trade/capture
  }
  ```
- **Validation serveur & Anti-spam :**
  - `SecurityGuard.CheckRateLimit(player, "GetPlayerInspect", 10)` (`ERR_RATE_LIMITED`) + cooldown `0.75 s` (`ERR_COOLDOWN_ACTIVE`).
  - Valide que `targetUserId` est un entier fini non nul (`ERR_INVALID_PAYLOAD` ; les `UserId` négatifs de Local Server Studio sont acceptés pour les playtests multi-clients).
  - Si la cible est en ligne : lit le profil autoritaire via `DataStoreManager.GetProfile(target)`, détermine l'étoile la plus rare (ordre de rareté maximal, départagé par valeur de mutation puis `BaseStardust`), et évalue `canTrade` via `TradeManager.IsPlayerInTrade`.
  - Si la cible est hors ligne mais présente dans le cache Podium/Leaderboard : retourne un snapshot léger en lecture seule (`isOnline = false`, `canTrade = false`) ; sinon retourne `ERR_TARGET_NOT_FOUND`.
- **Intégration client :**
  - Déclenché via un `ProximityPrompt` local `"AstreiaInspectPrompt"` sur les autres personnages (`R` / `ButtonL2`, `UIOffset = Vector2.new(0, 62)` pour ne jamais chevaucher `"Échanger"` `[T]` de `TradeUI.client.luau`), par clic sur une ligne dans `Leaderboards.client.luau`, ou par interaction sur les **3 Podiums 3D**.
  - Affiche la fiche modale d'inspection (`StarViewport.create` sur `rarestStarId` + `companionStarId` + bouton « Échanger » si `canTrade == true`).

#### O3. Podiums 3D Top 3 — Extension `GetLeaderboards` & `PodiumUpdated` *(Planifié V6.5 Phase 3)*
- **Source serveur :** `LeaderboardBoard.server.luau` ajoute une 4e piste `OrderedDataStore` **`ASTREIA_TopCaptures_v1`** (`profile.Stats.TotalStarsCaught`, fallback automatique sur la session locale en Studio, et fallback sur `Stardust` si aucun score de captures n'est encore enregistré).
- **Extension non-cassante de `Types.LeaderboardsSnapshotData` (retourné par `GetLeaderboards`, Domaine G4) :**
  ```luau
  {
      updatedAt: number,
      stardust: { Types.LeaderboardEntryData },
      rarity: { Types.LeaderboardEntryData },
      index: { Types.LeaderboardEntryData },
      -- Champ additif V6.5 Phase 3 :
      podium: { Types.PodiumEntryData }?, -- Top 3 (rang 1..3) pour alimenter les 3 Podiums 3D du Hub
  }
  ```
  Schéma `Types.PodiumEntryData` :
  ```luau
  {
      rank: number,                     -- 1 (Or) | 2 (Argent) | 3 (Bronze)
      userId: number,
      displayName: string,
      score: number,                    -- TotalStarsCaught (ou score de repli)
      label: string,                    -- texte formaté prêt pour le socle (ex: "142 captures")
      titleId: Types.TitleId?,          -- renseigné si le champion est en ligne ou en cache
      companionStarId: Types.StarId?,   -- compagnon orbital du champion si disponible
  }
  ```
- **Nouveau RemoteEvent léger `PodiumUpdated` *(à déclarer dans `default.project.json` en Phase 3)* :**
  - **Type :** `RemoteEvent` (`Server -> Client (All)`)
  - **Payload (`Types.PodiumUpdatedPayload`) :** `{ updatedAt: number, entries: { Types.PodiumEntryData } }`
  - **Fréquence :** émis par `LeaderboardBoard.server.luau` lors du rafraîchissement périodique (`45 s` en prod, `15 s` en Studio) **uniquement si la signature du Top 3 a changé** (zéro trafic réseau inutile).
- **Emplacement 3D & rendu :**
  - Les 3 socles architecturaux (`TopPodiums`, tagués `CollectionService` `AstreiaTopPodiums`) sont construits par `SocialHubBuilder.luau` sur `SanctuaryIsle` autour de l'offset `(24, 0, 32)` (monde `(24, 60, 32)`), face à l'allée Spawn↔Puits `(0, 60, 36)` (zone libre de l'ex-`LeaderboardBoard` désactivé).
  - Les mannequins avatars (`Players:CreateHumanoidModelFromUserId`, cachés par `userId` avec mannequin stylisé en repli si `userId <= 0` ou erreur API) sont assemblés **100 % côté client** (zéro charge serveur).

#### O4. Extension `GetWorldState` & `WeatherChanged` — Weather Teasing (V6.5 Phase 4)
- **Remotes étendus :** `GetWorldState` (Domaine A2) et `WeatherChanged` (Domaine E1) — **0 nouveau Remote**.
- **Champs additifs optionnels dans `Types.WeatherState` (100 % rétrocompatibles) :**
  ```luau
  {
      WeatherId: Types.WeatherId,
      StartedAt: number,
      EndsAt: number,
      LuckMultiplier: number,
      SpawnRateMultiplier: number,
      MutationMultiplier: number,
      -- Champs additifs V6.5 Phase 4 (Weather Teasing) :
      NextWeatherId: Types.WeatherId?,     -- prochaine météo planifiée (file d'attente prioritaire, sinon pré-tirée)
      NextWeatherStartTime: number?,       -- timestamp serveur (s) de transition prévue (= EndsAt)
  }
  ```
- **Attributs `Workspace` répliqués en miroir :**
  - `Workspace.NextWeather: Types.WeatherId`
  - `Workspace.NextWeatherStartTime: number`
- **Logique serveur (`WeatherSystem.server.luau`) :**
  - Pré-tire la prochaine météo dès l'entrée dans `applyWeather(...)` (en donnant toujours priorité à `weatherQueue[1]` si un joueur/Puits à Étoiles a acheté ou déclenché une météo).
  - Si `queuePurchasedWeather` insère un événement en tête de file (`#weatherQueue == 1`), met immédiatement à jour `NextWeatherId`, synchronise `Workspace.NextWeather` et re-diffuse `WeatherChanged` afin que tous les clients affichent la nouvelle prévision instantanément.
- **Intégration client (Phase 4) :**
  - `HUD.client.luau` : affiche la prévision dans la pilule/tooltip météo dès `T - 60 s` avant `NextWeatherStartTime` (sans augmenter la hauteur mobile).
  - `WeatherVisuals.client.luau` / `SkyFX.client.luau` : signes atmosphériques subtils dès `T - 30 s` pour les météos rares (`MeteorShower`, `AuroraBorealis`, `BloodMoon`) + toast d'annonce discret 1 seule fois par transition.

---

### Domaine P — V7 : Exploration, Observatoire, Étoiles Secrètes & Carnet d'Histoire

> **Statut de déploiement (V7 Phase 1 — Audit & Contrat Réseau) :** Cette section fige le contrat réseau complet de la mise à jour **V7**.
> - **Phase 2 (Observatoire & Constellations vivantes) :** **0 nouveau Remote** (architecture sobre retenue : dérivation autoritaire depuis `profile.UnlockedAuras` + `Config.Constellations` + 5 attributs `Player` répliqués).
> - **Phase 3 (Étoiles Secrètes « Lieu + Météo ») :** **0 nouveau Remote** (extension optionnelle `SecretCondition` dans `Types.StarConfig` et 4 nouvelles étoiles en fin de `Config.Stars`).
> - **Phase 4 (Carnet de Fragments d'Histoire & Portail Céleste Éteint) :** **1 seul nouveau `RemoteFunction`** (`RequestCollectLoreFragment`), à déclarer dans `default.project.json` et `Remotes.luau` simultanément à son branchement serveur/client en **Phase 4** (maintenant `59/59` remotes synchronisés en Phases 1–3, puis `60/60` en Phase 4, avec 0 erreur sur `scripts/prelaunch-audit.sh`).

#### P1. Observatoire / Télescope & Constellations Vivantes *(Planifié V7 Phase 2 — 0 nouveau Remote)*
- **Décision d'architecture (solution la plus sobre) :**
  - **Aucun nouveau Remote** (`GetConstellationState` et `ConstellationsUpdated` sont volontairement écartés) : chaque Constellation étant une fonction pure de `profile.UnlockedAuras` et de `Config.Constellations`, le client lit instantanément l'état complet depuis `ClientState.GetProfile().UnlockedAuras` (déjà synchronisé par `GetPlayerProfile` et `ProfileUpdated`) et lit les bonus effectifs autoritaires depuis les attributs répliqués sur `Player`.
  - **Zéro doublon 3D :** le Télescope de l'Observatoire existe déjà sur `SanctuaryIsle` dans `MapBuilder.luau` (`Workspace.FloatingIslands.SanctuaryIsle.Observatory.Telescope`, tag `AstreiaTelescope`, base à `Vector3.new(0, 61.4, -12)` sur le plateau le plus élevé de l'île). La Phase 2 lui ajoute simplement un `ProximityPrompt` nommé `"ObservatoryTelescopePrompt"` (tag `AstreiaTelescopePrompt`) et branche la vue Observatoire / voûte céleste 3D côté client (`WorldPOIs.client.luau` / `ConstellationIndex.client.luau`).
- **Configuration statique (`Config.Constellations` / `Config.ConstellationsById`) :**
  ```luau
  export type ConstellationId =
      "DawnTwilight"
      | "MistsAndShards"
      | "SolarEclipse"
      | "CrownOfAstreia"
      | "SecretStars" -- ajoutée en V7 Phase 3 avec les 4 Étoiles Secrètes

  export type ConstellationConfig = {
      Id: ConstellationId,
      DisplayName: string,
      Description: string,
      StarIds: { Types.StarId },
      AccentColor: Color3,
      SkyAzimuthDeg: number,       -- azimut sur la voûte céleste 3D (Nord = 0 deg)
      SkyElevationDeg: number,     -- élévation au-dessus de l'horizon (32 .. 55 deg)
      LuckBonus: number,           -- ex: 0.04 (+4 % Chance)
      MutationBonus: number,       -- ex: 0.04 (+4 % Mutation)
      WalkSpeedBonus: number,      -- ex: 0.05 (+5 % vitesse de déplacement)
      StardustBonus: number,       -- ex: 0.05 (+5 % Stardust à la capture)
  }
  ```
- **5 Constellations & Bonus Passifs Permanents Serveur :**
  1. **`DawnTwilight`** (*Aube & Crépuscule*) : `DawnSpark`, `TwilightMote` -> **`+5 %` vitesse de déplacement** (`WalkSpeedBonus = 0.05`).
  2. **`MistsAndShards`** (*Brumes & Éclats*) : `VesperaTear`, `NimbusWhisper`, `BorealShard` -> **`+4 %` Chance** (`LuckBonus = 0.04`).
  3. **`SolarEclipse`** (*Flamme & Nébuleuse*) : `SolsticeFlame`, `NebulaVeil`, `EclipseCrown` -> **`+4 %` Mutation** (`MutationBonus = 0.04`).
  4. **`CrownOfAstreia`** (*Cœur d'Astreia*) : `AstralSovereign`, `AstreiaHeart` -> **`+6 %` Chance + `+5 %` Stardust capture** (`LuckBonus = 0.06`, `StardustBonus = 0.05`).
  5. **`SecretStars`** (*Astres Secrets — activée en Phase 3*) : `SanctuaryVeil`, `AtollPrism`, `SpireMeteorCore`, `CrimsonZenith` -> **`+5 %` vitesse de déplacement + `+5 %` Chance** (`WalkSpeedBonus = 0.05`, `LuckBonus = 0.05`).
- **Attributs `Player` répliqués par `CodexRewards.SyncPlayerAttributes` (autoritaire serveur) :**
  - `ConstellationsCompletedCount: number` (`0..4` en Phase 2, `0..5` en Phase 3)
  - `ConstellationLuckMultiplier: number` (`1.0` .. `1.15`, appliqué dans `GachaSystem.server.luau`)
  - `ConstellationMutationBonus: number` (`0.0` .. `0.04`, appliqué dans `GachaSystem.server.luau` et `CatchValidator.server.luau`)
  - `ConstellationWalkSpeedMultiplier: number` (`1.0` .. `1.10`, appliqué au `Humanoid.WalkSpeed` de base `16 * mult` dans `DataStoreManager` / `DailyLoginManager` / `StarForgeManager` sans écrasement à l'expiration des élixirs)
  - `ConstellationStardustMultiplier: number` (`1.0` .. `1.05`, appliqué dans `CatchValidator.server.luau`)

#### P2. Étoiles Secrètes « Lieu + Météo » *(Planifié V7 Phase 3 — 0 nouveau Remote)*
- **Extension non-cassante de `Types.StarConfig` (`src/shared/Types.luau`) :**
  ```luau
  export type SecretStarCondition = {
      RequiredIsland: Types.IslandId,
      RequiredWeather: Types.WeatherId,
      Clue: string, -- indice poétique affiché dans le Codex tant que l'étoile n'est pas découverte
  }

  -- Champ additif optionnel dans Types.StarConfig :
  -- SecretCondition: SecretStarCondition?,
  ```
- **4 nouvelles `StarId` ajoutées en fin de `Config.Stars` (marquées `-- [TODO PROD]`) :**
  - `"SanctuaryVeil"` (*Soupir du Sanctuaire*, `Rare`) : `SanctuaryIsle` + `TwilightCalm`
  - `"AtollPrism"` (*Écho des Aurores*, `Epic`) : `WhisperingAtoll` + `AuroraBorealis`
  - `"SpireMeteorCore"` (*Cœur de Météore*, `Epic`) : `CelestialSpire` + `MeteorShower`
  - `"CrimsonZenith"` (*Zénith Écarlate*, `Legendary`) : `CelestialSpire` + `BloodMoon`
- **Règles d'isolation serveur & client :**
  - `StarSpawner.server.luau` : une étoile portant `SecretCondition ~= nil` n'est éligible dans `selectWeightedStar` **que** si `island.Id == SecretCondition.RequiredIsland` et `weather.WeatherId == SecretCondition.RequiredWeather`.
  - **Exclusion stricte des autres sources :** `GachaSystem.server.luau`, `CometEvent.server.luau`, `StarForgeManager.server.luau` et `Gacha.client.luau` ignorent toute entrée dont `star.SecretCondition ~= nil` (les étoiles secrètes ne peuvent être obtenues que par exploration + capture dans le monde).
  - `BadgeManager.server.luau` conserve le seuil `Config.IndexMilestonesById.Index100.RequiredStars` (`10`) pour le badge `Index100` afin de ne jamais régresser les joueurs existants.
  - `SanctuaryNPCs.server.luau` enrichit les dialogues de **Liora** (`buildLioraDialogue`) et **Orin** (`SellToOrinPrompt`) de 2 répliques d'indices chacun pour guider les joueurs vers ces 4 étoiles secrètes.

#### P3. `RequestCollectLoreFragment` & Carnet d'Histoire *(Planifié V7 Phase 4 — à déclarer dans `default.project.json` en Phase 4)*
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.CollectLoreFragmentPayload`
  ```luau
  {
      fragmentId: Types.LoreFragmentId, -- "Lore_01" .. "Lore_10"
  }
  ```
- **Réponse :** `ApiResponse<Types.CollectLoreFragmentResultData>`
  ```luau
  {
      fragmentId: Types.LoreFragmentId,
      foundCount: number,              -- nombre de fragments trouvés après collecte (1 .. 10)
      totalCount: number,              -- nombre total de fragments dans Config.LoreFragments (10)
      stardustEarned: number,          -- récompense du fragment (ex: 100 Stardust)
      completionBonusEarned: number,   -- bonus de complétion 10/10 (ex: 1000 Stardust, sinon 0)
      unlockedTitleId: Types.TitleId?, -- "StarArchivist" ("Archiviste des Étoiles") à 10/10, sinon nil
      newStardustTotal: number,        -- nouveau solde total de Stardust
      isCollectionComplete: boolean,   -- true si foundCount >= totalCount
  }
  ```
- **Validation serveur & Anti-duplication (`LoreManager.server.luau`) :**
  - `SecurityGuard.CheckRateLimit(player, "RequestCollectLoreFragment", 10)` (`ERR_RATE_LIMITED`) + cooldown `0.75 s` (`ERR_COOLDOWN_ACTIVE`).
  - Valide que `fragmentId` est une chaîne présente dans `Config.LoreFragmentsById` (`ERR_FRAGMENT_NOT_FOUND`).
  - Vérifie côté serveur la distance 3D entre le `HumanoidRootPart` vivant du joueur et la position autoritaire de la stèle `<= 22 studs` (`ERR_OUT_OF_RANGE`, sinon `SecurityGuard.RecordSuspiciousActivity`).
  - Exécute une mutation atomique `DataStoreManager.MutateProfile(player, "CollectLoreFragment", ...)` :
    - Vérifie que `profile.FoundLoreFragments[fragmentId] ~= true` (`ERR_FRAGMENT_ALREADY_FOUND` — anti-duplication strict, 1 seule collecte par compte).
    - Enregistre `profile.FoundLoreFragments[fragmentId] = true`, crédite `stardustEarned` (`+100 Stardust`) et met à jour `Stats.TotalStardustEarned`.
    - Lorsque `foundCount >= #Config.LoreFragments` (`10/10`) : crédite `completionBonusEarned` (`+1 000 Stardust`), débloque automatiquement le titre exclusif `"StarArchivist"` (*Archiviste des Étoiles*) dans `profile.UnlockedTitles`, met à jour le overhead via `SocialManager.RefreshPlayerOverhead(player)` et déclenche une sauvegarde DataStore immédiate.
  - Émet `ProfileUpdated` (`reason = "CollectLoreFragment"`) et synchronise les attributs `Player.LoreFragmentsFoundCount` et `Player.LoreFragmentsTotalCount`.
- **Persistance rétro-compatible (`DataStoreManager.server.luau`) :**
  - Nouveau champ optionnel dans `Types.PlayerProfile` : `FoundLoreFragments: { [Types.LoreFragmentId]: boolean }?`.
  - Migration sans perte : les profils existants sans ce champ sont initialisés à `{}` dans `sanitizeProfile` (validé clé par clé contre `Config.LoreFragmentsById`), sans aucune modification des autres données persistées. Si `10/10` fragments sont présents, `UnlockedTitles.StarArchivist = true` est garanti automatiquement.
- **Portail Céleste Éteint *(V7 Phase 4 — 0 Remote)* :**
  - Monument architectural placé par `MapBuilder.luau` à l'extrémité Nord-Ouest de `CelestialSpire` (`Vector3.new(-254, 140, -276)`, tag `CollectionService` `AstreiaDormantPortal`, prompt local `"DormantPortalPrompt"`).
  - Interaction 100 % client (message poétique + teaser de la future mise à jour *Archipel des Aurores*, sans appel serveur).

---

### Domaine Q — Auras Célestes (7 auras sculptées, `feat/auras-server-core`)

> **Ne pas confondre** avec les auras-étoiles du Domaine C (`profile.UnlockedAuras`, `profile.EquippedAura`, attribut `EquippedAura`, `RequestEquipAura`, `PlayerAuraChanged`), qui restent inchangées. Les Auras Célestes ont leurs propres données, leur propre remote d'équipement et leur propre attribut.

**Source de vérité des définitions :** `ReplicatedStorage.Shared.AuraConfig` (lecture seule côté client) : `AuraConfig.Auras` (trié par `SortOrder`), `AuraConfig.AurasById[id]` → `{ Id, DisplayName, Rarity, Description, UnlockHint, UnlockAnyOf, PassiveBonus?, SortOrder, Enabled }`. Ids : `SilverMoth`, `BloodPetals`, `AuroraWhale`, `GreatCometWake`, `MidnightMantle`, `AstralClock`, `FirmamentWolf` (= `Id` des modules `Client.Modules.AuraShows`). V1 : aucune aura n'a de `PassiveBonus` (purement cosmétique).

**État du joueur (pas de remote dédié, 0 doublon) :** lu dans le profil déjà fourni par `GetPlayerProfile` et poussé par `ProfileUpdated` après chaque mutation :
```luau
profile.CelestialAuras: { [string]: number }? -- auraId -> horodatage du déblocage (os.time), nil/{} si aucune
profile.EquippedCelestialAura: string?          -- auraId équipée, nil si aucune
```
Une aura est **possédée** si `profile.CelestialAuras[id] ~= nil`. Un id absent d'`AuraConfig` peut figurer dans la table (conservé pour ne jamais perdre de données) : l'ignorer à l'affichage.

**Réplication à tous les clients :** attribut `Player:GetAttribute("EquippedAuraId")` : `string`, `""` si aucune aura. Posé sur l'instance `Player` (survit au respawn), écrit uniquement par le serveur (`DataStoreManager.syncPlayerAttributes`). Le client affiche l'effet 3D de chaque joueur à partir de cet attribut (`GetAttributeChangedSignal("EquippedAuraId")`).

**Priorité d'affichage recommandée (une seule aura par personnage) :** `AstreiaAuraPreview` (banc de test admin) > `EquippedAuraId` (Aura Céleste) > `EquippedAura` (aura-étoile).

#### Q1. `RequestEquipCelestialAura`
- **Type :** `RemoteFunction`
- **Direction :** `Client -> Server -> Client`
- **Entrée :** `Types.EquipCelestialAuraPayload`
  ```luau
  {
      auraId: string, -- id AuraConfig, ou "" pour retirer l'aura équipée
  }
  ```
- **Réponse :** `ApiResponse<Types.EquipCelestialAuraResultData>`
  ```luau
  {
      equipped: string, -- id désormais équipé, "" si aucune
  }
  ```
- **Erreurs :** `ERR_RATE_LIMITED` (plus de 16 appels par fenêtre), `ERR_COOLDOWN_ACTIVE` (moins de `0.5 s` depuis le dernier appel), `ERR_INVALID_PAYLOAD` (payload non table ou `auraId` non string), `ERR_INVALID_AURA` (id inconnu, plus de 64 caractères ou `Enabled = false`), `ERR_NOT_OWNED` (aura non débloquée), `ERR_PROFILE_NOT_LOADED`, `ERR_INTERNAL`.
- **Validation serveur (`AuraService.server.luau`) :** tout est revérifié côté serveur ; la possession est contrôlée dans la mutation atomique `DataStoreManager.MutateProfile(player, "EquipCelestialAura", ...)`. Rééquiper l'aura déjà équipée est accepté. En cas de succès : `ProfileUpdated` (`reason = "EquipCelestialAura"`) au joueur et mise à jour de l'attribut `EquippedAuraId`, répliquée à tous.

#### Q2. `AuraUnlocked`
- **Type :** `RemoteEvent`
- **Direction :** `Server -> Client` (uniquement le joueur concerné)
- **Payload :** `Types.AuraUnlockedPayload`
  ```luau
  {
      auraId: string, -- id AuraConfig
      source: "Catch" | "Comet" | "Codex" | "Lore" | "Forge" | "DailyLogin" | "Mythic" | "Admin",
  }
  ```
- **Garanties :** émis **une seule fois par aura et par compte**, après l'enregistrement dans le profil (déjà présent dans le `ProfileUpdated` `reason = "CelestialAuraUnlock"` envoyé juste avant). Plusieurs auras débloquées en même temps donnent un événement par aura.
- **À la connexion :** les conditions déjà remplies par un ancien profil (Index, Lore, Forge, titre `DawnKeeper`, Mythique, étoiles secrètes possédées) débloquent l'aura dès le chargement ; l'événement peut alors partir avant que le client n'écoute. Le client doit donc aussi comparer `profile.CelestialAuras` à son dernier état connu plutôt que de dépendre uniquement de cet événement.

#### Q3. Conditions de déblocage (autorité serveur uniquement)
Une aura se débloque dès qu'**une** condition de `UnlockAnyOf` est remplie (OU). Le client peut afficher `UnlockHint` et une progression indicative, mais ne valide jamais rien.

| Aura | Rareté | Conditions (OU) |
| --- | --- | --- |
| `SilverMoth` | Rare | possède `SanctuaryVeil` · Index ≥ 25 % (`AuraConfig.RequiredIndexStars(25)` = 4/14) |
| `BloodPetals` | Epic | possède `CrimsonZenith` (n'apparaît qu'en `BloodMoon`) |
| `AuroraWhale` | Epic | capture `BorealShard` pendant `AuroraBorealis` · possède `AtollPrism` |
| `GreatCometWake` | Legendary | récolte une Comète · possède `SpireMeteorCore` |
| `MidnightMantle` | Legendary | 10/10 fragments de Lore · `Stats.TotalForges` ≥ 10 |
| `AstralClock` | Legendary | `DailyLogin.StreakDay` ≥ 7 · titre `DawnKeeper` · Index ≥ 50 % (7/14) |
| `FirmamentWolf` | Mythic | `Stats.BestRarityOrder` ≥ 6 (Mythique, Gacha compris) · Index 100 % (14/14) |

---

## 5. Codes d'erreur standardisés (`ERR_*`)

| Code d'erreur | Signification | Action UI recommandée |
| --- | --- | --- |
| `ERR_INVALID_PAYLOAD` | Format ou type de paramètre invalide. | Log dev (ne devrait pas arriver en prod). |
| `ERR_PROFILE_NOT_LOADED` | Profil joueur encore en chargement DataStore. | Afficher spinner d'accueil et réessayer. |
| `ERR_COOLDOWN_ACTIVE` | Action déclenchée trop rapidement. | Ignorer silencieusement ou griser le bouton. |
| `ERR_STAR_NOT_FOUND` | Étoile introuvable (déjà disparue ou invalide). | Retirer le marqueur local / toast discret. |
| `ERR_STAR_UNAVAILABLE` | Étoile déjà capturée ou réservée par un autre joueur. | Toast « Un autre veilleur capture cette étoile ». |
| `ERR_OUT_OF_RANGE` | Joueur trop loin de l'étoile pour son Filet/Lanterne. | Toast « Approche-toi davantage de l'étoile ». |
| `ERR_ALREADY_CATCHING` | Une session de capture est déjà en cours. | Empêcher d'ouvrir un second mini-jeu. |
| `ERR_SESSION_NOT_FOUND` | `sessionId` inconnu ou expiré côté serveur. | Fermer proprement le mini-jeu. |
| `ERR_SESSION_EXPIRED` | Temps maximal de capture dépassé. | Afficher animation « L'étoile s'est envolée ». |
| `ERR_INVALID_DURATION` | Capture terminée plus vite que `minDuration`. | Fermer le mini-jeu (protection anti-cheat). |
| `ERR_INVALID_ACCURACY` | `accuracy` hors de `[0, 1]` ou NaN. | Fermer le mini-jeu (protection anti-cheat). |
| `ERR_INSUFFICIENT_STARDUST` | Solde de Stardust insuffisant. | Secouer le compteur de Stardust + toast. |
| `ERR_INVENTORY_FULL` | Sac d'étoiles plein (`MaxInventoryStars = 200`). | Proposer au joueur de vendre des étoiles. |
| `ERR_ALREADY_OWNED` | Équipement déjà acheté. | Mettre à jour l'état du bouton en « Équiper ». |
| `ERR_NOT_OWNED` | Équipement, aura ou titre non débloqué(e). | Bloquer l'équipement et afficher le prérequis. |
| `ERR_INVALID_EQUIPMENT` | ID d'équipement ou catégorie invalide. | Log dev. |
| `ERR_INVALID_AURA` | ID d'aura introuvable dans `Config.StarsById`. | Log dev. |
| `ERR_INVALID_COUNT` | Nombre de tirages Gacha différent de `1` ou `10`. | Log dev. |
| `ERR_STAR_LOCKED` | Tentative de vente d'une étoile verrouillée. | Toast « Déverrouille cette étoile avant de la vendre ». |
| `ERR_NO_STARS_TO_SELL` | Aucune étoile non verrouillée à vendre. | Toast « Aucune étoile vendable dans ton sac ». |
| `ERR_QUEST_NOT_FOUND` | Quête journalière introuvable dans les quêtes actives du jour. | Rafraîchir le panneau de quêtes. |
| `ERR_QUEST_INCOMPLETE` | Objectif de la quête (ou des 3 quêtes du jour) non encore atteint. | Laisser le bouton « Réclamer » désactivé. |
| `ERR_QUEST_ALREADY_CLAIMED` | Récompense de quête ou bonus journalier déjà réclamé. | Afficher l'état « Réclamé ». |
| `ERR_MILESTONE_NOT_FOUND` | Palier d'Index inconnu dans `Config.IndexMilestonesById`. | Log dev. |
| `ERR_MILESTONE_LOCKED` | Nombre d'étoiles découvertes insuffisant pour ce palier. | Afficher la progression restante du Codex. |
| `ERR_MILESTONE_ALREADY_CLAIMED` | Palier d'Index déjà réclamé. | Afficher le palier comme « Obtenu ». |
| `ERR_INVALID_TITLE` | ID de titre introuvable dans `Config.TitlesById`. | Log dev. |
| `ERR_INVALID_PRODUCT` | Clé ou type (`kind`) de Gamepass / DevProduct inconnu dans `Config`. | Log dev / rafraîchir la boutique Robux. |
| `ERR_PRODUCT_NOT_CONFIGURED` | `AssetId` ou `ProductId` encore à `0` (non publié sur Roblox). | Toast « Produit bientôt disponible ». |
| `ERR_RATE_LIMITED` | Trop de requêtes réseau envoyées sur une courte fenêtre (anti-spam serveur). | Afficher un toast discret et ralentir les requêtes. |
| `ERR_AUTO_ROLL_LOCKED` | Tentative d'utilisation d'Auto-Roll Gacha sans posséder le Gamepass `AutoRollGacha`. | Ouvrir la fenêtre d'achat du Gamepass `AutoRollGacha`. |
| `ERR_INVALID_CODE` | Code promotionnel inconnu. | Secouer le champ texte + toast « Code inconnu ». |
| `ERR_CODE_ALREADY_REDEEMED` | Code promotionnel déjà utilisé par ce joueur. | Toast « Tu as déjà utilisé ce code ». |
| `ERR_CODE_EXPIRED` | Code promotionnel désactivé / expiré. | Toast « Ce code a expiré ». |
| `ERR_DAILY_NOT_READY` | Récompense Daily Login déjà réclamée (cooldown 20 h non écoulé). | Afficher le compte à rebours jusqu'à `NextClaimAt`. |
| `ERR_TRADE_SELF` | Tentative d'envoyer une invitation de trade à soi-même. | Désactiver le bouton d'échange sur sa propre ligne. |
| `ERR_TARGET_NOT_FOUND` | Joueur cible introuvable ou déconnecté du serveur. | Toast « Ce joueur n'est plus sur le serveur ». |
| `ERR_TRADE_BUSY` | L'expéditeur ou la cible est déjà occupé(e) (en trade, en capture ou en cooldown). | Toast « Ce joueur est déjà occupé pour le moment ». |
| `ERR_INVITE_NOT_FOUND` | Invitation de trade introuvable, expirée ou déjà traitée. | Fermer la notification d'invitation. |
| `ERR_TRADE_NOT_FOUND` | Session de trade introuvable ou n'impliquant pas ce joueur. | Fermer proprement la fenêtre de trade. |
| `ERR_TRADE_INVALID_STATE` | Action incompatible avec le `status` courant de la session de trade. | Resynchroniser l'UI depuis le dernier `TradeStateChanged`. |
| `ERR_TRADE_ITEM_LOCKED` | Étoile verrouillée (`Locked == true`) ou déjà engagée dans un échange actif. | Toast « Déverrouille cette étoile avant de l'échanger ». |
| `ERR_TRADE_TOO_MANY_ITEMS` | Offre dépassant `Config.Trading.MaxItemsPerSide` (`6` étoiles maximum par côté). | Empêcher l'ajout au-delà de 6 emplacements. |
| `ERR_TRADE_SAFETY_DELAY` | Confirmation envoyée avant l'expiration du délai de sécurité (`confirmUnlockAt`, 2 s). | Garder le bouton Confirmer grisé avec compte à rebours. |
| `ERR_INVALID_RECIPE` | `recipeId` inconnu dans `Config.ForgeRecipes`. | Rafraîchir le catalogue de la Forge. |
| `ERR_INSUFFICIENT_STARS` | Nombre d'étoiles déverrouillées insuffisant pour la recette de Forge. | Afficher le compteur `disponibles / requis`. |
| `ERR_INVALID_STAR_RARITY` | Une étoile sélectionnée ne correspond pas à la rareté exigée par la recette. | Filtrer la sélection par `recipe.RequiredRarity`. |
| `ERR_FRAGMENT_NOT_FOUND` *(planifié V7 Phase 4)* | `fragmentId` inconnu dans `Config.LoreFragmentsById`. | Log dev / ignorer la stèle. |
| `ERR_FRAGMENT_ALREADY_FOUND` *(planifié V7 Phase 4)* | Fragment d'Histoire déjà collecté par ce joueur. | Marquer la stèle comme déjà lue localement. |
| `ERR_INTERNAL` | Erreur interne serveur inattendue. | Toast générique « Une perturbation stellaire est survenue ». |

---

## 6. Notes d'intégration pour Claude Code (`src/client/`)

### 6.1 Séquence de démarrage recommandée
1. Connecter d'abord les écouteurs `OnClientEvent` (`ProfileUpdated`, `StarSpawned`, `StarDespawned`, `WeatherChanged`, `RareDiscoveryAnnounced`, `PlayerAuraChanged`, `DailyQuestUpdated`, `IndexMilestoneUnlocked`, `PlayerTitleChanged`, `PlayerCompanionChanged`, `GlobalAnnouncement`, `MonetizationUpdated`, `ActiveBoostsUpdated`, `TradeInviteReceived`, `TradeStateChanged`, `TutorialUpdated`, `ForgeCompleted`, `AfkRewardTick`, `RitualStateChanged`, `BadgeUnlocked`, `PlayerEmoteChanged`).
2. Appeler en parallèle `GetPlayerProfile:InvokeServer()`, `GetWorldState:InvokeServer()`, `GetMonetizationState:InvokeServer()`, `GetDailyLoginState:InvokeServer()`, `GetTutorialState:InvokeServer()`, `GetForgeCatalog:InvokeServer()`, `GetRitualState:InvokeServer()` et (optionnellement) `GetSocialRoster:InvokeServer()` / `GetLeaderboards:InvokeServer()`.
3. Hydrater l'état client (HUD, inventaire et capacité effective `EffectiveMaxInventory`, équipement, quêtes journalières, paliers d'Index, titres, compagnon, Gamepasses / Auto-Roll / Bonus d'amis, Daily Login 7 jours, boosts temporaires actifs, tutoriel d'onboarding 3 étapes, météo courante, étoiles déjà actives dans `WorldStateData.ActiveStars`).
4. Parcourir `Players:GetPlayers()` et lire `player:GetAttribute("EquippedAura")`, `player:GetAttribute("EquippedCompanion")`, `player:GetAttribute("EquippedTitle")` ainsi que `player:GetAttribute("ActiveEmote")` (ou utiliser le résultat de `GetSocialRoster`) pour afficher immédiatement les auras, compagnons, titres et emotes des joueurs déjà présents.

### 6.2 Conventions d'attributs répliqués par le serveur
Pour faciliter la lecture visuelle côté client sans appels réseau supplémentaires :

- Sur chaque ancre créée dans `Workspace.SpawnedStars` (nommée `<InstanceId>`) :
  - `StarInstanceId: string`
  - `StarId: Types.StarId`
  - `IslandId: Types.IslandId`
  - `ExpiresAt: number`
  - `IsReserved: boolean`
- Sur chaque instance `Player` :
  - `EquippedAura: string?` (`StarId` ou `nil`)
  - `EquippedAuraId: string` (id `AuraConfig` ou `""`) — Aura Céleste équipée (Domaine Q), distincte de `EquippedAura`
  - `EquippedCompanion: string?` (`StarId` ou `nil`) — compagnon étoile orbital équipé (V2 Phase 5)
  - `EquippedNet: string` (`EquipmentId`)
  - `EquippedLantern: string` (`EquipmentId`)
  - `EquippedTitle: string?` (`TitleId` ou `nil`) — titre V2 affiché au-dessus du personnage
  - `ToolTimingZoneBonus: number` — bonus combiné de zone de timing (`Net + Lantern`)
  - `ToolCatchSpeedMultiplier: number` — multiplicateur combiné de vitesse de capture (`Net * Lantern`)
  - `ToolLuckMultiplier: number` — multiplicateur de chance combiné des outils (`Net * Lantern`)
  - `ToolCatchRange: number` — portée effective de capture (`BaseCatchRange + Net + Lantern`)
  - *(Optionnels / bonus Phases 4–5)* `CodexDiscoveredCount: number`, `CodexLuckMultiplier: number`, `CodexTierName: string`
  - *(Optionnels / bonus Phase 5)* `PerfectCatchStreak: number`, `StreakMutationBonus: number`
  - *(Catch Streak V6.5 Phase 2 — planifié)* `CatchStreak: number`, `CatchStreakLuckBonus: number` (`0.0 .. 0.50`)
  - *(Optionnels / bonus Phase 5)* `QuestsCompletedCount: number`, `QuestsTotalCount: number`
  - *(Optionnels / bonus Phase 6)* `CampfireBuffActive: boolean`, `CampfireBuffIsCoop: boolean`, `CampfireBuffEndsAt: number`, `CampfireLuckMultiplier: number`, `CampfireMutationBonus: number`
  - *(Daily Login 7 jours — V3 Phase 7)* `DailyStreakDay: number`, `DailyRewardReady: boolean`, `DailyNextClaimAt: number`
  - *(Boosts Temporaires — V3 Phase 7 & V5 Phase 12)* `ActiveBoostLuckMultiplier: number` — multiplicateur de chance cumulé des boosts actifs (`1.0` si aucun)
  - *(Boosts Temporaires — V3 Phase 7 & V5 Phase 12)* `ActiveBoostMutationBonus: number` — bonus additif de mutation cumulé des boosts actifs (`0.0` si aucun)
  - *(Boosts Temporaires — V5 Phase 12)* `ActiveBoostSpeedMultiplier: number` — multiplicateur cumulé de vitesse de capture des élixirs actifs (`1.0` si aucun, max `2.5`)
  - *(Boosts Temporaires — V3 Phase 7 & V5 Phase 12)* `ActiveBoostExpiresAt: number` — timestamp serveur (s) de fin du boost actif le plus long (`0` si aucun)
  - *(Monétisation & Amis — V2 Phase 6)* `HasDoubleLuck: boolean` — possession du Gamepass `DoubleLuck`
  - *(Monétisation & Amis — V2 Phase 6)* `IsVIP: boolean` — possession du Gamepass `VIPGolden`
  - *(Monétisation & Amis — V2 Phase 6)* `HasAutoRoll: boolean` — possession du Gamepass `AutoRollGacha`
  - *(Monétisation & Amis — V2 Phase 6)* `MaxInventoryStars: number` — capacité effective du sac d'étoiles (`200` + bonus Gamepasses)
  - *(Monétisation & Amis — V2 Phase 6)* `FriendCountOnServer: number` — nombre d'amis Roblox présents sur le serveur
  - *(Monétisation & Amis — V2 Phase 6)* `FriendLuckMultiplier: number` — multiplicateur de chance d'amis (`1.0` .. `1.20`)
  - *(Trading & Groupe Roblox — V3 Phase 8)* `IsInTrade: boolean` — `true` tant que le joueur participe à une session de trade active
  - *(Trading & Groupe Roblox — V3 Phase 8)* `IsGroupMember: boolean` — `true` si le joueur est membre du groupe Roblox `Config.Launch.RobloxGroupId`
  - *(Trading & Groupe Roblox — V3 Phase 8)* `GroupLuckMultiplier: number` — multiplicateur de chance Groupe (`1.10` si membre, `1.0` sinon)
  - *(Tutoriel d'Onboarding — V4 Phase 10)* `TutorialCompleted: boolean` — `true` lorsque le tutoriel 3 étapes est terminé ou passé
  - *(Tutoriel d'Onboarding — V4 Phase 10)* `TutorialCurrentStep: number` — étape courante du tutoriel (`1..3`, ou `4` si terminé/passé)
  - *(Intro Cinématique — V6 Phase 1)* `IntroSeen: boolean` — `true` lorsque le joueur a déjà vu l'intro cinématique (ou a été migré depuis un profil existant ayant déjà capturé/tiré)
  - *(Emotes Cozy — V6 Phase 2)* `ActiveEmote: string?` — identifiant de l'emote cozy active (`"SitSky" | "RaiseLantern" | "Celebrate" | "Meditate"`) ou `nil` si aucune emote n'est active
  - *(Constellations Vivantes — planifié V7 Phase 2)* `ConstellationsCompletedCount: number`, `ConstellationLuckMultiplier: number` (`1.0..1.15`), `ConstellationMutationBonus: number` (`0.0..0.04`), `ConstellationWalkSpeedMultiplier: number` (`1.0..1.10`), `ConstellationStardustMultiplier: number` (`1.0..1.05`)
  - *(Carnet d'Histoire — planifié V7 Phase 4)* `LoreFragmentsFoundCount: number` (`0..10`), `LoreFragmentsTotalCount: number` (`10`)
  - *(Zone AFK Feu du Crépuscule — V5 Phase 12)* `AfkZoneActive: boolean`, `AfkZoneSeated: boolean`, `AfkZoneMinutes: number`, `AfkZoneMultiplier: number`, `AfkZoneNextTickAt: number`, `AfkZoneSessionEarned: number`, `AfkZoneCapReached: boolean`, `AfkZoneVipBonus: boolean`
- Sur `Workspace` *(météo live, file d'attente & Semaine de Lancement)* :
  - `CurrentWeather: Types.WeatherId`, `WeatherStartedAt: number`, `WeatherEndsAt: number`
  - *(Weather Teasing V6.5 Phase 4 — planifié)* `NextWeather: Types.WeatherId`, `NextWeatherStartTime: number`
  - `WeatherLuckMultiplier: number`, `WeatherSpawnRateMultiplier: number`, `WeatherMutationMultiplier: number`
  - `Workspace.WeatherQueueLength: number` *(attribut `WeatherQueueLength` sur `Workspace` — nombre d'événements météo serveur en attente, V2 Phase 6)*
  - `Workspace.LaunchEventActive: boolean` *(attribut `LaunchEventActive` sur `Workspace` — `true` tant que la Semaine de Lancement est active, V3 Phase 8)*
  - `Workspace.LaunchEventStardustMultiplier: number` *(attribut `LaunchEventStardustMultiplier` sur `Workspace` — multiplicateur de Stardust actif pendant l'événement de lancement, `1.50` par défaut, V3 Phase 8)*
  - *(Rituel Coopératif Serveur — V5 Phase 13)* `Workspace.RitualProgress: number` (`0..Target`), `Workspace.RitualTarget: number` (`60` si `< 4` joueurs, `100` sinon), `Workspace.RitualActive: boolean`, `Workspace.RitualEndsAt: number`, `Workspace.RitualLuckMultiplier: number` (`1.0` ou `4.0`)
  - *(Heure Dorée Horaire — V5 Live Ops)* `Workspace.GoldenHourActive: boolean`, `Workspace.GoldenHourEndsAt: number`, `Workspace.GoldenHourNextAt: number` *(timestamp Unix de la prochaine heure pile)*, `Workspace.GoldenHourStardustMultiplier: number` (`1.0` ou `2.0`)
- **Stèle 3D héritée `LeaderboardBoard` vs Hub Social (`SocialHub` / `HubMonoliths`) :**
  - Lorsque la zone 3D `SocialHub` ou `HubMonoliths` est présente dans le monde (`Workspace`), la stèle 3D héritée `LeaderboardBoard` est **désactivée automatiquement** côté serveur pour éviter tout doublon visuel, tout en conservant le remote `GetLeaderboards` 100 % actif et rétrocompatible pour le client et les monolithes du Hub.

### 6.3 Frontière Client (simulation/présentation) vs Serveur (autorité)

| Responsabilité | Côté Client (`src/client/`) | Côté Serveur (`src/server/`) |
| --- | --- | --- |
| **Mini-jeu de capture** | Affiche la barre/anneau cozy, calcule `accuracy` (`0..1`), joue les sons et effets. | Valide la distance, la réservation, le temps écoulé (`minDuration`..`maxDuration`), décide la mutation et le gain réel. |
| **Étoiles filantes** | Traînée lumineuse, flottement, particules, ProximityPrompt / interaction. | Décide quand, où et quelle étoile spawn, gère la durée de vie (`75 s`) et le cap (`18`). |
| **Gacha / Auras** | Animation de constellation, révélation dramatique selon la rareté, VFX 3D autour du personnage. | Déduit les Stardust, tire le RNG avec chance & pity (`50` / `200`), persiste `UnlockedAuras`. |
| **Météo globale** | Transitions douces de `Lighting`, `Atmosphere`, particules d'aurore ou pluie de météores, musique. | Tire et planifie les cycles météo, applique les multiplicateurs de chance, spawn et mutation. |
| **Données & Boutique** | Affiche les prix/stats depuis `Config`, propose vente/verrouillage/achat. | Vérifie les fonds, applique les transactions, sauvegarde dans DataStore. |
| **Monétisation & Amis** | Affiche le catalogue Robux depuis `Config`, appelle `RequestPromptPurchase`, affiche le badge Bonus d'Amis et l'état Auto-Roll. | Valide `MarketplaceService` (`ProcessReceipt` idempotent, `UserOwnsGamePassAsync`), calcule le bonus d'amis, applique le rate-limiting global et met en file les météos serveur. |
| **Trading & Lancement** | Affiche invitations, fenêtre d'échange bilatérale, compte à rebours `confirmUnlockAt`, badges Groupe & Semaine de Lancement. | Verrouille les `EntryId`, applique la double validation + délai 2 s, exécute l'échange atomique sans modifier le Codex, sauvegarde immédiatement les 2 profils, attribue les bonus Groupe/Lancement. |
| **Tutoriel d'Onboarding** | Affiche le bandeau/checklist 3 étapes depuis `Config.Tutorial`, le bouton « Passer » (`RequestSkipTutorial`) et les célébrations sur `TutorialUpdated`. | Suit de façon autoritaire les 3 jalons (`FirstCatch`, `FirstGacha`, `FirstEquipAura`), persiste `profile.Tutorial`, réplique `TutorialCompleted`/`TutorialCurrentStep` et crédite la récompense unique de `150` Stardust. |
| **Forge, Zone AFK, Rituel & Badges (V5)** | Affiche la Forge Stellaire, le widget Feu du Crépuscule (`RequestAfkTeleport`), la jauge coopérative et les toasts de badges ; anime les POIs 3D via `CollectionService`. | Exécute les forges de façon atomique (`StarForgeManager`), verse les ticks AFK plafonnés (`AfkZoneManager`), orchestre la jauge coopérative (`RitualEventManager`) et attribue les badges (`BadgeManager`). |
| **Emotes Cozy (V6 Phase 2)** | Affiche la roue/barre d'emotes, envoie `RequestSetEmote`, anime les poses/particules locales et distantes à partir de `PlayerEmoteChanged` et `Player.ActiveEmote`. | Valide le payload, le rate-limit (`12 / 5 s`), le cooldown (`0.45 s`), la condition de déblocage de `"Meditate"` (`>= 5` étoiles Codex ou VIP), gère l'expiration `"Celebrate"` (`2.6 s`) et réplique `Player.ActiveEmote` + `PlayerEmoteChanged`. |
| **Exploration, Constellations & Lore (V7)** | Caméra Observatoire + constellations 3D dans la voûte céleste, indices d'étoiles secrètes dans le Codex, Carnet d'Histoire UI, interaction locale sur le Portail Céleste Éteint. | Calcule et applique les bonus passifs des Constellations (Chance, Mutation, WalkSpeed, Stardust), spawn conditionnel « Lieu + Météo » des 4 étoiles secrètes (exclues du Gacha/Forge/Comète), valide distance + anti-duplication de `RequestCollectLoreFragment` et débloque le titre `StarArchivist` à `10/10`. |

### 6.4 Tags `CollectionService` 3D & Auto-mount `AstreiaAssets`

#### Tags `CollectionService` utilisés pour les POIs 3D

Ces 4 tags garantissent le découplage entre la construction du monde (`src/world/`) et les animations/interactions locales (`src/client/WorldPOIs.client.luau`), aussi bien pour la géométrie procédurale que pour les modèles 3D importés :

| Tag `CollectionService` | Posé par | Cible | Rôle côté Client (`WorldPOIs.client.luau` / rendu) |
| --- | --- | --- | --- |
| `AstreiaForgeAnvil` | `SocialHubBuilder.luau` | `Model` de la Forge Stellaire (`StarForgeAnvil`) | Anime le flottement/rotation de `ForgePrism` et déclenche un flash lumineux sur `ForgeCompleted`. |
| `AstreiaForgePrompt` | `SocialHubBuilder.luau` | `ProximityPrompt` de la Forge Stellaire | Déclenche l'ouverture du panneau Forge Stellaire (touche `E` / bouton manette `X`). |
| `AstreiaRitualAltar` | `SocialHubBuilder.luau` | `Model` de l'Autel du Rituel Coopératif (`RitualAltar`) | Anime `RitualCrystal`, `RitualRing1`, `RitualRing2`, le faisceau lumineux et met à jour `StatusLabel` sur `RitualStateChanged`. |
| `AstreiaTelescope` | `MapBuilder.luau` | `Model` du Télescope de l'Observatoire (`Telescope`) | Identifie le télescope de l'Observatoire (supporte l'attribut optionnel `YawDegrees: number` sur le modèle source importé). |
| `AstreiaTopPodiums` *(V6.5 Phase 3)* | `SocialHubBuilder.luau` | `Model` des 3 Podiums Top 3 (`TopPodiums`) | Identifie les 3 socles Or/Argent/Bronze sur `SanctuaryIsle` pour monter les mannequins avatars clients, les plaques de score et le prompt d'inspection (`GetPlayerInspect`). |
| `AstreiaTelescopePrompt` *(planifié V7 Phase 2)* | `MapBuilder.luau` | `ProximityPrompt` (`ObservatoryTelescopePrompt`) sur `Telescope` | Déclenche la vue cinématique de l'Observatoire / voûte céleste des Constellations vivantes. |
| `AstreiaLoreFragment` *(planifié V7 Phase 4)* | `MapBuilder.luau` / `LoreManager.server.luau` | `Model` de chaque stèle/cristal d'Histoire (attribut `LoreFragmentId`) | Anime le cristal/halo (atténué une fois collecté) et appelle `RequestCollectLoreFragment` à l'activation du prompt. |
| `AstreiaDormantPortal` *(planifié V7 Phase 4)* | `MapBuilder.luau` | `Model` du Portail Céleste Éteint (`CelestialSpire` NW) | Affiche le teaser poétique local *Archipel des Aurores* à l'activation du prompt `DormantPortalPrompt`. |

#### Noms d'auto-mount dans `ReplicatedStorage.AstreiaAssets`

`AssetModels.TryCloneImported(assetName)` recherche automatiquement chaque modèle (récursivement) dans `ReplicatedStorage.AstreiaAssets` (et en secours côté serveur dans `ServerStorage.AstreiaAssets`, ainsi que dans les conteneurs legacy `AstreiaMeshes` et `AstreiaWorld`). Tout modèle absent bascule silencieusement sur son équivalent procédural :

| Nom exact dans `ReplicatedStorage.AstreiaAssets` | Usage | Priorité / Détails d'auto-mount |
| --- | --- | --- |
| `AstreiaCompanion_<StarId>` | Compagnon 3D dédié à une étoile précise | **Prioritaire** sur `AstreiaCompanion` (préserve les matériaux/couleurs propres au modèle). 10 `StarId` valides : `DawnSpark`, `TwilightMote`, `VesperaTear`, `NimbusWhisper`, `BorealShard`, `SolsticeFlame`, `NebulaVeil`, `EclipseCrown`, `AstralSovereign`, `AstreiaHeart`. |
| `AstreiaCompanion` | Compagnon 3D générique | Utilisé si aucun `AstreiaCompanion_<StarId>` n'existe pour l'étoile équipée (teinté selon `Config.StarsById[starId]`). |
| `AstreiaLantern` | Lanterne équipée | Remplace la lanterne procédurale (`AssetModels.BuildLantern`). |
| `AstreiaNet_T1_Osier` | Filet Tier 1 (`StarterNet`) | Remplace le filet procédural Tier 1 (`AssetModels.BuildNet`). |
| `AstreiaNet_T2_Soie` | Filet Tier 2 (`SilkweaveNet`) | Remplace le filet procédural Tier 2 (`AssetModels.BuildNet`). |
| `AstreiaNet_T3_Aurore` | Filet Tier 3 (`AuroraNet` & `AstreiaNet`) | Remplace les filets procéduraux Tier 3/4 (`AssetModels.BuildNet`). |
| `AstreiaTelescope` | Télescope de l'Observatoire | Remplace le télescope procédural dans `MapBuilder.luau` (tagué `AstreiaTelescope` ; ajoute une lumière sur la pièce `Lens*` si présente). |
| `AstreiaForgeAnvil` | Enclume de la Forge Stellaire *(optionnel)* | Remplace le socle/enclume dans `SocialHubBuilder.luau` (tagué `AstreiaForgeAnvil` ; conserve ou réattache `AstreiaForgePrompt`, `ForgePrism` et le billboard). |
| `AstreiaRitualAltar` | Autel du Rituel Coopératif *(optionnel)* | Remplace le podium dans `SocialHubBuilder.luau` (tagué `AstreiaRitualAltar` ; conserve ou réattache `RitualCrystal`, `RitualRing1`, `RitualRing2` et `StatusLabel`). |

### 6.5 Console Admin In-Game (`RequestAdminAction` & `Player.AstreiaIsAdmin`)

- **Attribut `Player.AstreiaIsAdmin: boolean`** : posé exclusivement côté serveur dans `AdminCommands.server.luau` (`RunService:IsStudio()`, créateur de la place `game.CreatorId`, ou `Config.AdminUserIds`). Permet au client (`AdminPanelUI.client.luau`) de n'afficher le bouton/panneau `ADMIN` qu'aux administrateurs autorisés.
- **RemoteFunction `RequestAdminAction`** (`Types.AdminActionPayload` → `Types.ApiResponse<Types.AdminActionResultData>`) : vérifie systématiquement `isAuthorizedAdmin(player)` + rate-limit serveur avant toute exécution (rejette tout joueur non autorisé avec `ERR_NOT_AUTHORIZED` + `SecurityGuard.RecordSuspiciousActivity`). Actions supportées : `boost_luck`, `add_stardust`, `golden_hour`, `trigger_ritual`, `set_streak`, `unlock_all_auras`, `equip_aura`, `drop_star`, `unlock_all_codex`, `unlock_all_lore`, `star_burst`, `set_weather`, `spawn_comet`, `teleport`, `refresh_podiums`.

