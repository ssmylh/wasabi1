# wasabi 開発環境メモ

このメモは、macOS 上で「作って学ぶ OS の仕組み」を進めるための開発環境をまとめたものです。

方針は次の通りです。

- ビルド環境: Apple container 上の Debian/Rust 環境（イメージ名 `wasabi-dev`）
- 実行環境: macOS ローカルにインストールした QEMU + OVMF（UEFI ファームウェア）
- 操作: `make build` / `make run` / `make test` でビルド・起動・テストを行う

## 全体像

```text
macOS
├─ Apple container (wasabi-dev)
│  └─ cargo で x86_64-unknown-uefi 向けの EFI アプリをビルド
└─ ローカル QEMU
   └─ OVMF で起動し、mnt/EFI/BOOT/BOOTX64.EFI として EFI を実行
```

ソースはホストのディレクトリをコンテナにバインドマウントしているため、コンテナ内でビルドした成果物（`target/` 配下）はそのまま macOS 側から参照できます。

QEMU はコンテナ内では動かさず、macOS 側で直接動かします。画面表示や仮想化、ファイル共有まわりの切り分けを簡単にするためです。

## 前提

macOS に QEMU と Apple container が入っている前提です。

```bash
brew install qemu
qemu-system-x86_64 --version

container --version
container system start
```

`container system start` は、Apple container の Linux 実行環境を起動するためのコマンドです。すでに起動済みの場合はそのままで問題ありません。

## ディレクトリ構成

```text
wasabi/
├─ .cargo/config.toml      # デフォルトターゲットを x86_64-unknown-uefi に設定
├─ Cargo.toml              # [[bin]] wasabi は test = false（テストは lib のみ）
├─ Cargo.lock
├─ rust-toolchain.toml     # nightly-2024-01-01、x86_64-unknown-uefi ターゲット
├─ Dockerfile              # ビルド用コンテナイメージ
├─ Makefile                # build / run / test
├─ scripts/
│  └─ launch_qemu.sh       # 指定した EFI を QEMU で起動し、終了コードを判定
├─ third_party/
│  └─ ovmf/RELEASEX64_OVMF.fd   # QEMU 用 UEFI ファームウェア
├─ src/
│  ├─ main.rs              # カーネル本体（efi_main）
│  ├─ lib.rs               # ライブラリ（テスト時は efi_main からテストを実行）
│  ├─ graphics.rs
│  ├─ qemu.rs              # exit_qemu（isa-debug-exit で QEMU を終了）
│  ├─ result.rs
│  ├─ test_runner.rs       # カスタムテストフレームワークのランナー（cfg(test)）
│  ├─ uefi.rs
│  └─ x86.rs               # hlt、I/O ポート書き込みなど
├─ mnt/                    # QEMU 起動時に生成する ESP（.gitignore 対象）
└─ target/                 # ビルド成果物（.gitignore 対象）
```

## Dockerfile

QEMU はローカルで動かすため、コンテナイメージには QEMU を入れず、ビルドに必要なツールだけを入れます。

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

# --rm で起動するたびにダウンロードしないよう、プロジェクト指定のRustを事前にインストールする。
COPY rust-toolchain.toml ./
RUN rustup show && \
    rustup component add llvm-tools-preview
```

`rust-toolchain.toml` をイメージに含めて `rustup show` しておくことで、プロジェクト指定の nightly ツールチェーンと `x86_64-unknown-uefi` ターゲットがイメージに入ります。`rust-toolchain.toml` を変更した場合はイメージを再ビルドしてください。

ソースはイメージに焼き込まず、実行時にマウントします。

## コンテナイメージをビルドする

プロジェクトルートで実行します。

```bash
container build -t wasabi-dev .
```

## Makefile のターゲット

| コマンド | 実行場所 | 内容 |
|---|---|---|
| `make build` | コンテナ | `cargo build --target x86_64-unknown-uefi` |
| `make run` | コンテナ → macOS | `build` 後、`target/x86_64-unknown-uefi/debug/wasabi.efi` を `scripts/launch_qemu.sh` で起動 |
| `make test` | コンテナ → macOS | テスト用 EFI をコンテナでビルドし、macOS 側の QEMU で 1 つずつ実行 |

コンテナの起動は Makefile 内の `CONTAINER_RUN` にまとめています。

```make
CONTAINER_RUN = container run --rm \
	  --mount type=bind,source="$(CURDIR)",target=/usr/src/wasabi \
	  --workdir /usr/src/wasabi \
	  wasabi-dev
```

### scripts/launch_qemu.sh

引数で受け取った EFI ファイルを `mnt/EFI/BOOT/BOOTX64.EFI` にコピーし、OVMF で QEMU を起動します。

```bash
scripts/launch_qemu.sh target/x86_64-unknown-uefi/debug/wasabi.efi
```

QEMU には `-device isa-debug-exit,iobase=0xf4,iosize=0x01` を付けており、ゲストが I/O ポート `0xf4` に値 `v` を書き込むと、QEMU は終了コード `(v << 1) | 1` で終了します。スクリプトは終了コードを次のように判定します。

| QEMU の終了コード | 意味 | スクリプトの結果 |
|---|---|---|
| 0 | ウィンドウを閉じるなど通常終了 | 成功（exit 0） |
| 3 | `exit_qemu(QemuExitCode::Success)`（値 1） | `PASS` を表示して成功 |
| 5 など | `exit_qemu(QemuExitCode::Fail)`（値 2）など | `FAIL: QEMU returned N` を表示して失敗（exit 1） |

## テストの仕組み（make test）

この構成では `cargo` がコンテナ内で動くため、`cargo test` からそのまま QEMU を起動することはできません（コンテナ内に QEMU が無いため）。そこで、ビルドと実行を次の 2 段階に分けています。

1. **コンテナ内**: `cargo test --no-run --message-format=json` でテスト用 EFI をビルドだけする
2. **macOS 側**: JSON からテスト用 EFI のパスを取り出し、`scripts/launch_qemu.sh` で 1 つずつ実行する

`cargo` の JSON 出力のうち、テスト用バイナリの行にだけ `"executable"` に文字列のパスが入ります（通常の rlib は `"executable": null`）。

```json
{"reason":"compiler-artifact", ..., "profile":{"test":true, ...},
 "executable":"/usr/src/wasabi/target/x86_64-unknown-uefi/debug/deps/wasabi-<hash>.efi"}
```

Makefile ではこれを `grep` で抜き出し、`sed` でコンテナ内のパス `/usr/src/wasabi/` を取り除いて相対パスにしたうえで `target/test_executables.txt` に保存し、`for` ループで実行します。いずれかのテストが失敗した時点で `make test` は失敗します。また `set -o pipefail` により、コンテナ内のビルド失敗も検出します。

Rust 側の流れは次の通りです。

- `Cargo.toml` の `[[bin]] test = false` により、テスト対象は `lib.rs` のみ
- `lib.rs` で `custom_test_frameworks` を有効にし、`#[cfg(test)]` の `efi_main` から `run_unit_tests()` を呼ぶ
- `test_runner.rs` の `test_runner` が最後に `exit_qemu(QemuExitCode::Success)` を呼ぶ（終了コード 3 → PASS）
- テスト中の panic は `test_runner.rs` の `#[panic_handler]` が `exit_qemu(QemuExitCode::Fail)` を呼ぶ（終了コード 5 → FAIL）

## 開発の流れ

1. VS Code でソースコードを編集する
2. `make run` でビルドし、QEMU で起動して動作を確認する
3. `make test` でテストを実行する
4. ログやエラーを見て修正する

コンテナに入って直接作業したい場合は、次のコマンドでシェルを起動します。

```bash
container run --rm -it \
  --mount type=bind,source="$PWD",target=/usr/src/wasabi \
  --workdir /usr/src/wasabi \
  wasabi-dev \
  bash
```

## よく使う確認コマンド

コンテナ内で Rust ツールチェーンを確認します。

```bash
rustc --version
cargo --version
rustup target list --installed
cargo objdump --version
cargo size --version
```

macOS 側で QEMU を確認します。

```bash
qemu-system-x86_64 --version
```

生成物の種類を確認します。

```bash
file target/x86_64-unknown-uefi/debug/wasabi.efi
xxd target/x86_64-unknown-uefi/debug/wasabi.efi | head
```

## 注意点

### Apple Silicon Mac の場合

Apple Silicon Mac では、コンテナ内の Linux 環境が `aarch64` になる場合があります。ホスト CPU とビルドターゲットは別物で、Rust 側は `x86_64-unknown-uefi` 向けにクロスコンパイルします。

QEMU は macOS 側で `qemu-system-x86_64` を使えば、Apple Silicon Mac 上でも x86_64 の仮想マシンをエミュレートできます。ただし、仮想化支援が効く構成よりは遅くなることがあります。

Apple container が `Rosetta is not installed` で起動に失敗する場合は、Apple container の設定で Rosetta を無効化する回避策を使います。

```toml
[build]
rosetta = false
```

### Cargo の成果物が root 所有になる場合

コンテナ内でビルドすると、`target/` 配下のファイル所有者が root になることがあります。削除や編集で困った場合は `target/` を作り直します。

```bash
rm -rf target
```
