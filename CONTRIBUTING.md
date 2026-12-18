# Contribuer à Courrier

Sur macOS, commence par `./demo.sh`. Le projet utilise Swift Package Manager sans dépendance Swift externe. Le manifeste demande Swift 5.10 au minimum. Les vérifications locales ont été préparées avec Swift 6.4.4 sur Apple Silicon.

- Les vues sont dans `Sources/Courrier/CourrierApp.swift`. La gestion des comptes et des dossiers se trouve dans `Mailbox.swift`.
- Utilise les réponses Gmail fictives de `Tests/PrototypeChecks.swift`. Pour les caches et les brouillons, utilise un répertoire temporaire, comme dans `Tests/CacheDisplayChecks.swift`.
- Ajoute un test de régression pour une correction. Vérifie les deux apparences pour une modification visuelle.

Depuis une session graphique macOS, lance les vérifications et la compilation optimisée.

```sh
./Tests/verifier.sh
swift build -c release --build-system native --product Courrier
```

Le script de vérification compile un exécutable de tests dédié qui utilise WebKit, SwiftUI et Vision. Il ne faut aucun compte Google. Si le test chronométré échoue, indique la machine, la version de Swift et la mesure obtenue.

Avant de proposer une modification, relis `git diff --cached`. Décris le problème, la solution et les vérifications effectuées. Utilise uniquement des données fictives. Documente la provenance et la licence de toute nouvelle ressource. Les contributions au code sont proposées sous [licence MIT](LICENSE).

Pour une faille, suis [la procédure de signalement privé](SECURITY.md).
