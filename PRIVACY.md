# Données et confidentialité

## Sur le Mac

La version compilée utilise le service de trousseau `local.courrier.community` pour la session Google et, si activées, les notifications. Les identifiants OAuth et le jeton de renouvellement sont conservés dans le trousseau si macOS l’autorise. En cas de refus, la session est temporaire.

| Emplacement | Contenu |
| --- | --- |
| `~/Library/Caches/local.courrier.community/` | Résumés par compte, curseurs de synchronisation, pagination et quotas |
| `~/Library/Application Support/local.courrier.community/Drafts/` | Brouillons par compte, texte cité et pièces jointes |
| `~/Library/Application Support/local.courrier.community/notification-checkpoint.json` | Dernier point de contrôle des notifications |

Courrier ne chiffre pas lui-même ces fichiers. Les réglages, dont l’éventuelle clé publique Logo.dev, sont conservés dans les préférences macOS.

## Connexions

- Google reçoit les demandes d’autorisation, de profil et les opérations Gmail. Courrier demande OpenID, le profil, la lecture, l’envoi et la modification des messages. Ouvrir une conversation peut la marquer comme lue.
- Les messages HTML sont affichés dans WebKit sans scripts de l’expéditeur. Les images HTTPS distantes sont chargées automatiquement. Leur hébergeur peut observer ton adresse IP et l’heure d’ouverture.
- Si tu actives Logo.dev, le service reçoit les domaines éligibles des expéditeurs ou destinataires. Efface la clé dans **Réglages → Logos** pour désactiver cette fonction.
- Si tu actives les notifications, le composant de fond consulte Gmail toutes les 30 minutes même après fermeture. Les bannières peuvent afficher l’expéditeur et l’objet.
- Le formulaire de feedback est désactivé par défaut. Si une distribution le configure, le destinataire apparaît avant l’envoi depuis Gmail.

## Retirer l’accès et effacer les données

Désactive les notifications et les logos dans les réglages, déconnecte le compte, puis révoque l’accès dans les [connexions Google](https://myaccount.google.com/connections). La déconnexion conserve les brouillons et les caches locaux.

Pour effacer les données indiquées dans le tableau, quitte Courrier, sauvegarde les brouillons à conserver et déplace les dossiers correspondants dans la corbeille via **Finder → Aller → Aller au dossier**. Supprimer les deux dossiers `local.courrier.community` affecte tous les comptes de cette version, y compris les brouillons de démo. Les messages sur Gmail restent en place.
