FROM debian:bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
        git \
        openssh-client \
        ca-certificates \
        bash \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/entrypoint.sh

ENV REPO_DIR=/app/repo
ENV REPO_BRANCH=main

# repo trzyma się w wolumenie, żeby przy restarcie kontenera
# robić git pull zamiast klonować od nowa
VOLUME ["/app/repo"]

ENTRYPOINT ["/app/entrypoint.sh"]
