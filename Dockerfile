# Toolchain only. CI runs every job inside this stage, tagged with a hash of
# this file and pushed to ghcr.io/<repo>/base, so jobs reuse it until the
# Dockerfile changes.
FROM erlang:24.3.3 AS base
ENV DEBIAN_FRONTEND=noninteractive

# erlang:24.3.3 is Debian 11 (bullseye), which is EOL: its security pool is gone
# from security.debian.org, so install from the Debian archive instead.
RUN printf '%s\n' \
        'deb http://archive.debian.org/debian bullseye main' \
        'deb http://archive.debian.org/debian-security bullseye-security main' \
        'deb http://archive.debian.org/debian bullseye-updates main' \
        > /etc/apt/sources.list

RUN apt-get update && apt-get install -y -q \
        build-essential \
        bison \
        flex \
        git \
        gzip \
        autotools-dev \
        automake \
        libtool \
        pkg-config \
        cmake \
        libsodium-dev \
        iproute2 \
    && rm -rf /var/lib/apt/lists/*

# Pin RUSTUP_HOME and CARGO_HOME so they don't depend on $HOME,
# which GitHub Actions overrides to /github/home inside containers.
ENV RUSTUP_HOME="/root/.rustup"
ENV CARGO_HOME="/root/.cargo"
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
ENV PATH="/root/.cargo/bin:${PATH}"

ENV BUILD_WITHOUT_QUIC=1

FROM base AS builder

WORKDIR /opt/router

ARG BUILD_NET=mainnet

# Build app dependencies
COPY rebar3 rebar3
COPY rebar.config rebar.config
COPY rebar.lock rebar.lock
COPY config/grpc_gen.config config/grpc_gen.config
RUN ./rebar3 get-deps
RUN ./rebar3 as ${BUILD_NET} compile

# Build app
COPY Makefile Makefile
COPY c_src/ c_src/
COPY include/ include/
COPY src/ src/
COPY scripts/ scripts/
RUN make

# Build release
COPY config/ config/
COPY priv/genesis.${BUILD_NET} priv/genesis
RUN ./rebar3 as ${BUILD_NET} release

ENV PATH=$PATH:_build/${BUILD_NET}/rel/router/bin
RUN ln -s /opt/router/_build/${BUILD_NET}/rel /opt/router/_build/default/rel
RUN ln -s /opt/router/_build/default/rel/router/bin/router /opt/router-exec

# Test tree for `make docker-test`: the release above plus the test profile.
# Not used by CI, which runs the suites in the base stage.
FROM builder AS test

COPY test/ test/
RUN ./rebar3 as test compile

CMD ["make", "test"]

# Shipped image. Keeps the full build tree under /opt/router (same layout as
# before) so `make run`, /opt/router-exec and router.version stay where
# deployments expect them.
FROM builder AS runner

ARG ROUTER_VERSION
ENV ROUTER_VERSION=${ROUTER_VERSION:-unknown}
RUN echo ${ROUTER_VERSION} > router.version && cat router.version

CMD ["make", "run"]
