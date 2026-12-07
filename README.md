# FindMy Ultra

Lückenlose Ortung und Standortverlauf für deine **eigenen** AirTags, Apple-Geräte und AirPods – und seit 1.7 auch für **Google-Find-Hub-Tracker** und **Samsung Galaxy SmartTags**. Das Projekt besteht aus zwei Teilen:

| Teil | Was | Version |
|---|---|---|
| `server/findmy_ultra.py` | **Eine einzige Python-Datei.** Holt Standortberichte über das Wo-ist-Netzwerk ([FindMy.py](https://github.com/malmeloo/FindMy.py)) und optional die Online-Standorte deiner Apple-Geräte über iCloud ([pyicloud](https://github.com/timlaing/pyicloud)). Speichert alles in SQLite, stellt eine API und eine Web-App bereit und schickt Alarme über **Bark**. Seit 1.7 zusätzlich Samsung SmartThings Find und Google Find Hub (Server-Fallback). | 1.10.0 |
| `ios/` | **iOS-App** in SwiftUI mit Liquid Glass (iOS 26) und Apple Karten, aufgebaut wie Apples „Wo ist?“. Wird per GitHub-Action als **unsignierte IPA** gebaut und per Sideloading installiert. Google Find Hub läuft direkt auf dem iPhone. | 1.10.0 |

> **Neu in 1.9:** AirTags lassen sich **ohne Mac** direkt aus deinem iCloud-Schlüsselbund holen und mit einem Tipp importieren (nach dem Vorbild von [OpenTagViewer](https://github.com/wanderdev0/OpenTagViewer)). Schlüsseldateien (JSON, plist, OpenTagViewer-ZIP) gehen weiterhin.
> Es nutzt inoffizielle Apple-Schnittstellen, die sich jederzeit ändern können. Verwende es nur für deine eigenen Geräte.

---

## Inhalt

- [Schnellstart](#schnellstart)
- [Server](#server)
- [iOS-App installieren](#ios-app-installieren)
- [Funktionen](#funktionen)
- [Google & Samsung (1.7)](#google--samsung-17)
- [ChatGPT verbinden (MCP)](#chatgpt-verbinden-mcp)
- [AirTags aus iCloud holen (ohne Mac)](#airtags-aus-icloud-holen-ohne-mac)
- [Firewall / Netzwerk](#firewall--netzwerk)
- [API](#api)
- [Aufbau des Repos](#aufbau-des-repos)
- [Fehlerbehebung](#fehlerbehebung)

---

## Schnellstart

```bash
cd server
python3 findmy_ultra.py          # installiert beim ersten Start alles selbst in .venv
```

1. In der Konsole stehen die Adressen (z. B. `http://192.168.1.20:5070`) und **beim ersten Start Benutzer und Passwort**. Beides steht auch in `server/data/ERSTES-PASSWORT.txt`.
2. Die App installierst du über **Actions → „iOS IPA“ → Artefakt** und sideloadest sie.
3. In der App gibst du die Server-Adresse ein und meldest dich an.
4. Unter **Ich → Apple-Account** meldest du dich mit deiner Apple-ID an, inklusive 2FA.
5. Unter **Objekte → + → „AirTags aus iCloud holen“** liest der Server deine AirTags direkt aus iCloud, du wählst aus und sie sind sofort da. Alternativ importierst du Schlüsseldateien (`.json` / `.plist` / OpenTagViewer-`.zip`).
6. Optional: Unter **Geräte → „Online-Ortung verbinden“** verbindest du iCloud einmalig mit 2FA.

---

## Server

Du brauchst Python 3.10 oder neuer. Fehlende Pakete (`findmy`, `aiohttp`, bei Bedarf `pyicloud`) installiert die Datei selbst.

**Port & Host** stehen ganz oben in der Datei:

```python
PORT = 5070          # Port, auf dem der Server läuft
HOST = "0.0.0.0"     # "0.0.0.0" = ganzes Netzwerk, "127.0.0.1" = nur lokal
```

**Optionen** (überschreiben die Werte in der Datei):

| Option | Bedeutung |
|---|---|
| `--port`, `--host` | Port und Adresse (auch per `FMU_PORT` / `FMU_HOST`) |
| `--data DIR` | Datenordner (Standard: `server/data`, auch `FMU_HOME`) |
| `--import PFAD` | Schlüsseldatei(en) beim Start importieren |
| `--self-signed` | HTTPS mit selbstsigniertem Zertifikat (die App pinnt den Fingerabdruck) |
| `--tls-cert/--tls-key` | eigenes Zertifikat |
| `--trust-proxy` | hinter Caddy, nginx oder Cloudflare (`X-Forwarded-*`) |
| `--mcp-public-url`, `--mcp-port` | Öffentliche HTTPS-Adresse für ChatGPT und lokaler MCP-Port (Standard 5072, auch per `FMU_MCP_PUBLIC_URL` / `FMU_MCP_PORT`) |
| `--demo` | Demo-Daten ohne Apple (Objekte und Apple-Geräte) |
| `--reset-password` | neues Admin-Passwort erzeugen |

**Daten in `server/data/`** (nicht im Repo):

| Datei | Inhalt |
|---|---|
| `credentials.json` | Server-Login (Passwort-Hash, TOTP, Passkeys). **Löschen ⇒ beim nächsten Start neue Zugangsdaten**, alle Sitzungen werden abgemeldet. |
| `apple_account.json` | Apple-Sitzung für das Wo-ist-Netzwerk |
| `icloud/` | vertrauenswürdige iCloud-Sitzung für die Online-Ortung |
| `accessories/*.json` | importierte Schlüssel inklusive aktueller Schlüssel-Ausrichtung |
| `findmy_ultra.sqlite3` | Standorte, Geräte, Aufzeichnungen, Alarme, Einstellungen |

Updates sind abwärtskompatibel. Die Datenbank wird beim Start nur ergänzt, vorhandene Daten bleiben erhalten.

**HTTPS / Passkeys:** HTTP über IP:Port funktioniert, die App erlaubt das. Für **Passkeys** brauchst du eine HTTPS-Domain mit gültigem Zertifikat, z. B. `caddy reverse-proxy --from findmy.example.com --to :5070`, Tailscale Serve oder einen Cloudflare Tunnel. Starte den Server dann mit `--trust-proxy`.

---

## iOS-App installieren

1. Öffne auf GitHub **Actions → „iOS IPA“ → letzter erfolgreicher Lauf → Artefakt `FindMyUltra-ipa-…`**. Bei einem Tag `v*` landet die IPA zusätzlich im Release.
2. Sideloade die IPA mit AltStore, SideStore, Sideloadly, Feather oder TrollStore. Du brauchst **iOS 26**.
3. Einen neuen Build startest du über *Actions → iOS IPA → Run workflow*. Ein Push auf `ios/**` startet ihn automatisch. Gebaut wird parallel auf `macos-26` und `macos-15`, der Schnellere gewinnt.

---

## Funktionen

### Objekte (AirTags & Zubehör)

- **Karte wie in „Wo ist?“** mit Vollbild-Apple-Karten und einem Sheet für Objekte, Geräte, Alarme und Ich.
  - AirTag-Pins mit Emoji
  - Genauigkeitskreise in Blau: aus, nur der gewählte Punkt oder alle
  - Kartenstile Standard, Hybrid und Satellit
- **Möglichst viele Standorte:**
  - Die Schlüssel aller Objekte gehen gebündelt in wenigen Apple-Anfragen raus.
  - Abgefragt werden laufend die letzten Stunden, alle 10 Minuten 24 Stunden und stündlich 7 Tage. So landen auch nachgereichte Batch-Berichte im Verlauf.
  - „Aktualisieren“ ist standardmäßig gründlich (Schnell-Abruf, 24 h und 7 Tage in einem Rutsch).
- **Standortverlauf:**
  - Wird erst per Knopf eingeblendet, Standard sind 24 Stunden.
  - Große Punkte zum Antippen, Zeitleiste mit Abspielen, Batch- und „nachgereicht“-Markierung, GPX-Export.
  - Aufbewahrung global oder pro Objekt (Standard 7 Tage, bis unbegrenzt).
- **Aufenthalte** (gelbe Kreise):
  - Zeigt, wo das Objekt wie lange war, mit Adresse und häufigen Orten.
  - Robust gegen Ausreißer und ungenaue Berichte, alles einstellbar.
- **Farbige Zeitangaben:** lila unter 1 Minute, grün bis 15 Minuten, gelb bis 1 Stunde, rot darüber.
- **Akkustand** in Grün, Gelb oder Rot.
- **„Neu seit dem letzten Öffnen“:** eine aufklappbare Info mit „+N NEU“ pro Objekt.
- **Alarme:**
  - Bewegung, Wache (Diebstahlschutz), Zonen betreten oder verlassen, Offline, Batterie, neuer Standort.
  - Verloren-Modus mit schnellem Abruf.

### Geräte (iPhone, iPad, Mac, Watch, AirPods)

- **Online-Ortung über iCloud „Geräte suchen“:**
  - Einmal mit 2FA verbinden, danach läuft eine vertrauenswürdige Sitzung ohne erneuten Code.
  - Dein Passwort wird nie automatisch wiederholt gesendet. Das schützt vor einer Kontosperre.
- **Offline-Ortung:** Pro Gerät eine AirTag-JSON- oder plist-Schlüsseldatei. Bei AirPods je eine Datei für **links, rechts und das Case**.
- **Bester Standort:** Online und offline werden verglichen, der neuere gewinnt. Ein Etikett zeigt die Quelle.
- **Gerätestatus aus iCloud:**
  - Akku in % mit Ladezustand und Stromsparmodus
  - Ortungsart (GPS/WLAN/Mobilfunk), Höhe und Stockwerk
  - Verloren-Modus, Aktivierungssperre, Besitzer in der Familienfreigabe, Audiokanäle
- **Aktionen:** Ton abspielen, Nachricht anzeigen, Verloren-Modus aktivieren und Rohdaten anzeigen. Bei den Rohdaten sind IDs und Tokens ausgeblendet.
- **Aufzeichnungen (Sessions):**
  - Starten, stoppen, verlängern, fortsetzen, umbenennen und löschen.
  - Quelle wählbar: beides, nur online oder nur offline. Dauer unbegrenzt, 1 Stunde bis 7 Tage oder bis zu einem Datum.
  - Die Timeline auf der Karte zeigt Online-Punkte grün und Offline-Punkte blau, dazu Aufenthalte und GPX-Export.
  - Nachgelieferte Offline-Berichte werden automatisch an der richtigen Stelle einsortiert. Punkte in Aufzeichnungen bleiben von der Aufbewahrung unberührt.
- **AirPods** (geschätzt):
  - **Case-Status:** „Im Case“, „Draußen“ oder „Teilweise draußen“. Grundlage sind Offline-Ortungen der Ohrhörer, aktive iCloud-Audiokanäle und das Statusbyte.
  - **Getrennt-Erkennung:** links ↔ rechts ↔ Case. Erst nach mehreren getrennten Ortungen zur gleichen Zeit gilt ein Teil als getrennt.
  - **Benachrichtigungen:** „aus dem Case genommen“, „wieder im Case“ und „getrennt“. Wahlweise immer oder einmalig, mit Stufe bis kritisch.
- **Datenquellen-Übersicht:** zeigt pro Gerät, woher welche Daten kommen.

### Benachrichtigungen (Bark)

- Installiere die App [Bark](https://apps.apple.com/app/id1403753865) und füge in **Ich** deine Push-URL ein.
- Es gibt die Stufen **Leise, Normal, Dringend und Kritisch**. Kritische Hinweise durchbrechen Stumm- und Fokus-Modus, die Lautstärke ist einstellbar.
- Ruhezeiten sind möglich.
- Ein Antippen öffnet das Objekt oder Gerät direkt in der App.

### Sicherheit

- Server-Login mit Passwort, optional **TOTP-2FA** (QR-Code für die Passwörter-App) und **Passkeys** (WebAuthn).
- Angemeldete Geräte siehst du und kannst sie abmelden. Die Anmeldung wird gedrosselt, Passwörter sind mit scrypt gehasht.
- Die App speichert ihr Token im Schlüsselbund und pinnt selbstsignierte Zertifikate.

### Web-App (neu in 1.10)

Unter der Server-Adresse (z. B. `http://server:5070`) findest du eine vollwertige Web-Version, **ganz ohne Karten-API-Schlüssel**:

- **Objekte und Geräte** in getrennten Tabs, Suche und Netz-Filter (Apple, Google, Samsung), farbige Alterspunkte wie in der App.
- **Orten** pro Objekt oder Gerät (auch Google- und Samsung-Tracker), **Ton abspielen** bei iCloud-Geräten, Route und Öffnen in Apple Karten, Google Maps oder OpenStreetMap.
- **Verlauf** mit Zeiträumen (1 h bis Alles), Strecke, Startpunkt, Zeitleiste zum Abspielen (Tempo wählbar, Pfeiltasten, Leertaste) und Geschwindigkeit zwischen zwei Punkten.
- **Aufenthalte** als Liste und als Kreise auf der Karte.
- **Apple-Geräte**: Teile (Links, Rechts, Case), Verlauf aus iCloud und Wo-ist-Netz, Aufzeichnungen starten, stoppen und ansehen.
- **Kartenstile**: Standard, Dunkel, Satellit, Gelände, automatisch hell/dunkel. Dazu „Mein Standort“.
- Auf dem Handy als Bottom-Sheet, als Web-App zum Home-Bildschirm hinzufügbar.

Die Kartenkacheln (OpenStreetMap, Esri-Satellitenbilder, OpenTopoMap) und die Kartenbibliothek Leaflet lädt **der Server** und speichert sie in `data/tiles/` bzw. `data/web/` zwischen (höchstens ca. 800 MB, 30 Tage). Der Browser spricht also nur mit deinem Server. Erreicht der Server die Anbieter nicht, lädt der Browser die Kacheln automatisch direkt. Apple-Login, Import, Passkeys und Export (GPX, CSV, JSON) gibt es unter ⚙︎.

---

## Apple-Anmeldung seit Oktober 2026 (1.7.3)

Seit etwa 12.10.2026 lehnt Apple Anmeldungen mit der bisherigen Android-Identität ab. Typische Meldung: „Email verification failed: This action could not be completed“, oder es fehlt danach der Ortungs-Token. Siehe [FindMy.py #278](https://github.com/malmeloo/FindMy.py/issues/278).

**Ab 1.7.3 meldet sich der Server mit einer Mac-Identität an.** Das passiert automatisch:

1. Beim ersten Start aktualisiert der Server seine Pakete in `./.venv`. Er nutzt die Kompatibilitäts-Stände aus FindMy.py PR #279 und Anisette.py PR #6, mit festen Commits, ohne git.
2. Einmalig lädt er Apples offiziellen iTunes-12.8.3-Installer (~290 MB) direkt von Apple. Daraus holt er die Anmelde-Komponente `CoreADI` und prüft beide SHA-256-Summen. Gespeichert wird nur die Komponente (`data/apple_adi/`, ~1,6 MB), der Installer wird wieder gelöscht. 7-Zip ist nicht nötig. Den Fortschritt zeigt die App unter Ich → Netzwerke → Apple.
3. In der App **einmal neu bei Apple anmelden** und die Zwei-Faktor-Bestätigung abschließen. Objekte, Schlüssel und Verlauf bleiben erhalten.

Die Komponente läuft in einem x86-Emulator (Unicorn) und funktioniert daher auch auf ARM-Servern. Wer schon eine geprüfte `CoreADI.x86_64` hat, z. B. aus RJ TrackerApp `runtime/`, kann den Download sparen: Umgebungsvariable `FMU_MACOS_ADI=/pfad/CoreADI.x86_64` setzen. Ein eingetragener Anisette-Server wird nicht mehr verwendet, weil er eine Android-Identität liefert.

Bei Fehlern **nicht mehrfach direkt hintereinander** anmelden, sonst sperrt Apple das Konto vorübergehend.

## Google & Samsung (1.7)

**Neu in 1.7.2:** Google-Tracker lassen sich wieder direkt am iPhone orten, auch wenn die Google-Anmeldung aus einer früheren Version stammt. Fehlt der Google-Zugang, sagt die App das jetzt klar, statt „0 neue Standorte“ zu melden.

**Neu in 1.7.1:** Absturz beim Aktualisieren eines Google-Trackers behoben. Die App startet nach kurzem Wechsel nicht mehr bei null, sondern zeigt sofort den letzten Stand und die zuletzt geöffnete Ansicht. Im Geräte-Tab sind iPad, AirPods & Co. immer auf der Karte, unabhängig vom Netz-Filter. Ist ein Verlauf offen, zeigt die Karte nur diesen Tracker. Die Objektliste ist nach Netz gruppiert.

Neben Apple gibt es jetzt zwei weitere **Ortungsnetze**. Alle Tracker landen als normale Objekte in der Datenbank: Karte, Verlauf, Aufenthalte, Alarme, Verloren-Modus, Wache und Export funktionieren für jedes Netz gleich. **Vorhandene Daten bleiben unverändert** – die Datenbank bekommt nur zwei neue Spalten (`network`, `ext_id`), bestehende Objekte gelten als „Apple“.

**Netz-Filter:** In der Objektliste wählst du oben *Alle · Apple · Google · Samsung* (gedrückt halten = zusätzlich ein-/ausblenden). Auch im Karten-Menü (oben rechts) lassen sich die Netze einzeln zeigen. Pins von Google- und Samsung-Trackern tragen ein kleines G- bzw. S-Abzeichen. Unter **Ich → Netzwerke** lässt sich jedes Netz ganz ein- oder ausschalten.

### Google Find Hub – direkt auf dem iPhone

1. **Ich → Netzwerke → Google → „Bei Google anmelden“.** Die Anmeldung läuft auf der echten Google-Seite in der App. Token und Schlüssel bleiben im Schlüsselbund des iPhones.
2. **„Schlüssel entsperren“** mit der Displaysperre (PIN/Muster) eines deiner Android-Geräte. Erst dann lassen sich Standorte entschlüsseln.
3. Die App ortet deine Tracker, entschlüsselt die Standorte lokal und schickt sie an deinen Server („Standorte an den Server senden“, Standard: an). Optional: **„Gesammelten Verlauf mitsenden“** und pro Tracker **„Automatisch orten & Verlauf sammeln“**.
4. Alternativ: vorhandene `secrets.json` (GoogleFindMyTools) importieren.

**Fallbacks:** Antwortet Google im Modus „Adaptiv“ nicht, fragt die Engine automatisch „Alle Bereiche“ an. Bekommt die App gar keine Antwort, ortet der **Server** (wenn eingerichtet). Dafür in der App **„Zugang an Server übergeben“** tippen (oder eine `secrets.json` hochladen) – der Server lädt dann einmalig [GoogleFindMyTools](https://github.com/leonboe1/GoogleFindMyTools) in eine eigene Python-Umgebung (`data/google/`, braucht `python3-venv`, dauert ein paar Minuten). Modus *Automatisch*: Der Server ortet nur, wenn die App 30 Minuten nichts geliefert hat (z. B. iPhone im Hintergrund). *Immer* oder *Aus* sind ebenfalls wählbar.

### Samsung SmartThings Find

1. **Ich → Netzwerke → Samsung → „Mit Samsung-Konto anmelden“.** Die Samsung-Login-Seite öffnet sich in der App. Die Rückleitung (`ms-app://…`) wird automatisch abgefangen, der Server schließt die Anmeldung ab und lädt alle SmartTags. Bleibt sie hängen: Login in Safari öffnen und die `ms-app://`-Adresse unten einfügen.
2. Ist in SmartThings „Standorte verschlüsseln“ aktiv, die **Samsung-Find-PIN** eintragen.
3. Optional **„Standortverlauf von Samsung laden“**: Der Server holt zusätzlich die bei Samsung gespeicherten Standorte der letzten 7 Tage, damit nach einer Server-Pause keine Punkte fehlen. Abruf-Intervall einstellbar (Standard 2 Minuten).

Zugangsdaten liegen nur auf deinem Server (`data/samsung/`, `data/google/`, Rechte 600). Ein entfernter Google-/Samsung-Tracker wird bei der nächsten Synchronisierung nicht wieder angelegt; „Alle Tracker wieder anzeigen“ holt ihn zurück.

---

## ChatGPT verbinden (MCP)

FindMy Ultra 1.8 bietet einen persönlichen ChatGPT-Konnektor zum Lesen der auf deinem Server gespeicherten Tracker-Daten. Er zeigt den jeweils letzten empfangenen Standort mit Zeit und Genauigkeit, Standortverläufe mit einer interaktiven Zeitleiste, Aufenthalte, Alarme, Apple-Aufzeichnungen und den Synchronisierungsstatus. Der nächste Abruf aus den Ortungsnetzen folgt dem Zeitplan des Servers.

1. Richte eine öffentliche HTTPS-Subdomain mit gültigem Zertifikat ein, z. B. `tracker.example.com`. Starte den vorhandenen Server mit deiner bisherigen Konfiguration und zusätzlich `--mcp-public-url https://tracker.example.com/mcp`. Der neue Listener läuft standardmäßig auf `127.0.0.1:5072`.
2. Leite diese Subdomain ausschließlich an den MCP-Port weiter und erhalte den öffentlichen `Host`-Header. Der bestehende Anschluss für App und Admin-Oberfläche bleibt über seine bisherige Adresse erreichbar. Beispiel für Caddy auf demselben Rechner:

   ```caddyfile
   tracker.example.com {
       reverse_proxy 127.0.0.1:5072
   }
   ```

3. Öffne in FindMy Ultra **Ich → ChatGPT verbinden** und kopiere die MCP-Adresse. In [ChatGPT im Web](https://chatgpt.com/plugins) unter **Plugins → + → Benutzerdefinierten MCP-Server hinzufügen** eintragen. Wähle **OAuth oder keine Authentifizierung** (gemischter Modus) und aktiviere, soweit angezeigt, **Client-ID-Metadatendokument (CIMD)**. Die öffentliche Tool-Beschreibung erlaubt ChatGPT, die Werkzeuge zu finden. Zum Abruf der Daten fordert ChatGPT die Anmeldung an.
4. Wähle **FindMy Ultra** im Chat aus und frage zum Beispiel „Zeig mir den Verlauf meines Schlüssel-AirTags von heute“. Die Anmeldeseite deiner Domain fragt den Benutzernamen und das Passwort deines **FindMy-Ultra-Serverkontos** ab, bei aktiviertem 2FA zusätzlich einen Code. Die zurückgesendete Freigabe erlaubt ChatGPT das Lesen der Tracker-Daten.

Unter **Ich → ChatGPT verbinden → ChatGPT-Zugriff widerrufen** kannst du alle Freigaben sofort beenden. Eine Freigabe läuft spätestens nach 30 Tagen ab. Änderungen des Serverpassworts oder der aktiven TOTP-Konfiguration machen bestehende Freigaben ungültig. Ein API-Schlüssel ist für die Verbindung nicht erforderlich.

## AirTags aus iCloud holen (ohne Mac)

Seit macOS 15 lassen sich AirTag-Schlüssel nicht mehr einfach am Mac auslesen. Wie [OpenTagViewer](https://github.com/wanderdev0/OpenTagViewer) (Exporter 1.5 / App 1.2) liest der Server sie deshalb **direkt aus deinem iCloud-Konto**. Du brauchst keinen Mac.

**So geht's in der App:** Objekte → **+** → „AirTags aus iCloud holen (ohne Mac)“ (oder Ich → Apple & Objekte).

1. **Apple-ID und Passwort** des Kontos, in dem die AirTags registriert sind. Ist der Server schon mit derselben Apple-ID angemeldet, darf das Passwort leer bleiben.
2. **2FA-Code** bestätigen (vertrauenswürdiges Gerät oder SMS).
3. **Gerät wählen** und dessen **Bildschirm-Code** eingeben (iPhone-/iPad-PIN oder Mac-Anmeldepasswort, *nicht* das Apple-ID-Passwort). Damit wird der iCloud-Schlüsselbund entsperrt.
4. Die gefundenen AirTags (mit Name, Emoji, Seriennummer, Kopplungsdatum) **auswählen → importieren**. Sie erscheinen sofort in der App, der erste 7-Tage-Scan startet automatisch.

**Wie es funktioniert:** Der Server meldet sich als emulierter Mac an (Apples CoreADI unter Unicorn, „machoadi“), entsperrt den Schlüsselbund per Escrow-Recovery und entschlüsselt die „BeaconStore“-Einträge aus CloudKit. Dafür braucht es eine spezielle FindMy.py-Variante. Damit die normale Ortung unberührt bleibt, installiert der Server diese **beim ersten Abruf einmalig in eine eigene Umgebung** (`server/data/icloud-keys/`, ca. 50 MB) und startet sie als Hilfsprozess.

Gut zu wissen:

- **Nur lesend.** Im Konto wird nichts geändert und kein Gerät dem Schlüsselbund hinzugefügt.
- In deiner Apple-Geräteliste erscheint ein **„MacBook Pro“ mit Seriennummer `0PENTAGX…`**. Das ist der Server. Er merkt sich diese Identität (`data/icloud-keys/device-identity.json`), damit nicht bei jedem Abruf ein neues Gerät entsteht.
- Passwort und Gerätecode werden nur weitergereicht und **nie gespeichert**. Die entschlüsselten Schlüssel liegen bis zum Import nur im Arbeitsspeicher (max. 30 Minuten).
- Fehlversuche sind begrenzt (Apple-ID 3×, Gerätecode 3×). Nichts wird automatisch wiederholt.
- **Geteilte AirTags** enthalten keine Schlüssel. Nur eigene lassen sich übernehmen.
- Die Python-Umgebung braucht `venv` (Debian/Ubuntu: `sudo apt install python3-venv`).

---

## Firewall / Netzwerk

Der Server braucht fast nur **ausgehendes HTTPS (TCP 443)**.

| Richtung | Ziel | Port | Wofür |
|---|---|---|---|
| eingehend | Server | **5070** TCP | App und Web-App |
| ausgehend | `gsa.apple.com`, `setup.icloud.com`, `gateway.icloud.com` | 443 | Apple-Login und Offline-Standorte |
| ausgehend | `idmsa.apple.com`, `*.icloud.com` | 443 | Online-Ortung (iCloud „Geräte suchen“) |
| ausgehend | `secure-appldnld.apple.com` | 443 | einmalig: Apple-Installer für die Mac-Anmeldung (~290 MB, 1.7.3) |
| ausgehend | `github.com`, `codeload.github.com` | 443 | Installation der Python-Pakete (FindMy.py/Anisette-Kompatibilität) |
| ausgehend | `api.day.app` oder eigener Bark-Server | 443 | Push-Benachrichtigungen |
| ausgehend | `nominatim.openstreetmap.org` | 443 | Adressen in Mitteilungen (optional) |
| ausgehend | `tile.openstreetmap.org`, `server.arcgisonline.com`, `a.tile.opentopomap.org`, `b.tile.opentopomap.org`, `c.tile.opentopomap.org` | 443 | Kartenkacheln der Web-App (1.10, ohne API-Schlüssel) |
| ausgehend | `unpkg.com` oder `cdn.jsdelivr.net` | 443 | einmalig: Kartenbibliothek Leaflet für die Web-App |
| ausgehend | `pypi.org`, `files.pythonhosted.org` | 443 | Installation und Updates der Pakete |
| ausgehend | `account.samsung.com`, `*.samsungosp.com` (Auth-Server), `api.smartthings.com`, `client.smartthings.com` | 443 | Samsung SmartThings Find (1.7) |
| ausgehend | `android.clients.google.com`, `android.googleapis.com`, `spot-pa.googleapis.com`, `firebaseinstallations.googleapis.com`, `fcmregistrations.googleapis.com` | 443 | Google Find Hub, Server-Fallback (1.7) |
| ausgehend | `mtalk.google.com` | **5228** TCP | Google-Antworten (FCM-Push) für den Server-Fallback |
| ausgehend | `github.com`, `codeload.github.com` | 443 | einmaliger Download von GoogleFindMyTools |
| ausgehend | `github.com`, `codeload.github.com`, `raw.githubusercontent.com` | 443 | einmalig: Bausteine für „AirTags aus iCloud holen“ |
| ausgehend | `secure-appldnld.apple.com` | 443 | einmalig: Apples CoreADI (3,5 MB) für die Mac-Emulation |
| ausgehend | `gsa.apple.com`, `*.icloud.com` (u. a. `p*-escrowproxy.icloud.com`, CloudKit) | 443 | „AirTags aus iCloud holen“ |
| ausgehend | DNS 53, NTP 123 | UDP | Namensauflösung, genaue Uhrzeit für 2FA |

Am einfachsten erlaubst du **17.0.0.0/8 ausgehend auf 443**, das ist der IP-Bereich von Apple. Nimm `*.icloud.com` außerdem von einer **TLS-Inspektion** aus, sonst schlägt die Zertifikatsprüfung fehl. Fehlt IPv6, fällt der Server automatisch auf IPv4 zurück.

---

## API

Alle Aufrufe brauchen `Authorization: Bearer <token>` (aus `POST /api/auth/login`). Live-Ereignisse kommen per Server-Sent Events über `GET /api/events`.

| Bereich | Endpunkte |
|---|---|
| Auth | `POST /api/auth/login` · `/logout` · `/password` · `/totp/*` · `/passkey/*` · `GET /api/auth/me` |
| Status & Einstellungen | `GET /api/status` · `GET/PUT /api/settings` · `POST /api/bark/test` · `GET/DELETE /api/notifications` · `GET /api/new?since=` |
| Apple-Login | `GET /api/apple/status` · `POST /api/apple/login` · `/2fa/request` · `/2fa/submit` · `/logout` |
| Objekte | `GET /api/devices` · `GET/PATCH/DELETE /api/devices/{id}` · `GET /api/devices/{id}/reports` · `/stays` · `/keys` · `POST /api/import` · `POST /api/refresh` |
| Apple-Geräte | `GET/POST /api/apple-devices` · `POST /api/apple-devices/refresh` · `PATCH/DELETE /api/apple-devices/{id}` · `POST …/{id}/offline?role=main\|left\|right\|case` · `DELETE …/{id}/offline/{role}` · `POST …/{id}/sound` · `…/message` · `…/lost` · `GET …/{id}/raw` |
| Aufzeichnungen | `GET/POST /api/apple-devices/{id}/sessions` · `GET /api/sessions/{sid}/points` · `POST /api/sessions/{sid}/stop` · `PATCH/DELETE /api/sessions/{sid}` |
| iCloud | `POST /api/icloud/connect` · `/2fa/sms` · `/2fa/submit` · `/disconnect` |
| Netze | `GET /api/networks` · Samsung: `POST /api/samsung/login` · `/complete` · `/logout` · `/sync` · `/refresh` · `POST/DELETE /api/samsung/pin` · Google: `POST/DELETE /api/google/secrets` · `POST /api/google/setup` · `/sync` · `/refresh` · `/app-reports` |
| AirTags aus iCloud | `GET /api/icloud-keys` · `POST /api/icloud-keys/start` (`apple_id`, `password`) · `/answer` (`answer`) · `/import` (`ids`, `names`) · `/cancel` · `/forget` |
| Web-Karte | `GET /tiles/{osm\|sat\|topo}/{z}/{x}/{y}.png\|jpg` (Kachel-Proxy) · `GET /vendor/leaflet/{datei}` · `GET /api/geocode?lat=&lon=` · `GET /api/apple-devices/{id}/history?since=` |
| Export | `GET /export.gpx` · `/export.csv` · `/export.json` (`?since=&until=&device=`) |

Geräte-IDs von Apple enthalten `/`, `+` und `=`. Kodiere sie im Pfad (z. B. `%2F`).

---

## Aufbau des Repos

```
server/
  findmy_ultra.py        # kompletter Server inkl. Web-App (eine Datei)
  requirements.txt
ios/
  project.yml            # XcodeGen-Projekt
  FindMyUltra/           # SwiftUI-App (Liquid Glass, iOS 26)
    AppModel.swift, APIClient.swift, Models.swift
    Networks.swift       # Google-Sync (iPhone → Server), Netz-Filter
    Views/               # Karte, Objekte, Geräte, Aufzeichnungen, Netzwerke, Einstellungen …
  Vendor/Spot/           # Google-Find-Hub-Engine (Spot, GPL-3.0) als Framework
.github/workflows/ios.yml  # baut die unsignierte IPA (macos-26 + macos-15)
```

---

## Fehlerbehebung

| Problem | Lösung |
|---|---|
| Build hängt in der Warteschlange | GitHub hat keinen freien Mac. Abwarten oder neu starten. Nach 15 Minuten in der Warteschlange bricht GitHub den Job ab. Bei privaten Repos zählen Mac-Minuten zehnfach (Settings → Billing → Usage). |
| Online-Ortung: „Network is unreachable“ | IPv6 fehlt. Der Server nutzt automatisch IPv4. |
| Online-Ortung: Zertifikatsfehler | TLS-Inspektion der Firewall für `*.icloud.com` abschalten. |
| Online-Ortung: Sitzung abgelaufen | Geräte → „Online-Ortung verbinden“ und den Code erneut bestätigen. |
| Import zeigt „bereits als Objekt importiert“ | Dieselbe Schlüsseldatei kann nicht gleichzeitig Objekt und Gerät sein. Entferne zuerst das Objekt. |
| iCloud-Abruf: „Apple lehnt die Anmeldung ab (HTTP 503)“ | Liegt an Apple, nicht an deinen Daten. Später erneut versuchen. |
| iCloud-Abruf: „cannot import name 'util' from partially initialized module 'findmy'“ | Behoben in 1.9.1. Server-Datei aktualisieren und neu starten, die Umgebung wird automatisch neu eingerichtet. |
| iCloud-Abruf: „venv konnte nicht angelegt werden“ | `sudo apt install python3-venv` und erneut starten. |
| iCloud-Abruf: Installation fehlgeschlagen | Firewall: `github.com`, `codeload.github.com`, `raw.githubusercontent.com`, `pypi.org`, `files.pythonhosted.org` freigeben. |
| iCloud-Abruf: Gerätecode nicht akzeptiert | Apple meldet das manchmal auch bei richtigem Code. Denselben Code ruhig noch einmal versuchen. |
| Samsung: „SmartThings Find ist nicht aktiv“ | Einmal in der SmartThings-App den Bereich „Find“ öffnen, dann „Geräteliste neu laden“. |
| Samsung: keine Standorte, „PIN nötig“ | Samsung-Find-PIN unter Netzwerke → Samsung eintragen. |
| Google: „Schlüssel noch gesperrt“ | „Schlüssel entsperren“ und die Displaysperre eines Android-Geräts eingeben. |
| Google-Server-Ortung: Einrichtung schlägt fehl | `python3-venv` installieren, Firewall für `github.com`/`pypi.org` prüfen, dann „Server-Ortung einrichten“. |
| Google: keine neuen Standorte seit Anfang Dezember 2026 | Google liefert Standorte aus dem Find-Hub-Netz nur noch auf Anfragen, die wie ein Android-Gerät aussehen. Behoben in 1.10.0 (Server und App). Server-Datei und IPA aktualisieren, eine neue Anmeldung ist nicht nötig. |
| Web-App: Karte grau, „API-Schlüssel benötigt“ | Behoben in 1.10.0. Die Karte nutzt jetzt freie Kacheln über den Server. Firewall: Kachel-Hosts unter [Firewall / Netzwerk](#firewall--netzwerk) freigeben. |
| Google-Server: „Zugang abgelehnt“ | In der App neu bei Google anmelden und „Zugang an Server übergeben“. |
| Zugangsdaten vergessen | `server/data/credentials.json` löschen und den Server neu starten. |
