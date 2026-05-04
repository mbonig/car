FROM debian:bookworm-slim AS builder

ARG GODOT_VERSION=4.4
ARG GODOT_RELEASE=stable

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl unzip \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/godot.zip \
    "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-${GODOT_RELEASE}/Godot_v${GODOT_VERSION}-${GODOT_RELEASE}_linux.arm64.zip" \
 && unzip /tmp/godot.zip -d /opt \
 && mv "/opt/Godot_v${GODOT_VERSION}-${GODOT_RELEASE}_linux.arm64" /opt/godot \
 && chmod +x /opt/godot \
 && rm /tmp/godot.zip

WORKDIR /app
COPY . /app

# Pre-import resources so the runtime container doesn't need editor tooling.
RUN /opt/godot --headless --path /app --import || true

FROM debian:bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates libfontconfig1 libfreetype6 libx11-6 libxcursor1 libxi6 \
    libxinerama1 libxrandr2 libxrender1 libgl1 libasound2 \
 && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/godot /usr/local/bin/godot
COPY --from=builder /app /app

WORKDIR /app

ENV COPS_PORT=24565
ENV COPS_HEALTH_PORT=4434
EXPOSE 24565/udp
EXPOSE 4434/tcp

# COPS_MODE (lobby|game) is set by the ECS task definition; absent it, boot.gd
# falls back to monolithic --server mode, matching local dev.
CMD ["godot", "--headless", "--path", "/app", "--", "--server"]
