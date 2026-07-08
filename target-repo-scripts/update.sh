#!/usr/bin/env bash
set -euo pipefail

# Ten skrypt jest uruchamiany przez entrypoint kontenera repo-runner
# PRZED każdym startem start.sh. Instaluje pakiety wymagane przez
# start.sh/stop.sh z tego repozytorium: screen + Java.
#
# Java pochodzi WYŁĄCZNIE z oficjalnego repozytorium Adoptium (Eclipse Temurin).
# Wersję można nadpisać zmienną JAVA_PACKAGE, np. JAVA_PACKAGE=temurin-17-jre.

JAVA_PACKAGE="${JAVA_PACKAGE:-temurin-21-jre}"

need_install=0
command -v screen >/dev/null 2>&1 || need_install=1
command -v java >/dev/null 2>&1 || need_install=1

if [ "$need_install" -eq 0 ]; then
    echo "[update.sh] screen i java już są dostępne w kontenerze - pomijam instalację."
    exit 0
fi

echo "[update.sh] Instaluję zależności: screen, $JAVA_PACKAGE (Adoptium/Temurin) ..."

if [ ! -f /etc/yum.repos.d/adoptium.repo ]; then
    cat <<'REPO' > /etc/yum.repos.d/adoptium.repo
[Adoptium]
name=Adoptium
baseurl=https://packages.adoptium.net/artifactory/rpm/fedora/$releasever/$basearch
enabled=1
gpgcheck=1
gpgkey=https://packages.adoptium.net/artifactory/api/gpg/key/public
REPO
fi

dnf install -y screen "$JAVA_PACKAGE"
dnf clean all

echo "[update.sh] Zależności zainstalowane."
java -version
