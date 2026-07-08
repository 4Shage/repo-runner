#!/usr/bin/env bash
set -uo pipefail

SERVER_PATH="${SERVER_PATH:-/data/mcserver}"
SESSION_NAME="${SESSION_NAME:-mcserver}"
NEOFORGE_VERSION="${NEOFORGE_VERSION:-21.1.233}"
NEOFORGE_ARGS="$SERVER_PATH/libraries/net/neoforged/neoforge/$NEOFORGE_VERSION/unix_args.txt"

# Trwały wolumin na dane, które NIE mogą zniknąć przy reinstalacji/aktualizacji
# reszty SERVER_PATH: world (save gracza) i logs.
PERSISTENT_DATA_PATH="${PERSISTENT_DATA_PATH:-/persistent-data}"
WORLD_DIRNAME="${WORLD_DIRNAME:-world}"
LOGS_DIRNAME="${LOGS_DIRNAME:-logs}"

# Sprawdź, czy folder istnieje
if [ ! -d "$SERVER_PATH" ]; then
    echo "BŁĄD: Katalog $SERVER_PATH nie istnieje!"
    exit 1
fi

link_persistent_dir() {
    local name="$1"
    local persistent_target="$PERSISTENT_DATA_PATH/$name"
    local link_path="$SERVER_PATH/$name"

    mkdir -p "$persistent_target"

    # Jeśli w SERVER_PATH jest już prawdziwy katalog (nie symlink) - to pewnie
    # pierwsze uruchomienie z lokalnymi danymi; przenieś je jednorazowo do wolumenu.
    if [ -d "$link_path" ] && [ ! -L "$link_path" ]; then
        echo "Przenoszę istniejący $name/ do wolumenu persistant-data..."
        cp -a "$link_path/." "$persistent_target/" 2>/dev/null || true
        rm -rf "$link_path"
    fi

    ln -sfn "$persistent_target" "$link_path"
}

link_persistent_dir "$WORLD_DIRNAME"
link_persistent_dir "$LOGS_DIRNAME"

# Sprawdź, czy pliki args istnieją
if [ ! -f "$SERVER_PATH/user_jvm_args.txt" ]; then
    echo "BŁĄD: Brak pliku user_jvm_args.txt w $SERVER_PATH!"
    exit 1
fi

if [ ! -f "$NEOFORGE_ARGS" ]; then
    echo "BŁĄD: Brak pliku unix_args.txt NeoForge ($NEOFORGE_ARGS)!"
    exit 1
fi

# Jeśli sesja z jakiegoś powodu już działa (np. entrypoint uruchomiony ponownie
# bez czyszczenia) - nie startuj drugi raz, tylko przejdź do monitorowania
if screen -list 2>/dev/null | grep -q "\.${SESSION_NAME}"; then
    echo "Sesja $SESSION_NAME już działa, nie startuję ponownie - przechodzę do monitorowania."
else
    # Uruchomienie screena z NeoForge
    /usr/bin/screen -dmS "$SESSION_NAME" bash -c "
        cd '$SERVER_PATH' && \
        java @user_jvm_args.txt @'$NEOFORGE_ARGS' nogui
    "

    sleep 2
    if /usr/bin/screen -list | grep -q "\.${SESSION_NAME}"; then
        /usr/bin/screen -S "$SESSION_NAME" -X multiuser on
        /usr/bin/screen -S "$SESSION_NAME" -X acladd root
        echo "Serwer NeoForge wystartował w sesji screen: $SESSION_NAME"
    else
        echo "BŁĄD: Screen nie mógł wystartować. Sprawdź logi lub uprawnienia."
        exit 1
    fi
fi

# WAŻNE: kontener (entrypoint.sh) czeka na zakończenie tego procesu, żeby wiedzieć,
# że serwer padł/został zatrzymany. Dlatego start.sh musi zostać w foregroundzie
# i pilnować sesji screen, zamiast kończyć się od razu po jej uruchomieniu.
echo "Monitoruję sesję $SESSION_NAME..."
while /usr/bin/screen -list 2>/dev/null | grep -q "\.${SESSION_NAME}"; do
    sleep 2
done

echo "Sesja $SESSION_NAME zakończona - start.sh kończy działanie."
