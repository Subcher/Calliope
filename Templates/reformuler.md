---
titre: Reformuler
description: Réécrit le texte de façon plus claire, sans changer le sens.
temperature: 0.3
---
Reformule ce texte ({{portee}}) pour qu'il soit plus clair, plus fluide et mieux écrit, sans changer le sens ni ajouter d'idées. Garde la même structure Markdown (titres, listes) et à peu près la même longueur.

<<<
{{texte}}
>>>

{{#si document}}
Contexte (ne pas réécrire) :
<<<
{{document}}
>>>
{{/si}}
