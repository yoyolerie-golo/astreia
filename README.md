# ASTREIA

> Un jeu Roblox **cozy** d'exploration, de capture d'étoiles filantes et de Gacha / RNG d'auras célestes sur un archipel d'îles flottantes baigné par un crépuscule éternel — inspiré de *Fisch* et *Sol's RNG*.

---

## Architecture du projet

```text
project_roblox/
├── default.project.json        # Mapping Rojo 7+ vers Roblox Studio
├── rokit.toml                  # Version épinglée de Rojo (7.4.4)
├── .gitignore
├── README.md
├── scripts/
│   ├── setup-arch-rojo.sh      # Installation Rokit/Rojo + plugin Studio (Arch + Vinegar)
│   └── dev.sh                  # Lancement du serveur Rojo
└── src/
    ├── shared/                 # Modules partagés -> ReplicatedStorage.Shared
    │   ├── Types.luau          # Types Luau (--!strict) partagés Client/Serveur
    │   ├── Config.luau         # Données du jeu gelées (Raretés, Étoiles, Mutations, Météo, Boutique)
    │   ├── Remotes.luau        # Constantes & getters typés vers ReplicatedStorage.Remotes
    │   └── NetworkContract.md  # Contrat réseau complet (référence pour le client)
    ├── server/                 # Logique autoritaire -> ServerScriptService.Server
    └── client/                 # UI, VFX, Audio, Contrôles -> StarterPlayerScripts.Client
```

### Hiérarchie Roblox Studio (via Rojo)

| Dossier local / Définition | Emplacement Roblox Studio | `$ignoreUnknownInstances` |
| --- | --- | --- |
| `src/shared` | `ReplicatedStorage.Shared` | `true` sur `ReplicatedStorage` |
| Déclaration JSON | `ReplicatedStorage.Remotes` | `true` (tous les Remotes pré-créés) |
| `src/server` | `ServerScriptService.Server` | `true` |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` | `true` |
| Déclaration JSON | `Workspace.FloatingIslands` | `true` (préserve les modèles Studio) |
| Déclaration JSON | `Workspace.SpawnedStars` | `true` |

Les services `Workspace`, `Lighting`, `StarterGui` et `SoundService` ont tous `$ignoreUnknownInstances: true` afin de ne **jamais écraser** les îles flottantes, éclairages crépusculaires, skybox ou assets créés directement dans Roblox Studio.

---

## Règle stricte de séparation des agents

Pour garantir zéro conflit entre l'architecture serveur/données et l'expérience joueur :

| Zone | Propriétaire exclusif | Responsabilités |
| --- | --- | --- |
| Racine, `scripts/`, `src/shared/`, `src/server/` | **Antigravity (Architecte / Serveur)** | Rojo, types, équilibrage (`Config.luau`), contrat réseau (`NetworkContract.md`), DataStore, spawn d'étoiles, validation anti-triche, Gacha, météo globale. |
| `src/client/` | **Claude Code (Client / UX / VFX)** | Interface cozy, mini-jeu de capture, effets visuels d'auras, particules d'étoiles, ambiance crépusculaire, audio, interactions joueur. |

> **Règle d'or :** Le client ne valide jamais de gains, de tirages ou de sauvegardes. Toute mutation d'état passe par les Remotes documentés dans [`src/shared/NetworkContract.md`](src/shared/NetworkContract.md).

---

## Workflow Arch Linux + Vinegar + Rojo

### 1. Prérequis système (Arch Linux)
- [Vinegar](https://vinegarhq.org/) (Flatpak `org.vinegarhq.Vinegar` ou natif) avec Roblox Studio lancé au moins une fois.
- `curl` installé (`sudo pacman -S curl`).

### 2. Installation initiale (une seule fois)
```bash
./scripts/setup-arch-rojo.sh
```
Le script :
1. Installe **Rokit** (ou utilise `cargo install rojo` en fallback) et récupère **Rojo 7.4.4** via `rokit.toml`.
2. Détecte automatiquement le dossier `AppData/Local/Roblox/Plugins` de Roblox Studio dans les préfixes Vinegar (Flatpak et natif).
3. Installe `Rojo.rbxm` dans le dossier Plugins de Studio.

### 3. Développement au quotidien
1. Démarre le serveur Rojo depuis la racine du dépôt :
   ```bash
   ./scripts/dev.sh
   ```
2. Ouvre ton projet dans **Roblox Studio** (via Vinegar).
3. Dans l'onglet **Plugins**, ouvre **Rojo** puis clique sur **Connect** (`localhost:34872`).
4. Les scripts `Shared`, `Server`, `Client` et le dossier `ReplicatedStorage.Remotes` se synchronisent en temps réel.

---

## Contrat réseau & documentation

Consulte [`src/shared/NetworkContract.md`](src/shared/NetworkContract.md) pour la spécification exhaustive de tous les `RemoteFunction` et `RemoteEvent`, payloads typés, codes d'erreur `ERR_*`, cooldowns et règles anti-triche.
