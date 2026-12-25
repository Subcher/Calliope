import Foundation

extension ArtReference {
    /// Références de base, modifiables et supprimables par l'enseignant.
    public static let defaults: [ArtReference] = [
        // Forme
        .init(notion: .forme, artist: "Constantin Brancusi", title: "L'Oiseau dans l'espace", date: "1923", notes: "Forme simplifiée à l'extrême : elle évoque l'envol plutôt que l'oiseau. Pour travailler l'épure et la stylisation."),
        .init(notion: .forme, artist: "Henri Matisse", title: "La Tristesse du roi", date: "1952", notes: "Papiers gouachés et découpés : la forme naît du ciseau, sans dessin préalable. Pour travailler découpage et composition."),
        .init(notion: .forme, artist: "Giuseppe Arcimboldo", title: "Vertumne", date: "vers 1590", notes: "Portrait composé de fruits, de fleurs et de légumes. Pour travailler l'assemblage et la double lecture d'une forme."),
        .init(notion: .forme, artist: "Alberto Giacometti", title: "L'Homme qui marche I", date: "1960", notes: "Figure étirée et amincie. Pour travailler la déformation expressive du corps."),
        .init(notion: .forme, artist: "Niki de Saint Phalle", title: "Les Nanas", date: "à partir des années 1960", notes: "Figures féminines rondes et colorées. Pour comparer forme réaliste et forme exagérée."),
        // Espace
        .init(notion: .espace, artist: "Masaccio", title: "La Trinité", date: "vers 1427", notes: "Un des premiers grands exemples de perspective linéaire en peinture : une architecture semble creusée dans le mur."),
        .init(notion: .espace, artist: "Hokusai", title: "Sous la grande vague au large de Kanagawa", date: "vers 1830", notes: "Le mont Fuji paraît minuscule derrière la vague. Pour travailler les plans, l'échelle et le point de vue."),
        .init(notion: .espace, artist: "M. C. Escher", title: "Relativité", date: "1953", notes: "Escaliers aux gravités contradictoires. Pour travailler l'espace impossible et le point de vue."),
        .init(notion: .espace, artist: "Daniel Buren", title: "Les Deux Plateaux", date: "1986", notes: "Colonnes rayées dans la cour du Palais-Royal à Paris. Œuvre in situ, où l'on circule."),
        .init(notion: .espace, artist: "Georges Rousse", title: "Installations photographiées", date: "depuis les années 1980", notes: "Formes peintes dans des lieux abandonnés, lisibles d'un seul point de vue (anamorphose). Pour relier espace réel et image."),
        .init(notion: .espace, artist: "Richard Serra", title: "La Matière du temps", date: "2005", notes: "Immenses parois d'acier courbes au musée Guggenheim de Bilbao : l'œuvre se découvre en marchant."),
        // Lumière
        .init(notion: .lumiere, artist: "Le Caravage", title: "La Vocation de saint Matthieu", date: "vers 1600", notes: "Un rayon de lumière traverse l'obscurité et guide le regard. Pour travailler le clair-obscur."),
        .init(notion: .lumiere, artist: "Georges de La Tour", title: "La Madeleine à la veilleuse", date: "vers 1640", notes: "Une flamme est la seule source de lumière. Pour travailler ombres, volumes et ambiance."),
        .init(notion: .lumiere, artist: "Claude Monet", title: "Cathédrales de Rouen", date: "1892-1894", notes: "Le même motif peint à différentes heures : la lumière change la couleur et la forme. Pour travailler la série."),
        .init(notion: .lumiere, artist: "Dan Flavin", title: "« monument » for V. Tatlin", date: "1964", notes: "Tubes fluorescents du commerce : la lumière devient le matériau et transforme la salle."),
        .init(notion: .lumiere, artist: "Pierre Soulages", title: "Outrenoir", date: "à partir de 1979", notes: "Peintures entièrement noires dont les stries reflètent la lumière. Elles changent quand on se déplace."),
        .init(notion: .lumiere, artist: "James Turrell", title: "Roden Crater", date: "depuis les années 1970", notes: "Volcan d'Arizona aménagé pour observer la lumière du ciel. Pour travailler la perception."),
        // Couleur
        .init(notion: .couleur, artist: "Sonia Delaunay", title: "Prismes électriques", date: "1914", notes: "Cercles de couleurs contrastées inspirés des lumières de la ville. Pour travailler contrastes et rythme."),
        .init(notion: .couleur, artist: "Henri Matisse", title: "L'Atelier rouge", date: "1911", notes: "Un même rouge recouvre murs, sol et meubles. La couleur ne décrit pas, elle construit l'espace."),
        .init(notion: .couleur, artist: "Vassily Kandinsky", title: "Jaune-rouge-bleu", date: "1925", notes: "Couleurs primaires et formes géométriques. Pour travailler l'abstraction et l'effet des couleurs."),
        .init(notion: .couleur, artist: "Yves Klein", title: "Monochrome bleu (IKB 3)", date: "1960", notes: "Un pigment bleu intense, sans dessin ni trace. La couleur seule fait l'œuvre."),
        .init(notion: .couleur, artist: "Mark Rothko", title: "Peintures en champs de couleur", date: "années 1950-1960", notes: "Grands rectangles aux bords flous qui semblent vibrer. Pour travailler superposition, transparence et émotion."),
        .init(notion: .couleur, artist: "Andy Warhol", title: "Diptyque Marilyn", date: "1962", notes: "La même image en sérigraphie, en couleurs vives puis en noir et blanc. Pour comparer l'effet de la couleur."),
        // Matière
        .init(notion: .matiere, artist: "Vincent van Gogh", title: "La Nuit étoilée", date: "1889", notes: "Peinture épaisse, en touches visibles et tourbillonnantes. Pour travailler l'empâtement."),
        .init(notion: .matiere, artist: "Pablo Picasso", title: "Nature morte à la chaise cannée", date: "1912", notes: "Toile cirée imprimée et corde intégrées au tableau. Un des premiers collages de l'art moderne."),
        .init(notion: .matiere, artist: "Meret Oppenheim", title: "Le Déjeuner en fourrure", date: "1936", notes: "Tasse, soucoupe et cuillère recouvertes de fourrure. Changer la matière change le sens de l'objet."),
        .init(notion: .matiere, artist: "Alberto Burri", title: "Sacchi", date: "années 1950", notes: "Toiles de sac usées, déchirées et cousues. Pour travailler les matériaux pauvres et leur histoire."),
        .init(notion: .matiere, artist: "Jean Dubuffet", title: "Texturologies", date: "fin des années 1950", notes: "Surfaces évoquant le sol, faites de projections de peinture. Pour travailler texture et observation du réel."),
        .init(notion: .matiere, artist: "El Anatsui", title: "Tentures de capsules", date: "depuis les années 2000", notes: "Milliers de capsules et de morceaux de métal reliés par du fil de cuivre. Le déchet devient une matière souple et précieuse."),
        // Geste
        .init(notion: .geste, artist: "Jackson Pollock", title: "One: Number 31", date: "1950", notes: "Peinture versée et projetée sur une toile au sol. Le tableau garde la trace des mouvements du corps."),
        .init(notion: .geste, artist: "Kazuo Shiraga", title: "Peintures avec les pieds", date: "à partir de 1954", notes: "Suspendu à une corde, l'artiste peint avec ses pieds. Pour travailler le corps comme outil."),
        .init(notion: .geste, artist: "Yves Klein", title: "Anthropométries", date: "1960", notes: "Empreintes de corps enduits de bleu sur le papier. Les modèles sont nus : choisir les images avant de les montrer."),
        .init(notion: .geste, artist: "Hans Hartung", title: "Peintures gestuelles", date: "années 1950", notes: "Traits noirs rapides et rythmés. Pour travailler vitesse, énergie et maîtrise du geste."),
        .init(notion: .geste, artist: "Janine Antoni", title: "Loving Care", date: "1993", notes: "L'artiste peint le sol avec ses cheveux trempés dans la teinture. Pour discuter performance et trace."),
        // Support
        .init(notion: .support, artist: "Grotte de Lascaux", title: "Peintures pariétales", date: "il y a environ 20 000 ans", notes: "Les reliefs de la paroi participent au dessin des animaux. Le support n'est pas neutre."),
        .init(notion: .support, artist: "Lucio Fontana", title: "Concetto spaziale, Attese", date: "à partir de 1958", notes: "Toiles fendues au cutter. Le support n'est plus une surface à couvrir, il devient l'œuvre."),
        .init(notion: .support, artist: "Simon Hantaï", title: "Mariales", date: "1960-1962", notes: "Toile froissée ou pliée, peinte puis dépliée. Pour travailler le pliage et le hasard."),
        .init(notion: .support, artist: "Claude Viallat", title: "Toiles libres et bâches peintes", date: "à partir de 1966", notes: "Une même forme répétée sur des toiles sans châssis, des bâches ou des tissus. Mouvement Supports/Surfaces."),
        .init(notion: .support, artist: "Ernest Pignon-Ernest", title: "Images collées dans Naples", date: "1988-1995", notes: "Dessins sérigraphiés collés sur les murs de la ville. Le lieu et son histoire font partie de l'œuvre."),
        .init(notion: .support, artist: "Banksy", title: "La Petite Fille au ballon", date: "2002", notes: "Pochoir sur un mur de Londres. Pour discuter l'espace public comme support."),
        // Outil
        .init(notion: .outil, artist: "Max Ernst", title: "Histoire naturelle", date: "1926", notes: "Images obtenues par frottage de planches, de feuilles et d'autres textures. Pour travailler le frottage et le hasard."),
        .init(notion: .outil, artist: "Jean Tinguely", title: "Méta-matics", date: "1959", notes: "Machines qui dessinent toutes seules. Pour se demander qui est l'auteur."),
        .init(notion: .outil, artist: "Niki de Saint Phalle", title: "Tirs", date: "1961", notes: "Des tirs de carabine font éclater des poches de peinture cachées sous le plâtre. Un outil inattendu, entre action et hasard."),
        .init(notion: .outil, artist: "Arman", title: "Allures d'objets", date: "à partir de 1958", notes: "Traces d'objets trempés dans l'encre ou la peinture, puis roulés ou jetés. L'objet devient un outil."),
        .init(notion: .outil, artist: "Vera Molnár", title: "Dessins à l'ordinateur", date: "à partir de 1968", notes: "Formes simples dérangées peu à peu par un programme. Pour travailler l'outil numérique, la règle et le désordre."),
        .init(notion: .outil, artist: "Rebecca Horn", title: "Masque-crayon", date: "1972", notes: "Un masque garni de crayons permet de dessiner avec la tête. Pour inventer un outil qui prolonge le corps."),
        // Temps
        .init(notion: .temps, artist: "Eadweard Muybridge", title: "Le Cheval en mouvement", date: "1878", notes: "Le galop décomposé en photographies successives. Pour travailler séquence et mouvement."),
        .init(notion: .temps, artist: "Marcel Duchamp", title: "Nu descendant un escalier n° 2", date: "1912", notes: "Les étapes du mouvement superposées dans une seule image."),
        .init(notion: .temps, artist: "Salvador Dalí", title: "La Persistance de la mémoire", date: "1931", notes: "Montres molles dans un paysage de rêve. Pour travailler la représentation symbolique du temps."),
        .init(notion: .temps, artist: "Roman Opałka", title: "OPALKA 1965 / 1 – ∞", date: "1965-2011", notes: "L'artiste peint la suite des nombres jusqu'à sa mort et se photographie régulièrement. Le temps d'une vie devient l'œuvre."),
        .init(notion: .temps, artist: "Andy Goldsworthy", title: "Sculptures éphémères", date: "depuis la fin des années 1970", notes: "Feuilles, glace ou pierres assemblées dans la nature. La photographie garde la trace de ce qui disparaît."),
        .init(notion: .temps, artist: "Christian Marclay", title: "The Clock", date: "2010", notes: "Montage de 24 heures d'extraits de films montrant l'heure réelle. Pour comparer temps du récit et temps du spectateur."),
    ]
}
