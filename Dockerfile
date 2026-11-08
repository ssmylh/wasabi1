FROM rust:slim

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        build-essential \
        clang \
        file \
        netcat-openbsd \
        xxd && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src/wasabi

RUN cargo install cargo-binutils --locked && \
    rustup component add llvm-tools-preview

# --rm で起動するたびにダウンロードしないよう、プロジェクト指定のRustを事前にインストールする。
COPY rust-toolchain.toml ./
RUN rustup show && \
    rustup component add llvm-tools-preview