# Calliope

Application macOS personnelle pour préparer des séances d'**arts plastiques** :

- dictée vocale 100 % locale (WhisperKit) ;
- mise en forme par un LLM local (Ollama) ;
- recherche web avec sources citées (Tavily) ;
- variantes d'une même séance pour des **groupes de niveau**.

Usage personnel uniquement : pas de distribution, pas de notarisation, pas d'App Store.

## État d'avancement

| Jalon | Contenu | État |
|---|---|---|
| Socle | Package SwiftPM, protocoles, logique pure, templates, 55 tests | ✅ fait (compilé et testé sous Linux) |
| **J0 – Spike** | Benchmarks Ollama et WhisperKit sur le Mac | 🔜 à lancer sur le Mac (`calliope-bench`) |
| J1 – MVP | Éditeur, dictée (maintenir une touche pour dicter, partout dans macOS), « Structurer en séance » | squelette de fenêtre seulement |
| J2 – Niveaux | Groupes, variantes, vue côte à côte | logique et modèles prêts, interface à faire |
| J3 – Recherche web | Tavily, synthèse citée | pipeline prêt, interface à faire |
| J4 – Confort | Export PDF, bibliothèque, réglages, raccourcis | export Markdown prêt |

> ⚠️ Le socle a été écrit sans Mac. La logique pure est compilée et testée. En revanche, le code
> propre à macOS (SwiftUI, SwiftData, AVFoundation, WhisperKit, Trousseau) n'a **pas encore été
> compilé** : attendez-vous à quelques corrections lors de la première compilation sur le Mac.

## Prérequis

- macOS 15 ou plus récent, Mac Apple Silicon.
- **Xcode 16 ou plus récent** (pour Swift 6 et le SDK macOS). Installez-le depuis l'App Store,
  ouvrez-le une fois, puis exécutez `xcode-select -p` pour vérifier.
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

## Installation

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

### Signature stable (recommandé)

Le script signe l'app « ad hoc ». macOS associe les autorisations (micro, accessibilité) à la
signature, et peut donc les redemander après chaque recompilation. Pour l'éviter, créez une fois
un certificat auto-signé :

1. Ouvrez **Trousseau d'accès** › menu **Trousseau d'accès** › **Assistant de certification** ›
   **Créer un certificat…**
2. Nom : `Calliope Dev`, Type d'identité : *Racine auto-signée*, Type de certificat :
   *Signature de code*.
3. Construisez ensuite avec :

```bash
CALLIOPE_SIGN_IDENTITY="Calliope Dev" Scripts/make-app.sh
```

## Jalon J0 : benchmark sur le Mac

Le choix des modèles par défaut dépend de la RAM, qui est détectée automatiquement :

```bash
swift run calliope-bench system
```

| RAM | LLM proposé | À comparer avec | Whisper |
|---|---|---|---|
| < 14 Go | `gemma4:e4b` | `gemma4:e2b` | large-v3-turbo compressé (≈ 632 Mo), déchargé après 2 min d'inactivité |
| 14–22 Go | `gemma4:12b` | `gemma4:e4b`, `mistral-nemo:12b` | idem |
| 22–44 Go | `mistral-small3.2:24b` | `gemma4:26b`, `gemma4:12b` | idem, gardé en mémoire |
| ≥ 44 Go | `mistral-small3.2:24b` | `gemma4:31b`, `gemma4:26b` | large-v3-turbo complet (≈ 1,6 Go) |

Ces valeurs sont des **points de départ** à confirmer par le benchmark. Tout reste modifiable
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

Les résultats sont écrits dans `bench-results/` : un tableau récapitulatif et les textes générés.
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
- **Clé Tavily** : stockée dans le Trousseau macOS, jamais dans les fichiers de réglages.

## Choix techniques vérifiés (décembre 2026)

- **WhisperKit** est désormais distribué dans le package `argmax-oss-swift` (v1.1.1), produit
  `WhisperKit`, compatible macOS 13 et plus.
- **Brave Search API** n'a plus d'offre gratuite illimitée depuis 2026 (crédit mensuel de 5 $).
  C'est pourquoi Tavily est utilisé par défaut.
- **macOS 15** est la cible, ce qui permet d'utiliser SwiftData et les API SwiftUI récentes.
