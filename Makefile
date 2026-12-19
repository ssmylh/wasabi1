.PHONY: build run test

SHELL := /bin/bash

CONTAINER_RUN = container run --rm \
	  --mount type=bind,source="$(CURDIR)",target=/usr/src/wasabi \
	  --workdir /usr/src/wasabi \
	  wasabi-dev

build:
	$(CONTAINER_RUN) cargo build --target x86_64-unknown-uefi

run: build
	scripts/launch_qemu.sh target/x86_64-unknown-uefi/debug/wasabi.efi

# Build test binaries in the container, then run each one in QEMU on the host.
test:
	set -o pipefail; $(CONTAINER_RUN) cargo test --target x86_64-unknown-uefi --no-run --message-format=json \
	  | grep -o '"executable":"[^"]*"' \
	  | sed -e 's|"executable":"/usr/src/wasabi/||' -e 's|"$$||' \
	  > target/test_executables.txt
	@for efi in $$(cat target/test_executables.txt); do \
	  echo "Running $$efi"; \
	  scripts/launch_qemu.sh "$$efi" || exit 1; \
	done
