# ASTREIA — Auras Célestes : architecture serveur et équilibrage

Branche `feat/auras-server-core`. Contrat client : `src/shared/NetworkContract.md`, Domaine Q.

## 1. Architecture

| Élément | Fichier | Rôle |
|---|---|---|
| Définitions | `src/shared/AuraConfig.luau` | 7 auras, conditions OU, bonus éventuel, validation au chargement |
| Service | `src/server/AuraService.server.luau` | Déblocage, équipement, bonus passif, `RequestEquipCelestialAura`, `AuraUnlocked` |
| Sauvegarde | `src/server/DataStoreManager.server.luau` | Champs `CelestialAuras`, `EquippedCelestialAura` du profil existant ; attribut `EquippedAuraId` |
| Événements | `CatchValidator` (`OnCatch`), `CometEvent` (`OnCometHarvest`) | Conditions liées à une action |

Déblocage :
- conditions d'état (lues dans le profil) : évaluées au chargement du profil et après chaque `MutateProfile` (hook comme `BadgeManager`), donc rétroactives ;
- conditions d'événement : évaluées au moment de la capture ou de la récolte ;
- la possession est revérifiée dans la mutation : une aura n'est jamais accordée deux fois.

## 2. Données sauvegardées

```luau
profile.CelestialAuras: { [string]: number }? -- auraId -> os.time() du déblocage
profile.EquippedCelestialAura: string?
```

- Anciens profils : `{}` et `nil`, sans changement de `SchemaVersion`.
- Ids inconnus d'`AuraConfig` : conservés (max 64 entrées, 64 caractères), jamais équipables.
- Aura équipée non possédée, inconnue ou désactivée : retirée au chargement.

## 3. Bonus passifs (Phase 4)

### Décision V1 : purement cosmétique
Aucune aura n'a de `PassiveBonus`. Raisons :
- la chance du Gacha est déjà un produit de 9 facteurs (météo, outils, Codex, constellations, feu de camp, Gamepass DoubleLuck et amis, boosts, groupe, rituel x4, série) : un 10e facteur empile encore la chance ;
- la capture n'a pas de chance personnelle (seule la mutation reçoit des bonus additifs) ;
- des bonus différents par aura pousseraient à changer d'aura selon l'activité au lieu de porter celle qu'on aime.

### Mécanisme prêt, désactivé
Un seul type de bonus est prévu : `PassiveBonus = { CatchStardustMultiplier = x }`, avec `x` entre `1.0` et `1.1` (vérifié par `AuraConfig` au chargement et borné une seconde fois par `AuraService`).
- Il ne s'applique qu'au Stardust immédiat des **captures** (`CatchValidator`), pas au Gacha, à la Comète, à la Forge, à la vente, ni au bonus de première découverte.
- Il n'existe pas de seconde formule : c'est un facteur de plus dans le produit existant, valant `1.0` tant qu'aucune aura n'a de bonus.
- Il faut posséder et équiper l'aura ; une seule aura est équipée, donc un seul bonus au maximum.

### Formule du Stardust à la capture

```
valeur        = BaseStardust x ValueMultiplier(rareté) x ValueMultiplier(mutation) x 1.25 (si parfait)
immédiat      = max(1, round(valeur x 0.25))
gagné         = max(1, round(immédiat
                  x (1 + 0.04 x min(série, 5))        -- série de captures parfaites, 1.00 .. 1.20
                  x lancement                         -- 1.00 ou 1.50
                  x heure dorée                       -- 1.00 ou 2.00
                  x constellations                    -- 1.00 .. 1.05
                  x aura                              -- 1.00 (V1), 1.00 .. 1.10 si activé
                ))
              + bonus de première découverte (non multiplié)
```

### Exemples chiffrés (Éclat Boréal, Rare, capture parfaite, sans mutation)
`valeur = 120 x 1.9 x 1.25 = 285`, `immédiat = round(71.25) = 71`.

| Situation | Calcul | V1 (aura x1.00) | Si aura x1.03 |
|---|---|---|---|
| Aucun bonus | 71 | 71 | 73 |
| Série 5 | 71 x 1.20 | 85 | 88 |
| Série 5 + lancement + heure dorée + constellations max | 71 x 1.20 x 1.50 x 2.00 x 1.05 | 268 | 276 |

Si un bonus est activé plus tard, la recommandation est un `+3 %` identique pour toutes les auras : +2 à +8 Stardust par capture dans les cas ci-dessus, insignifiant face à l'heure dorée (x2) mais visible.

## 4. QA : `/testauras` (Phase 5)

Réservé à Studio, au créateur de la place et à `Config.AdminUserIds` (même contrôle `isAuthorizedAdmin` que les autres commandes, tentative non autorisée journalisée par `SecurityGuard`). Résultats dans la console développeur (F9).

| Commande | Effet |
|---|---|
| `/testauras` ou `/testauras etat` | Liste les 7 auras (possédée, verrouillée, équipée), le champ du profil et l'attribut `EquippedAuraId` |
| `/testauras unlock <auraId>` | Débloque une aura (source `Admin`, envoie `AuraUnlocked`) |
| `/testauras unlock all` | Débloque les 7 |
| `/testauras equip <auraId>` | Équipe via le même chemin que le remote (refusé si non possédée) |
| `/testauras unequip` | Retire l'aura |
| `/testauras simulate catch <starId> [weatherId]` | Rejoue seulement la vérification des conditions de capture (météo actuelle si omise) ; ne donne ni étoile ni Stardust |
| `/testauras simulate comet` | Rejoue seulement la vérification d'une récolte de comète |
| `/testauras eval` | Force la réévaluation des conditions d'état |
| `/testauras reset` | Studio : efface les Auras Célestes **de l'admin uniquement** ; les conditions d'état les redonnent aussitôt. Serveur live : exige `/testauras reset confirmer` |

Limite du reset : les auras obtenues par un événement (AuroraWhale via capture pendant l'aurore, GreatCometWake via comète) ne reviennent pas toutes seules.

Scénarios de test conseillés :
1. Profil neuf : `etat` (tout verrouillé, attribut `''`), `equip SilverMoth` (refus `ERR_NOT_OWNED`).
2. `unlock SilverMoth`, `equip SilverMoth` : attribut `SilverMoth` visible par un 2e client ; respawn (réinitialiser le personnage) : attribut conservé ; quitter et revenir : toujours équipée.
3. `unlock SilverMoth` deux fois : la 2e débloque 0 aura (pas de doublon, pas de 2e `AuraUnlocked`).
4. `/testv7 secret CrimsonZenith` puis capture : BloodPetals se débloque (source `Catch`).
5. `/adminweather AuroraBorealis`, `/admindrop BorealShard none Catch` ne compte pas (ce n'est pas une capture) ; une vraie capture d'Éclat Boréal pendant l'aurore débloque AuroraWhale.
6. `/admincomet` puis récolte : GreatCometWake (source `Comet`).
7. Sans attendre la météo : `/testauras simulate catch BorealShard AuroraBorealis` débloque AuroraWhale ; `simulate catch BorealShard BloodMoon` ne débloque rien ; `simulate comet` débloque GreatCometWake.
