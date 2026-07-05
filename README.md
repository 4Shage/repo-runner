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
- `start.sh` - **wymagany**, uruchamia usługę (najlepiej w foregroundzie / blokująco)
- `stop.sh` - opcjonalny, wykonuje sprzątanie / graceful shutdown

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
