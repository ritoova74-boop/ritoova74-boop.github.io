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
