# Templates de prompts de Calliope

Chaque fichier `.md` de ce dossier est un template modifiable. Le nom du fichier (sans `.md`)
est son identifiant : ne renommez pas les fichiers utilisés par l'application.
Les fichiers dont le nom commence par `_` (comme celui-ci) sont ignorés.

## Format

```
---
titre: Nom affiché dans l'interface
description: Phrase d'aide
temperature: 0.4        (0 = très prévisible, 1 = plus créatif)
---
Texte du prompt avec des {{variables}}.

{{#si document}}
Ce bloc n'apparaît que si la variable « document » est fournie.
{{/si}}
```

## Fichiers et variables disponibles

| Fichier | Rôle | Variables |
|---|---|---|
| `systeme.md` | Prompt système commun à toutes les actions | aucune |
| `structurer.md`, `reformuler.md`, `developper.md`, `raccourcir.md`, `exercices.md` | Actions de l'éditeur | `texte` (sélection, ou tout le document s'il n'y a pas de sélection), `portee`, `document` (document complet, seulement s'il y a une sélection) |
| `plan-sequence.md` | Structurer les séances : plan de la séquence | `cycle`, `classes`, `notion`, `nombre`, `theme`, `informations`, `notes` (séances déjà commencées) |
| `structurer-seance.md` | Structurer les séances : chaque séance | `plan`, `numero`, `texte` (s'il y en a) |
| `adapter-niveau.md` | Variante pour un groupe de niveau | `seance_maitre`, `groupe_nom`, `groupe_description` |
| `reformuler-remarque.md` | Reformuler une remarque de bulletin (n'utilise pas `systeme.md`) | `texte`, `consigne` (si vous en écrivez une), `remarques` (celles choisies dans votre liste) |
| `appreciation-eleve.md` | Appréciation générale d'un élève (n'utilise pas `systeme.md`) | `remarques` (avec la matière), `nombre`, `consigne`, `exemples` |
| `appreciation-classe.md` | Appréciation générale de la classe (n'utilise pas `systeme.md`) | `remarques` (celles des élèves, sans leurs noms), `nombre`, `consigne`, `exemples` (vos catégories « classe ») |
| `synthese-recherche.md` | Résumé d'une recherche web | `requete`, `sources` |

Si un fichier est supprimé, la version par défaut est recopiée au prochain lancement.
Pour revenir à la version d'origine d'un template modifié, supprimez-le puis relancez l'application.
