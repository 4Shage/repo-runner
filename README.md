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
| `SERVER_PATH`        | `/data/mcserver`           | Katalog z plikami serwera Minecraft      |
| `PERSISTENT_DATA_PATH` | `/persistent-data`       | Katalog wolumenu na world i logs         |
| `WORLD_DIRNAME`       | `world`                     | Nazwa katalogu save'u (symlinkowany do wolumenu) |
| `LOGS_DIRNAME`        | `logs`                       | Nazwa katalogu logów (symlinkowany do wolumenu) |
| `SESSION_NAME`        | `mcserver`                  | Nazwa sesji screen                       |
| `NEOFORGE_VERSION`    | `21.1.233`                  | Wersja NeoForge (do ścieżki unix_args.txt) |
| `STOP_TIMEOUT`        | `60`                         | Max sekund oczekiwania na zamknięcie w stop.sh |
| `JAVA_PACKAGE`        | `temurin-21-jre`            | Pakiet Javy z Adoptium instalowany przez update.sh |

Ważne: `SERVER_PATH` musi wskazywać na katalog **zamontowany w kontenerze**
z plikami serwera Minecraft (mody, `user_jvm_args.txt`, biblioteki NeoForge).
Nie są one częścią repo z `start.sh` - najprościej trzymać je w osobnym
woluminie Dockera, np.:

```bash
docker volume create mcserver_data
docker volume create persistant-data
```

i podpiąć oba do kontenera:

```bash
docker run --rm \
  -e REPO_URL="git@github.com:DixDox-Studio/fastFabricServerDeploy.git" \
  -e DEPLOY_KEY="$DEPLOY_KEY_B64" \
  -e SERVER_PATH=/data/mcserver \
  -e PERSISTENT_DATA_PATH=/persistent-data \
  -v repo_data:/app/repo \
  -v mcserver_data:/data/mcserver \
  -v persistant-data:/persistent-data \
  ghcr.io/4shage/repo-runner
```

**Świeży wolumin `mcserver_data` jest pusty** - `start.sh` i tak będzie się
wywalał (brak `user_jvm_args.txt` / bibliotek NeoForge), dopóki nie wgrasz do
niego plików serwera. Jeśli masz je już gdzieś na dysku (np. z poprzedniej
lokalizacji `/mnt/nvme/mcserver`), skopiuj je do wolumenu jednorazowym
kontenerem:

```bash
docker run --rm \
  -v mcserver_data:/data/mcserver \
  -v /ścieżka/do/starych/plików:/source:ro \
  alpine sh -c "cp -a /source/. /data/mcserver/"
```

Jeśli zaczynasz od zera, w tym miejscu musisz najpierw zainstalować/wgrać
NeoForge server (installer, `user_jvm_args.txt`, `eula.txt` itd.) do
`/data/mcserver` w tym samym wolumenie - dopiero wtedy `start.sh` odpali się
poprawnie.

### Trwałe dane: world i logs (`persistant-data`)

`mcserver_data` (mody, jary, biblioteki NeoForge) można w każdej chwili
przeinstalować od zera bez straty niczego istotnego. **World gracza i logi
nie mogą tak zniknąć**, dlatego `start.sh` trzyma je osobno, w wolumenie
`persistant-data`:

- przy każdym starcie tworzy w `PERSISTENT_DATA_PATH` (domyślnie
  `/persistent-data`) katalogi `world/` i `logs/`,
- jeśli w `SERVER_PATH` (`world/`, `logs/`) są jeszcze prawdziwe katalogi
  (nie symlinki) - jednorazowo przenosi ich zawartość do `persistant-data`,
- podmienia `SERVER_PATH/world` i `SERVER_PATH/logs` na symlinki wskazujące
  do wolumenu.

Dzięki temu nawet jeśli skasujesz i od nowa zbudujesz `mcserver_data` (np.
świeży installer NeoForge), world i logi przetrwają w `persistant-data` i
zostaną automatycznie podpięte przy następnym starcie. Nazwy katalogów
wewnątrz wolumenu można zmienić zmiennymi `WORLD_DIRNAME` / `LOGS_DIRNAME`,
gdyby Twój serwer używał innej nazwy save'u niż domyślne `world`.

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
