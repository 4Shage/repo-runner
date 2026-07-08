# repo-runner

Obraz Dockera, który przy starcie pobiera (klonuje/pulluje) wskazane repozytorium
z GitHuba - w tym prywatne, dzięki deploy key'owi - i uruchamia z niego `start.sh`.
Przy zatrzymaniu kontenera najpierw wykonuje `stop.sh` z tego repozytorium.

## Jak to działa

1. Kontener startuje `entrypoint.sh`.
2. Konfiguruje SSH (jeśli podano deploy key).
3. Jeśli repo jeszcze nie ma w wolumenie `/app/repo` - klonuje.
   Jeśli już jest - robi `git fetch` + `git reset --hard origin/<branch>` (czyli pull).
   **Dzieje się to przy każdym uruchomieniu kontenera.**
4. Odpala `start.sh` z repo w tle i czeka na niego.
5. Gdy Docker wyśle `SIGTERM`/`SIGINT` (czyli `docker stop`) - najpierw uruchamia
   `stop.sh` z repo, dopiero potem kończy proces.

## Wymagania wobec repozytorium docelowego

W repo, które ma być pobierane i uruchamiane, muszą znajdować się w katalogu głównym:
- `start.sh` - **wymagany**, uruchamia usługę. **Musi zostać w foregroundzie**
  (blokować) dopóki usługa działa - `entrypoint.sh` czeka na jego zakończenie,
  żeby wiedzieć, że proces padł/został zatrzymany. Jeśli usługa demonizuje się
  sama (np. przez `screen -dmS`), `start.sh` musi po jej uruchomieniu w pętli
  monitorować, czy nadal działa, i zakończyć się dopiero gdy ona zniknie.
- `stop.sh` - opcjonalny, wykonuje graceful shutdown
- `update.sh` - opcjonalny, uruchamiany przez entrypoint **przed każdym**
  `start.sh` - służy do instalacji/aktualizacji zależności systemowych
  (np. `apt-get install`). Kontener działa jako root, więc `apt-get` zadziała
  bez `sudo`.

### Gotowe przykłady dla serwera Minecraft (NeoForge + screen)

W katalogu `target-repo-scripts/` w tym projekcie znajdują się gotowe
`start.sh`, `stop.sh` i `update.sh` napisane pod wzorzec: serwer Minecraft
odpalany w sesji `screen`, zatrzymywany komendami `save-all` + `stop` wysłanymi
do tej sesji. Te pliki wrzucasz do repozytorium **docelowego** (tego, które
pobiera `repo-runner`), nie do samego obrazu.

Obsługiwane zmienne środowiskowe (ustawiasz je na kontenerze `repo-runner`,
przechodzą do skryptów bo są w tym samym środowisku):

| Zmienna            | Domyślnie                  | Opis                                   |
|---------------------|----------------------------|------------------------------------------|
| `SERVER_PATH`        | `/app/repo`                | Katalog z plikami serwera Minecraft (= katalog repo) |
| `PERSISTENT_DATA_PATH` | `/persistent-data`       | Katalog wolumenu na world i logs         |
| `WORLD_DIRNAME`       | `world`                     | Nazwa katalogu save'u (symlinkowany do wolumenu) |
| `LOGS_DIRNAME`        | `logs`                       | Nazwa katalogu logów (symlinkowany do wolumenu) |
| `SESSION_NAME`        | `mcserver`                  | Nazwa sesji screen                       |
| `NEOFORGE_VERSION`    | `21.1.233`                  | Wersja NeoForge (do ścieżki unix_args.txt) |
| `STOP_TIMEOUT`        | `60`                         | Max sekund oczekiwania na zamknięcie w stop.sh |
| `JAVA_PACKAGE`        | `temurin-21-jre`            | Pakiet Javy z Adoptium instalowany przez update.sh |

Ważne: w repo `fastFabricServerDeploy` pliki serwera (mody, `config/`,
`libraries/`, `user_jvm_args.txt`, `eula.txt`, `server.properties`) **są
częścią samego repozytorium** - `SERVER_PATH` domyślnie wskazuje więc na ten
sam katalog, do którego entrypoint klonuje/pulluje repo (`/app/repo`). Nie
potrzeba osobnego wolumenu na mody/biblioteki - wystarczy `repo_data`.

```bash
docker volume create persistant-data
```

```bash
docker run --rm \
  -e REPO_URL="git@github.com:DixDox-Studio/fastFabricServerDeploy.git" \
  -e DEPLOY_KEY="$DEPLOY_KEY_B64" \
  -v repo_data:/app/repo \
  -v persistant-data:/persistent-data \
  ghcr.io/4shage/repo-runner
```

(`SERVER_PATH` i `PERSISTENT_DATA_PATH` nie trzeba jawnie ustawiać - domyślne
wartości już się zgadzają z tym przykładem.)

### Trwałe dane: world i logs (`persistant-data`)

`world/` i `logs/` są w `.gitignore` tego repo - nigdy nie trafiają do gita,
więc `git reset --hard` przy każdym pullu ich nie rusza. Mimo to trzymamy je
w osobnym woluminie `persistant-data`, żeby przetrwały nawet gdybyś kiedyś
skasował i odtworzył cały wolumin `repo_data` (np. przy problemach z repo):

- przy każdym starcie `start.sh` tworzy w `PERSISTENT_DATA_PATH` (domyślnie
  `/persistent-data`) katalogi `world/` i `logs/`,
- jeśli w `SERVER_PATH` (`world/`, `logs/`) są jeszcze prawdziwe katalogi
  (nie symlinki, np. z pierwszego uruchomienia) - jednorazowo przenosi ich
  zawartość do `persistant-data`,
- podmienia `SERVER_PATH/world` i `SERVER_PATH/logs` na symlinki wskazujące
  do wolumenu.

Nazwy katalogów wewnątrz wolumenu można zmienić zmiennymi `WORLD_DIRNAME` /
`LOGS_DIRNAME`, gdyby Twój serwer używał innej nazwy save'u niż domyślne
`world`.

### Baza obrazu i Java

Obraz bazuje na **Fedora (`fedora:latest`)**, pakiety instaluje się przez `dnf`.
Java instalowana przez `update.sh` pochodzi **wyłącznie z oficjalnego
repozytorium Adoptium (Eclipse Temurin)** - `/etc/yum.repos.d/adoptium.repo`
jest dopisywane automatycznie przy pierwszym uruchomieniu, bez żadnych innych
źródeł/fallbacków. Domyślnie instalowany jest `temurin-21-jre`; inną wersję
ustawisz zmienną `JAVA_PACKAGE` (np. `temurin-17-jre`).

## Build i publikacja obrazu (GitHub Actions)

Workflow `.github/workflows/build.yml` buduje obraz i wypycha go do
`ghcr.io/<owner>/<repo>:latest` (oraz tag z SHA commita) przy każdym pushu na `main`.
Nie trzeba nic konfigurować poza domyślnym `GITHUB_TOKEN` - uprawnienia `packages: write`
są już ustawione w workflowie.

Jeśli chcesz, żeby obraz był publiczny (pobieralny bez logowania), ustaw to ręcznie
w ustawieniach paczki na GitHubie (Package settings -> Change visibility).

## Deploy key - jak przygotować

```bash
ssh-keygen -t ed25519 -f deploy_key -N "" -C "repo-runner deploy key"
```

- `deploy_key.pub` dodajesz w repo docelowym: **Settings -> Deploy keys -> Add deploy key**
  (samo "Read" wystarczy, jeśli `start.sh`/`stop.sh` nie muszą pushować).
- `deploy_key` (prywatny) przekazujesz do kontenera jedną z dwóch metod:

### A) jako zmienna środowiskowa (base64)

```bash
export DEPLOY_KEY_BASE64=$(base64 -w0 deploy_key)
```

i w compose/env kontenera: `DEPLOY_KEY: ${DEPLOY_KEY_BASE64}`

### B) jako zamontowany plik / docker secret

Zamontuj plik z kluczem pod `/run/secrets/deploy_key` (tylko do odczytu) -
entrypoint wykryje go automatycznie i będzie miał priorytet nad `DEPLOY_KEY`.

## Zmienne środowiskowe

| Zmienna       | Wymagana | Domyślnie | Opis                                              |
|---------------|----------|-----------|----------------------------------------------------|
| `REPO_URL`    | tak      | -         | URL repo, np. `git@github.com:user/repo.git`       |
| `REPO_BRANCH` | nie      | `main`    | Gałąź do sklonowania/pullowania                    |
| `DEPLOY_KEY`  | nie*     | -         | Klucz prywatny SSH, base64 lub czysty tekst        |

\* nie jest wymagany dla repozytoriów publicznych (można wtedy użyć `https://` w `REPO_URL`)

## Uruchomienie lokalnie (test bez GHCR)

```bash
docker build -t repo-runner .
docker run --rm \
  -e REPO_URL=git@github.com:TWOJ_USER/prywatne-repo.git \
  -e REPO_BRANCH=main \
  -e DEPLOY_KEY_BASE64="$(base64 -w0 deploy_key)" \
  -v repo_data:/app/repo \
  repo-runner
```

Zatrzymanie z uruchomieniem `stop.sh`:

```bash
docker stop <container_id>
```

Zobacz też `docker-compose.example.yml` - gotowy przykład z wolumenem i env.

## Uwaga o persistencji repo

`/app/repo` jest wolumenem. Jeśli kontener zostanie **zrestartowany** (ten sam kontener,
`docker restart`) - repo zostaje i robi się `git pull`. Jeśli kontener zostanie
**usunięty i stworzony od nowa bez tego samego wolumenu** - repo zostanie sklonowane
od zera. Dla ciągłości między recreate kontenera trzymaj wolumen (`repo_data` w compose).
