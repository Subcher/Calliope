// swift-tools-version: 6.0
//
// Calliope — assistant local de préparation de séances d'arts plastiques.
//
// Organisation en modules (voir README.md) :
//   CalliopeCore   : types partagés, réglages, détection de la RAM, export Markdown
//   LLMService     : protocole LLMProvider, fournisseur Ollama, templates de prompts
//   SearchService  : protocole SearchProvider, Tavily, extraction de texte, pipeline de recherche
//   LevelService   : adaptation d'une séance maître aux groupes de niveau
//   AudioService   : capture micro (macOS) + détection de silence (VAD, logique pure)
//   STTService     : protocole SpeechToText, implémentation WhisperKit (macOS)
//   Persistence    : modèles SwiftData (macOS)
//   AppLogic       : logique de l'interface sans AppKit (dictée fn, remplacement de sélection)
//   CalliopeApp    : application SwiftUI (macOS)
//
// La logique pure compile et se teste aussi sous Linux (`swift test`) ;
// tout ce qui dépend d'AppKit/SwiftUI/SwiftData/Core ML est protégé par #if.

import PackageDescription

/// Les modules qui s'appuient sur AVFoundation, WhisperKit, SwiftData et SwiftUI ne peuvent pas
/// être compilés sous Linux : ils sont compilés en mode de langage Swift 5 (vérifications de
/// concurrence en avertissements) pour éviter qu'une annotation `Sendable` manquante dans un SDK
/// Apple ne bloque la compilation. La logique pure reste en mode Swift 6 strict.
let macOSOnlyCode: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Calliope",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "Calliope", targets: ["CalliopeApp"]),
        .executable(name: "calliope-bench", targets: ["CalliopeBench"]),
    ],
    dependencies: [
        // WhisperKit est désormais distribué dans le SDK open source d'Argmax.
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "1.1.1"),
    ],
    targets: [
        .target(name: "CalliopeCore"),
        .target(name: "LLMService", dependencies: ["CalliopeCore"]),
        .target(name: "SearchService", dependencies: ["CalliopeCore", "LLMService"]),
        .target(name: "LevelService", dependencies: ["CalliopeCore", "LLMService"]),
        .target(name: "AudioService", dependencies: ["CalliopeCore"], swiftSettings: macOSOnlyCode),
        // Logique de l'interface sans AppKit (dictée fn, remplacement de sélection) : testée sous Linux.
        .target(name: "AppLogic"),
        .target(
            name: "STTService",
            dependencies: [
                "CalliopeCore",
                .product(
                    name: "WhisperKit",
                    package: "argmax-oss-swift",
                    condition: .when(platforms: [.macOS])
                ),
            ],
            swiftSettings: macOSOnlyCode
        ),
        .target(name: "Persistence", dependencies: ["CalliopeCore", "LevelService", "LLMService"], swiftSettings: macOSOnlyCode),
        .executableTarget(
            name: "CalliopeApp",
            dependencies: [
                "CalliopeCore", "LLMService", "SearchService", "LevelService",
                "AudioService", "STTService", "Persistence", "AppLogic",
            ],
            swiftSettings: macOSOnlyCode
        ),
        // Outil de benchmark du jalon J0 (Ollama + WhisperKit).
        .executableTarget(
            name: "CalliopeBench",
            dependencies: ["CalliopeCore", "LLMService", "STTService"],
            swiftSettings: macOSOnlyCode
        ),
        .testTarget(
            name: "CalliopeTests",
            dependencies: [
                "CalliopeCore", "LLMService", "SearchService", "LevelService",
                "AudioService", "STTService", "AppLogic",
            ]
        ),
    ]
)
