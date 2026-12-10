###########################################################################################################
#
# How to build:
#
# docker build -t arkcase/minio:.... .
#
# How to run: (Docker)
# docker compose -f docker-compose.yml up -d
#
#
###########################################################################################################

ARG FIPS=""
ARG PUBLIC_REGISTRY="public.ecr.aws"
ARG ARCH="amd64"
ARG OS="linux"
ARG VER="20251015172955.0.0"

ARG MINIO_VER="${VER}"
ARG MC_VER="20250813083541.0.0"

ARG GOVER="1.27"
ARG GOFIPS140_VER="v1.26.0"

ARG MINIO_SRC="https://github.com/ArkCase/minio"
ARG MC_SRC="https://github.com/ArkCase/mc"

ARG BUILDER_IMAGE="golang"
ARG BUILDER_VER="${GOVER}-alpine"
ARG BUILDER_IMG="${BUILDER_IMAGE}:${BUILDER_VER}"

ARG APP_USER="minio"
ARG APP_UID="33000"
ARG APP_GROUP="${APP_USER}"
ARG APP_GID="1000"

ARG BASE_REGISTRY="${PUBLIC_REGISTRY}"
ARG BASE_REPO="arkcase/base"
ARG BASE_VER="24.04"
ARG BASE_VER_PFX=""
ARG BASE_IMG="${BASE_REGISTRY}/${BASE_REPO}${FIPS}:${BASE_VER_PFX}${BASE_VER}"

FROM "${BUILDER_IMG}" AS builder

ARG FIPS
ARG GOVER
ARG GOFIPS140_VER
ARG MINIO_VER
ARG MINIO_SRC
ARG MC_VER
ARG MC_SRC

RUN apk --no-cache add git bash jq py3-yaml

ENV GO111MODULE="on"
ENV CGO_ENABLED="0"
ENV GOOS="linux"
ENV GOARCH="amd64"

# Build minio
RUN --mount=type=bind,target=/src,rw \
    if [ -n "${FIPS}" ] ; then \
        export GOFIPS140="${GOFIPS140_VER}" ; \
        echo "🔒 Building a FIPS-hardened Minio binary (GOFIPS140=${GOFIPS140})" ; \
    fi ; \
    export MINIO_RELEASE="RELEASE" && \
    VERSION="$(/src/version-to-date "${MINIO_VER}")" && \
    TAG="RELEASE.${VERSION}" && \
    BUILD_PATH="$(mktemp -d --tmpdir=/src)" && \
    cd "${BUILD_PATH}" && \
    git clone "${MINIO_SRC}" . --branch "${TAG}" && \
    export GOTOOLCHAIN="local" && \
    find . -name "go.mod"  -exec go mod  edit -go="${GOVER}" -toolchain=none '{}' ';' && \
    find . -name "go.work" -exec go work edit -go="${GOVER}" -toolchain=none '{}' ';' && \
    /src/apply-patches minio && \
    echo "Getting build flags" && \
    LDFLAGS="$(go run buildscripts/gen-ldflags.go "${VERSION}" 2>&1)" || { echo "${LDFLAGS}" ; exit 1 ; } && \
    go install -v -ldflags "${LDFLAGS}" && \
    mkdir -p /minio.extra && \
    cp -vf CREDITS LICENSE dockerscripts/docker-entrypoint.sh /minio.extra

# Build mc
RUN --mount=type=bind,target=/src,rw \
    if [ -n "${FIPS}" ]; then \
        export GOFIPS140="${GOFIPS140_VER}"; \
        echo "🔒 Building a FIPS-hardened MC binary (GOFIPS140=${GOFIPS140})"; \
    fi ; \
    VERSION="$(/src/version-to-date "${MC_VER}")" && \
    TAG="RELEASE.${VERSION}" && \
    BUILD_PATH="$(mktemp -d --tmpdir=/src)" && \
    cd "${BUILD_PATH}" && \
    git clone "${MC_SRC}" . --branch "${TAG}" && \
    export GOTOOLCHAIN="local" && \
    find . -name "go.mod"  -exec go mod  edit -go="${GOVER}" -toolchain=none '{}' ';' && \
    find . -name "go.work" -exec go work edit -go="${GOVER}" -toolchain=none '{}' ';' && \
    /src/apply-patches mcli && \
    LDFLAGS="$(go run buildscripts/gen-ldflags.go "${VERSION}" 2>&1)" || { echo "${LDFLAGS}" ; exit 1 ; } && \
    go install -v -ldflags "${LDFLAGS}"

ARG BASE_IMG

# Final Image
FROM "${BASE_IMG}"

ARG ARCH
ARG OS
ARG VER
ARG MINIO_SRC
ARG MC_SRC
ARG APP_USER
ARG APP_UID
ARG APP_GROUP
ARG APP_GID

LABEL ORG="ArkCase LLC" \
      MAINTAINER="Armedia Devops Team <devops@armedia.com>" \
      APP="MinIO Server" \
      VERSION="${VER}"

ENV HOME="/app/${APP_USER}"

RUN --mount=type=bind,target=/src \
    --mount=type=bind,from=builder,target=/minio \
    groupadd -g "${APP_GID}" "${APP_GROUP}" && \
    useradd -u "${APP_UID}" -g "${APP_GROUP}" -G "${ACM_GROUP}" --create-home -d "${HOME}" "${APP_USER}" && \
    chown -R "${APP_UID}:${APP_GID}" "${HOME}" && \
    chmod -R g-w,o-rwx "${HOME}" && \
    install -o root -g root -m 0755 -t /usr/local/bin /minio/go/bin/mc /minio/go/bin/minio && \
    ln /usr/local/bin/mc /usr/local/bin/mcli && \
    ln /usr/local/bin/minio /usr/local/bin/mc /usr/local/bin/mcli /usr/bin && \
    install -o root -g root -m 0444 -t / /minio/minio.extra/LICENSE /minio/minio.extra/CREDITS && \
    install -o root -g root -m 0755 /minio/minio.extra/docker-entrypoint.sh /usr/local/bin/legacy.docker-entrypoint.sh && \
    install -o root -g root -m 0755 /src/entrypoint /usr/local/bin && \
    chown -R "${APP_USER}:${APP_GROUP}" "${TEMP_DIR}" && \
    chmod -R u=rwX,g=rX,o= "${TEMP_DIR}" && \
    chown "${APP_USER}:${APP_GROUP}" "${LOGS_DIR}" && \
    chmod u=rwx,g=rx,o= "${LOGS_DIR}"

USER "${APP_USER}"
