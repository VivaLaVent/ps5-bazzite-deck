# The PS5 kernel's build environment (kernel/build.sh builds it and runs builder/build.sh in it): Debian trixie's
# GCC, as ps5-linux-image's kernel builder used up to v3.5.12, with pahole 1.31 instead of trixie's 1.30, whose BTF
# Bazzite's LAVD scheduler (sched_ext) can't load, and rpm to package the result.
# fully qualified: Podman has no default registry
FROM docker.io/library/debian:trixie

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential bc bison flex kmod cpio gawk pkg-config \
    libdw-dev libelf-dev libssl-dev zlib1g-dev \
    python3 rsync zstd perl git ca-certificates xz-utils ccache rpm cmake \
    && rm -rf /var/lib/apt/lists/*
RUN git clone -q --depth 1 --branch v1.31 https://github.com/acmel/dwarves /tmp/dwarves \
 && cmake -S /tmp/dwarves -B /tmp/dwarves/build -DCMAKE_INSTALL_PREFIX=/usr -D__LIB=lib -DCMAKE_BUILD_TYPE=Release \
 && cmake --build /tmp/dwarves/build -j"$(nproc)" && cmake --install /tmp/dwarves/build && ldconfig && rm -rf /tmp/dwarves \
 && pahole --version | grep -qx v1.31

ENV ARCH=x86_64 PATH=/usr/lib/ccache:$PATH CCACHE_DIR=/ccache HOME=/tmp
RUN git config --system --add safe.directory '*'
