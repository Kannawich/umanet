# Builds h2load with HTTP/3 over QUIC draft-29 for the UMANet VM image
# (Ubuntu 24.04 noble). Use build.sh; it writes dist/h2load-faas-noble-x86_64.tar.gz.
#
# Two binaries are produced from the same sources:
#   bin/h2load      draft-29 + no stream padding (default for faas-quic)
#   bin/h2load-pad  draft-29 only, stream padding as upstream (for the padding check)
# Client Initial packets are padded to 1200 bytes by ngtcp2 in both.
# BASE_IMAGE: same official image, e.g. mirror.gcr.io/library/ubuntu:24.04
ARG BASE_IMAGE=ubuntu:24.04
FROM ${BASE_IMAGE}

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git build-essential gcc-14 g++-14 cmake perl pkg-config \
      autoconf automake libtool libev-dev libc-ares-dev zlib1g-dev patchelf file \
    && rm -rf /var/lib/apt/lists/*
ENV CC=gcc-14 CXX=g++-14

# Same commits as the build the earlier FaaS results were measured with.
ARG AWS_LC_COMMIT=f6acf748df0ea6157d55e640730b38d21a7751cd
ARG NGHTTP3_COMMIT=dbfc24286138cb0b6490160e7ca87fe1ce6722a0
ARG NGTCP2_COMMIT=f9e9ff01ad2c8116bc09de4f644b0028a61486a6
ARG NGHTTP2_COMMIT=a9a495931cd74d13cbd0845652d8712c58358dca

# fetch <repo url> <commit> <dir>: shallow checkout of one commit plus the
# submodules the build needs (mruby is skipped: h2load does not use it).
RUN printf '%s\n' '#!/bin/sh' 'set -eu' \
      'git init -q "$3" && cd "$3"' \
      'git remote add origin "$1" && git fetch -q --depth 1 origin "$2" && git checkout -q FETCH_HEAD' \
      'if [ -f .gitmodules ]; then' \
      '  for p in $(git config -f .gitmodules --get-regexp path | awk "{print \$2}" | grep -v mruby); do' \
      '    git submodule -q update --init "$p"; done; fi' \
      > /usr/local/bin/fetch && chmod +x /usr/local/bin/fetch

WORKDIR /src
COPY *.patch /patches/

RUN fetch https://github.com/aws/aws-lc "$AWS_LC_COMMIT" aws-lc \
 && cmake -S aws-lc -B aws-lc/build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DBUILD_TESTING=OFF -DBUILD_TOOL=OFF -DDISABLE_GO=ON \
      -DCMAKE_INSTALL_PREFIX=/opt/aws-lc -DCMAKE_INSTALL_LIBDIR=lib \
 && cmake --build aws-lc/build -j"$(nproc)" && cmake --install aws-lc/build

RUN fetch https://github.com/ngtcp2/nghttp3 "$NGHTTP3_COMMIT" nghttp3 && cd nghttp3 \
 && autoreconf -i && ./configure --prefix=/opt/nghttp3 --enable-lib-only --disable-shared \
 && make -j"$(nproc)" && make install

RUN fetch https://github.com/ngtcp2/ngtcp2 "$NGTCP2_COMMIT" ngtcp2 && cd ngtcp2 \
 && git apply /patches/ngtcp2-draft29.patch \
 && autoreconf -i && ./configure --prefix=/opt/ngtcp2 --enable-lib-only --disable-shared \
      --with-boringssl BORINGSSL_CFLAGS=-I/opt/aws-lc/include \
      BORINGSSL_LIBS="-L/opt/aws-lc/lib -lssl -lcrypto" \
 && make -j"$(nproc)" && make install

ENV PKG_CONFIG_PATH=/opt/aws-lc/lib/pkgconfig:/opt/nghttp3/lib/pkgconfig:/opt/ngtcp2/lib/pkgconfig
RUN fetch https://github.com/nghttp2/nghttp2 "$NGHTTP2_COMMIT" nghttp2 && cd nghttp2 \
 && git apply /patches/nghttp2-h2load-draft29.patch \
 && autoreconf -i && ./configure --enable-app --enable-http3 --disable-shared \
      --disable-hpack-tools --disable-examples --without-mruby --without-neverbleed \
      --without-libxml2 --without-jemalloc --without-systemd \
      OPENSSL_CFLAGS=-I/opt/aws-lc/include OPENSSL_LIBS="-L/opt/aws-lc/lib -lssl -lcrypto -lpthread" \
 && make -j"$(nproc)" -C lib && make -j"$(nproc)" -C third-party \
 && make -j"$(nproc)" -C src h2load \
 && mkdir -p /out/h2load-faas/bin && cp src/h2load /out/h2load-faas/bin/h2load-pad \
 && git apply /patches/nghttp2-h2load-no-stream-padding.patch \
 && make -j"$(nproc)" -C src h2load && cp src/h2load /out/h2load-faas/bin/h2load

# Bundle every shared library the VM image may lack next to the binaries, so
# the tarball runs on a stock noble cloud image without apt.
RUN set -eu; cd /out/h2load-faas; mkdir -p lib; \
    for b in bin/h2load bin/h2load-pad; do \
      file "$b" | grep -q 'ELF 64-bit' || { echo "$b is not an ELF binary"; exit 1; }; \
      ldd "$b" | awk '/=> \// {print $3}' \
        | grep -Ev '/(libc|libm|libdl|libpthread|librt|libstdc\+\+|libgcc_s|ld-linux[^/]*)\.so' \
        | xargs -r -I{} cp -Lnv {} lib/; \
      patchelf --set-rpath '$ORIGIN/../lib' "$b"; strip "$b"; \
    done; \
    printf 'aws-lc %s\nnghttp3 %s\nngtcp2 %s (+ngtcp2-draft29.patch)\nnghttp2 %s (+nghttp2-h2load-draft29.patch; bin/h2load also +nghttp2-h2load-no-stream-padding.patch)\n' \
      "$AWS_LC_COMMIT" "$NGHTTP3_COMMIT" "$NGTCP2_COMMIT" "$NGHTTP2_COMMIT" > VERSIONS; \
    ./bin/h2load --version && ./bin/h2load-pad --version; ls -la bin lib; \
    tar -C /out -czf /out/h2load-faas-noble-x86_64.tar.gz h2load-faas
