# wasabi 開発環境構築メモ

このメモは、macOS 上で「作って学ぶ OS の仕組み」を進めるための開発環境方針をまとめたものです。

方針は次の通りです。

- ビルド環境: Apple container 上の Debian/Rust 環境
- 実行環境: macOS ローカルにインストールした QEMU
- 目的: Debian 前提のビルド環境を再現しつつ、QEMU の実行は macOS 側でシンプルに扱う

## 全体像

```text
macOS
├─ Apple container
│  └─ Rust / cargo / clang / binutils などで OS イメージをビルド
└─ ローカル QEMU
   └─ ビルド成果物を起動して動作確認
```

QEMU をコンテナ内で起動することもできますが、macOS では Docker Desktop や Apple container の Linux 環境をさらに挟むことになります。画面表示、ネットワーク、仮想化支援、ファイル共有まわりが複雑になりやすいため、この構成では QEMU は macOS 側で直接動かします。

## 前提

macOS に以下が入っている前提です。

```bash
brew install qemu
```

確認します。

```bash
qemu-system-x86_64 --version
```

Apple container も使える状態にしておきます。

```bash
container --version
container system start
```

`container system start` は、Apple container の Linux 実行環境を起動するためのコマンドです。すでに起動済みの場合はそのままで問題ありません。

## 推奨 Dockerfile

QEMU はローカルで動かすため、コンテナイメージには QEMU を入れません。ビルドに必要なツールだけを入れます。

```Dockerfile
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
```

`COPY . .` を使ってイメージ内にソースを焼き込む方法もありますが、開発中はホストの作業ディレクトリをコンテナへマウントする方が編集とビルドの流れが楽です。

`build-essential` には GNU Make が含まれます。`nc` コマンドは Debian の `netcat-openbsd` パッケージで提供します。書籍の手順を進める中で `curl`、`wget`、`hexdump`、`ip`、`lspci` などが必要になった場合は、その時点で対応するパッケージを追加します。

## ディレクトリ構成例

```text
wasabi/
├─ Dockerfile
├─ DEVELOPMENT.md
├─ Cargo.toml
├─ Cargo.lock
└─ src/
```

まだプロジェクトファイルがない場合は、本の手順に沿って `Cargo.toml` や `src/` を作成していきます。

## コンテナイメージをビルドする

プロジェクトルートで実行します。

```bash
cd /Users/ssmylh/works/wasabi
container build -t wasabi-dev .
```

`Dockerfile` という名前で置いていれば、このコマンドでビルドできます。

## コンテナでビルド作業をする

作業ディレクトリをコンテナにマウントして、コンテナ内の `/usr/src/wasabi` で作業します。

```bash
cd /Users/ssmylh/works/wasabi
container run --rm -it \
  --mount type=bind,source="$PWD",target=/usr/src/wasabi \
  --workdir /usr/src/wasabi \
  wasabi-dev \
  bash
```

`--mount` 形式は bind マウントの指定が明示的で、Apple container でも読みやすく、推奨される書き方です。

もし `--mount` が使えない場合は、互換性のある `--volume` 形式も使えます。

```bash
container run --rm -it \
  --volume "$PWD:/usr/src/wasabi" \
  --workdir /usr/src/wasabi \
  wasabi-dev \
  bash
```

バージョン差異がある場合は、手元の Apple container で以下を確認します。

```bash
container run --help
```

コンテナ内に入ったら、通常の Rust/Cargo コマンドを実行します。

```bash
cargo build
cargo test
```

本の章に応じて、OS イメージを生成するコマンドが指定されている場合は、そのコマンドをコンテナ内で実行します。

## ローカル QEMU で起動する

コンテナ内で生成した成果物は、マウントしているホスト側のディレクトリにもそのまま出ます。コンテナを抜けたあと、macOS 側で QEMU を実行します。

例として、起動対象が `target/os.img` のようなディスクイメージであれば次のように実行します。

```bash
qemu-system-x86_64 \
  -drive format=raw,file=target/os.img \
  -serial stdio
```

起動対象がカーネルバイナリの場合は、本の指定に合わせて `-kernel` などを使います。

```bash
qemu-system-x86_64 \
  -kernel target/path/to/kernel \
  -serial stdio
```

実際のファイル名や QEMU オプションは章によって変わるため、本のコマンドを基準にしつつ、`qemu-system-x86_64` は macOS 側で実行します。

## 開発の流れ

基本的な流れは次の通りです。

1. VS Code でソースコードを編集する
2. Apple container 内でビルドする
3. 生成された OS イメージやバイナリを確認する
4. macOS ローカルの QEMU で起動する
5. ログやエラーを見て修正する

コマンド例です。

```bash
cd /Users/ssmylh/works/wasabi

container run --rm -it \
  --mount type=bind,source="$PWD",target=/usr/src/wasabi \
  --workdir /usr/src/wasabi \
  wasabi-dev \
  cargo build

qemu-system-x86_64 \
  -drive format=raw,file=target/os.img \
  -serial stdio
```

`target/os.img` は例です。実際には本の手順で生成されるファイル名に置き換えてください。

## よく使う確認コマンド

コンテナ内で Rust ツールチェーンを確認します。

```bash
rustc --version
cargo --version
cargo objdump --version
cargo size --version
make --version
clang --version
nc
```

macOS 側で QEMU を確認します。

```bash
qemu-system-x86_64 --version
qemu-system-x86_64 -machine help
```

生成物の種類を確認します。

```bash
file target/path/to/artifact
xxd target/path/to/artifact | head
```

## 注意点

### Apple Silicon Mac の場合

Apple Silicon Mac では、コンテナ内の Linux 環境が `aarch64` になる場合があります。

確認します。

```bash
uname -m
rustc -vV
```

自作 OS のターゲットが x86_64 の場合、ホスト CPU の種類と成果物のターゲットは別物として考えます。Rust 側では本の指定する target JSON や `x86_64-unknown-none` 系のターゲットに従ってビルドします。

QEMU は macOS 側で `qemu-system-x86_64` を使えば、Apple Silicon Mac 上でも x86_64 の仮想マシンをエミュレートできます。ただし、仮想化支援が効く構成よりは遅くなることがあります。

Apple container が `Rosetta is not installed` で起動に失敗する場合があります。そのときは、Apple container の設定で Rosetta を無効化する回避策を使うことがあります。

```toml
[build]
rosetta = false
```

この設定は、コンテナで x86_64 向けの成果物をビルドし、macOS 側の QEMU で実行するという構成において、起動時の互換性エラーを避けるための一時的な回避策として使います。

### コンテナ内で QEMU を動かさない

この構成では、コンテナ内に `qemu-system-x86` は入れません。QEMU をコンテナ内に入れると、トラブル時に以下の切り分けが難しくなります。

- コンテナの問題
- QEMU の問題
- 自作 OS の問題
- macOS 側の仮想化・表示・ファイル共有の問題

最初は、ビルドと実行を分けた方が原因を追いやすいです。

### Cargo の成果物が root 所有になる場合

コンテナ内でビルドすると、`target/` 配下のファイル所有者が root になることがあります。macOS のファイル共有では大きな問題にならないことも多いですが、削除や編集で困った場合は `target/` を作り直します。

```bash
rm -rf target
```

必要であれば、コンテナ実行時のユーザー指定や、Cargo の出力先を調整します。

## まず作るファイル

このメモの構成で進めるなら、最初に `Dockerfile` を作成します。

```bash
cd /Users/ssmylh/works/wasabi
code Dockerfile
```

中身は、このメモの「推奨 Dockerfile」を使います。その後、次の順番で確認します。

```bash
container system start
container build -t wasabi-dev .
container run --rm -it --mount type=bind,source="$PWD",target=/usr/src/wasabi --workdir /usr/src/wasabi wasabi-dev bash
```

コンテナ内で以下が通れば、ビルド環境の土台はできています。

```bash
rustc --version
cargo --version
cargo objdump --version
cargo size --version
```
