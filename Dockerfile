FROM fedora:latest

RUN dnf install -y \
        git \
        openssh-clients \
        ca-certificates \
        bash \
    && dnf clean all

WORKDIR /app

COPY entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/entrypoint.sh

ENV REPO_DIR=/app/repo
ENV REPO_BRANCH=main

# repo trzyma się w wolumenie, żeby przy restarcie kontenera
# robić git pull zamiast klonować od nowa
VOLUME ["/app/repo"]

ENTRYPOINT ["/app/entrypoint.sh"]
