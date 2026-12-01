# ASTREIA — Rapport de playtest V3/V4

Playtest en Play Solo dans Roblox Studio 0.748, place compilée par `rojo build` (branche `feat/production-assets`), fenêtre 2337 x 1200, clavier/souris. Compte de test : nouveau profil (stockage mémoire Studio).

Les captures sont dans [`shots/`](shots/). Chaque point indique la gravité, ce qu'on voit, la cause quand elle est identifiée dans le code, et la correction proposée.

**Non couvert par ce passage** : mini-jeu de capture, échange (bloqué par le bug 1), Vœux x10, Échoppe Céleste (ProximityPrompt), affichage téléphone/tablette, manette. La passe 2 (section H) couvre le mini-jeu, les Vœux x10 et le téléphone.

---

## A. Bugs bloquants

### 1. `/testv3 trade` plante : l'échange simulé ne s'ouvre jamais
- **Vu** : `/testv3` lance bien le reset Daily et la cinématique, puis le serveur lève une erreur et aucune fenêtre d'échange n'apparaît.
- **Erreur** : `ServerScriptService.Server.TradeManager:1141: attempt to call a nil value` (fonction `startSimulatedStudioTrade`, appelée depuis `AdminCommands` ligne 601).
- **Cause** : `src/server/TradeManager.server.luau` ligne 1141 appelle `getPlayerDisplayName(player)`, qui n'est défini nulle part dans le fichier.
- **Correction** : remplacer par `player.DisplayName`, comme aux lignes 416, 426, 511 et 520 du même fichier.

### 2. La place compilée par Rojo sortait avec l'ancien chat (corrigé sur cette branche)
- **Vu** : dans `build/ASTREIA.rbxl`, `TextChatService.ChatVersion` valait `LegacyChatService`. Aucun canal de chat n'existait, donc aucune commande `/testv3`, `/admin...` ni aucun chat joueur.
- **Cause** : `default.project.json` ne déclarait pas `TextChatService`.
- **Correction appliquée** : ajout de `TextChatService` avec `ChatVersion = TextChatService` dans `default.project.json`. Vérifié en jeu : 2 canaux créés, `/adminweather` fonctionne.

### 3. La touche `I` n'ouvre pas le Sac et zoome la caméra
- **Vu** : appuyer sur `I` ne montre pas le Sac ; la caméra se colle au dos du personnage (2,4 studs). Le clic sur le bouton Sac fonctionne. Capture : [`04b_sac_touche_I.jpg`](shots/04b_sac_touche_I.jpg).
- **Cause** : `I` et `O` sont les touches de zoom par défaut de la caméra Roblox. L'entrée arrive avec `gameProcessed = true`, donc `src/client/HUD.client.luau` ligne 1051 l'ignore (le raccourci est testé ligne 1054).
- **Correction** : choisir une autre touche pour le Sac (par exemple `V` ou `Tab`) et mettre à jour le badge affiché sur le bouton.

---

## B. Éléments qui se chevauchent ou sortent du cadre

### 4. Le bandeau tutoriel recouvre la carte météo et la boussole
- **Vu** : en haut au centre, le bandeau des 3 étapes est posé exactement sur la carte « Ciel d'Astreia ». Sa ligne d'aide passe sur la boussole et le texte d'objectif devient illisible (deux libellés superposés). Capture : [`03_hud_clean.jpg`](shots/03_hud_clean.jpg).
- **Cause** : `src/client/TutorialUI.client.luau` (lignes 86-104) ancre le bandeau en haut au centre, à la même place que la carte météo du HUD.
- **Correction** : décaler le bandeau sous la boussole, ou masquer la carte météo tant que le tutoriel est actif.
- **Lié** : la ligne d'aide est tronquée (« Approche-toi d'une étoile filante sur u... », zone de 545 x 32 px en taille 13).

### 5. Trois éléments s'empilent en haut de l'écran pendant un événement météo
- **Vu** : la barre d'événement (« PLUIE DE MÉTÉORES · CHANCE x1,35 »), le bandeau tutoriel et la carte météo se superposent. Capture : [`16_apres_cinematique.jpg`](shots/16_apres_cinematique.jpg).
- **Correction** : une seule pile verticale en haut au centre, avec un ordre fixe (événement, météo, boussole, tutoriel).

### 6. Les toasts passent par-dessus le titre de « Connexion Quotidienne »
- **Vu** : après le clic sur Jour 1, deux toasts recouvrent le titre de la fenêtre. Capture : [`02_daily_claimed.jpg`](shots/02_daily_claimed.jpg).
- **Cause** : les toasts sont en `DisplayOrder = 50` (`Modules/Toast.luau` ligne 81), la fenêtre en `31` (`DailyAndCodesUI.client.luau` ligne 149), et les deux occupent le haut centre.
- **Correction** : afficher les toasts plus bas ou sur le côté quand une fenêtre modale est ouverte.

### 7. Étiquettes 3D du Hub superposées
- **Vu** : depuis le point d'apparition, « Flèche Céleste », « Offrande Quotidienne », « Liora · Astronome », « Atoll des Murmures », « Feu du Crépuscule » et « Orin · Marchand de Lumière » se recouvrent. Capture : [`03_hud_clean.jpg`](shots/03_hud_clean.jpg).
- **Correction** : limiter la distance d'affichage (`MaxDistance`) des étiquettes de PNJ et d'objets, et ne garder visibles de loin que les noms d'îles.

### 8. Boutique Céleste : descriptions tronquées dans la rangée du bas
- **Vu** : « Serveur · mutations ↑ · 1 vœu offert » et « Serveur · chance x2,5 · 2 vœux offerts » sont coupés (zone de 102 x 40 px en taille 11). Capture : [`09_boutique_robux.jpg`](shots/09_boutique_robux.jpg).
- **Correction** : raccourcir les textes ou passer la rangée sur 2 colonnes.
- **Lié** : le caractère `↑` (`RobuxShopUI.client.luau` ligne 63) est hors de la règle « ASCII, accents et • uniquement ». L'audit ne contrôle les glyphes que dans `src/server/` et `src/shared/`.

### 9. Étiquette d'échoppe tronquée
- **Vu** : « Lanterne d'Ambre Crépusculaire » ne tient pas dans son étiquette (170 x 22 px, taille 15), `ShopLabel_AmberLantern`.

---

## C. Cinématique Mythique (`/testv3`, `/admindrop`)

### 10. Titre en anglais
- **Vu** : « MYTHIC AWAKENED », alors que tout le jeu est en français. Capture : [`14_testv3_t8.jpg`](shots/14_testv3_t8.jpg).
- **Cause** : `src/client/MythicCutscene.client.luau`, bannière vers la ligne 354.
- **Correction** : « ÉVEIL MYTHIQUE ».

### 11. Le HUD reste affiché pendant la cinématique
- **Vu** : compteur Stardust, carte météo et toast « Ta récompense du jour est prête » restent visibles ; la carte météo dépasse derrière le titre. Captures : [`12_testv3_t1.jpg`](shots/12_testv3_t1.jpg), [`14_testv3_t8.jpg`](shots/14_testv3_t8.jpg).
- **Correction** : masquer tout le HUD et les toasts pendant la séquence.

### 12. Écran presque entièrement blanc au milieu de la séquence
- **Vu** : vers 4 s, le pilier de lumière couvre plus de la moitié de l'écran en blanc pur. Capture : [`13_testv3_t4.jpg`](shots/13_testv3_t4.jpg).
- **Correction** : réduire l'intensité du pilier ou éloigner la caméra à ce moment.

---

## D. Lisibilité et rendu

### 13. Récompenses illisibles sur les cartes « Connexion Quotidienne »
- **Vu** : les montants (150, 250, 400...) et « Stardust » sont en gris foncé sur fond bleu nuit. Sur la carte du jour, « Stardust » et « Réclamer ! » se chevauchent. Capture : [`01_spawn_hud.jpg`](shots/01_spawn_hud.jpg).
- **Correction** : texte or pâle ou blanc cassé, et séparer les deux lignes.

### 14. Titre de la bannière « Déclencher une pluie de météores » illisible
- **Vu** : texte sombre sur dégradé rouge sombre. Capture : [`09_boutique_robux.jpg`](shots/09_boutique_robux.jpg).
- **Correction** : texte clair avec contour sombre.

### 15. Compagnon surexposé
- **Vu** : le compagnon lapin est une masse blanche brûlée, sans détail, entourée d'une grosse sphère blanche. Capture : [`03_hud_clean.jpg`](shots/03_hud_clean.jpg).
- **Correction** : baisser le Neon/Bloom du compagnon ou lui donner sa teinte turquoise prévue.

### 16. Révélation Gacha : carte petite et bas de l'écran encombré
- **Vu** : la carte de résultat occupe environ 8 % de la largeur. Le fond assombri laisse voir les étiquettes 3D (« Puits à Étoiles »), qui se mêlent à la ligne « Dépensé · Solde · Garantie ». Capture : [`19_gacha_x1_t6.jpg`](shots/19_gacha_x1_t6.jpg).
- **Correction** : agrandir la carte, assombrir davantage le fond ou masquer les BillboardGui pendant la révélation.

### 17. Deux styles d'interface différents
- **Vu** : « Connexion Quotidienne » et « Boutique Céleste » sont en serif doré orné ; Sac, Index, Vœux, Atelier et Quêtes sont en sans-serif arrondi violet. Captures : [`01_spawn_hud.jpg`](shots/01_spawn_hud.jpg) et [`06_voeux.jpg`](shots/06_voeux.jpg).
- **Correction** : choisir un seul style pour toutes les fenêtres.

### 18. Aurore boréale en gros rectangles
- **Vu** : le ruban d'aurore est une chaîne de grands panneaux plats bien visibles. Capture : [`17_gacha_x1_t1.jpg`](shots/17_gacha_x1_t1.jpg).
- **Correction** : panneaux plus fins et plus nombreux, ou Beam/texture dégradée.

---

## E. Console

- `ContentId: rbxassetid://203785492 failed due to: Asset type does not match requested type`, 3 fois au démarrage. Cet identifiant n'apparaît pas dans `src/` ; origine non identifiée.

---

## F. À confirmer

- **Bouton Réglages (engrenage)** : après un clic simulé, aucune fenêtre n'est visible sur la capture [`10_settings.jpg`](shots/10_settings.jpg). À revérifier à la main : le clic simulé a pu rater.

---

## G. Ce qui fonctionne

- Daily Login : réclamation du Jour 1, +150 Stardust, compte à rebours correct.
- `/adminstardust`, `/admindrop AstreiaHeart Celestial Gacha`, `/adminweather` sur les 4 météos.
- Fenêtres Sac (au clic), Index, Vœux, Atelier, Rangs, Quêtes, Boutique Céleste : ouverture, fermeture, aucun élément hors écran en 2337 x 1200.
- Vœu x1 : débit de 100 Stardust, révélation, compteur de garantie mis à jour.
- Audio : les 31 sons se chargent ; la musique change avec la météo.

---

## H. Passe 2 : corrections et notes esthétiques

Vérification en jeu après corrections, fenêtre 1920 x 985, plus 1920 x 1080 et « iPhone 6 Plus » paysage (735 x 413) au simulateur d'appareils de Studio. Les captures sont dans [`shots/v2/`](shots/v2/). Chaque rendu est noté sur 10 ; un rendu sous 9 a été renvoyé en correction.

### État des 18 points

| # | Point | État | Note | Capture |
|---|---|---|---|---|
| 1 | `/testv3 trade` plante | **Non corrigé** : bug serveur (`TradeManager.server.luau:1141`), hors périmètre | – | – |
| 2 | Ancien chat dans la place Rojo | Corrigé | – | – |
| 3 | Touche `I` | Corrigé : le Sac s'ouvre avec `V` | – | [`side_menu_v2.jpg`](shots/v2/side_menu_v2.jpg) |
| 4, 5 | Empilement en haut de l'écran | Corrigé : barre d'événement, météo, boussole, tutoriel sans chevauchement | 9 | [`hud_1080p_final.jpg`](shots/v2/hud_1080p_final.jpg) |
| 6 | Toasts sur les titres | Corrigé : toasts en bas de l'écran | 9 | [`daily_v2.jpg`](shots/v2/daily_v2.jpg) |
| 7 | Étiquettes 3D superposées | Amélioré : visibles à 30 studs (PNJ, puits, feu) ou 160 studs (îles), réduites sur petit écran | 8,5 | [`spawn_v2.jpg`](shots/v2/spawn_v2.jpg) |
| 8 | Rangée du bas de la Boutique | Corrigé | 9 | [`robux_shop_v2.jpg`](shots/v2/robux_shop_v2.jpg) |
| 9 | Étiquette d'échoppe tronquée | Corrigé dans le code (deux lignes) ; **pas revu en jeu** | – | – |
| 10, 11, 12 | Cinématique Mythique | Corrigé : titre « ÉVEIL MYTHIQUE », HUD et étiquettes masqués, pilier doré sans écran blanc | 9 | [`cutscene_v2_sheet.jpg`](shots/v2/cutscene_v2_sheet.jpg) |
| 13 | Cartes « Connexion Quotidienne » | Corrigé | 9 | [`daily_v2.jpg`](shots/v2/daily_v2.jpg) |
| 14 | Titre de la bannière Boutique | Corrigé | 9 | [`robux_shop_v2.jpg`](shots/v2/robux_shop_v2.jpg) |
| 15 | Compagnon surexposé | Corrigé : modèle Blender utilisé, corps mat turquoise | 9 | [`companion_final.jpg`](shots/v2/companion_final.jpg) |
| 16 | Révélation Gacha | Refait : ouverture « Pluie de Vœux », cartes ornées, grille x10 plein écran | 9 | [`gacha_final_card.jpg`](shots/v2/gacha_final_card.jpg), [`gacha_final_x10.jpg`](shots/v2/gacha_final_x10.jpg), [`gacha_final_legendary_mythic.jpg`](shots/v2/gacha_final_legendary_mythic.jpg) |
| 17 | Deux styles d'interface | Corrigé : les 7 fenêtres de `Panel.luau` ont le cadre orné | 9 | [`panels_ornate_v2.jpg`](shots/v2/panels_ornate_v2.jpg), [`atelier_v2.jpg`](shots/v2/atelier_v2.jpg) |
| 18 | Aurore boréale | Refaite : rideaux de lumière turquoise et violet | 9 | [`aurora_final_sheet.jpg`](shots/v2/aurora_final_sheet.jpg) |

Autres rendus notés : icônes du menu latéral (Sac en bourse, Atelier en lanterne) 9 ; badges 1-2-3 du tutoriel 9 ; modèles Blender en main et télescope sur la map 9 ([`m_sheet2.jpg`](shots/v2/m_sheet2.jpg)).

### Nouveaux constats

- **Mini-jeu de capture** : fonctionne (invite `E`, barre, vies). Fenêtre passée au style orné, zone et comète mises en valeur, « LéGENDAIRE » (accent en minuscule) corrigé. Note 9. Captures : [`catch_minigame_native.jpg`](shots/v2/catch_minigame_native.jpg) (avant), [`catch_minigame_final.jpg`](shots/v2/catch_minigame_final.jpg) (après).
- **Vœux x10** : fonctionne de bout en bout (débit 900, remboursement des doublons, grille).
- **Téléphone** (735 x 413) : les fenêtres débordaient en bas de l'écran et passaient sous le menu latéral ; les étiquettes 3D étaient géantes. Corrigé : fenêtres 9, HUD 8 (les étiquettes du monde passent encore derrière la carte météo quand on regarde le Puits). Captures : [`phone_v1_sheet.jpg`](shots/v2/phone_v1_sheet.jpg) (avant), [`phone_v2_sheet.jpg`](shots/v2/phone_v2_sheet.jpg) (après).
- **Téléphone, menu latéral** : ses 7 boutons couvrent une partie du bouton de saut de Roblox. Non corrigé : demande une autre disposition du menu.
- **Annonce serveur pendant un tirage** : la bannière « MUTATION CÉLESTE » et les toasts s'affichaient pendant la révélation et dévoilaient le résultat. Corrigé côté client : ils attendent la fin de la révélation.
- **Illustration des étoiles communes** : trois disques blancs sans détail sur la carte de résultat (parties Neon pâles surexposées dans le `ViewportFrame`). Corrigé dans `Widgets.starPortrait`. Note 9. Capture : [`portraits_final.jpg`](shots/v2/portraits_final.jpg).
- **Texte du serveur sans accent** : « Puits a Etoiles » sur l'étiquette du Puits (`WishingWell.server.luau`). Non corrigé : fichier serveur.

### Non couvert

Échange (bloqué par le bug 1), Échoppe Céleste (ProximityPrompt), manette, tablette, vrai téléphone (seulement le simulateur de Studio), achats Robux réels.
