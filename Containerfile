FROM docker.io/library/alpine:3.21 AS builder
RUN apk add --no-cache rust cargo linux-virt busybox-static cpio gzip

WORKDIR /app
COPY Cargo.toml ./
COPY src ./src
RUN RUSTFLAGS="-C target-feature=+crt-static" cargo build --release

# 組裝純記憶體 initramfs（僅含 /init = mycoant-init 與靜態 busybox）
RUN mkdir -p /rootfs/bin /rootfs/proc /rootfs/sys /rootfs/dev && \
    cp /app/target/release/mycoant-init /rootfs/init && \
    chmod +x /rootfs/init && \
    cp /bin/busybox.static /rootfs/bin/busybox && \
    chmod +x /rootfs/bin/busybox && \
    cd /rootfs && find . -print0 | cpio --null -ov --format=newc | gzip -9 > /initramfs.cpio.gz

FROM scratch AS export
COPY --from=builder /boot/vmlinuz-virt /vmlinuz
COPY --from=builder /initramfs.cpio.gz /initramfs.cpio.gz

LABEL app.owner="felix"
LABEL app.project="mycoant"
LABEL app.role="shared-infra"
LABEL app.retention="keep"
