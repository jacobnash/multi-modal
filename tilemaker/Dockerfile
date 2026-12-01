# tilemaker 2.4.0, the version the map style (cyclo-bright-gl-style) was written for.
#
# tilemaker 3 changed its Lua interface and fails with
#   process-openmaptiles.lua: attempt to index local 'relation' (a nil value)
# and the Dockerfile of the v2.4.0 tag itself no longer builds, as its
# Debian 11 base image is past its end of life.
ARG IMAGE_DEBIAN_TILEMAKER=debian:bookworm-slim

FROM ${IMAGE_DEBIAN_TILEMAKER} AS src
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      build-essential \
      ca-certificates \
      cmake \
      git \
      liblua5.1-0 \
      liblua5.1-0-dev \
      libprotobuf-dev \
      libsqlite3-dev \
      protobuf-compiler \
      shapelib \
      libshp-dev \
      libboost-program-options-dev \
      libboost-filesystem-dev \
      libboost-system-dev \
      libboost-iostreams-dev \
      rapidjson-dev \
    && rm -rf /var/lib/apt/lists/*

ARG TILEMAKER_VERSION=v2.4.0
RUN git clone --depth 1 --branch "${TILEMAKER_VERSION}" https://github.com/systemed/tilemaker.git /tilemaker-src
WORKDIR /tilemaker-src/build
RUN cmake -DTILEMAKER_BUILD_STATIC=ON -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=g++ .. \
    && cmake --build . -j "$(nproc)" \
    && strip tilemaker

FROM ${IMAGE_DEBIAN_TILEMAKER}
WORKDIR /
COPY --from=src /tilemaker-src/build/tilemaker .
COPY --from=src /tilemaker-src/resources /resources
COPY --from=src /tilemaker-src/process.lua /tilemaker-src/config.json ./

ENTRYPOINT ["/tilemaker"]
