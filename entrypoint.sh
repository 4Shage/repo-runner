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
        # klucz podany jako zmienna środowiskowa, base64 albo czysty tekst
        if echo "$DEPLOY_KEY" | base64 -d > "$KEY_PATH" 2>/dev/null && [ -s "$KEY_PATH" ]; then
            :
        else
            printf '%s\n' "$DEPLOY_KEY" > "$KEY_PATH"
        fi
    else
        echo "[entrypoint] Brak DEPLOY_KEY / pliku z kluczem - zakładam repo publiczne"
        return
    fi

    chmod 600 "$KEY_PATH"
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
    mkdir -p "$REPO_DIR"
    find "$REPO_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    git clone --branch "$REPO_BRANCH" "$REPO_URL" "$REPO_DIR"
    cd "$REPO_DIR"
fi

if [ ! -f "$REPO_DIR/start.sh" ]; then
    echo "[entrypoint] BŁĄD: brak start.sh w repozytorium" >&2
    exit 1
fi

chmod +x "$REPO_DIR/start.sh"
[ -f "$REPO_DIR/stop.sh" ] && chmod +x "$REPO_DIR/stop.sh"

echo "[entrypoint] Uruchamiam start.sh..."
cd "$REPO_DIR"
bash start.sh &
CHILD_PID=$!

wait "$CHILD_PID"
run_stop_and_exit
