# Ritoova : notes pour Claude Code

- Tout le site est dans `index.html` (HTML + CSS + JS, sans build). Réponds en français.
- Cartes : avec une clé standard, MapLibre GL affiche les tuiles Google (Map Tiles API, `gmSessions`). Avec la clé démo (pas de Map Tiles API), `GMap`/`GMarker` utilisent Maps JavaScript API en imitant l'API MapLibre utilisée par le site. Sans clé : OpenFreeMap.
- Adresses : `geocode()` appelle Google Places API (New) `places:autocomplete` (pays BE, FR, NL, LU, DE), puis `googleDetails()` récupère les coordonnées au clic (même `sessionToken`, pour que l'autocomplétion reste gratuite). Repli : Photon puis Nominatim.
- Itinéraires : `pumpRoutes()` appelle `googleRoute()` (Routes API `computeRoutes`, trafic en temps réel). Repli : OSRM.
- La clé : `GOOGLE_MAPS_KEY` dans `index.html`, ou `localStorage["ritoova-gmkey"]` (Admin > Cartes).
- Rester dans les plafonds gratuits Google : pas d'appel à chaque frappe sans délai (debounce 280 ms déjà en place), réutiliser le cache `geoCache` et `ROUTES`, toujours mettre un `X-Goog-FieldMask` minimal.
- Tester avec un serveur local (`npx serve .`) : ouvrir le fichier en `file://` peut bloquer certaines requêtes.
- v7 (bloc « v7 » juste avant « Navigation ») : `authForm` (connexion, inscription prénom/nom/adresse/e-mail/mot de passe, téléphone facultatif, Google/Apple/Facebook, mot de passe oublié + `?reset=`), `openCheckout` (carte, Bancontact, PayPal, Apple Pay, Google Pay, carte enregistrée : seulement marque/4 chiffres/expiration), `sendMail`/`showMail` (boîte d'envoi `ritoova-outbox`), `rateBlock` (pourboire), `renderLegal` (vue `legal`), `localBrain` (assistante sans IA externe). Clés réelles : `FIREBASE_CONFIG`, `PAYPAL_CLIENT_ID`, `EMAILJS`.
- Retirés : partage de l'addition, café, faux formulaire de carte, Apple Pay / Google Pay simulés, partage du trajet et SMS, comparatif, chiffres non vérifiables. En pause (`FEAT`) : abonnements, Ritoova Club, carte cadeau.
- Admin et chauffeur ne sont plus dans le menu : adresses `#admin` et `#chauffeur` (à protéger par connexion côté serveur).
- Serveur : Supabase (bloc « Serveur : Supabase » après `const L5`). `CLOUD` vrai si `SUPABASE_URL`/`SUPABASE_KEY` remplis. Connexion, inscription, mot de passe oublié via `sb.auth` ; `cloudLogin` remplit `ACC[me]` depuis `profiles` ; `cloudPull`/`cloudListen` (temps réel) remplissent `S.rides` et `S.drivers` ; `save()` appelle `cloudPush` qui envoie les courses modifiées par la RPC `save_ride` (règles de qui peut faire quoi dans `supabase/schema.sql`). Les relances sont faites par le serveur (v2).

- Devenir chauffeur : vue `join` (`#devenir-chauffeur`, bouton du menu et bandeau de l'accueil). Formulaire en 3 étapes, documents envoyés dans le stockage privé `driver-docs`, ligne dans `driver_applications`. L'admin examine dans `#admin` > Candidatures (liens signés 10 min) et accepte ou refuse par la RPC `review_application` ; « Retirer l'accès » appelle `revoke_driver` (`supabase/drivers_join.sql`).

- Inscription : prénom, nom, e-mail, mot de passe (téléphone facultatif). L'adresse n'est plus demandée.

## v2 (janvier 2027)

- Serveur : lancer dans l'ordre `schema.sql`, `offers.sql`, `drivers_join.sql`, `v2.sql`, `v3.sql`. `nettoyage.sql` retire les données de test. `emails.sql` seulement quand la fonction `notify` est en ligne.
- Le navigateur n'écrit jamais directement une course. Client : `save_ride` (réserver, annuler, relancer, noter). Chauffeur : `respond_ride`, `ride_step`. Le serveur calcule la file (`build_queue`), passe au suivant après 1 minute (`offer_next`, `advance_offers`), vérifie le prix (`price_floor`), les promos (`promo_amount`) et le code client (`ride_pins`, jamais visible par le chauffeur).
- Prix : `quote()` dans `index.html`, même logique dans `price_floor` (plancher, à vol d'oiseau) et `outils/pages.mjs`. Dégressif `t1/t2/d1/d2`, venue du chauffeur au-delà de `free` km (`approachKm`), bornes régionales `REG` si `cap`. Changer l'un = changer les trois.
- Les positions et plaques des chauffeurs ne sont plus publiques : un client voit seulement le chauffeur de sa course en cours.
- Identité légale : `BIZ` dans `index.html` (addr, mail, tel, licence à remplir). Factures : `facture.js` (copie dans `supabase/functions/notify/`). Elles portent « document de test » tant que `BIZ.addr` ou `PAYPAL_CLIENT_ID` est vide.
- Google / Apple : activer dans Supabase > Authentication > Providers, le bouton apparaît tout seul.
- Pages Google : `node outils/pages.mjs https://www.ritoova.be` au lancement (retire `noindex`), `--test` avant.
- E-mails : 1) domaine vérifié dans Resend ; 2) Supabase > Authentication > SMTP (Resend) et coller `supabase/emails/*.html` ; 3) déployer `supabase/functions/notify` (sans vérification JWT) avec ses secrets ; 4) lancer `emails.sql` ; 5) `MAIL_ON=true`.
- Test local sans serveur : `http://localhost:…/?local=1`.
- Accueil : plus de 3D ni three.js. Tableau des départs à palettes (`BOARD`, `updateBoard`, `flap`) : prix calculés par `quote()` avec des km fixes, animé une seule fois. La carte n'est chargée et dessinée que près de l'écran (`needMaps`, `loop`). Ne pas remettre d'animation continue sur l'accueil.
- Voitures : Business seule réservable. Van VIP affiché « bientôt » tant que `SET.vanOff` vaut 1 (Admin > Tarifs). Prestige retiré.
- Prix de lancement : les tarifs réglés sont le prix de lancement ; `quote().normal` = tarif normal (+`SET.up` %), affiché barré avec « après le lancement » (décision du propriétaire), appliqué automatiquement après `SET.upEnd` (site, `price_floor`, pages trajets). Ne jamais retirer la mention « après le lancement » : ce prix n'a pas encore été pratiqué.
