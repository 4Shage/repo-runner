#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${REPO_URL:?Musisz ustawić zmienną REPO_URL (np. git@github.com:user/repo.git)}"
REPO_BRANCH="${REPO_BRANCH:-main}"
REPO_DIR="${REPO_DIR:-/app/repo}"
DEPLOY_KEY_FILE="/run/secrets/deploy_key"   # opcjonalnie - docker secret / bind mount

SSH_DIR="$HOME/.ssh"
KEY_PATH="$SSH_DIR/id_ed25519"

setup_ssh() {
    mkdir -p "$SSH_DIR"
    chmod 700 "$SSH_DIR"

    if [ -f "$DEPLOY_KEY_FILE" ]; then
        # klucz podany jako zamontowany plik/sekret
        cp "$DEPLOY_KEY_FILE" "$KEY_PATH"
    elif [ -n "${DEPLOY_KEY:-}" ]; then
        if printf '%s' "$DEPLOY_KEY" | grep -q "PRIVATE KEY"; then
            # zmienna zawiera już czysty tekst klucza (nie base64)
            printf '%s\n' "$DEPLOY_KEY" > "$KEY_PATH"
        else
            # zakładamy, że to base64
            if ! printf '%s' "$DEPLOY_KEY" | base64 -d > "$KEY_PATH" 2>/dev/null; then
                echo "[entrypoint] BŁĄD: DEPLOY_KEY nie jest ani poprawnym base64, ani tekstem klucza" >&2
                exit 1
            fi
        fi
    else
        echo "[entrypoint] Brak DEPLOY_KEY / pliku z kluczem - zakładam repo publiczne"
        return
    fi

    # normalizacja: usuń ewentualne CR (Windows/PowerShell) i dopisz brakującą nową linię na końcu
    sed -i 's/\r$//' "$KEY_PATH"
    [ -n "$(tail -c1 "$KEY_PATH" 2>/dev/null)" ] && echo >> "$KEY_PATH"

    chmod 600 "$KEY_PATH"

    if ! ssh-keygen -y -f "$KEY_PATH" > /dev/null 2>&1; then
        echo "[entrypoint] BŁĄD: klucz w $KEY_PATH jest nieprawidłowy (uszkodzony format albo zła wartość DEPLOY_KEY)" >&2
        echo "[entrypoint] Sprawdź, czy DEPLOY_KEY to poprawny base64 z 'base64 -w0 deploy_key' (bez łamania linii / CRLF)" >&2
        exit 1
    fi

    ssh-keyscan -H github.com >> "$SSH_DIR/known_hosts" 2>/dev/null

    export GIT_SSH_COMMAND="ssh -i $KEY_PATH -o IdentitiesOnly=yes -o UserKnownHostsFile=$SSH_DIR/known_hosts"
}

run_stop_and_exit() {
    echo "[entrypoint] Zatrzymywanie - szukam stop.sh..."
    if [ -f "$REPO_DIR/stop.sh" ]; then
        (cd "$REPO_DIR" && bash stop.sh) || echo "[entrypoint] stop.sh zwrócił błąd, ignoruję"
    else
        echo "[entrypoint] Brak stop.sh w repo, pomijam"
    fi

    if [ -n "${CHILD_PID:-}" ] && kill -0 "$CHILD_PID" 2>/dev/null; then
        kill "$CHILD_PID" 2>/dev/null || true
        wait "$CHILD_PID" 2>/dev/null || true
    fi

    exit 0
}

trap run_stop_and_exit SIGTERM SIGINT

setup_ssh

if [ -d "$REPO_DIR/.git" ]; then
    echo "[entrypoint] Repo już istnieje w $REPO_DIR - robię git pull ($REPO_BRANCH)..."
    cd "$REPO_DIR"
    git remote set-url origin "$REPO_URL"
    git fetch origin "$REPO_BRANCH"
    git checkout "$REPO_BRANCH"
    git reset --hard "origin/$REPO_BRANCH"
else
    echo "[entrypoint] Klonuję $REPO_URL (branch: $REPO_BRANCH) do $REPO_DIR..."
    # REPO_DIR to zamontowany wolumen - nie da się usunąć samego katalogu,
    # więc czyścimy tylko jego zawartość (wraz z plikami ukrytymi)
    mkdir -p "$REPO_DIR"
    find "$REPO_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    git clone --branch "$REPO_BRANCH" "$REPO_URL" "$REPO_DIR"
    cd "$REPO_DIR"
fi

if [ ! -f "$REPO_DIR/start.sh" ]; then
    echo "[entrypoint] BŁĄD: brak start.sh w repozytorium" >&2
    exit 1
fi

if [ -f "$REPO_DIR/update.sh" ]; then
    chmod +x "$REPO_DIR/update.sh"
    echo "[entrypoint] Uruchamiam update.sh (instalacja/aktualizacja zależności)..."
    (cd "$REPO_DIR" && bash update.sh)
else
    echo "[entrypoint] Brak update.sh w repo, pomijam instalację zależności"
fi

chmod +x "$REPO_DIR/start.sh"
[ -f "$REPO_DIR/stop.sh" ] && chmod +x "$REPO_DIR/stop.sh"

echo "[entrypoint] Uruchamiam start.sh..."
cd "$REPO_DIR"
bash start.sh &
CHILD_PID=$!

wait "$CHILD_PID"
run_stop_and_exit
