# LiteTune

A lightweight Spotify player for iPhone, sideloaded with SideStore.

- Every push to `main` builds an unsigned IPA with GitHub Actions and publishes it to the **latest** release.
- On first launch, paste the Client ID of your own Spotify developer app (Redirect URI: `litetune://callback`).
- Music plays through the Spotify app or one of your Spotify Connect devices; LiteTune is the lightweight front end.
- Lyrics are looked up from LRCLIB.
