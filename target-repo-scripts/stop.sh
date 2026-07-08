#!/usr/bin/env bash

SESSION_NAME="${SESSION_NAME:-mcserver}"
STOP_TIMEOUT="${STOP_TIMEOUT:-60}"   # max sekund oczekiwania na zamknięcie serwera

# Jeśli sesji nie ma - traktuj jako "już zatrzymany", nie jako błąd
# (entrypoint kontenera i tak zawsze woła stop.sh przy zatrzymaniu)
if ! /usr/bin/screen -list 2>/dev/null | grep -q "\.${SESSION_NAME}"; then
    echo "Sesja screen '$SESSION_NAME' nie jest uruchomiona - nic do zatrzymania."
    exit 0
fi

echo "Wysyłam komendy zapisu i zatrzymania do $SESSION_NAME..."

# 1. Ostrzeżenie dla graczy
/usr/bin/screen -S "$SESSION_NAME" -X stuff "say Server shutting down in 5 seconds...^M"
sleep 5

# 2. Wymuszenie zapisu świata
/usr/bin/screen -S "$SESSION_NAME" -X stuff "save-all^M"
sleep 2

# 3. Zatrzymanie serwera
/usr/bin/screen -S "$SESSION_NAME" -X stuff "stop^M"

echo "Czekam na zakończenie serwera (max ${STOP_TIMEOUT}s)..."

waited=0
while /usr/bin/screen -list 2>/dev/null | grep -q "\.${SESSION_NAME}"; do
    sleep 1
    waited=$((waited + 1))
    if [ "$waited" -ge "$STOP_TIMEOUT" ]; then
        echo "Serwer nie zamknął się w ${STOP_TIMEOUT}s - wymuszam zamknięcie sesji screen."
        /usr/bin/screen -S "$SESSION_NAME" -X quit 2>/dev/null || true
        break
    fi
done

echo "Serwer zatrzymany."
