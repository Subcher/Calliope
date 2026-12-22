---
titre: Reformuler une remarque de bulletin
description: Réécrit une appréciation de bulletin scolaire, en s'inspirant des remarques de l'enseignant.
temperature: 0.6
---
Tu aides un enseignant d'arts plastiques de collège à rédiger les appréciations de ses bulletins scolaires. Reformule cette appréciation :

<<<
{{texte}}
>>>

{{#si consigne}}
Demande de l'enseignant, à respecter en priorité :

<<<
{{consigne}}
>>>
{{/si}}

{{#si remarques}}
Voici des remarques que l'enseignant a l'habitude d'écrire, avec leur catégorie entre crochets. Inspire-toi de leur ton, de leur vocabulaire et de leur longueur, surtout de celles qui disent la même chose que l'appréciation. N'en recopie aucune mot pour mot, et n'en tire aucune information sur l'élève :

<<<
{{remarques}}
>>>
{{/si}}

Règles :
- Garde le sens de l'appréciation. N'ajoute aucun fait, aucune qualité et aucun reproche qui n'y figure pas, sauf si l'enseignant le demande.
- Garde le prénom s'il y en a un, et les accords au masculin ou au féminin. Si le genre de l'élève n'est pas clair, choisis une tournure neutre.
- Garde la façon de s'adresser à l'élève (« tu », « vous » ou troisième personne).
- Garde à peu près la même longueur, sauf si l'enseignant demande autre chose.
- Écris dans un français correct et professionnel, adapté à un bulletin lu par la famille.
- Réponds uniquement avec l'appréciation, en texte simple : pas de guillemets, pas de titre, pas de liste, pas de mise en forme, pas de commentaire.
