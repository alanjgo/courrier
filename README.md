# Courrier

Client Gmail pour macOS 14 et versions ultérieures, écrit en Swift et SwiftUI. Courrier permet de lire, rechercher, archiver et envoyer des messages. Les brouillons restent sur le Mac.

[Licence MIT](LICENSE) · [Contribuer](CONTRIBUTING.md) · [Confidentialité](PRIVACY.md) · [Sécurité](SECURITY.md) · [Ressources tierces](THIRD_PARTY_NOTICES.md)

## Essayer la démo

Installe Xcode ou les outils en ligne de commande Apple avec le SDK macOS et Swift 5.10 ou ultérieur. Depuis la racine du projet, exécute

```sh
./demo.sh
```

La démo démarre avec des messages fictifs, sans compte Gmail, clé API ni certificat Apple. Elle ignore toute session enregistrée et bloque la connexion, les logos distants et le service de notifications. Les brouillons de démo peuvent persister sur ce Mac. Quitte avec ⌘Q.

## Utiliser Gmail

Par défaut, cette version utilise l’identifiant `local.courrier.community`. Elle ne reprend pas les comptes ni les brouillons de la version de prévisualisation. Les copies compilées avec ce même identifiant partagent leurs données. Vérifie le code avant de lancer une copie modifiée.

Courrier et son service de notifications utilisent un certificat **Apple Development**. Si tu n’en as pas, crée-le dans **Xcode → Settings → Accounts → Manage Certificates…** avec ton compte Apple. Une équipe personnelle gratuite suffit pour cet usage local. Si plusieurs certificats sont installés, affiche leurs empreintes avec `security find-identity -v -p codesigning`, puis utilise `COURRIER_SIGNING_IDENTITY=<empreinte> ./lancer.sh`.

Pour créer l’application locale et la lancer, exécute

```sh
./lancer.sh
```

Vérifie l’identité de l’application avant toute autorisation du trousseau. Courrier peut restaurer une session de cette version dès le lancement.

Le lanceur utilise le profil public dans toute nouvelle copie du dépôt. Même si une configuration privée existe sur le Mac, elle reste réservée au dossier enregistré. L’option `./lancer.sh --public` force le profil public. Ajoute `--verify` pour contrôler la compilation et la signature sans ouvrir ni remplacer l’application.

### Configurer un client OAuth personnel

1. Ouvre [la configuration OAuth en mode Personnel](https://console.cloud.google.com/auth/overview/personal) avec le compte Gmail que tu veux consulter et crée un client de type **Application de bureau**. [Guide Google](https://support.google.com/cloud/answer/15544987)
2. Active [l’API Gmail](https://console.cloud.google.com/apis/library/gmail.googleapis.com) dans le même projet Google Cloud.
3. Télécharge le JSON du client OAuth. Garde ce fichier hors du dépôt.
4. Dans Courrier, clique sur **Connecter son compte Gmail**, sélectionne le JSON et accorde les permissions Gmail dans ton navigateur. Reviens dans Courrier pour consulter la boîte de réception.

La première connexion demande la lecture, l’envoi et la modification des messages ainsi que l’accès au profil Google. Le fichier choisi reste hors de l’application. Consulte [Confidentialité](PRIVACY.md) pour les données conservées, les images distantes et la révocation des accès.

Pour prévisualiser une pièce jointe avec Coup d’œil, clique sur son nom sous le message. En mode démo, essaie **La recette du pain**.

## Recevoir les notifications après avoir quitté Courrier

Avec un compte Gmail connecté, ouvre **Compte → Réglages → Notifications**, active l’interrupteur et accepte la demande de macOS. **Courrier Notifications** s’exécute dans ta session et vérifie la boîte de réception toutes les **30 minutes**, y compris après `⌘Q`. La première vérification établit le point de départ. La surveillance reprend avec ta session et lorsque le Mac se réveille.

Les bannières s’affichent selon les réglages de **Réglages Système → Notifications → Courrier Notifications**. Désactive l’interrupteur dans **Compte → Réglages → Notifications** pour arrêter le composant et retirer son accès au compte.

## Afficher les logos d’entreprise

Ouvre **Compte → Réglages → Logos** ou utilise `⌘,` puis sélectionne **Logos**. Les étapes d’activation figurent sous le champ de la clé API.

Dans [API keys sur Logo.dev](https://www.logo.dev/dashboard/api-keys), crée une clé pour Courrier et laisse **Allowed domains only** désactivé sur cette clé. Colle la clé publique (`pk_…`) dans Courrier et clique sur **Enregistrer**. Pour changer de clé, remplace celle qui est affichée et enregistre à nouveau. Pour désactiver les logos, vide le champ et clique sur **Désactiver**. [Documentation des clés Logo.dev](https://www.logo.dev/docs/platform/api-keys#native-and-mobile-apps)

Courrier charge le logo du domaine de l’expéditeur dans la liste des messages reçus. Dans **Envoyés**, le logo s’affiche si les destinataires du champ **À** partagent un même domaine. Les domaines de messagerie grand public connus sont ignorés. Courrier transmet uniquement le domaine à Logo.dev pour chercher le logo. Un logo sert de repère visuel.

## Archiver ou changer l’état de lecture

Si ton compte est déjà connecté, ouvre le menu **Compte** et choisis **Autoriser les modifications** si cette option est affichée, puis accorde la permission demandée par Google.

Ouvre une conversation pour la lire. Dès que ses messages sont chargés, Courrier la marque automatiquement comme lue dans Gmail. Survole une conversation dans la liste pour la marquer comme lue ou non lue sans l’ouvrir. Dans la boîte de réception et la vue **Non lus**, tu peux aussi l’archiver depuis la ligne survolée. Ces commandes sont également accessibles par clic droit ou dans la vue de lecture. Retrouve les conversations archivées dans la section **Archivés** de la barre latérale. À chaque actualisation, Courrier récupère les conversations modifiées depuis la dernière synchronisation du dossier. Si le curseur a expiré, Courrier recharge la première page. Il comptabilise chaque méthode et chaque lecture d’un lot dans une fenêtre glissante de 60 secondes, avec un budget local partagé de 6 000 unités dont 600 réservées à la lecture. Le budget et les délais imposés par Gmail sont conservés au redémarrage. [Quotas Gmail](https://developers.google.com/workspace/gmail/api/guides/quotas)

## Reprendre un brouillon

Dès que tu saisis un destinataire, un objet ou du texte, ou que tu ajoutes une pièce jointe, Courrier enregistre le message sur ce Mac. Tu peux fermer la rédaction ou quitter l’application. Ouvre **Draft** dans la barre latérale pour reprendre un message, une réponse ou un transfert. La corbeille supprime le brouillon. Après un envoi réussi, Courrier le retire automatiquement. La section disparaît avec le dernier brouillon.

Les brouillons sont conservés séparément pour chaque compte dans `~/Library/Application Support/local.courrier.community/Drafts/`. Ils restent sur ce Mac après déconnexion et ne sont pas synchronisés avec Gmail.

## Répondre ou transférer

Si l’envoi est indisponible, clique sur **Autoriser l’envoi** dans la zone de réponse ou la fenêtre de transfert et accorde la permission dans Google. Courrier réutilise le client OAuth déjà enregistré.

Écris ta réponse au bas de la conversation. Survole le nom du destinataire pour voir son adresse et clique sur l’adresse pour la copier. Le logo apparaît avant le nom quand il est disponible.

Clique sur **…** à côté du nom pour ajouter une copie (Cc), ajouter une copie cachée (Cci) ou transférer le message. Dans Cc et Cci, commence à saisir un nom ou une adresse pour voir les suggestions. **Répondre à tous** apparaît quand le message compte plusieurs interlocuteurs. Cette option reprend les destinataires visibles sans ajouter ton adresse ni les copies cachées. Dans la démo, essaie avec **Les photos de la côte**.

Tu peux aussi cliquer sur **Transférer** en haut à droite de la conversation. Pour choisir un autre message, ouvre le menu contextuel de son expéditeur. Le champ **Objet** reprend l’objet d’origine et peut être modifié. Si tu modifies l’objet, Courrier envoie le transfert dans une conversation distincte. Un transfert joint le message d’origine au format .eml, avec ses pièces jointes.

## Vérifications

```sh
./Tests/verifier.sh
```

La vérification ouvre la boîte SwiftUI dans 20 processus neufs avec des données synthétiques, contrôle les 50 objets dans le rendu par reconnaissance de texte et mesure le 95e percentile. Les appels Gmail et l’autorisation sont simulés. Le test vérifie aussi le coût de chaque lot, la réserve de lecture, la reprise après limitation et les appels de synchronisation.
