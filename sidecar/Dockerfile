# syntax=docker/dockerfile:1.6

FROM rust:1-alpine AS builder
# build-base = gcc/make/libc-dev; cmake+perl needed by aws-lc-sys (BoringSSL).
RUN apk add --no-cache build-base cmake perl ca-certificates
WORKDIR /app
COPY Cargo.toml ./
COPY Cargo.lock* ./
COPY src ./src
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/app/target \
    cargo build --release && \
    cp /app/target/release/cops-sidecar /cops-sidecar

FROM scratch
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=builder /cops-sidecar /sidecar
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
EXPOSE 8080
ENTRYPOINT ["/sidecar"]
