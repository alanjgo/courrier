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

## Sources et configuration locale

Une seule cible Swift sert aux deux profils. Le lanceur place l’identifiant de stockage dans les deux fichiers Info.plist pour que l’application et le service de notifications partagent le même trousseau. La démo, les tests et les copies non enregistrées utilisent le profil communautaire.

Le profil personnel est réservé au dossier dont le chemin physique figure dans `~/.config/courrier/project-path`. Il conserve l’identité de la prévisualisation. Dans ce dossier uniquement, le lanceur intègre le client OAuth de `~/.config/courrier/credentials.json` ou celui désigné par `COURRIER_GOOGLE_CREDENTIALS`. Il charge aussi les fichiers facultatifs `feedback` et `google-sign-in.png` du même dossier de configuration. Ne distribue pas l’application personnelle. Si tu déplaces le projet, actualise le chemin enregistré avant de le relancer.

## Contrôles Git et archive locale

Pour activer les scripts après les avoir relus, exécute ces commandes dans le dépôt si tu n’as pas déjà d’autres hooks.

```sh
git config --local core.hooksPath .githooks
git config --local courrier.archive true
```

Le contrôle avant commit examine les fichiers indexés et quelques formats courants d’identifiants. Il complète la relecture manuelle. Après chaque commit, l’option `courrier.archive` régénère `Courrier-MIT.zip` à la racine à partir de HEAD. Les changements non validés restent hors de l’archive. Aucun de ces scripts ne publie de contenu.

Pour reconstruire l’archive manuellement après un changement de branche ou de révision, utilise `git archive --format=zip --prefix=Courrier-MIT/ -o Courrier-MIT.zip HEAD`.
