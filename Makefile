.PHONY: build run

build:
	container run --rm \
	  --mount type=bind,source="$(CURDIR)",target=/usr/src/wasabi \
	  --workdir /usr/src/wasabi \
	  wasabi-dev \
	  cargo build --target x86_64-unknown-uefi

run: build
	mkdir -p mnt/EFI/BOOT
	cp target/x86_64-unknown-uefi/debug/wasabi.efi mnt/EFI/BOOT/BOOTX64.EFI
	qemu-system-x86_64 \
	  -m 4G \
	  -bios third_party/ovmf/RELEASEX64_OVMF.fd \
	  -drive format=raw,file=fat:rw:mnt \
	  -device isa-debug-exit,iobase=0xf4,iosize=0x01
