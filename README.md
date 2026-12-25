# Ritoova

Site de réservation de chauffeurs privés (Belgique et Europe), en une seule page : `index.html`.

## Google Maps

Quand une clé Google est configurée, tout passe par Google :

| Fonction | API Google | Gratuit par mois |
|---|---|---|
| Cartes (plan, nuit, satellite, trafic) | Map Tiles API | 100 000 tuiles |
| Recherche d'adresses (BE, FR, NL, LU, DE) | Places API (New) : Autocomplete + Place Details | Autocomplete gratuit en session, 10 000 Place Details |
| Itinéraires, km, prix, GPS chauffeur | Routes API (computeRoutes) | 10 000 itinéraires |

Sans clé, le site se rabat sur OpenStreetMap (OpenFreeMap, Photon, OSRM).

### Obtenir la clé (environ 10 min)

1. Va sur https://console.cloud.google.com, crée un projet « Ritoova ».
2. Ajoute un compte de facturation (carte demandée, mais rien n'est payé sous les plafonds gratuits).
3. Dans « API et services > Bibliothèque », active : **Map Tiles API**, **Places API (New)**, **Routes API**.
4. Dans « Identifiants », crée une **clé API**, puis restreins-la :
   - Restriction d'application : **Sites web**, ajoute `https://ritoova74-boop.github.io/* (et ton futur domaine)` (et ton futur domaine).
   - Restriction d'API : seulement les 3 API ci-dessus.
5. Pour ne jamais payer : dans « Facturation > Budgets », crée une alerte à 1 €, et dans « Quotas » limite chaque API par jour (par ex. 300 requêtes/jour).
6. Colle la clé dans `index.html` : `const GOOGLE_MAPS_KEY="ta-clé";` (ou dans le site : Admin > Cartes).

## Mettre en ligne (GitHub Pages)

Dépôt GitHub > **Settings > Pages** > Source : `Deploy from a branch`, branche `main`, dossier `/ (root)`.
Le site sera sur `https://ritoova74-boop.github.io/` (puis ton nom de domaine).

> L'aperçu sur claude.ai bloque Google Maps et toutes les API externes : il faut tester le site sur GitHub Pages (ou en local avec `npx serve`).

## Comptes, paiement et e-mails (v7)

Sans clé, tout fonctionne en **aperçu** dans le navigateur : comptes, connexion Google / Apple / Facebook simulée, mot de passe oublié (l'e-mail s'affiche dans « Mon compte > E-mails reçus »), paiement simulé (carte test `4242 4242 4242 4242`), e-mail de confirmation simulé.

Pour passer en réel, remplir les 3 constantes en haut du bloc « v7 » dans `index.html` :

| Constante | Service | Ce que ça active | Prix |
|---|---|---|---|
| `FIREBASE_CONFIG` | Firebase Authentication | Vraie connexion Google, Apple, Facebook et e-mail ; vrais e-mails « mot de passe oublié » et lien de réinitialisation | Gratuit jusqu'à 50 000 utilisateurs/mois |
| `PAYPAL_CLIENT_ID` | PayPal Checkout | Vrais paiements carte (Visa, Mastercard, Maestro), Bancontact et PayPal, versés sur ton compte PayPal | Commission PayPal par transaction |
| `EMAILJS` | EmailJS | Vrai e-mail de confirmation après paiement et reçu de pourboire | Gratuit jusqu'à 200 e-mails/mois |

1. **Firebase** : console.firebase.google.com > nouveau projet « Ritoova » > Authentication > activer *E-mail/mot de passe*, *Google*, *Apple*, *Facebook* > Paramètres > Domaines autorisés : ajouter le domaine du site. Dans Modèles d'e-mails > Réinitialisation du mot de passe : URL d'action = `https://ritoova74-boop.github.io/` (puis ton nom de domaine) (le site gère `?mode=resetPassword&oobCode=…`). Copier la config web dans `FIREBASE_CONFIG`.
2. **PayPal** : developer.paypal.com > Apps & Credentials > créer une app > copier le *Client ID* (Sandbox pour tester, Live ensuite). Bancontact apparaît pour les clients belges.
3. **EmailJS** : emailjs.com > ajouter un service (Gmail/Outlook de Ritoova) > créer un modèle avec `To: {{to_email}}`, `Subject: {{subject}}`, contenu `{{{message_html}}}` (3 accolades) > copier Public key, Service ID, Template ID.

À faire plus tard avec un vrai serveur : Apple Pay / Google Pay réels (enregistrement du domaine), cartes enregistrées réelles (« vault » PayPal), comptes partagés entre appareils (base de données).

## Pages légales

Bas de page > Conditions générales, Confidentialité, Cookies, Mentions légales. Les passages surlignés `[à compléter]` (société, BCE, TVA, adresse, e-mail, licence, frais d'annulation) doivent être remplis avant le lancement.

## Serveur (Supabase)

Comptes, courses et chauffeurs sont partagés entre tous les appareils grâce à Supabase (gratuit).

- Projet : `rplbywrrophucvqovaao` (région Europe). URL et clé publishable : constantes `SUPABASE_URL` et `SUPABASE_KEY` dans `index.html`. La clé publishable peut être publique : la sécurité vient des règles RLS.
- Structure de la base : `supabase/schema.sql` (tables `profiles`, `drivers`, `rides`, fonction `save_ride`, temps réel). Déjà exécuté.
- Rôles : un compte est `client` à l'inscription. Pour faire un admin ou lier un chauffeur à une voiture, dans Supabase > SQL Editor :
  - `update public.profiles set role = 'admin' where email = 'ADRESSE';`
  - `update public.profiles set role = 'driver', driver_id = 'd1' where email = 'ADRESSE';`
- Espace chauffeur : adresse du site + `#chauffeur`. Admin : adresse du site + `#admin`. Les deux demandent une connexion avec le bon rôle.
- E-mails (confirmation d'inscription, mot de passe oublié) : envoyés par Supabase. L'envoi intégré est limité à quelques e-mails par heure : avant le lancement, brancher un vrai service d'envoi (Authentication > Emails > SMTP Settings) et traduire les modèles d'e-mails.

- Devenir chauffeur : vue `join` (`#devenir-chauffeur`, bouton du menu et bandeau de l'accueil). Formulaire en 3 étapes, documents envoyés dans le stockage privé `driver-docs`, ligne dans `driver_applications`. L'admin examine dans `#admin` > Candidatures (liens signés 10 min) et accepte ou refuse par la RPC `review_application` ; « Retirer l'accès » appelle `revoke_driver` (`supabase/drivers_join.sql`).

- Tarifs et zone : `SET` (défauts `SET_DEF`), réglés dans `#admin` > « Tarifs et zone » et stockés dans la table `settings` (clé `pricing`). Course minimum `SET.min` (30 €), prise en charge dans `SET.radius` km autour de Bruxelles (`zoneOk`, sauf arrivée d'un vol), annulation gratuite jusqu'à `SET.cancelH` h avant (sinon `SET.lateFee` %). Le serveur revérifie tout dans `save_ride` (`supabase/pricing_security.sql`) et bloque le prix, les adresses et l'heure après la réservation. Les textes utilisent {MIN} {RAD} {CH} {CF} {PK} {DAY} {NIGHT} remplis par `fillSet`.
- Inscription : prénom, nom, e-mail, mot de passe (téléphone facultatif). L'adresse n'est plus demandée.
