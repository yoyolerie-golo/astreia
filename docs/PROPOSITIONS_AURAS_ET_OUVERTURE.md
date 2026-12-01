# ASTREIA — Propositions : nouvelles auras et animation d'ouverture du Gacha

Document de travail pour le propriétaire du jeu. Aucune ligne de code du jeu n'a été modifiée.
Base de lecture : `src/shared/Config.luau`, `src/client/Auras.client.luau`, `src/world/AssetModels.luau` (`AttachAura`), `src/client/Modules/GachaReveal.luau`, `src/client/MythicCutscene.client.luau`, `src/client/Modules/SoundIds.luau`, `src/client/Modules/Theme.luau`, `playtest/RAPPORT.md` (captures `17_gacha_x1_t1.jpg`, `19_gacha_x1_t6.jpg`).

---

## 0. État actuel (ce que les propositions complètent)

**10 étoiles / auras**, poids sur un total de 10 605 (le tirage serveur `GachaSystem.rollWeightedStar` n'utilise que `star.Weight` ; la météo préférée multiplie par 1,75) :

| Rareté | Étoiles | Familles de couleurs | Météo préférée |
|---|---|---|---|
| Commun | Éclat d'Aube, Luciole du Crépuscule | pêche, pervenche | Crépuscule x2 |
| Inhabituel | Larme de Vespéra, Souffle de Nimbus | menthe, bleu ciel | Crépuscule, Météores |
| Rare | Éclat Boréal, Flamme du Solstice | turquoise/indigo, orange/or | Aurore, Météores |
| Épique | Voile de Nébuleuse, Couronne d'Éclipse | violet/rose, carmin/or | Aurore, Lune de Sang |
| Légendaire | Souveraine Astrale | or/lavande | Aurore |
| Mythique | Coeur d'Astreia | rose/cyan | Lune de Sang |

**Trous constatés**
- Rareté : une seule Légendaire et une seule Mythique ; la vitrine haut de gamme est mince.
- Météo : Pluie de Météores n'a ni Commun, ni Épique, ni Légendaire. Lune de Sang n'a rien sous Épique. Aurore Boréale n'a ni Commun ni Inhabituel ni Mythique. Crépuscule Paisible n'a ni Rare ni Légendaire.
- Couleurs absentes : vert émeraude (la météo Aurore est décrite « émeraude » sans étoile verte), bleu nuit profond, argent lunaire, lilas pâle, rose quartz pastel, corail.

**Coût des auras actuelles** (repli `Auras.client.luau`, par joueur équipé) : Rare = 10 instances / 80 particules par seconde, Légendaire = 18 instances / 138 particules par seconde. Les 8 recettes ci-dessous restent toutes sous 12 instances et 60 particules par seconde : elles sont plus légères que l'existant à partir de Rare.

---

## Partie 1 — Nouvelles auras

### 1.1 Conventions communes à toutes les recettes

- **Recette = aura complète.** Elle remplace le pipeline générique par palier (motes + orbites + traînées) pour cette étoile. Sinon on dépasse le budget.
- **Point d'entrée.** Dans `Auras.client.luau`, `build()` essaie d'abord `WorldAssets` (`AssetModels.AttachAura`, ligne 85-92) qui dessine toujours l'aura générique. La recette doit donc être testée **avant** ce bloc : `local recipe = RECIPES[starId]; if recipe then ... return end`. Ajouter un champ optionnel `update: ((t: number) -> ())?` à `AuraState`, appelé dans la boucle `RenderStepped` existante (ligne 302) ; les recettes sans animation n'en ont pas.
- **Repère.** Positions dans l'espace du `HumanoidRootPart` (R15 : pieds vers Y = -2,9, sommet de la tête vers Y = +2,6, +Z = derrière le joueur). `t = os.clock()`. `root = HumanoidRootPart`.
- **Parties orbitantes** (`Part`) : `Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Massless = true, Material = Neon`, parent = le `Folder` « AstreiaAura » du personnage (la caméra ignore ainsi ces parties pour l'occlusion ; `clear()` les détruit avec le dossier). Position mise à jour chaque image via `CFrame`, à partir de `CFrame.new(root.Position)` (sans rotation : l'orbite ne tourne pas quand le joueur pivote).
- **Attachments** créés sous `root` : `tag()` comme aujourd'hui (attribut `AstreiaAura`) pour que `clear()` les retire.
- **ParticleEmitter** : `LightEmission = 1, LightInfluence = 0`, texture par défaut (étincelle `rbxasset://textures/particles/sparkles_main.dds`). Toute propriété non citée garde la valeur Roblox par défaut ; Speed, SpreadAngle, EmissionDirection et Acceleration sont toujours données.
- **PointLight** : `Shadows = false`. **Beam / Trail** : `LightEmission = 1, LightInfluence = 0`, `Texture` vide (dégradé uni).
- **Squash** (ParticleEmitter, valeur de -3 à 3) étire la particule sur son axe vertical ; avec `Orientation = VelocityParallel`, l'étirement suit la vitesse.
- **Réduire les animations** (`Settings.reducedMotion()`) : vitesses d'orbite x0,4, battements (ailes, queue, tentacules) figés, pas de pulsation.
- **Distance** : ne pas mettre à jour les `CFrame` si le joueur est à plus de 150 studs de la caméra (les parties restent où elles sont, invisibles à cette distance).
- **Comptage d'instances** : tout ce qui est créé, `Folder` compris.

### 1.2 Fiches

#### 1. Poussière de Comète — `CometDust`
- **Lore** : « Les miettes argentées qu'une comète sème derrière elle en frôlant les îles. »
- **Trou comblé** : premier Commun de Pluie de Météores ; famille lilas pâle, absente des bas paliers.
- **Rareté** : Commun. Poids 900. Texte : « 1 sur 12 ».
- **Couleurs** : primaire lilas pâle (206, 190, 245) ; secondaire blanc argenté (240, 236, 255).
- **Recette** (6 instances, 18 particules/s, aucune animation par image) :
  - `Folder` « AstreiaAura ».
  - `Attachment` « AuraBody » sous root, Position (0, 0, 0).
    - `ParticleEmitter` « Motes » : Rate 8 ; Lifetime 1,2-2,0 ; Speed 0,3-0,8 ; SpreadAngle (180, 180) ; Acceleration (0, 1,2, 0) ; Drag 1,5 ; Size {0 : 0 ; 0,3 : 0,16 ; 1 : 0} ; Transparency {0 : 0,2 ; 1 : 1} ; Color primaire vers secondaire.
    - `PointLight` « AuraLight » : Color primaire ; Brightness 0,7 ; Range 8.
  - `Attachment` « AuraSky » sous root, Position (0, 4, 0).
    - `ParticleEmitter` « Streaks » : Rate 10 ; Lifetime 0,35-0,55 ; Speed 6-9 ; EmissionDirection Bottom ; SpreadAngle (35, 35) ; Acceleration (0, -4, 0) ; Orientation VelocityParallel ; Squash {0 : 2 ; 1 : 2} ; Size {0 : 0,12 ; 1 : 0} ; Transparency {0 : 0,1 ; 0,7 : 0,3 ; 1 : 1} ; Color secondaire vers primaire.
  - Effet : de fines étoiles filantes tombent en cône autour des épaules, de la poussière remonte doucement.
- **Son à la révélation** : `World.StarFall`.

#### 2. Mousse d'Aurore — `AuroraMoss`
- **Lore** : « Une mousse phosphorescente qui pousse là où l'aurore s'est posée pour dormir. »
- **Trou comblé** : famille vert émeraude (absente) ; premier Inhabituel d'Aurore Boréale.
- **Rareté** : Inhabituel. Poids 400. Texte : « 1 sur 27 ».
- **Couleurs** : primaire émeraude (92, 214, 140) ; secondaire vert tendre (196, 250, 170).
- **Recette** (5 instances, 13,5 particules/s, aucune animation par image) :
  - `Folder`.
  - `Attachment` « AuraFeet » sous root, Position (0, -2,9, 0).
    - `ParticleEmitter` « Carpet » (tapis lumineux au sol, même principe que « Bloom » du Coeur d'Astreia dans `AssetModels.luau` ligne 579) : Rate 1,5 ; Lifetime 2,5 ; Speed 0 ; EmissionDirection Top ; SpreadAngle (0, 0) ; Acceleration (0, 0, 0) ; Orientation VelocityPerpendicular ; LockedToPart true ; Size {0 : 2 ; 1 : 4,5} ; Transparency {0 : 1 ; 0,3 : 0,75 ; 1 : 1} ; Color primaire.
    - `ParticleEmitter` « Spores » : Rate 12 ; Lifetime 2-3 ; Speed 0,6-1,2 ; EmissionDirection Top ; SpreadAngle (70, 70) ; Acceleration (0, 0,6, 0) ; Drag 0,8 ; Size {0 : 0 ; 0,2 : 0,2 ; 0,8 : 0,14 ; 1 : 0} ; Transparency {0 : 0,1 ; 1 : 1} ; Color primaire vers secondaire.
    - `PointLight` : Color primaire ; Brightness 0,9 ; Range 9.
  - Effet : une flaque de lumière verte respire sous les pieds, des spores montent lentement.
- **Son à la révélation** : `UI.CatchSeal`.

#### 3. Méduse des Nuages — `CloudJelly`
- **Lore** : « Une méduse de brume qui nage dans le ciel du soir comme dans un lagon tiède. »
- **Trou comblé** : premier Rare de Crépuscule Paisible ; rose quartz pastel, absent sous Épique.
- **Rareté** : Rare. Poids 120. Texte : « 1 sur 90 ».
- **Couleurs** : primaire rose quartz (255, 178, 216) ; secondaire bleu lagon (156, 222, 255).
- **Recette** (9 instances, 8 particules/s) :
  - `Folder`.
  - `Part` « Bell » : Shape Ball ; Size (0,9, 0,9, 0,9) ; Color primaire ; Transparency 0,35 ; réglages « parties orbitantes ».
    - `Attachment` « BellBase », Position (0, -0,35, 0).
    - `Attachment` « TipL », Position (-0,25, -1,6, 0).
    - `Attachment` « TipR », Position (0,25, -1,6, 0).
    - `Beam` « TentacleL » : Attachment0 BellBase, Attachment1 TipL ; Width0 0,22 ; Width1 0,04 ; Segments 10 ; FaceCamera true ; Color primaire vers secondaire ; Transparency {0 : 0,2 ; 1 : 1}.
    - `Beam` « TentacleR » : idem avec TipR.
    - `ParticleEmitter` « Bubbles » (sur BellBase) : Rate 8 ; Lifetime 1,5-2,5 ; Speed 0,2-0,5 ; SpreadAngle (180, 180) ; Acceleration (0, 0,8, 0) ; Size {0 : 0 ; 0,2 : 0,14 ; 1 : 0,2} ; Transparency {0 : 0,3 ; 0,8 : 0,5 ; 1 : 1} ; Color secondaire.
    - `PointLight` (dans Bell) : Color primaire ; Brightness 1,0 ; Range 7.
  - **Animation** (`a = t * 0,6`) :
    - `Bell.CFrame = CFrame.new(root.Position + Vector3.new(1,7 * cos(a), 2,9 + 0,35 * sin(t * 1,7), 1,7 * sin(a)))`
    - `TentacleL.CurveSize0 = 0,5 * sin(t * 2,4)` ; `TentacleR.CurveSize0 = -0,5 * sin(t * 2,4 + 1)` ; `CurveSize1 = 0` (la courbe suit l'axe X des attachments : ondulation latérale).
    - Réduire les animations : position fixe (1,2, 2,6, 0) autour de root, CurveSize figés à 0,3 / -0,3.
- **Son à la révélation** : `UI.CatchPerfect`.

#### 4. Pétales de Lune Rouge — `BloodPetals`
- **Lore** : « Des pétales carmin qui ne tombent du ciel que lorsque la lune rougit. »
- **Trou comblé** : Lune de Sang n'a aucune étoile sous Épique ; carmin profond n'existe qu'en Épique (et mêlé d'or).
- **Rareté** : Rare. Poids 60. Texte : « 1 sur 180 ».
- **Couleurs** : primaire carmin (206, 58, 92) ; secondaire rose poudré (255, 182, 196).
- **Recette** (6 instances, 9,8 particules/s) :
  - `Folder`.
  - `Attachment` « AuraCanopy » sous root, Position animée (voir plus bas).
    - `ParticleEmitter` « Petals » : Rate 9 ; Lifetime 2,5-3,5 ; Speed 0,5-1 ; EmissionDirection Bottom ; SpreadAngle (60, 60) ; Acceleration (0, -1,2, 0) ; Drag 0,6 ; Rotation 0-360 ; RotSpeed -120 à 120 ; Squash {0 : 0,9 ; 1 : 0,9} ; Size {0 : 0,22 ; 1 : 0,18} ; Transparency {0 : 1 ; 0,1 : 0,15 ; 0,8 : 0,3 ; 1 : 1} ; Color secondaire vers primaire.
  - `Attachment` « AuraFeet », Position (0, -2,9, 0).
    - `ParticleEmitter` « Moonglow » : Rate 0,8 ; Lifetime 2 ; Speed 0 ; EmissionDirection Top ; SpreadAngle (0, 0) ; Acceleration (0, 0, 0) ; Orientation VelocityPerpendicular ; LockedToPart true ; Size {0 : 1 ; 1 : 5} ; Transparency {0 : 0,8 ; 1 : 1} ; Color primaire.
    - `PointLight` : Color primaire ; Brightness 0,8 ; Range 8.
  - **Animation** : `AuraCanopy.Position = Vector3.new(1,3 * cos(t * 1,1), 4,2, 1,3 * sin(t * 1,1))` : le point d'émission tourne, les pétales tombent en spirale. Réduire les animations : (0, 4,2, 0) fixe.
  - Limite : la texture par défaut donne des « pétales » stylisés (étincelles aplaties qui tournoient). De vrais pétales demanderaient une texture importée, hors périmètre.
- **Son à la révélation** : `Stingers.RareDiscovery` (via `Audio.PlayStinger`).

#### 5. Manteau de Minuit — `MidnightMantle`
- **Lore** : « Un pan de ciel nocturne piqué d'étoiles, jeté sur les épaules d'un veilleur fidèle. »
- **Trou comblé** : bleu nuit profond (absent : seuls des bleus pâles existent) ; premier Épique de Pluie de Météores.
- **Rareté** : Épique. Poids 30. Texte : « 1 sur 350 ».
- **Couleurs** : primaire bleu minuit (64, 84, 214) ; secondaire or pâle (255, 226, 150).
- **Recette** (10 instances, 12 particules/s) :
  - `Folder`.
  - `Attachment` « CapeTop » sous root, Position (0, 1,2, 0,55), Orientation (0, -90, 0) (axe X vers l'arrière, +Z).
  - `Attachment` « CapeBottom » sous root, Position (0, -2,4, 1,3), Orientation (0, -90, 0).
  - `Beam` « Cape » : CapeTop vers CapeBottom ; Width0 1,6 ; Width1 2,6 ; Segments 12 ; FaceCamera true ; CurveSize0 0,9 ; CurveSize1 animé ; Color {0 : bleu minuit ; 1 : (40, 34, 110)} ; Transparency {0 : 0,15 ; 0,7 : 0,35 ; 1 : 1} ; LightEmission 0,6.
  - `ParticleEmitter` « CapeStars » (sur CapeTop) : Rate 12 ; Lifetime 1-1,6 ; Speed 0,3-0,8 ; EmissionDirection Right (l'axe X de CapeTop pointe vers l'arrière du joueur) ; SpreadAngle (40, 20) ; Acceleration (0, -1,5, 0) ; Size {0 : 0 ; 0,2 : 0,16 ; 1 : 0} ; Transparency {0 : 0,1 ; 1 : 1} ; Color secondaire.
  - `Part` « Comet » : Shape Ball ; Size (0,4, 0,4, 0,4) ; Color secondaire ; réglages « parties orbitantes ».
    - `Attachment` « CometA » (0, 0,12, 0) et `Attachment` « CometB » (0, -0,12, 0).
    - `Trail` : CometA vers CometB ; Lifetime 0,45 ; FaceCamera true ; WidthScale {0 : 1 ; 1 : 0} ; Transparency {0 : 0,1 ; 1 : 1} ; Color secondaire vers primaire.
    - `PointLight` : Color secondaire ; Brightness 1,2 ; Range 8.
  - **Animation** :
    - `Comet.CFrame = CFrame.new(root.Position) * CFrame.Angles(0,35, 0, 0) * CFrame.Angles(0, t * 2,2, 0) * CFrame.new(2,6, 0,3, 0)` (orbite inclinée).
    - `Cape.CurveSize1 = 0,5 + 0,25 * sin(t * 1,8)` (la cape ondule). Réduire les animations : 0,5 fixe.
- **Son à la révélation** : `UI.GachaRare`.

#### 6. Phalène d'Argent — `SilverMoth`
- **Lore** : « Une phalène de clair de lune qui veille sur les rêveurs et poudre leurs pas d'argent. »
- **Trou comblé** : deuxième Légendaire ; première Légendaire de Crépuscule Paisible ; famille argent lunaire.
- **Rareté** : Légendaire. Poids 2. Texte : « 1 sur 5 300 ».
- **Couleurs** : primaire argent lunaire (226, 232, 255) ; secondaire lilas (182, 160, 255).
- **Recette** (10 instances, 26 particules/s) :
  - `Folder`.
  - `Attachment` « WingRoot » sous root, Position (0, 1,1, 0,6), Orientation (0, 0, 90) (axe X vers le haut : les ailes se bombent vers le haut).
  - `Attachment` « WingTipL » (-2,2, 1,9, 1,1) et « WingTipR » (2,2, 1,9, 1,1), animés.
  - `Beam` « WingL » : WingRoot vers WingTipL ; Width0 0,3 ; Width1 1,6 ; Segments 8 ; FaceCamera true ; CurveSize0 0,8 ; CurveSize1 0 ; Color secondaire vers primaire ; Transparency {0 : 0,15 ; 0,6 : 0,3 ; 1 : 0,8}.
  - `Beam` « WingR » : idem vers WingTipR.
  - `ParticleEmitter` « Dust » (sur WingRoot) : Rate 16 ; Lifetime 1,5-2,4 ; Speed 0,4-1 ; EmissionDirection Back ; SpreadAngle (120, 40) ; Acceleration (0, -0,8, 0) ; Drag 1 ; Size {0 : 0 ; 0,2 : 0,15 ; 1 : 0} ; Transparency {0 : 0,1 ; 1 : 1} ; Color primaire vers secondaire.
  - `PointLight` (sur WingRoot) : Color primaire ; Brightness 1,6 ; Range 12.
  - `Attachment` « AuraFeet » (0, -2,9, 0).
    - `ParticleEmitter` « Glimmer » : Rate 10 ; Lifetime 0,6-1,0 ; Speed 1,5-2,5 ; EmissionDirection Top ; SpreadAngle (5, 180) ; Acceleration (0, -3, 0) ; Size {0 : 0,2 ; 1 : 0} ; Transparency {0 : 0 ; 1 : 1} ; Color primaire.
  - **Animation** (`s = sin(t * 2,6)`) : `WingTipL.Position = Vector3.new(-2,2, 1,9 + 0,35 * s, 1,1 + 0,3 * s)` ; `WingTipR.Position = Vector3.new(2,2, 1,9 + 0,35 * s, 1,1 + 0,3 * s)`. Réduire les animations : s = 0.
- **Son à la révélation** : `UI.GachaLegendary`.

#### 7. Sillage de la Grande Comète — `GreatCometWake`
- **Lore** : « La traîne d'une comète millénaire qui a choisi de suivre tes pas plutôt que les étoiles. »
- **Trou comblé** : première Légendaire de Pluie de Météores ; famille corail (absente).
- **Rareté** : Légendaire. Poids 2. Texte : « 1 sur 5 300 ».
- **Couleurs** : primaire corail (255, 132, 108) ; secondaire lavande claire (206, 186, 255).
- **Recette** (11 instances, 14 particules/s) : une grande comète et sa petite soeur sur deux orbites croisées.
  - `Folder`.
  - `Part` « Comet1 » : Shape Ball ; Size (0,5, 0,5, 0,5) ; Color primaire ; réglages « parties orbitantes ».
    - `Attachment` « C1A » (0, 0,18, 0), `Attachment` « C1B » (0, -0,18, 0).
    - `Trail` : C1A vers C1B ; Lifetime 0,6 ; FaceCamera true ; WidthScale {0 : 1 ; 1 : 0} ; Transparency {0 : 0 ; 1 : 1} ; Color primaire vers secondaire.
    - `PointLight` : Color primaire ; Brightness 1,5 ; Range 10.
    - `ParticleEmitter` « Embers » (parent = Comet1, émission dans le volume de la boule) : Rate 14 ; Lifetime 0,5-0,9 ; Speed 0,2-0,6 ; SpreadAngle (180, 180) ; Acceleration (0, -2, 0) ; Size {0 : 0,2 ; 1 : 0} ; Transparency {0 : 0 ; 1 : 1} ; Color primaire.
  - `Part` « Comet2 » : Size (0,35, 0,35, 0,35) ; Color secondaire.
    - `Attachment` « C2A » (0, 0,12, 0), `Attachment` « C2B » (0, -0,12, 0).
    - `Trail` : mêmes réglages, Color secondaire vers primaire, Lifetime 0,5.
  - **Animation** : pour i = 1, 2 :
    `Comet_i.CFrame = CFrame.new(root.Position + Vector3.new(0, 0,6, 0)) * CFrame.Angles(tilt_i, 0, 0) * CFrame.Angles(0, t * 2,4 + phase_i, 0) * CFrame.new(r_i, 0, 0)`
    avec Comet1 : tilt 0,45, phase 0, r 2,8 ; Comet2 : tilt -0,45, phase pi, r 2,4.
- **Son à la révélation** : `UI.GachaLegendary` (option : `World.StarFall` 0,2 s avant).

#### 8. Baleine d'Aurore — `AuroraWhale`
- **Lore** : « Le grand esprit-baleine qui nage dans les voiles de l'aurore et chante pour l'archipel. »
- **Trou comblé** : deuxième Mythique ; aucune Mythique hors Lune de Sang ; Aurore Boréale sans Mythique.
- **Rareté** : Mythique. Poids 1. Texte : « 1 sur 10 000 » (même convention que le Coeur d'Astreia).
- **Couleurs** : primaire vert d'aurore (96, 236, 170) ; secondaire violet profond (150, 110, 255).
- **Recette** (11 instances, 14,6 particules/s) :
  - `Folder`.
  - `Part` « Body » : Size (1, 0,9, 2,2) ; Color primaire ; Transparency 0,3 ; réglages « parties orbitantes ».
    - `SpecialMesh` : MeshType Sphere (corps ellipsoïde).
    - `Attachment` « TrailTop » (0, 0,55, 0,5) et `Attachment` « TrailBottom » (0, -0,55, 0,5).
    - `Trail` « AuroraTrail » : TrailTop vers TrailBottom ; Lifetime 1,2 ; FaceCamera false (rideau vertical, comme une aurore) ; WidthScale {0 : 1 ; 1 : 0,3} ; Transparency {0 : 0,35 ; 1 : 1} ; Color primaire vers secondaire.
    - `ParticleEmitter` « Mist » (parent = Body) : Rate 14 ; Lifetime 1-1,6 ; Speed 0,5-1 ; EmissionDirection Top ; SpreadAngle (30, 30) ; Acceleration (0, 1, 0) ; Size {0 : 0 ; 0,2 : 0,22 ; 1 : 0} ; Transparency {0 : 0,2 ; 1 : 1} ; Color primaire vers secondaire.
    - `PointLight` : Color primaire ; Brightness 1,8 ; Range 14.
  - `Part` « Tail » : Size (1,2, 0,12, 0,55) ; Color secondaire ; réglages « parties orbitantes ».
  - `ParticleEmitter` « Pulse » parent = root directement (attribut `AstreiaAura`, retiré par `clear()`) : Rate 0 ; `Emit(1)` toutes les 1,6 s via le `pulseTimer` existant ; Lifetime 0,9 ; Speed 0 ; LockedToPart true ; Size {0 : 0,5 ; 1 : 7} ; Transparency {0 : 0,7 ; 1 : 1} ; Color secondaire.
  - `Highlight` (parent = Folder) : Adornee = personnage ; FillTransparency 1 ; OutlineColor primaire ; OutlineTransparency 0,45 ; DepthMode Occluded. Réservé à la Mythique (Roblox n'affiche que 31 Highlight à la fois côté client).
  - **Animation** (`a = t * 0,45`) :
    - `pos = root.Position + Vector3.new(4,2 * cos(a), 5,6 + 0,5 * sin(t * 0,9), 4,2 * sin(a))`
    - `Body.CFrame = CFrame.lookAt(pos, pos + Vector3.new(-sin(a), 0, cos(a)))`
    - `Tail.CFrame = Body.CFrame * CFrame.new(0, 0, 0,95) * CFrame.Angles(0,4 * sin(t * 2,5), 0, 0)`
    - Réduire les animations : a avance x0,4, queue figée, pas de Pulse.
- **Son à la révélation** : `Stingers.MythicAwaken`, déjà joué par `MythicCutscene` pour toute Mythique ; ne rien ajouter dans `GachaReveal`.

### 1.3 Récapitulatif des 8 auras

| # | Nom | Id | Rareté | Météo préférée | Primaire | Secondaire | Instances | Particules/s | Son |
|---|---|---|---|---|---|---|---|---|---|
| 1 | Poussière de Comète | CometDust | Commun | Pluie de Météores | 206, 190, 245 | 240, 236, 255 | 6 | 18 | World.StarFall |
| 2 | Mousse d'Aurore | AuroraMoss | Inhabituel | Aurore Boréale | 92, 214, 140 | 196, 250, 170 | 5 | 13,5 | UI.CatchSeal |
| 3 | Méduse des Nuages | CloudJelly | Rare | Crépuscule Paisible | 255, 178, 216 | 156, 222, 255 | 9 | 8 | UI.CatchPerfect |
| 4 | Pétales de Lune Rouge | BloodPetals | Rare | Lune de Sang | 206, 58, 92 | 255, 182, 196 | 6 | 9,8 | Stingers.RareDiscovery |
| 5 | Manteau de Minuit | MidnightMantle | Épique | Pluie de Météores | 64, 84, 214 | 255, 226, 150 | 10 | 12 | UI.GachaRare |
| 6 | Phalène d'Argent | SilverMoth | Légendaire | Crépuscule Paisible | 226, 232, 255 | 182, 160, 255 | 10 | 26 | UI.GachaLegendary |
| 7 | Sillage de la Grande Comète | GreatCometWake | Légendaire | Pluie de Météores | 255, 132, 108 | 206, 186, 255 | 11 | 14 | UI.GachaLegendary |
| 8 | Baleine d'Aurore | AuroraWhale | Mythique | Aurore Boréale | 96, 236, 170 | 150, 110, 255 | 11 | 14,6 | Stingers.MythicAwaken |

Répartition des météos préférées après ajout : Crépuscule 5, Météores 5, Aurore 5, Lune de Sang 3 (la Lune de Sang est la météo la plus rare, 7 %, et donne déjà chance x2,5 : elle reste volontairement la plus courte).

### 1.4 Poids et textes de chance

Total conservé à 10 605 : les 1 115 points ajoutés sont retirés à Éclat d'Aube (5 000 -> 3 885), et la Mousse d'Aurore prend 400 à Larme de Vespéra (1 200 -> 800).

| Étoile | Poids | Texte `DisplayOdds` |
|---|---|---|
| Éclat d'Aube | 3 885 | « 1 sur 3 » (était « 1 sur 2 ») |
| Poussière de Comète | 900 | « 1 sur 12 » |
| Larme de Vespéra | 800 | « 1 sur 13 » (était « 1 sur 8 ») |
| Mousse d'Aurore | 400 | « 1 sur 27 » |
| Méduse des Nuages | 120 | « 1 sur 90 » |
| Pétales de Lune Rouge | 60 | « 1 sur 180 » |
| Manteau de Minuit | 30 | « 1 sur 350 » |
| Phalène d'Argent | 2 | « 1 sur 5 300 » |
| Sillage de la Grande Comète | 2 | « 1 sur 5 300 » |
| Baleine d'Aurore | 1 | « 1 sur 10 000 » |

**Impact économique à valider** : la part Rare et plus passe de 4,8 % à 6,8 % ; la part Légendaire double (1 sur 2 650 -> 1 sur 1 325) ; la part Mythique double (1 sur 10 605 -> 1 sur 5 300). Pour garder la Mythique aussi rare qu'aujourd'hui, mettre Coeur d'Astreia et Baleine d'Aurore à 0,5 chacun (le tirage serveur accepte des poids décimaux, `rng:NextNumber`), texte « 1 sur 21 000 ». Les mêmes poids servent aussi aux étoiles qui tombent dans le monde (`StarSpawner`) et à la comète (`CometEvent`).

Valeurs de capture suggérées (champs obligatoires de `StarConfig`, interpolées entre les voisines) :

| Id | BaseStardust | CatchDifficulty | Min / Max durée | Biomes |
|---|---|---|---|---|
| CometDust | 20 | 0,25 | 2,0 / 10,5 | SanctuaryIsle, CelestialSpire |
| AuroraMoss | 46 | 0,38 | 2,5 / 12,0 | WhisperingAtoll |
| CloudJelly | 140 | 0,57 | 3,1 / 14,0 | SanctuaryIsle, WhisperingAtoll |
| BloodPetals | 210 | 0,65 | 3,3 / 14,5 | CelestialSpire, SanctuaryIsle |
| MidnightMantle | 900 | 0,82 | 4,1 / 16,5 | CelestialSpire, WhisperingAtoll |
| SilverMoth | 2 800 | 0,89 | 4,6 / 17,5 | SanctuaryIsle, WhisperingAtoll |
| GreatCometWake | 3 000 | 0,90 | 4,7 / 17,5 | CelestialSpire |
| AuroraWhale | 9 000 | 0,96 | 5,0 / 18,0 | WhisperingAtoll, CelestialSpire |

### 1.5 Ce qu'il faut toucher pour intégrer (hors de ce document)

- `src/shared/Types.luau` : ajouter les 8 ids à l'union `StarId`.
- `src/shared/Config.luau` : 8 entrées dans `Stars`, à leur place dans l'ordre Commun -> Mythique (l'Index et la liste de chances du Gacha suivent cet ordre) ; nouveaux poids ; commentaire « Exactly 10 Stars » à mettre à jour.
- `src/client/ConstellationIndex.client.luau` : `NODE_POSITIONS` (ligne 38) n'a que 10 points ; il en faut 18.
- `src/world/AssetModels.luau` : sans entrée dans `STAR_BUILDERS`, l'étoile tombe sur `genericStar` (fonctionne, mais sans forme propre).
- `src/client/Auras.client.luau` : table `RECIPES` testée avant `WorldAssets`, champ `update` dans `AuraState`.
- `src/client/Modules/GachaReveal.luau` : table `starId -> son` jouée après `card.flip()` pour le son de révélation propre à chaque aura.
- Les succès qui comptent toute l'Index (« Index100 », `CodexRewards`) deviennent plus longs : 18 étoiles au lieu de 10.

---

## Partie 2 — Animation d'ouverture du Gacha

### 2.1 Point de départ

Séquence actuelle (`GachaReveal.play`) : caméra inclinée de 28° vers le ciel, fond assombri à 0,45, orbe 2D qui monte de palier en palier (0,32 s par palier jusqu'à Rare, puis +0,22 s par palier), faux départ à 35 % pour Épique et plus, pause de 0,9 s et rayons pour Légendaire et plus, éclair, puis carte(s).
Temps jusqu'à la carte lisible (x1) : Commun 1,6 s ; Rare 2,2 s ; Épique 3,1 s (4,0 avec faux départ) ; Légendaire 4,4 s (5,4) ; Mythique 5,4 s (6,3), puis après « Continuer » la `MythicCutscene` rejoue 8 s.
Le playtest note (point 16) : carte petite, fond trop clair, étiquettes 3D visibles derrière.

**Règles communes aux 3 concepts**
- Fond à 0,6 au lieu de 0,45 et BillboardGui du monde masqués pendant la séquence (un seul parcours de `Workspace:GetDescendants()` au début, état restauré à la fin). Corrige le point 16.
- Carte héros agrandie : 320 x 410 en pixels de référence (le `canvas` est sous `UIUtil.attachAutoScale`, base 1280 x 720 : 222 px de haut sur un téléphone 844 x 390, 683 px en 2337 x 1200).
- Tout ce qui est 2D reste dans `canvas` ; tout ce qui est 3D est créé dans un dossier détruit à la fin.
- Réduire les animations : aucune caméra, pas de tremblement, éclairs x0,3 (comme aujourd'hui).
- Mode auto (`autoContinue`) : chaque concept passe en version courte (charge en 1,2 s maximum, pas de faux départ, comme aujourd'hui).
- **Passer** : un appui pendant la charge saute directement à l'éclat final (jamais à la carte sans éclat). Pour la première Légendaire ou Mythique du joueur, le saut n'est accepté qu'après l'apparition de la couleur finale.
- Les temps ci-dessous sont des valeurs de départ ; t = 0 = réponse du serveur reçue.
- Les sons `World.*` ne passent pas par `Audio.PlayUI` (qui ne lit que `SoundIds.UI`) : créer un `Sound` local comme `playWorldSound` dans `StarVisuals.client.luau`. Les `Stingers.*` passent par `Audio.PlayStinger`.

### 2.2 Concept A — « Le Puits s'éveille » (3D, à l'autel)

L'orbe devient un objet 3D qui sort du Puits à Étoiles ; des étoiles filantes viennent le nourrir, une par palier.

Lieu : l'autel `AstreiaRole = "GachaAltar"` (déjà trouvé par `MythicCutscene.findAltarPosition`) s'il est à moins de 60 studs ; sinon un « puits virtuel » à 12 studs devant le joueur, au sol.

| t (s) | Caméra | Objet / lumière / particules | UI | Son |
|---|---|---|---|---|
| 0,0 | Scriptable ; glisse 0,8 s (Sine) vers `lookAt(autel + (0, 9, -16) côté joueur, autel + (0, 4, 0))` | — | panneau fermé, fond vers 0,6, BillboardGui masqués | `UI.GachaRoll`, `Audio.Duck` |
| 0,4 | — | orbe `Part` Ball 2 studs Neon blanc, Transparency 0,2, monte de +1 à +5 au-dessus du puits (0,6 s, Back) ; PointLight Range 12, Brightness 2 ; émetteur « Gather » 4 studs au-dessus, Bottom, SpreadAngle 60, Rate 30 : de la poussière tombe dans l'orbe | — | `UI.GachaBuild` |
| 1,0 | — | palier 1 : une étoile filante (Part 0,4 + Trail, réserve de 4 réutilisées) tombe du ciel dans l'orbe en 0,3 s ; anneau au sol (`Emit(1)`, Size 1 -> 8, VelocityPerpendicular) ; couleur de l'orbe et de la lumière = `GlowColor` du palier | — | `World.StarLand`, hauteur 0,8 + palier x 0,12 |
| 1,3 / 1,6 | — | paliers 2 et 3 : idem | — | idem |
| +0,45 / +0,6 / +0,75 | légère poussée (FOV -2 par palier dès Épique) | paliers 4, 5, 6 : étoile plus grosse, Trail plus long, orbe qui tremble | éclair du palier (0,12 + 0,08 par palier au-dessus d'Épique) | `UI.CatchHit` en plus |
| fin de charge | — | éclat : orbe 2 -> 0,1 stud en 0,15 s puis `Emit(25)` étincelles | éclair `GlowColor` | `UI.GachaReveal` |
| éclat + 0,4 | caméra immobile | — | carte héros (Pop) | `UI.GachaCardFlip` |

**Montée en rareté**
- Commun : palier 1 seulement. Carte lisible à 1,7 s.
- Inhabituel : 2,0 s. Rare : 2,3 s.
- Épique : faux départ à 35 % (l'orbe s'enfonce de 1 stud et pâlit 0,6 s, puis une étoile violette s'écrase dedans) ; `UI.GachaRare`. 2,8 s (3,6 s avec faux départ).
- Légendaire : colonne de lumière depuis le puits (cylindre Neon 3 studs de large, Transparency 0,55, 40 studs de haut : pas plus large, pour ne pas refaire l'écran blanc du point 12) ; caméra tourne de 20° autour de l'autel en 1 s ; `UI.GachaLegendary`. 4,1 s (4,9).
- Mythique : colonne rose et cyan, la constellation du loup se dessine au-dessus de l'autel (réutiliser `constellation()` de `MythicCutscene`) ; 5,5 s (6,3). La `MythicCutscene` qui suit saute alors son plan 1 (balayage de l'autel, déjà vu) : environ 2,4 s de moins sur ses 8 à 9 s.

**x10** : 10 étoiles filantes tombent dans l'orbe en 0,8 s (une toutes les 0,08 s), chacune à la couleur de son propre résultat, triées de la plus commune à la meilleure ; l'orbe prend la couleur du meilleur résultat ; puis la grille 5 x 2 actuelle. +0,8 s sur la durée x1 du meilleur résultat.

- **Passable** : oui, après 0,6 s.
- **Effort** : 2,5 à 3 jours (caméra autour d'un autel qui peut ne pas être chargé, réserve d'objets 3D, raccord avec la cinématique Mythique).
- **Fichiers** : `src/client/Modules/GachaReveal.luau` ; `src/client/MythicCutscene.client.luau` (exposer `constellation()` et sauter le plan 1 après un tirage).
- **Risque téléphone** : moyen. Pic d'environ 150 particules vivantes et une colonne transparente plein cadre en Légendaire ; l'autel peut ne pas être streamé (repli sur le puits virtuel).

### 2.3 Concept B — « Pluie de Voeux » (ciel, lié à la capture)

Le joueur passe son temps à attraper des étoiles filantes : le tirage en devient une. La caméra regarde déjà le ciel aujourd'hui ; le concept garde ce plan.

| t (s) | Caméra | Objet / lumière / particules | UI | Son |
|---|---|---|---|---|
| 0,0 | inclinaison actuelle de 28° vers le ciel (0,9 s) | — | fond vers 0,35 seulement (le ciel doit rester visible), BillboardGui masqués | `UI.GachaRoll`, `Audio.Duck` |
| 0,5 | — | « étoile du voeu » (Part Ball 1,2 Neon blanc + Trail Lifetime 0,6) et 4 étoiles leurres plus petites traversent le ciel, à 150 studs devant la caméra, de gauche à droite (3 s de traversée prévue) | — | `World.StarFall` (2D, volume 0,6), puis `UI.GachaBuild` |
| 0,8 | — | la couleur de l'étoile du voeu change au rythme des paliers : 0,25 s par palier jusqu'à Rare, puis 0,4 s par palier ; à chaque palier, Trail plus large et `Emit(8)` étincelles | petit anneau 2D au centre qui pulse à la couleur du palier | `UI.CatchHit`, hauteur 0,8 + palier x 0,12 |
| fin de couleur | — | l'étoile s'arrête, puis plonge vers la caméra en 0,45 s (taille x3) | — | — |
| impact | léger recul de FOV (+4) puis retour | l'étoile disparaît | éclair `GlowColor`, carte héros qui « sort » de l'impact (Pop) | `UI.GachaReveal`, `UI.GachaCardFlip` |

**Montée en rareté**
- Commun : reste blanche, plonge à 0,9 s ; carte lisible à 1,6 s.
- Inhabituel : verte à 1,05 s ; 1,85 s. Rare : bleue à 1,3 s ; 2,1 s.
- Épique : violette à 1,7 s, les leurres sont aspirés dans sa traîne (0,3 s) ; `UI.GachaRare` ; 2,7 s. Faux départ à 35 % : elle plonge bleue, s'arrête net, s'embrase en violet (+0,7 s) : 3,4 s.
- Légendaire : dorée à 2,1 s ; 12 points de lumière forment un cercle de constellation autour d'elle (0,9 s) ; rayons 2D actuels derrière ; `UI.GachaLegendary` ; 3,8 s (4,5).
- Mythique : rose à 2,5 s ; tous les leurres virent au rose et au cyan et spiralent en elle (1,4 s), tremblement léger ; 4,8 s (5,5). La `MythicCutscene` reste inchangée ensuite.

**x10** : 10 étoiles du voeu traversent ensemble, toutes blanches ; leurs couleurs montent en même temps, palier par palier ; chaque étoile s'arrête à sa rareté, et les Communes et Inhabituelles s'éteignent doucement sur place. Les Épiques et plus plongent l'une après l'autre (la meilleure en dernier). Puis la grille 5 x 2 apparaît ; les cartes déjà « annoncées » se retournent plus vite (décalage 0,1 s au lieu de 0,16 s). Durée : durée x1 du meilleur résultat + 0,6 s.

- **Passable** : oui, après 0,5 s.
- **Effort** : 1,5 à 2 jours (la caméra, les éclairs, les rayons et les cartes existent déjà).
- **Fichiers** : `src/client/Modules/GachaReveal.luau` uniquement.
- **Risque téléphone** : faible. 5 à 15 parties avec Trail pendant 3 s, moins de 80 particules vivantes.

### 2.4 Concept C — « Sceau de Constellation » (2D, interactif)

Pas de caméra : une grande carte scellée dont on allume la constellation. Le nombre d'étoiles allumées et la couleur du dernier trait révèlent la rareté.

| t (s) | Caméra | Objet / lumière / particules | UI | Son |
|---|---|---|---|---|
| 0,0 | aucune | — | fond vers 0,6 en 0,3 s, BillboardGui masqués | `UI.GachaRoll` |
| 0,25 | — | — | carte scellée 320 x 410 monte (Pop 0,35 s) ; au dos, 7 points de constellation éteints | `UI.Open` |
| 0,6 | — | — | invite « Appuie pour briser le sceau » ; les points s'allument seuls toutes les 0,22 s, chaque appui allume le suivant tout de suite ; un trait (Frame tournée) relie chaque nouveau point au précédent | `UI.CatchHit`, hauteur 0,8 + point x 0,1 |
| — | — | — | couleur des traits : points 1-2 blancs, 3 vert, 4 bleu, 5 violet, 6 or, 7 rose ; nombre de points allumés = palier + 1 | — |
| fin | — | — | le sceau se fissure (balayage `UIGradient` 0,2 s), retournement actuel de la carte, éclair `GlowColor` | `UI.GachaReveal`, `UI.GachaCardFlip` |

**Montée en rareté**
- Commun : 2 points, carte lisible à 1,5 s. Inhabituel : 1,75 s. Rare : 2,0 s.
- Épique : la carte tremble et sa bordure (`UIStroke`) pulse violet 0,4 s ; `UI.GachaRare` ; 2,55 s. Faux départ à 35 % : le point 5 clignote, s'éteint, puis s'allume (+0,6 s) : 3,15 s.
- Légendaire : rayons 2D actuels derrière la carte, maintien 0,8 s ; `UI.GachaLegendary` ; 3,2 s.
- Mythique : les 7 traits se redessinent en loup céleste (points `CONSTELLATION` de `MythicCutscene`), puis la carte éclate en 12 éclats (Frames) avant le retournement ; 4,2 s.
- En jeu interactif, le joueur règle lui-même le rythme : les durées ci-dessus sont celles du mode sans appui.

**x10** : 10 petits sceaux en 5 x 2 ; tous allument leur point 1, puis leur point 2, etc. ; chaque sceau qui atteint sa rareté se retourne aussitôt : les Communs se retournent d'eux-mêmes en premier, le meilleur en dernier. Bouton « Tout révéler ». Durée : durée x1 du meilleur résultat + 0,3 s.

- **Passable** : oui (appuis + « Tout révéler »).
- **Effort** : 1 jour.
- **Fichiers** : `src/client/Modules/GachaReveal.luau` uniquement (la constellation du loup est recopiée, ou partagée si le concept A est aussi fait).
- **Risque téléphone** : très faible (2D seulement, aucune particule 3D). Points et traits à au moins 14 px de référence pour rester visibles à 0,54 d'échelle.

### 2.5 Comparaison

| | A — Le Puits s'éveille | B — Pluie de Voeux | C — Sceau de Constellation |
|---|---|---|---|
| Commun (x1) | 1,7 s | 1,6 s | 1,5 s |
| Épique (x1, sans / avec faux départ) | 2,8 / 3,6 s | 2,7 / 3,4 s | 2,55 / 3,15 s |
| Légendaire (x1) | 4,1 / 4,9 s | 3,8 / 4,5 s | 3,2 s |
| Mythique (x1) + cinématique | 5,5 s + cinématique raccourcie (environ 6 s) | 4,8 s + cinématique complète (8 à 9 s) | 4,2 s + cinématique complète (8 à 9 s) |
| x10 | + 0,8 s | + 0,6 s | + 0,3 s |
| Passable | oui (après 0,6 s) | oui (après 0,5 s) | oui |
| Effort | 2,5 à 3 jours | 1,5 à 2 jours | 1 jour |
| Fichiers | GachaReveal, MythicCutscene | GachaReveal | GachaReveal |
| Risque téléphone | moyen | faible | très faible |
| Lien avec le jeu | l'autel du Puits | la capture d'étoiles filantes | l'Index des constellations |

### 2.6 Recommandation

**Concept B, « Pluie de Voeux ».** Il rejoue le geste central du jeu (une étoile filante qui tombe vers soi), garde le plan caméra vers le ciel déjà en place, reste léger sur téléphone et ne touche qu'un fichier. Le suspense vient de la couleur qui monte sur l'étoile, lisible même sur petit écran, et le x10 devient une vraie pluie de voeux.

À faire dans le même passage, quel que soit le concept : fond plus sombre, BillboardGui masqués et carte agrandie (point 16 du playtest).
Garder le concept A pour plus tard, réservé aux Légendaires et Mythiques, s'il faut raccourcir le doublon avec la cinématique Mythique.
