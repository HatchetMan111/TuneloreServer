# 🎵 Tunelore – Proxmox-Installer

Ein-Klick-Installer für [Tunelore](https://github.com/xinput/tunelore) (GPL-3.0) auf
Proxmox VE – im Stil der [Proxmox VE Community Scripts](https://community-scripts.github.io/ProxmoxVE/).

**Tunelore** ist ein Self-Hosted **Spotify-Begleiter** (Fork von *your_spotify*):
vollständige Hörhistorie & Statistiken (inkl. „Wrapped", Affinity-Vergleich,
öffentliche Share-Links), **Release-Radar** für neue Alben/Singles deiner Künstler,
**Konzert-Radar** (Eventim, optional Ticketmaster/JamBase) und **Konzert-Tagebuch**
mit setlist.fm-Import. Gebaut für kleine Gruppen – du, Familie oder Freunde, jede:r
mit eigenem Spotify-Login.

## Installation (Einzeiler, auf dem Proxmox-Host als root)

```bash
bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/TuneloreServer/main/install/tunelore.sh)"
```

Das Script:

- erstellt einen **unprivilegierten LXC** (Default: 2 vCPU, 3 GB RAM, 12 GB Disk,
  Debian 13 bevorzugt, `nesting=1 keyctl=1`, `onboot=1`, Hostname `tunelore`,
  nächste freie CT-ID ab 200). Das Template wird **arch-bewusst** gewählt und der
  Container-Start aktiv verifiziert.
- installiert **Docker CE** und startet die **3 offiziellen Upstream-Images**
  (kein Build im CT):
  - `ghcr.io/xinput/tunelore-server:<pin>` – API/Backend (Express/TypeScript), Port **8080**
  - `ghcr.io/xinput/tunelore-client:<pin>` – Web-UI (React/MUI), Port **3000**
  - `mongo:9` (bei AVX-CPU) bzw. **`mongo:4.4`** (Fallback ohne AVX)
- pinnt die **aktuelle Upstream-Release-Version** (GitHub Releases, z. B. `v0.1.109`;
  `--version` überschreibt) – kein bewegliches `:latest`
- härtet den Stack: Mongo bleibt **komplett im internen Compose-Netz** (kein 27017
  nach außen), nur Web-UI (3000) und API (8080) sind im LAN erreichbar; Mongo hat
  einen Healthcheck, `server` startet erst bei `service_healthy`
- legt `/opt/tunelore/.env` an (chmod 600) – `API_ENDPOINT`, `CLIENT_ENDPOINT`,
  `SPOTIFY_PUBLIC`, `SPOTIFY_SECRET`, `TZ`, Image-Pins
- **IP-Sync beim Boot:** DHCP-IP-Wechsel aktualisieren `API_ENDPOINT` +
  `CLIENT_ENDPOINT` automatisch (außer im Custom-/HTTPS-Domain-Modus)
- richtet **systemd** ein (`tunelore.service`, `Restart=always`) → reboot-sicher
- verifiziert: Service aktiv, alle 3 Compose-Services oben, Web-UI + API antworten
  (im CT und vom Proxmox-Host aus)

Am Ende bekommst du:

- **Web-UI:** `http://<LXC-IP>:3000`
- **API:** `http://<LXC-IP>:8080` (muss vom Browser erreichbar sein – dort läuft der Login)

### Optionen (hinter dem schließenden Anführungszeichen anhängen)

```bash
... " --id 210 --memory 3072 --port 3000 --api-port 8080
... " --ip 192.168.1.50/24 --gateway 192.168.1.1     # statische IP (empfohlen)
... " --tz Europe/Berlin
... " --spotify-public <CLIENT-ID> --spotify-secret <CLIENT-SECRET>
... " --version v0.1.109                              # Image-Pin überschreiben
... " --mongo-image mongo:4.4                         # Mongo-Image erzwingen
... " --api-endpoint https://tunelore-api.example.com \
      --client-endpoint https://tunelore.example.com  # Reverse-Proxy-Modus
... " --force                                         # bestehenden CT neu aufsetzen
```

`--status` zeigt Pins, Endpunkte, Stack-Zustand und ob Spotify-Zugangsdaten
gesetzt sind (**nie** die Werte selbst).

## ⚠️ Spotify-App einrichten (Pflicht für Login)

Tunelore nutzt **deine eigene kostenlose Spotify-App** – ohne Client-ID/Secret
startet der Stack zwar, der Login scheitert aber mit „Missing environment
configuration" oder „INVALID_CLIENT".

1. [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) öffnen
   und **Create app** klicken.
2. **Redirect URI:** `<API_ENDPOINT>/oauth/spotify/callback` – z. B.
   `http://127.0.0.1:8080/oauth/spotify/callback` (lokaler Test) oder
   `https://tunelore-api.example.com/oauth/spotify/callback` (Domain).
   Unter **Which API/SDKs** **Web API** anhaken. Speichern.
3. In den App-Settings **Client ID** kopieren und **View client secret** →
   **Client secret** kopieren.
4. **User Management:** jede Person, die sich einloggen soll (inkl. dir selbst),
   mit ihrer Spotify-E-Mail eintragen. Neue Apps laufen im Development-Mode und
   erlauben nur wenige Nutzer (derzeit 5) – für Tunelore genau richtig.
5. Client-ID + Secret setzen, eines von beiden:
   - in `/opt/tunelore/.env` (`SPOTIFY_PUBLIC=…`, `SPOTIFY_SECRET=…`), dann
     `--update` (oder im CT `systemctl restart tunelore`), **oder**
   - direkt per Flag:
     ```bash
     ... " --update --spotify-public <CLIENT-ID> --spotify-secret <CLIENT-SECRET>
     ```
6. Web-UI öffnen und **Log in with Spotify** klicken – der **erste** Account
   wird Admin.

### ‼️ HTTPS für Spotify (wichtig!)

Spotify akzeptiert **http-Redirect-URIs nur für Loopback-Adressen (`127.0.0.1`)**,
niemals für `localhost` oder LAN-IPs wie `192.168.x.x`. Der Redirect URI muss
**exakt** zu `<API_ENDPOINT>/oauth/spotify/callback` passen (Schema, Host, Port).

- **Zugriff von mehreren Geräten (empfohlen):** HTTPS-Reverse-Proxy mit zwei
  Hostnamen (z. B. `tunelore.example.com` → Client :3000 und
  `tunelore-api.example.com` → API :8080). Danach Endpunkte setzen:
  ```bash
  ... " --update \
    --api-endpoint https://tunelore-api.example.com \
    --client-endpoint https://tunelore.example.com
  ```
  Minimaler Caddy (auf einem beliebigen Reverse-Proxy/Host):
  ```
  tunelore.example.com {
    reverse_proxy <LXC-IP>:3000
  }
  tunelore-api.example.com {
    reverse_proxy <LXC-IP>:8080
  }
  ```
  Den HTTPS-Callback zusätzlich im Spotify-Dashboard als Redirect URI eintragen.
  Der Server vertraut privaten Proxies standardmäßig (`TRUST_PROXY`), das
  Login-Cookie bekommt hinter HTTPS das `Secure`-Flag. Web Push braucht ebenfalls
  HTTPS.
- **Nur lokal am eigenen Rechner testen (ohne Domain):** SSH-Tunnel zum Proxmox-Host
  und Loopback-Endpunkte:
  ```bash
  ssh -L 8080:<LXC-IP>:8080 -L 3000:<LXC-IP>:3000 root@<pve-host>
  # dann --update --api-endpoint http://127.0.0.1:8080 --client-endpoint http://127.0.0.1:3000
  # Redirect URI im Spotify-Dashboard: http://127.0.0.1:8080/oauth/spotify/callback
  ```
  Der Browser öffnet dann `http://127.0.0.1:3000`.

## ⚠️ MongoDB braucht AVX (Live-Fund)

MongoDB **5.0+** (also `mongo:5/6/7/8/9`) startet nur mit dem CPU-Flag **AVX** –
sonst stirbt `mongod` mit `Illegal instruction` (Exit 132) und crash-looped. Der
Installer prüft die Host-CPU **während der Installation**:

| Host-CPU | Mongo-Image | Bedeutung |
|---|---|---|
| mit `avx` | `mongo:9` | Default, aktueller Upstream-Stand |
| ohne `avx` | `mongo:4.4` | letzte AVX-freie Linie; vom Node-Treiber 7.x offiziell unterstützt |

Der Pin landet in `/opt/tunelore/.env` (`MONGO_IMAGE=…`) und bleibt über
`--update` erhalten. Erzwingen: `--mongo-image mongo:9` (nur mit AVX-CPU!) oder
`--mongo-image mongo:4.4`.

## ⚠️ Nur amd64

Die Upstream-Images werden nur für `linux/amd64` gebaut (kein Multi-Arch-Manifest).
Auf einem arm64-Proxmox-Host bricht der Installer früh mit klarer Meldung ab.

## Architektur im LXC

```
┌─ LXC „tunelore" (unprivileged, Docker-in-LXC) ──────────────┐
│  systemd: tunelore.service (Restart=always, ExecStartPre    │
│            sync-endpoints.sh → IP-Sync der Endpunkte)       │
│                                                             │
│  docker compose (name: tunelore):                           │
│   mongo    mongo:9 (AVX) / mongo:4.4   intern (KEIN Expose) │
│   server   tunelore-server:<pin>  0.0.0.0:8080 → 8080       │
│   client   tunelore-client:<pin>  0.0.0.0:3000 → 3000       │
│                                                             │
│  /opt/tunelore/.env (600) – Endpunkte, Spotify, TZ, Pins   │
│  ./tunelore_db → /data/db (Mongo)                           │
│  Volume imports → /app/data/imports (Upload-Importe)        │
└─────────────────────────────────────────────────────────────┘
```

- **3000** – Web-UI (React/MUI, statisch über `serve`)
- **8080** – API (Express/TypeScript); der Browser spricht die API direkt an
  (`API_ENDPOINT`), deshalb muss auch dieser Port erreichbar sein
- **27017** – MongoDB, nur im internen Compose-Netz

## Ressourcen

| Lastprofil | vCPU | RAM | Disk |
|---|---|---|---|
| Default (2 Personen, Hörhistorie wächst) | 2 | 3072 MB | 12 GB |
| Größere Gruppe / viele Jahre Historie | 2–4 | 4096 MB | 20 GB+ |

Default: 2 vCPU, 3072 MB RAM, 1024 MB Swap, 12 GB Disk. Die Hörhistorie
(Polls alle 2–10 Minuten) wächst mit der Zeit – bei Bedarf `--rootfs` erhöhen
oder `pct resize <CT> rootfs +5G` nachziehen.

## Update

```bash
bash -c "$(wget --no-cache --no-cookies --header="Cache-Control: no-cache" -qLO - https://raw.githubusercontent.com/HatchetMan111/TuneloreServer/main/install/tunelore.sh)" --update
```

- holt die aktuelle GitHub-Release-Version und zieht die neuen Images (oder mit
  `--version vX.Y.Z` gezielt einen Stand)
- `.env` inkl. Spotify-Zugangsdaten, Endpunkte und Mongo-Pin bleiben erhalten
- Daten (`/opt/tunelore/tunelore_db` + `imports`-Volume) bleiben erhalten
- beliebiger Stand: `... " --update --version v0.1.109`

## Status / Deinstallation / Debug

```bash
... " --status      # Service, Stack, Pins, Endpunkte, Spotify-Status, HTTP-Checks
... " --uninstall   # Container stoppen + löschen (ALLE Daten weg!); --yes überspringt Rückfrage
... " --debug       # voller bash -x-Trace
```

Bei Fehlern gibt das Script die **komplette Fehlerkette** aus (Zeile, Befehl,
Exit-Code, Log-Auszüge, Container-Logs) und bleibt zur Inspektion stehen
(`pct enter <CT-ID>`).

## Backup & Restore

```bash
# Backup der Mongo-DB (vom Proxmox-Host aus):
pct exec <CT-ID> -- docker compose --project-directory /opt/tunelore \
  exec -T mongo mongodump --archive --db tunelore > tunelore-$(date +%F).archive

# Restore:
pct exec <CT-ID> -- docker compose --project-directory /opt/tunelore \
  exec -T mongo mongorestore --archive --drop < tunelore-<datum>.archive
```

Alternativ den ganzen Container per `vzdump` / Proxmox-Backup sichern. Die
Mongo-Dateien liegen als Bind-Mount unter `/opt/tunelore/tunelore_db` (klassisches
`./tunelore_db`-Layout wie im Upstream-Compose).

## Tabellen / Funktionen kurz erklärt

- **Hörhistorie/Stats:** pollt Spotifys „recently played" (alle 2 min beim Hören,
  sonst 10 min); Import der Spotify-Datenschutz-Exporte inkl. Extended Streaming
  History; Dashboard, Zeitraum-Pills, Top-Songs/Künstler/Alben, längste Sessions,
  Wrapped-Story mit Share-Bildern & Playlist-Export, Affinity-Vergleich,
  Read-only-Share-Links.
- **Release-Radar:** beobachtet gefolgte und viel gehörte Künstler (Default ab
  20 Plays in 180 Tagen), Filter nach Album/Single/EP, Erklärung „warum dieses
  Release erscheint", optionale private „Tunelore Weekly"-Playlist.
- **Konzert-Radar & -Tagebuch:** kommende Shows im gewählten Radius (Eventim,
  optional Ticketmaster/JamBase), Festival-Gruppierung, `.ics`-Export; „I'm
  going"-Tracking, setlist.fm-Suche/Import, Poster, Bewertung, Notizen, Setlists.
- **Benachrichtigungen:** Web Push (HTTPS nötig) und/oder ntfy.
- **Admin-Health:** letzte Läufe aller Jobs, Spotify-Request-Zähler, Rate-Limit-
  Blockaden.

## Troubleshooting

- **„INVALID_CLIENT: Invalid redirect URI"** beim Login: Redirect URI im
  Spotify-Dashboard stimmt nicht exakt mit `<API_ENDPOINT>/oauth/spotify/callback`
  überein (Schema/Host/Port!), oder es wurde `http://` mit einer Nicht-Loopback-
  Adresse verwendet (→ HTTPS nötig, siehe oben).
- **„User not registered in the Developer Dashboard" (HTTP 403):** E-Mail der
  Person unter User Management in der Spotify-App eintragen.
- **Web-UI sagt, sie kann den Server nicht erreichen:** `API_ENDPOINT` muss vom
  **Browser** aus erreichbar sein, nicht nur aus dem Container. Bei Domain-Betrieb
  auch `CLIENT_ENDPOINT`/`API_ENDPOINT` per `--update` setzen.
- **Spotify-Rate-Limit:** Settings → Admin → Health zeigt Blockade, Ende und
  auslösende Anfrage; Polling/Jobs pausieren und laufen von selbst weiter.
- **Leere Mongo-Fehlermeldung / Exit 132:** CPU ohne AVX → Installer sollte
  `mongo:4.4` gewählt haben (`--status` prüft `MONGO_IMAGE`); sonst
  `--update --mongo-image mongo:4.4`.
- **CPU ohne AVX mit `mongo:9` erwünscht?** Geht nicht – MongoDB 5+ braucht AVX
  zwingend.
- **Fetch-/wget-Cache:** Immer den `--no-cache --no-cookies`-Einzeiler nehmen;
  `INSTALLER_VERSION` am Anfang der Ausgabe zeigt den erkannten Stand.
- **Ports belegt / geändert:** `--port` (UI) und `--api-port` (API) müssen
  verschieden sein; nach Änderung per `--update` die Endpunkte in `.env`
  aktualisieren (bei Default-IP-Modus passiert das automatisch).

## Getestet

Live-Lauf auf Proxmox VE 9.1.1 (unprivilegiertes Debian-13-LXC, x86_64, Intel Celeron J4105 ohne AVX):
One-Liner-Installation erfolgreich (AVX-Erkennung wählte `mongo:4.4`, Pin `v0.1.109`), `--status`,
`--update`, Browser-Aufruf der Login-Seite, Mongo-Backup und `pct reboot` (Service, Container und
Endpunkte kamen selbstständig wieder hoch) geprüft. Der Spotify-Login selbst wurde nicht getestet –
dafür fehlen Client-ID/Secret und ein HTTPS-Redirect-Proxy.

## Lizenz

Der Installer steht unter MIT (siehe `LICENSE`). Das deployte Projekt **Tunelore**
von [xinput](https://github.com/xinput/tunelore) ist GPL-3.0 (Fork von
[your_spotify](https://github.com/Yooooomi/your_spotify)). Tunelore ist weder mit
Spotify verbunden noch von Spotify unterstützt; es gelten die Bedingungen der
Drittanbieter (Spotify, Eventim, setlist.fm, Ticketmaster, JamBase, Deezer, Last.fm).
