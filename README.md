# Calliope

Application macOS personnelle pour préparer des séances d'**arts plastiques** :

- dictée vocale 100 % locale (WhisperKit) ;
- mise en forme par un LLM local (Ollama) ;
- recherche web avec sources citées (Tavily) ;
- variantes d'une même séance pour des **groupes de niveau**.

Usage personnel : l'app est publiée sur GitHub, sans notarisation Apple ni App Store.

## État d'avancement

| Jalon | Contenu | État |
|---|---|---|
| Socle | Package SwiftPM, protocoles, logique pure, templates, 55 tests | ✅ fait (compilé et testé sous Linux) |
| **J0 – Spike** | Benchmarks Ollama et WhisperKit sur le Mac | ✅ fait : gemma4:12b avec réflexion, Whisper turbo compressé |
| J1 – MVP | Éditeur, dictée (touche fn pour lancer et arrêter, partout dans macOS), « Structurer en séance » | 🧪 écrit, à compiler et tester sur le Mac |
| J2 – Niveaux | Séquences et séances, groupes de niveau, versions adaptées en onglets | 🧪 écrit, à compiler et tester sur le Mac |
| J3 – Recherche web | Tavily, synthèse citée | pipeline prêt, interface à faire |
| J4 – Confort | Export PDF, bibliothèque, réglages, raccourcis | export Markdown prêt |

> ⚠️ Le socle a été écrit sans Mac. La logique pure est compilée et testée. En revanche, le code
> propre à macOS (SwiftUI, SwiftData, AVFoundation, WhisperKit, Trousseau) n'a **pas encore été
> compilé** : attendez-vous à quelques corrections lors de la première compilation sur le Mac.

## Installer l'app

Il faut un Mac Apple Silicon et macOS 14 ou plus récent. Ni Xcode ni Terminal.

1. Téléchargez **Calliope.dmg** sur la [page des versions](https://github.com/Subcher/Calliope/releases/latest).
2. Ouvrez-le et glissez **Calliope** dans **Applications**.
3. Ouvrez Calliope. À la première ouverture, macOS la bloque, car elle n'est pas validée par Apple :
   Réglages Système › Confidentialité et sécurité › « Ouvrir quand même ».
4. Une fenêtre vérifie ce qu'il faut (Ollama, le modèle d'IA, le modèle de dictée, le micro et
   l'Accessibilité) et propose d'installer ce qui manque, avec la taille de chaque téléchargement.
   Pour la retrouver : menu Calliope › « Vérifier l'installation… ».

**Mises à jour.** Calliope cherche une nouvelle version au lancement puis chaque jour, et propose de
l'installer en bas de la fenêtre. Une mise à jour signée par un autre certificat est refusée. Réglages ›
Mises à jour permet d'arrêter la recherche automatique.

### Publier les versions (une seule fois)

`.github/workflows/mac.yml` compile, teste et publie l'app à chaque modification poussée sur `main`.
La publication demande un certificat, toujours le même. Sur le Mac :

```bash
Scripts/create-release-cert.sh
```

Le script crée « Calliope Release », copie le secret et ouvre la page GitHub où le coller sous le nom
`CALLIOPE_SIGNING_CERT`. Sans ce secret, l'app est compilée et testée, mais pas publiée.

## Prérequis pour développer

- macOS 14.5 (Sonoma) ou plus récent, Mac Apple Silicon. Machine de développement :
  MacBook Air M3, 16 Go de RAM, macOS 14.5.
- **Xcode 16.2 ou plus récent.** Sur Sonoma 14.5, **Xcode 16.2 est la dernière version
  installable** : Xcode 16.3 et suivants demandent macOS 15.2. L'App Store ne propose que la
  dernière version : téléchargez donc Xcode 16.2 sur
  [developer.apple.com/download/all](https://developer.apple.com/download/all/) (identifiant Apple
  gratuit, archive `.xip` d'environ 3 Go, plus de 10 Go une fois installé). Ouvrez-le une fois pour
  accepter la licence, puis sélectionnez-le avec `sudo xcode-select -s /Applications/Xcode.app`.
  Le code est vérifié avec Swift 6.0.3, la version fournie par Xcode 16.2.
- **Ollama** : l'application officielle depuis [ollama.com/download](https://ollama.com/download),
  ou `brew install ollama`.
- Pour la recherche web : une clé d'API [Tavily](https://tavily.com) (offre gratuite d'environ
  1 000 crédits par mois, sans carte bancaire au moment de l'écriture). La clé se saisit dans les
  réglages de l'app et est stockée dans le Trousseau.

Vérifier sa machine :

```bash
sysctl -n hw.memsize | awk '{print $1/1073741824 " Go"}'
```
```bash
xcodebuild -version && swift --version
```
```bash
ollama --version && ollama list
```

## Compiler soi-même

```bash
git clone https://github.com/Subcher/Calliope.git
```
```bash
cd Calliope && swift build
```
```bash
swift test
```

Construire et lancer l'application :

```bash
Scripts/make-app.sh
```
```bash
open build/Calliope.app
```

Au premier lancement de la dictée, macOS demande l'accès au micro.

## Utilisation (J1)

- **Séances** : ⌘N crée une séance ; la liste de gauche est triée par date de modification.
- **Éditeur** : on voit la mise en forme (titres, **gras**, *italique*, puces, citations, liens),
  sans jamais afficher les caractères Markdown (`##`, `**`, `[…](…)`…) ; le curseur les saute.
  Mettez en forme avec la barre ou les raccourcis ci-dessous, ou tapez le Markdown : `## ` en début
  de ligne pour un titre, `**mot**` pour du gras, `- ` pour une puce (les caractères disparaissent
  dès que la forme est reconnue). ⌫ au début d'un titre ou d'une citation le remet en texte.
  Le texte enregistré reste du Markdown.
  ⌘Z annule aussi les insertions de la dictée et de l'assistant.
- **Barre de mise en forme** (comme dans Notion) : sélectionnez du texte, une barre apparaît
  au-dessus.
  - Menu de gauche : type de bloc (Texte, Titre 1-3, liste à puces, liste numérotée, citation).
  - **B**, *I*, ~~S~~, `code` : gras, italique, barré, code. Le bouton est surligné si le style
    est déjà appliqué ; un nouveau clic l'enlève.
  - **A ▾** : couleur du texte et couleur de fond (9 couleurs chacune, adaptées au mode sombre),
    « Par défaut » pour retirer.

  Raccourcis (menu **Format**) : ⌘B gras, ⌘I italique, ⌘⇧S barré, ⌘E code, ⌘⌥0 texte,
  ⌘⌥1/2/3 titres, ⌘⌥5 liste à puces, ⌘⌥6 liste numérotée.

  Le Markdown n'a pas de couleurs : elles sont enregistrées en HTML,
  `<span style="color:#D44C47">texte</span>`. Calliope cache ces balises et le curseur les saute ; une autre app Markdown les affichera en couleur si elle
  lit le HTML, sinon telles quelles.
- **Menu « / »** : tapez `/` en début de ligne (puis quelques lettres pour filtrer : `/tab`,
  `/titre`…). Flèches ↑↓ et Retour (ou Tab) pour choisir, Échap pour fermer.
  - Titres 1 à 3, liste à puces, liste numérotée, **liste de tâches** (cliquez la case pour cocher).
  - **Encadrés** 💡 Note, 📌 Consigne, ⚠️ Attention, 🎨 Matériel, enregistrés en `> [!note]`,
    `> [!important]`, `> [!warning]`, `> [!tip]` (format d'Obsidian et de GitHub).
  - Citation, **séparateur** (enregistré `***`).
  - **Tableau** : affiché en grille. Un clic le sélectionne ; double-clic (ou Retour) ouvre sa
    fenêtre pour modifier les cases et ajouter ou supprimer lignes et colonnes.
  - **Image** : choisie dans le Finder, collée (⌘V) ou glissée dans l'éditeur. Calliope en garde une
    copie dans `~/Library/Application Support/Calliope/Images` et l'affiche sur la largeur de la page.
    ⌫ juste après une image (ou un tableau) la sélectionne ; un second ⌫ la supprime.
- Retour dans une liste continue la liste (puce, numéro suivant, nouvelle tâche, ligne d'encadré) ;
  Retour sur un élément vide termine la liste.
- **Séquences et séances** : ⌘N ouvre une fenêtre pour choisir le cycle (3 ou 4), une des neuf notions du programme et le
  nombre de séances. La barre latérale montre une séquence par notion ; en la dépliant, une page par
  séance de 1 heure. Glissez une séance pour changer l'ordre. Clic droit : ajouter une séance,
  modifier ou supprimer la séquence, déplacer une séance dans une autre séquence. L'IA connaît le
  cycle, la notion et le numéro de la séance. Les séances d'avant restent dans « Séances sans
  séquence ». La base d'avant ce changement est copiée une fois dans
  `~/Library/Application Support/Calliope/Sauvegarde avant séquences`.
- **Programme scolaire** (cycle 4 ; le cycle 3 viendra plus tard) : sur la page de la séquence, cochez les
  questionnements à travailler, ou laissez l'IA choisir parmi ceux de la notion. L'IA associe 2 à 4
  compétences à chaque séance ; elle ne donne que leurs numéros, et Calliope recopie le texte officiel
  sous « Compétences visées ». Le bouton « Compétences » de chaque séance permet de vérifier et de
  corriger ce choix. Calliope signale ce qui n'est pas encore travaillé dans vos autres séquences du
  cycle. Le menu Programme affiche le texte complet et permet de le corriger ; vos corrections sont dans
  `~/Library/Application Support/Calliope/Programmes` et les mises à jour ne les remplacent pas.
- **Structurer les séances** : cliquez sur la séquence dans la barre latérale, écrivez le thème et les
  informations utiles, puis « Structurer les séances ». L'IA prépare un plan (avec réflexion), puis écrit
  chaque séance. Si des séances contiennent déjà du texte, Calliope demande s'il faut les garder ou les
  réécrire ; la flèche à côté d'une séance ramène le texte d'avant. « Structurer en séance » reste dans
  l'assistant pour les séances sans séquence.
- **Groupes de niveau** : le bouton de réglage à droite de l'assistant ouvre la liste des groupes. Pour
  chacun, un nom et la consigne que l'IA doit suivre. « Dyslexiques » et « Segpa » sont fournis comme
  exemples modifiables.
- **Adapter** (bouton avec deux personnages) : choisissez les groupes, puis cette séance ou toute la
  séquence. Chaque version apparaît dans un onglet au-dessus du texte et se modifie comme l'original,
  qui ne change jamais. ⚠ sur un onglet : l'original a changé depuis. Une version retouchée à la main
  n'est remplacée que si vous le demandez. L'IA adapte sans réflexion préalable, bien plus vite ;
  Réglages › Modèle permet de la réactiver.
- **Références artistiques** (bouton avec des livres) : un carnet d'œuvres et d'artistes classés selon
  les neuf notions du programme (forme, espace, lumière, couleur, matière, geste, support, outil,
  temps). Une cinquantaine de références de base sont ajoutées une fois ; vous pouvez les modifier ou les
  supprimer. À chaque demande, Calliope donne à l'IA les références liées à la notion de la séquence ou
  au texte, et l'IA les cite si elles sont utiles. Pour adapter, reformuler ou raccourcir, seules les
  références déjà citées dans la séance sont transmises.
- **Bulletins (Pronote dans Safari)** : quand une autre app est active, une bulle déplaçable apparaît.
  Son menu permet de reformuler la sélection, d'ouvrir vos remarques, de dicter ou de revenir à Calliope.
  - Dans Safari, sélectionnez une remarque : un bouton « Reformuler » apparaît au-dessus. Précisez si
    vous voulez comment la reformuler, relisez et corrigez la proposition, puis « Remplacer ».
  - Calliope ne remplace que si la même remarque est encore sélectionnée. Sinon, il copie le texte.
  - **Mes remarques** (aussi dans la barre d'outils) : vos remarques habituelles par catégorie, une par
    ligne. L'IA s'inspire surtout de celles qui ressemblent à la remarque.
  - **Appréciation générale de la classe** (menu de la bulle) : Calliope lit la colonne « Appréciations
    générales » sur la page affichée dans Safari et la montre dans une liste à vérifier. L'IA rédige l'appréciation ; cliquez
    dans la case de la classe, puis « Insérer ». S'il manque des élèves, faites défiler la page et
    cliquez sur « Relire la page ». Si la page est illisible, copiez les remarques puis « Coller ».
  - **Appréciation générale de l'élève** : même principe, à partir des appréciations de chaque matière sur
    le bulletin affiché. Pour l'élève suivant, affichez son bulletin puis « Lire l'élève affiché ».
  - L'autorisation « Accessibilité » est nécessaire. Tout se passe sur le Mac ; ni la remarque ni la
    proposition ne sont enregistrées. Réglages › Bulletins permet de masquer la bulle ou le bouton.
- L'IA place elle-même les éléments du menu « / » (encadrés, tableaux, tâches, citations…). Pour en
  imposer ou en exclure, écrivez-le dans la consigne du groupe ou dans les prompts (Réglages › Prompts).
- **Police** : sélectionnez du texte, puis choisissez une police dans la barre (ou menu **Format**).
  Seul ce passage change ; ⌘A pour toute la séance, tableaux compris. **OpenDyslexic**, dessinée pour
  les personnes dyslexiques, est fournie avec Calliope. La police d'un tableau se règle dans sa
  fenêtre. Elle est enregistrée dans le texte : `<span style="font-family:OpenDyslexic">`.
- **Export en PDF** : bouton de partage ou ⇧⌘E. Exporte en A4 la version affichée (original ou
  groupe), pour la séance ou toute la séquence, avec les polices, couleurs, tableaux et images. Le nom
  du groupe est dans le nom du fichier, pas sur la feuille.
- **Assistant** (panneau de droite, bouton ✨) : chaque action porte sur la sélection, ou sur
  toute la séance s'il n'y en a pas. « Votre demande » (facultative) est prise en compte par l'action
  lancée ensuite, et suffit pour partir d'une séance vide. La réponse s'affiche une fois terminée ;
  avec gemma4, le modèle réfléchit d'abord (1 à 2 minutes, affiché). Ensuite : « Insérer dans le document » (après la
  sélection ou au curseur), « Remplacer la sélection » (seulement si le passage d'origine n'a pas
  été modifié entre-temps) ou « Copier ».
- **Dictée** : un appui pour lancer, un appui pour arrêter. Échap annule.
  - dans Calliope : bouton micro ou ⇧⌘D ;
  - partout dans macOS : touche **fn / 🌐** (appui bref ; fn + une autre touche reste un
    raccourci normal). Le texte est collé au curseur de l'app active, puis le presse-papiers
    d'avant est remis.

  Pendant l'écoute, une **bordure verte lumineuse** entoure l'écran (tous les écrans) ; une
  pastille en haut affiche le niveau du micro puis « Transcription… ». Par sécurité, une dictée
  oubliée s'arrête seule au bout de 10 minutes.

Réglages à faire une fois :

1. **Accessibilité** : Réglages Système › Confidentialité et sécurité › Accessibilité ›
   activer Calliope (nécessaire pour la touche fn hors de Calliope et le collage).
2. **Touche 🌐** : Réglages Système › Clavier › « Appuyer sur la touche 🌐 pour » : *Ne rien faire*.
   Si la dictée d'Apple utilise 🌐 comme raccourci, changez ce raccourci.
3. **Signature stable** (ci-dessous) : sans elle, l'autorisation Accessibilité est perdue
   à chaque recompilation.

### Signature stable (recommandé)

macOS associe les autorisations (micro, Accessibilité) à la signature de l'app. Signée « ad hoc »,
chaque recompilation est pour lui une nouvelle app : la case Accessibilité reste cochée, mais pour
l'ancienne version, et le texte dicté est seulement copié au lieu d'être collé. Pour l'éviter,
créez une fois un certificat de signature (gratuit, valable 10 ans, utilisable sur ce Mac seulement) :

```bash
Scripts/create-signing-cert.sh
```

`Scripts/make-app.sh` l'utilise ensuite automatiquement. Après le premier passage à ce
certificat, réautorisez Calliope une dernière fois : bouton « Autoriser… » dans l'app (il efface
l'ancienne autorisation), cochez Calliope, puis quittez et relancez l'app.

À la main, si vous préférez : Trousseau d'accès › Assistant de certification › Créer un
certificat…, nom `Calliope Dev`, type d'identité *Racine auto-signée*, type *Signature de code*.

## Jalon J0 : benchmark sur le Mac

Le choix des modèles par défaut dépend de la RAM, qui est détectée automatiquement :

```bash
swift run calliope-bench system
```

| RAM | LLM proposé | À comparer avec | Whisper |
|---|---|---|---|
| < 14 Go | `gemma4:e4b` | `gemma4:e2b` | large-v3-turbo compressé (≈ 632 Mo), déchargé après 2 min d'inactivité |
| 14–22 Go | `gemma4:12b` ✅ validé | `mistral-nemo:12b` | large-v3-turbo compressé ✅ validé, gardé en mémoire (rechargement ≈ 13 s) |
| 22–44 Go | `mistral-small3.2:24b` | `gemma4:26b`, `gemma4:12b` | idem, gardé en mémoire |
| ≥ 44 Go | `mistral-small3.2:24b` | `gemma4:31b`, `gemma4:26b` | large-v3-turbo complet (≈ 1,6 Go) |

**Résultat J0 (MacBook Air M3, 16 Go).** `gemma4:12b` (7,6 Go) est nettement préféré pour la
qualité du français et de la structure. Il génère environ 19–21 tokens/s, mais il « réfléchit »
avant de répondre (1 000 à 2 500 tokens) : le premier mot arrive après 1 à 2 minutes.
`mistral-nemo:12b` répond en quelques secondes (12–13 tokens/s), avec des textes plus courts
et jugés moins bons. `gemma4:e4b` est écarté : 9,6 Go à télécharger, plus que le 12b.
**Décision : la réflexion reste activée** (réglage par défaut du modèle). La qualité prime sur la
rapidité ; l'app affichera « le modèle réfléchit… » pendant l'attente.

Ces valeurs sont des **points de départ**. Tout reste modifiable
dans les réglages.

**Tailles de téléchargement.** Les modèles Ollama pèsent de quelques Go à environ 20 Go :
vérifiez la taille sur la page du modèle sur ollama.com avant tout `ollama pull`. Par exemple,
`mistral-small3.2:24b` fait environ 15 Go.

1. Installer les modèles à comparer (après avoir vérifié leur taille) :

```bash
ollama pull gemma4:12b
```

2. Lancer le benchmark LLM. Il exécute trois tâches réelles (structurer des notes dictées,
   adapter à un groupe, proposer des exercices) :

```bash
swift run -c release calliope-bench ollama --models gemma4:12b,mistral-small3.2:24b
```

3. Enregistrer 30 à 60 secondes de dictée (avec Dictaphone, par exemple), en citant quelques
   mots techniques, puis lancer :

```bash
swift run -c release calliope-bench whisper --audio ~/Desktop/dictee.m4a
```

Le modèle Whisper est téléchargé au premier lancement (≈ 632 Mo) dans
`~/Library/Application Support/Calliope/WhisperModels`.

**Résultat J0 (MacBook Air M3, 16 Go).** large-v3-turbo compressé : 67 s de dictée transcrites
en 6 s (11 × le temps réel), environ 0,6 Go de mémoire, transcription jugée bonne. Le premier
chargement a pris environ 6,5 minutes (téléchargement et préparation du modèle pour la puce), une
seule fois. La colonne « Rechargement » mesure l'attente après un déchargement pour inactivité.

**Garde-fous.** Chaque tâche est limitée à 3 000 tokens et 10 minutes ; elle s'arrête aussi
d'elle-même si le modèle n'envoie plus que des espaces (« boucle d'espaces »). Toutes les 10 s
sans texte visible, une ligne d'état indique ce qui arrive réellement : réflexion du modèle,
espaces, ou rien. Les limites se règlent avec `--max-tokens` et `--timeout` (en secondes).
Pour arrêter le benchmark à tout moment : `Ctrl + C`.

**Réflexion du modèle.** `--think off` demande au modèle de répondre sans réflexion préalable
(plus rapide, qualité à vérifier), `--think on` la force ; sans l'option, le modèle choisit.
Les textes générés sans réflexion portent le suffixe `-sans-reflexion`.

Les résultats sont écrits dans `bench-results/` : un tableau récapitulatif (colonne « Fin » :
normale, limite de tokens, délai dépassé ou boucle d'espaces) et les textes générés.
Relisez ces textes pour juger la qualité du français.

## Organisation du code

```
Package.swift
Sources/
  CalliopeCore/   Réglages, RAM et recommandations, client HTTP, Trousseau, export Markdown
  LLMService/     Protocole LLMProvider, OllamaProvider (streaming), templates, PromptBuilder
  SearchService/  Protocole SearchProvider, Tavily, extraction HTML, pipeline de recherche
  LevelService/   Adaptation aux groupes de niveau, suivi des retouches manuelles
  AudioService/   Capture micro 16 kHz (macOS), détection de silence (VAD)
  STTService/     Protocole SpeechToText, WhisperKit, prompt de vocabulaire, nettoyage
  Persistence/    Modèles SwiftData (Seance, GroupeNiveau, Variante)
  CalliopeApp/    Application SwiftUI
  CalliopeBench/  Outil de benchmark du jalon J0
Templates/        Prompts par défaut (Markdown modifiable)
Fonts/            Police OpenDyslexic (licence SIL OFL 1.1, voir OFL-OpenDyslexic.txt)
Tests/            Tests unitaires (Swift Testing)
Support/          Info.plist et entitlements de l'app
Scripts/          make-app.sh
Bench/            Textes d'exemple pour le benchmark
```

Tout ce qui peut changer est derrière un protocole :

- `LLMProvider` : Ollama aujourd'hui, MLX Swift plus tard ;
- `SearchProvider` : Tavily aujourd'hui, Brave possible ;
- `SpeechToText` : WhisperKit ;
- `HTTPClient` et `SecretStore` : remplaçables pour les tests.

La logique pure compile aussi sous Linux, ce qui permet de lancer `swift test` sans Mac. Les
modules liés aux frameworks Apple sont compilés en mode de langage Swift 5 pour qu'une annotation
`Sendable` manquante dans un SDK ne bloque pas la compilation. La logique pure reste en Swift 6
strict.

## Templates de prompts

Les prompts sont des fichiers Markdown modifiables, recopiés au premier lancement dans
`~/Library/Application Support/Calliope/Templates/`. Un fichier que vous avez modifié n'est jamais
écrasé. Le format et les variables sont décrits dans [`Templates/_LISEZMOI.md`](Templates/_LISEZMOI.md).

## Confidentialité

- **Audio** : transcrit localement, jamais envoyé.
- **Séances** : traitées par le LLM local (Ollama, sur la machine).
- **Recherche web** : seule la **requête** part sur Internet, et elle est limitée à
  300 caractères pour éviter d'envoyer une séance par erreur (`SearchQueryPolicy`). Les pages
  trouvées sont lues et résumées localement, et les sources (titres et URLs) sont toujours
  affichées.
- **Installation et mises à jour** : Calliope contacte GitHub (nouvelle version, Ollama), le catalogue
  d'Ollama (modèle et sa taille) et Hugging Face (modèle de dictée). Rien de vos séances n'est envoyé.
- **Clé Tavily** : stockée dans le Trousseau macOS, jamais dans les fichiers de réglages.

## Choix techniques vérifiés (décembre 2026)

- **WhisperKit** est désormais distribué dans le package `argmax-oss-swift` (v1.1.1), produit
  `WhisperKit`, compatible macOS 13 et plus.
- **Brave Search API** n'a plus d'offre gratuite illimitée depuis 2026 (crédit mensuel de 5 $).
  C'est pourquoi Tavily est utilisé par défaut.
- **macOS 14** est la cible (initialement macOS 15, abaissée pour la machine sous Sonoma 14.5).
  Aucune API utilisée ne demande macOS 15 : SwiftData, `@Observable` et `ContentUnavailableView`
  existent depuis macOS 14, et WhisperKit demande macOS 14 avec Xcode 16.0 ou plus récent.
