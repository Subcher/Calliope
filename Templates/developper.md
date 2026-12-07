---
titre: Développer
description: Enrichit le texte avec des précisions concrètes (gestes, exemples, questions à poser).
temperature: 0.6
---
Développe ce passage ({{portee}}) en le rendant plus concret et plus utile en classe : précise les gestes techniques, les exemples, les questions à poser aux élèves, les points de vigilance. Conserve tout ce qui est déjà écrit et garde la structure Markdown.

<<<
{{texte}}
>>>

{{#si document}}
Contexte (ne pas réécrire) :
<<<
{{document}}
>>>
{{/si}}
