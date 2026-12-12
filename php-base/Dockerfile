# ============================================================================
# Cbox PHP Base Image - Debian (Trixie)
# ============================================================================
# LAYER 2: Single source of truth for all PHP extensions, Composer, Node, Cbox Init
# All other images (php-cli, php-fpm, php-fpm-nginx, php-swoole, etc.) extend this
#
# IMAGE TIERS:
# - slim:     Core PHP + database/cache/queue extensions - API/microservices
#             (opcache, pdo_mysql, pdo_pgsql, mysqli, pgsql, redis, apcu, msgpack,
#              zip, intl, bcmath, gd, exif, pcntl, sockets, bz2, gmp)
# - standard: + ImageMagick, Node.js, mongodb, soap, ldap, xsl,
#               calendar, gettext, shmop, sysvmsg, sysvsem, sysvshm - Most Laravel apps (DEFAULT)
# - chromium: + Chromium for Browsershot/Dusk (~800MB) - PDF generation, testing
#
# PARAMETERIZED: Build with --build-arg PHP_VERSION=8.2|8.3|8.4|8.5|8.6
# ============================================================================

# ============================================================================
# PHP Version (parameterized - pass via --build-arg)
# ============================================================================
ARG COMPOSER_VERSION=2.11.1
ARG NPM_VERSION=12.2.3
ARG NPM_TAR_VERSION=8.1.7
ARG NPM_TAR_INTEGRITY=sha512-3UV/00hTZUoslA2syKZQlFlQwxNwy40Qcy3YCKBV3dOCkhbseSsF3GtTRXoFAoJXFtfm7QrBM0nkfj0CQED+AQ==
ARG PLAYWRIGHT_VERSION=1.65.0
ARG PHP_VERSION=8.5

# ============================================================================
# Extension Versions (from versions.json - passed as build args by CI)
# ============================================================================
ARG REDIS_VERSION=6.3.0
ARG IMAGICK_VERSION=3.8.1
ARG APCU_VERSION=5.1.28
ARG MONGODB_VERSION=2.5.2
ARG MSGPACK_VERSION=3.0.1
ARG OPENTELEMETRY_VERSION=1.2.1
ARG TELEMETRY_NATIVE_VERSION=0.1.0
ARG XDEBUG_VERSION=3.5.3
ARG PCOV_VERSION=1.0.12
# SPX is not on PECL; pin the git tag for reproducible dev builds.
ARG SPX_VERSION=v0.4.22

# JS runtimes are installed via RUN (official tarball/zip), not `COPY --from`,
# because copying from an external image stage triggers a buildx blob-mount
# failure on our self-hosted runner (the layer gets dropped on push to ghcr).
ARG NODE_VERSION=22.23.4
ARG BUN_VERSION=1.3.14

# ============================================================================
# Cbox Init binary selection (multi-stage to avoid dead layers)
# Only the correct architecture binary is ever present in the final image.
# ============================================================================
FROM composer:${COMPOSER_VERSION} AS composer-bin

FROM scratch AS cbox-init-amd64
COPY cbox-init/binaries/cbox-init-linux-amd64 /cbox-init

FROM scratch AS cbox-init-arm64
COPY cbox-init/binaries/cbox-init-linux-arm64 /cbox-init

ARG TARGETARCH
FROM cbox-init-${TARGETARCH} AS cbox-init-bin

# ============================================================================
# Cbox FPM Exporter binary selection (same pattern as Cbox Init above)
# ============================================================================
FROM scratch AS fpm-exporter-amd64
COPY fpm-exporter/binaries/fpm-exporter-linux-amd64 /fpm-exporter

FROM scratch AS fpm-exporter-arm64
COPY fpm-exporter/binaries/fpm-exporter-linux-arm64 /fpm-exporter

FROM fpm-exporter-${TARGETARCH} AS fpm-exporter-bin

# ============================================================================
# SLIM BASE - Minimal dependencies, essential extensions only
# ============================================================================
ARG PHP_VERSION
FROM php:${PHP_VERSION}-cli-trixie AS slim-base

ARG PHP_VERSION

# Weekly cache refresh: referencing this arg invalidates every later layer in
# the stage chain once per ISO week, so scheduled security rebuilds install
# fresh apt packages instead of replaying cached layers. Found when the CVE
# gate caught a libssh2 fix already published in bookworm-security that a
# "fresh" build did not contain. CI passes the current ISO week; local builds
# default to a static value (fast rebuilds, bust manually with --build-arg).
ARG CACHE_REFRESH=local
# The bust layer IS the security-upgrade layer: parent images ship packages
# (php:*-trixie carries libssh2 via curl, for example) that our later
# `apt-get install <other things>` never touches - `install` does not upgrade
# unrelated already-installed packages. Upgrading here, keyed to the weekly
# bust, is what makes "rebuilt weekly with security patches" true for the
# parent's packages too, not only for the ones we install ourselves.
RUN echo "cache-refresh=${CACHE_REFRESH}" >/dev/null && \
    apt-get update && apt-get upgrade -y && rm -rf /var/lib/apt/lists/*

LABEL org.opencontainers.image.title="Cbox PHP Base ${PHP_VERSION} Debian"
LABEL org.opencontainers.image.description="Base PHP image with extensions, Composer, and Cbox Init"
LABEL org.opencontainers.image.vendor="Cbox"
LABEL org.opencontainers.image.source="https://github.com/cboxdk/php-baseimages"

# Re-declare ARGs after FROM (they don't persist)
ARG REDIS_VERSION
ARG APCU_VERSION
ARG MSGPACK_VERSION

# ============================================================================
# SLIM: System Dependencies (Runtime only - minimal set)
# ============================================================================
RUN apt-get update && apt-get install -y --no-install-recommends \
    # Essential tools
    bash curl wget git unzip procps openssh-client \
    # Cron for Laravel Scheduler
    cron \
    # Runtime libraries (minimal set for slim tier)
    # libwebpdemux2/libwebpmux3: PHP 8.6's bundled gd links them
    libpng16-16t64 libjpeg62-turbo libfreetype6 libwebp7 libwebpdemux2 libwebpmux3 \
    libpq5 libicu76 libzip5 \
    libxml2 \
    libbz2-1.0 libonig5 libreadline8t64 libgmp10 \
    && rm -rf /var/lib/apt/lists/*

# git 2.35+ refuses to operate on a repo owned by another UID ("dubious
# ownership") - which is the NORMAL situation for a bind-mounted app (host
# UID vs www-data). In a single-app container the protection defends
# nothing and it breaks Statamic git integration, composer VCS installs
# and every `git status` in the workdir. Trust all paths at build time:
# works identically in root, rootless and read-only-rootfs modes.
RUN git config --system --add safe.directory '*'

# ============================================================================
# SLIM: PHP Extensions (essential only)
# ============================================================================
RUN apt-get update && apt-get install -y --no-install-recommends \
    $PHPIZE_DEPS \
    libpng-dev libjpeg62-turbo-dev libfreetype6-dev libwebp-dev \
    libpq-dev libicu-dev libzip-dev \
    libbz2-dev libonig-dev libreadline-dev libgmp-dev \
    && rm -rf /var/lib/apt/lists/*

# Configure GD with WebP support (no AVIF in slim to keep size down)
RUN docker-php-ext-configure gd \
    --with-freetype \
    --with-jpeg \
    --with-webp

# Install core PHP extensions
ARG PHP_VERSION
RUN docker-php-ext-install -j$(nproc) \
    pdo_mysql pdo_pgsql mysqli pgsql \
    zip intl bcmath gd exif \
    pcntl sockets bz2 \
    gmp \
    && if echo "$PHP_VERSION" | grep -qvE '^8\.[5-9]|^[9]'; then \
        docker-php-ext-install opcache; \
    fi \
    # Up to 8.5 the official recipe compiles mbstring into PHP. The 8.6
    # recipe dropped --enable-mbstring (it existed only for pecl), so build
    # it as an extension wherever PHP itself does not have it.
    && if ! php -m | grep -qx mbstring; then \
        docker-php-ext-install -j$(nproc) mbstring; \
    fi

# Extensions via PIE, with PINNED versions.
#
# Was `pecl install`. The pecl binary does not exist in php:8.6 images
# (--with-pear dropped, PECL formally deprecated - docker-library/php#1682),
# and the PECL network service has a stated shelf life, so this path had to go
# whether or not 8.6 is added (#23).
#
# PIE enables what it installs, writing the SAME ini filename that
# docker-php-ext-enable produced - /usr/local/etc/php/conf.d/
# docker-php-ext-<name>.ini containing `extension=<name>`. That is load-bearing
# downstream: the standard tier MOVES docker-php-ext-opentelemetry.ini out of
# the scan dir, and the dev tier OVERWRITES the xdebug/spx/pcov ini files with
# its own. Verified on 8.5 before migrating, not assumed.
#
# The package names are NOT mechanical (pecl `redis` is PIE
# `phpredis/phpredis`); each was verified against Packagist.
#
# libtool is PIE's own build requirement, on top of $PHPIZE_DEPS - it shells
# out to libtoolize where pecl did not. PIE also needs unzip, but that is
# already a shipped RUNTIME tool from the slim-base block above, so it is
# neither installed nor purged here: purging it broke the Node/bun install in
# the standard tier, which tests/test-runtime-deps.sh exists to catch ("a tier
# must not drop a tool the tiers below it ship").
# GITHUB_TOKEN is a build SECRET, not an ARG: PIE resolves from Packagist but
# downloads the source from GitHub, and unauthenticated GitHub allows 60
# requests/hour PER IP. CI runners share IP ranges, so a wide matrix burns that
# in minutes and PIE fails with "Could not authenticate against github.com"
# (Composer's HTTP layer raising 401/403). It is probabilistic, which is the
# trap: run 39584014996 lost exactly one cell of 63 - dev-rootless 8.3 amd64 -
# while 8.3 arm64 and 8.4 amd64 installed the SAME mongodb package fine. One
# lost cell means its `merge` job skips and that tier's tag is never promoted,
# so at ~1.6% per job across ~97 jobs the chain is likelier to fail than not.
# required=false so a local build with no secret still works: PIE then runs
# unauthenticated, which is fine for one build at a time.

# Bind-mounted from the build context, not COPYed: a COPY is its own layer, so
# the 8.6 MB phar would ship in every image forever - deleting it in a later
# RUN cannot shrink a layer already written. The mount exists only while this
# RUN executes and leaves nothing behind.
# Mounted at / and not under /tmp: the cleanup below does `rm -rf /tmp/*`,
# which cannot remove an active mount ("Device or resource busy") and fails
# the build.
RUN --mount=type=bind,source=pie/binaries/pie.phar,target=/pie.phar \
    --mount=type=secret,id=github_token,required=false \
    if [ -s /run/secrets/github_token ]; then \
        GITHUB_TOKEN="$(cat /run/secrets/github_token)"; export GITHUB_TOKEN; \
    fi; \
    # PIE asks GitHub's API for release assets. The job's GITHUB_TOKEN shares one
    # hourly quota across every job in the repository, and a full matrix (or v1
    # and v2 building at once) spends it: "Could not authenticate against
    # github.com". Retry without the token, on this runner's own anonymous quota.
    pie() { php /pie.phar install "$@" && return 0; for i in 1 2; do echo "pie install $* failed; retry $i without the GitHub token"; sleep $((i * 10)); env -u GITHUB_TOKEN php /pie.phar install "$@" && return 0; done; return 1; }; \
    apt-get update && apt-get install -y --no-install-recommends libtool && \
    pie phpredis/phpredis:${REDIS_VERSION} && \
    pie apcu/apcu:${APCU_VERSION} && \
    pie msgpack/msgpack-php:${MSGPACK_VERSION} && \
    # NOT --auto-remove: this repo has a scar from it taking git, git-man and
    # patch along with an unrelated purge (see the dev tier). Name what goes.
    apt-get purge -y libtool && \
    rm -rf /var/lib/apt/lists/* /root/.pie /tmp/* /var/tmp/*

# cboxdk/telemetry-native: SHIPPED, AND NOT LOADED.
#
# The native half of cboxdk/laravel-telemetry - a statistical CPU profiler,
# native timing for connects and cURL, bounded runtime counters and a
# signal-safe crash recorder. laravel-telemetry keeps owning everything
# semantic; this only measures the runtime.
#
# Off by default because it is pre-1.0 and because it installs fatal-signal
# handlers: an image should not arm those on every application that happens
# to pull the tag. Its own FPM measurements put loading it inside the noise
# floor, so the gate here is about maturity, not about a measured tax - the
# opposite of why opentelemetry is gated. Same mechanism, different reason:
# the ini lives outside the default scan dir and the entrypoints append it
# when PHP_TELEMETRY_NATIVE=true.
#
# Built from source, not PECL - it is not published there. The two scan dirs
# are created unconditionally so the COPY --from stages downstream resolve on
# every PHP version, including the 8.2 images the extension does not support.
#
# The two asserts at the end are tripwires. A build that quietly produced a
# different version than the pin, or a .so that cannot load, has to fail here
# rather than at somebody else's 3am. `timer_backend` is the other one worth
# asserting: `thread-walltime` means configure's CPU-timer probe failed and
# profiles would silently measure wall time instead.
ARG TELEMETRY_NATIVE_VERSION
RUN set -eux; \
    mkdir -p /usr/local/etc/php/conf.d-telemetry /usr/local/etc/php/conf.d-telemetry-auto; \
    case "$PHP_VERSION" in \
        8.2*) echo "telemetry-native requires PHP 8.3+ - skipping on ${PHP_VERSION}"; exit 0 ;; \
    esac; \
    git clone --depth 1 --branch "v${TELEMETRY_NATIVE_VERSION}" \
        https://github.com/cboxdk/telemetry-native.git /usr/src/telemetry-native; \
    cd /usr/src/telemetry-native; \
    phpize; \
    ./configure --enable-cbox-telemetry; \
    make -j"$(nproc)"; \
    make install; \
    cd /; rm -rf /usr/src/telemetry-native; \
    printf 'extension=cbox_telemetry.so\n' \
        > /usr/local/etc/php/conf.d-telemetry/cbox-telemetry.ini; \
    printf 'cbox_telemetry.auto=1\n' \
        > /usr/local/etc/php/conf.d-telemetry-auto/cbox-telemetry-auto.ini; \
    built="$(php -d extension=cbox_telemetry.so -r 'echo cbox_telemetry_status()["version"];')"; \
    backend="$(php -d extension=cbox_telemetry.so -r 'echo cbox_telemetry_status()["timer_backend"];')"; \
    [ "$built" = "$TELEMETRY_NATIVE_VERSION" ] || { echo "telemetry-native: built $built, pinned $TELEMETRY_NATIVE_VERSION" >&2; exit 1; }; \
    [ "$backend" = "posix-thread-cputime" ] || { echo "telemetry-native: timer backend is '$backend', expected posix-thread-cputime" >&2; exit 1; }; \
    echo "telemetry-native ${built} built (${backend})"

# Cleanup build deps
RUN apt-get purge -y --auto-remove $PHPIZE_DEPS \
    libpng-dev libjpeg62-turbo-dev libfreetype6-dev libwebp-dev \
    libpq-dev libicu-dev libzip-dev \
    libbz2-dev libonig-dev libreadline-dev libgmp-dev && \
    rm -rf /tmp/* /var/tmp/* /var/lib/apt/lists/* \
    /usr/share/doc /usr/share/man /usr/share/locale/* \
    /root/.pearrc /root/.pear && \
    find /usr/local/lib/php/extensions -name '*.so' -exec strip --strip-all {} \; 2>/dev/null || true

# ============================================================================
# Composer
# ============================================================================
COPY --from=composer-bin /usr/bin/composer /usr/bin/composer

# ============================================================================
# Cbox Init (Process Manager)
# ============================================================================
# Version pinned in versions.json (single source of truth for CI and the
# download scripts). No ARG here: two doc-only version ARGs rotted stale
# within days and were removed rather than maintained.
COPY --from=cbox-init-bin /cbox-init /usr/local/bin/cbox-init

# Checksum verification happens in CI before build (see _build-image.yml)
# Here we just ensure the binary is executable and runs
RUN chmod +x /usr/local/bin/cbox-init && \
    /usr/local/bin/cbox-init --version

# ============================================================================
# Cbox FPM Exporter (PHP-FPM + Laravel Prometheus metrics on :9114)
# Supervised as a disabled-by-default process in php-fpm-nginx; its
# listen-queue and worker-saturation metrics are the horizontal-scaling
# signals. Checksums verified in CI against the pins in versions.json.
# ============================================================================
COPY --from=fpm-exporter-bin /fpm-exporter /usr/local/bin/fpm-exporter

RUN chmod +x /usr/local/bin/fpm-exporter && \
    /usr/local/bin/fpm-exporter version

# ============================================================================
# Base PHP Configuration
# ============================================================================
COPY php-base/common/php.ini /usr/local/etc/php/conf.d/99-cbox.ini

# open_basedir is set in php-fpm/Dockerfile, not here.
#
# It has to be: `php-fpm` does not build FROM this image, it COPIES artifacts out
# of it — and ENV is metadata, not a file. An `ENV PHP_OPEN_BASEDIR` here landed
# in php-base, which nothing runs, and never reached a single application.
# Measured, through a real request, after believing otherwise.

# ============================================================================
# Cbox Shared Libraries (entrypoint helpers, lifecycle checks)
# ============================================================================
RUN mkdir -p /usr/local/lib/cbox
COPY common/lib/entrypoint-lib.sh /usr/local/lib/cbox/
COPY common/lib/lifecycle-check.sh /usr/local/lib/cbox/
RUN chmod +x /usr/local/lib/cbox/*.sh

# ============================================================================
# Lifecycle State (set at build time via CI)
# ============================================================================
ARG CBOX_LIFECYCLE=stable
ARG CBOX_PHP_VERSION=${PHP_VERSION}
ARG CBOX_PHP_EOL=
ARG CBOX_REMOVAL_DATE=
ARG CBOX_PREVIEW_STATUS=

ENV CBOX_LIFECYCLE=${CBOX_LIFECYCLE} \
    CBOX_PHP_VERSION=${CBOX_PHP_VERSION} \
    CBOX_PHP_EOL=${CBOX_PHP_EOL} \
    CBOX_REMOVAL_DATE=${CBOX_REMOVAL_DATE} \
    CBOX_PREVIEW_STATUS=${CBOX_PREVIEW_STATUS}

# ============================================================================
# Working Directory Setup
# ============================================================================
RUN mkdir -p /var/www/html && \
    chown -R www-data:www-data /var/www && \
    # Upstream ships /var/www/html as 1777 (sticky + world-writable): any
    # process in the container can drop files beside the app, and with the
    # kernel's protected_symlinks a root-created symlink in such a directory
    # is unreadable by other UIDs - bizarre EACCES under arbitrary-UID runs
    # (docker-library/php#1556). Owned by www-data, 0755 is the right mode.
    chmod 0755 /var/www/html

WORKDIR /var/www/html

# ============================================================================
# STANDARD BASE - Add ImageMagick, Node.js (DEFAULT)
# ============================================================================
FROM slim-base AS standard-base

# Re-declare ARGs
ARG IMAGICK_VERSION
ARG VIPS_VERSION
ARG MONGODB_VERSION
ARG OPENTELEMETRY_VERSION
ARG NODE_VERSION
ARG BUN_VERSION

# JS runtimes: Node.js (+ npm/npx) and Bun. Installed from official release
# artifacts via RUN (checksum-verified, arch-aware) rather than `COPY --from=`
# an external image — the latter is dropped on push by buildx on our runner.
RUN set -eux; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
        amd64) node_arch='x64';    bun_arch='x64' ;; \
        arm64) node_arch='arm64';  bun_arch='aarch64' ;; \
        *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    cd /tmp; \
    # --- Node.js (official binary tarball) ---
    curl -fsSLO "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${node_arch}.tar.gz"; \
    curl -fsSL  "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt" -o node-SHASUMS256.txt; \
    node_sum="$(grep " node-v${NODE_VERSION}-linux-${node_arch}.tar.gz\$" node-SHASUMS256.txt)"; \
    [ -n "$node_sum" ] || { echo "no checksum found for node asset" >&2; exit 1; }; \
    echo "$node_sum" | sha256sum -c -; \
    tar -xzf "node-v${NODE_VERSION}-linux-${node_arch}.tar.gz" -C /usr/local --strip-components=1 --no-same-owner \
        --exclude='*/CHANGELOG.md' --exclude='*/LICENSE' --exclude='*/README.md'; \
    # --- Bun (official release zip) ---
    curl -fsSLO "https://github.com/oven-sh/bun/releases/download/bun-v${BUN_VERSION}/bun-linux-${bun_arch}.zip"; \
    curl -fsSL  "https://github.com/oven-sh/bun/releases/download/bun-v${BUN_VERSION}/SHASUMS256.txt" -o bun-SHASUMS256.txt; \
    bun_sum="$(grep " bun-linux-${bun_arch}.zip\$" bun-SHASUMS256.txt)"; \
    [ -n "$bun_sum" ] || { echo "no checksum found for bun asset" >&2; exit 1; }; \
    echo "$bun_sum" | sha256sum -c -; \
    unzip -q "bun-linux-${bun_arch}.zip"; \
    install -m 0755 "bun-linux-${bun_arch}/bun" /usr/local/bin/bun; \
    ln -sf /usr/local/bin/bun /usr/local/bin/bunx; \
    # --- cleanup + smoke test ---
    rm -rf /tmp/node-v* /tmp/node-SHASUMS256.txt /tmp/bun-linux-* /tmp/bun-SHASUMS256.txt; \
    node --version; npm --version; npx --version; bun --version

# ============================================================================
# STANDARD: Additional runtime deps + ImageMagick extension
# ============================================================================
RUN apt-get update && apt-get install -y --no-install-recommends \
    # AVIF support
    libavif16 \
    # ImageMagick runtime
    libmagickwand-7.q16-10 \
    # HEIC/HEIF support for ImageMagick
    libheif1 \
    # PDF support for ImageMagick (Ghostscript)
    ghostscript \
    # SVG support for ImageMagick
    librsvg2-bin \
    # Exiftool for image metadata
    libimage-exiftool-perl \
    # Netcat for health checks
    netcat-openbsd \
    # Runtime libs for extensions moved from slim (soap, xsl, ldap)
    libxslt1.1 libldap2 \
    && rm -rf /var/lib/apt/lists/*

# Install build deps for ImageMagick + moved extensions
RUN apt-get update && apt-get install -y --no-install-recommends \
    $PHPIZE_DEPS \
    libavif-dev libmagickwand-dev \
    libpng-dev libjpeg62-turbo-dev libfreetype6-dev libwebp-dev \
    libxml2-dev libxslt1-dev libldap2-dev libffi-dev \
    && rm -rf /var/lib/apt/lists/*

# Reconfigure GD with AVIF support
RUN docker-php-ext-configure gd \
    --with-freetype \
    --with-jpeg \
    --with-webp \
    --with-avif && \
    docker-php-ext-install -j$(nproc) gd

# Install extensions moved from slim tier (niche/enterprise)
RUN docker-php-ext-install -j$(nproc) \
    soap xsl ldap \
    calendar gettext shmop sysvmsg sysvsem sysvshm

# FFI: BUILT IN, AND OFF.
#
# Real applications need it — an H3 geospatial binding, a libsodium wrapper, any
# library that exists in C and not in PHP — and without it they cannot even pass
# `composer install`'s platform check, let alone run. Compiling it in later is
# not something an application can do for itself.
#
# But FFI loads arbitrary shared libraries and calls into them, so an image that
# shipped it ENABLED would hand every request in every application on it a way
# out of PHP. `ffi.enable=preload` is upstream's own default and the right one:
# code loaded through `opcache.preload` may use FFI, ordinary request code may
# not.
#
# An application that needs it at request time overrides this the way any other
# ini is overridden — its own file in conf.d, sorted after `zz-`. That is
# deliberately a decision somebody makes in writing rather than a flag, and it
# is NOT wired to a `PHP_*` environment variable: those are generated by
# cbox-init, and claiming one that does not exist would be worse than the extra
# step.
RUN docker-php-ext-install -j$(nproc) ffi && \
    printf '[ffi]\nffi.enable=preload\n' > /usr/local/etc/php/conf.d/zz-ffi.ini

# Install ImageMagick, mongodb and opentelemetry via PIE
# opentelemetry: installed but NOT in the default scan dir. Loading it enables
# the Zend observer API, which taxes every PHP function call even with no OTel
# SDK installed - measured 2026-09-11 on dedicated EPYC (Hetzner ccx33):
# -18.5% rps on a Laravel app vs 0% on tight-loop code. The earlier claim that
# it was inert without the SDK was wrong. The entrypoints append conf.d-otel
# to PHP_INI_SCAN_DIR when PHP_OPENTELEMETRY=true (works on read-only fs).
# vips is GONE from this tier (#23). It was the one extension with no PIE
# package at all: not published on Packagist under any name, PECL-only, and
# its upstream repo has been untouched since 2024-10 with its newest git tag
# (v1.0.10) three releases behind what PECL serves. So it could not survive
# the pecl retirement by waiting, by migrating, or by building from a tag.
# GD and ImageMagick stay as the image's image-processing stack - which is
# what the e2e scenario already called them: "libvips is optional - GD and
# ImageMagick are the primary image libraries".
RUN --mount=type=bind,source=pie/binaries/pie.phar,target=/pie.phar \
    --mount=type=secret,id=github_token,required=false \
    if [ -s /run/secrets/github_token ]; then \
        GITHUB_TOKEN="$(cat /run/secrets/github_token)"; export GITHUB_TOKEN; \
    fi; \
    # PIE asks GitHub's API for release assets. The job's GITHUB_TOKEN shares one
    # hourly quota across every job in the repository, and a full matrix (or v1
    # and v2 building at once) spends it: "Could not authenticate against
    # github.com". Retry without the token, on this runner's own anonymous quota.
    pie() { php /pie.phar install "$@" && return 0; for i in 1 2; do echo "pie install $* failed; retry $i without the GitHub token"; sleep $((i * 10)); env -u GITHUB_TOKEN php /pie.phar install "$@" && return 0; done; return 1; }; \
    pie imagick/imagick:${IMAGICK_VERSION} && \
    # mongodb is PIE's one "pre-packaged-source" package: PIE finds the release
    # asset through GitHub's API, which CI runners keep hitting the limit of on
    # both quotas. Fall back to the same asset on github.com's release download
    # (not the API, not rate limited), built the way PIE builds it.
    { pie mongodb/mongodb-extension:${MONGODB_VERSION} || { \
        echo "mongodb: building ${MONGODB_VERSION} from the release download"; \
        d="$(mktemp -d)" && \
        curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors \
            "https://github.com/mongodb/mongo-php-driver/releases/download/${MONGODB_VERSION}/mongodb-${MONGODB_VERSION}.tgz" \
            | tar -xz -C "$d" && \
        (cd "$d/mongodb-${MONGODB_VERSION}" && phpize && ./configure --with-php-config="$(command -v php-config)" && make -j"$(nproc)" && make install) && \
        docker-php-ext-enable mongodb && rm -rf "$d"; }; } && \
    pie open-telemetry/ext-opentelemetry:${OPENTELEMETRY_VERSION} && \
    mkdir -p /usr/local/etc/php/conf.d-otel && \
    mv /usr/local/etc/php/conf.d/docker-php-ext-opentelemetry.ini /usr/local/etc/php/conf.d-otel/ && \
    rm -rf /root/.pie

# Cleanup build deps
RUN apt-get purge -y --auto-remove $PHPIZE_DEPS \
    libavif-dev libmagickwand-dev \
    libpng-dev libjpeg62-turbo-dev libfreetype6-dev libwebp-dev \
    libxml2-dev libxslt1-dev libldap2-dev libffi-dev && \
    rm -rf /tmp/* /var/tmp/* /var/lib/apt/lists/* \
    /root/.pearrc /root/.pear && \
    find /usr/local/lib/php/extensions -name '*.so' -exec strip --strip-all {} \; 2>/dev/null || true

# ImageMagick Security Policy (Debian uses ImageMagick-7)
COPY php-base/common/imagemagick-policy.xml /etc/ImageMagick-7/policy.xml

# Node 22 bundles npm 10, whose dependencies retain fixable HIGH CVEs. Pin
# npm separately; changing this tool must invalidate the full-build fingerprint.
ARG NPM_VERSION
RUN npm install --global "npm@${NPM_VERSION}" && npm cache clean --force

# npm 12 still bundles tar 7, whose HIGH CVEs are fixed only in tar 8, a new
# API npm does not call yet. Swap in tar 8 behind an adapter that gives npm the
# tar 7 calls it makes; install.sh proves pack, install, ci, diff and -g work
# and fails the build if not. Drop this when npm ships tar 8 itself.
ARG NPM_TAR_VERSION
ARG NPM_TAR_INTEGRITY
COPY php-base/common/npm-tar8 /tmp/npm-tar8
RUN sh /tmp/npm-tar8/install.sh "${NPM_TAR_VERSION}" "${NPM_TAR_INTEGRITY}" \
    && rm -rf /tmp/npm-tar8 && npm cache clean --force


# Trixie makes HEIC/AVIF encoders optional recommendations. Keep writes
# working under --no-install-recommends, as they did on Bookworm.
RUN apt-get update && apt-get install -y --no-install-recommends \
    libheif-plugin-aomenc libheif-plugin-x265 \
    && rm -rf /var/lib/apt/lists/*

# ============================================================================
# CHROMIUM BASE - Add Chromium for Browsershot/Dusk/Puppeteer
# ============================================================================
FROM standard-base AS chromium-base

# Chromium and dependencies for headless browser
RUN apt-get update && apt-get install -y --no-install-recommends \
    chromium \
    # chromium-driver: apt keeps it version-matched with chromium, which
    # makes Laravel Dusk zero-download (useChromedriver('/usr/bin/chromedriver')
    # + ChromeOptions setBinary('/usr/bin/chromium'))
    chromium-driver \
    # emoji/unicode fonts: without them Playwright/Puppeteer screenshot
    # assertions render tofu boxes where the host renders glyphs
    fonts-noto-color-emoji fonts-unifont fonts-freefont-ttf \
    fonts-liberation \
    libnss3 \
    libatk1.0-0t64 \
    libatk-bridge2.0-0t64 \
    libcups2t64 \
    libdrm2 \
    libxkbcommon0 \
    libxcomposite1 \
    libxdamage1 \
    libxrandr2 \
    libgbm1 \
    libasound2t64 \
    && rm -rf /var/lib/apt/lists/*

# Set Puppeteer to use installed Chromium
ENV PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true \
    PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium

# ── Pest v4 browser testing (Playwright) ────────────────────────────────
# pest-plugin-browser drives Playwright, and released versions CANNOT be
# pointed at the distro Chromium (no executablePath/channel option; watch
# pestphp/pest-plugin-browser#243). So the zero-download path is baking
# Playwright's own Chromium under a shared PLAYWRIGHT_BROWSERS_PATH. The
# version is pinned in versions.json, so its browser revision participates in
# the full-build fingerprint. Apps must use that Playwright version or install
# their own matching browser. OS-only patches preserve these browser bytes.
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright
ARG PLAYWRIGHT_VERSION
RUN npm install -g "playwright@${PLAYWRIGHT_VERSION}" \
    && playwright install chromium \
    && chmod -R a+rX /ms-playwright \
    && npm uninstall -g playwright \
    && npm cache clean --force

# ============================================================================
# DEV BASE - Chromium + Development tools (Xdebug, PCOV, SPX)
# ============================================================================
FROM chromium-base AS dev-base

ARG XDEBUG_VERSION
ARG PCOV_VERSION
# Re-declare so the global default (v0.4.22) is visible in this stage's RUN;
# without this SPX_VERSION expands empty and `git clone --branch ""` fails.
ARG SPX_VERSION

# Install dev extensions (Xdebug, PCOV, SPX)
#
# git is deliberately NOT in this install list and NOT in the purge below.
# It is a RUNTIME dependency of every tier, installed in slim-base - composer
# VCS installs, `git status` in a bind-mounted app, Statamic git integration.
# Naming it here re-marked it manually-installed and the cleanup then purged
# it, so the dev tier - the one tier that exists for CI and local work - was
# the only one shipping WITHOUT git. `--auto-remove` took git-man,
# liberror-perl and patch with it (cweagans/composer-patches needs patch).
# The SPX clone below uses the git that slim-base already installed.
RUN --mount=type=bind,source=pie/binaries/pie.phar,target=/pie.phar \
    --mount=type=secret,id=github_token,required=false \
    if [ -s /run/secrets/github_token ]; then \
        GITHUB_TOKEN="$(cat /run/secrets/github_token)"; export GITHUB_TOKEN; \
    fi; \
    # PIE asks GitHub's API for release assets. The job's GITHUB_TOKEN shares one
    # hourly quota across every job in the repository, and a full matrix (or v1
    # and v2 building at once) spends it: "Could not authenticate against
    # github.com". Retry without the token, on this runner's own anonymous quota.
    pie() { php /pie.phar install "$@" && return 0; for i in 1 2; do echo "pie install $* failed; retry $i without the GitHub token"; sleep $((i * 10)); env -u GITHUB_TOKEN php /pie.phar install "$@" && return 0; done; return 1; }; \
    apt-get update && apt-get install -y --no-install-recommends \
    $PHPIZE_DEPS zlib1g-dev libtool \
    && pie xdebug/xdebug:${XDEBUG_VERSION} \
    && pie pecl/pcov:${PCOV_VERSION} \
    && rm -rf /root/.pie \
    # SPX from GitHub (not on PECL) — pinned to a tag for reproducibility.
    # SPX_VERSION=none (versions.json extension_overrides) leaves it out: no
    # SPX release or master commit compiles on PHP 8.6 yet.
    && if [ "${SPX_VERSION}" != "none" ]; then \
        git clone --depth=1 --branch "${SPX_VERSION}" https://github.com/NoiseByNorthwest/php-spx.git /tmp/php-spx \
        && cd /tmp/php-spx \
        && phpize && ./configure && make && make install \
        && docker-php-ext-enable spx \
        && cd / && rm -rf /tmp/php-spx; \
    fi \
    # Cleanup
    && apt-get purge -y --auto-remove $PHPIZE_DEPS libtool \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Copy dev extension configurations
COPY php-base/common/xdebug.ini /usr/local/etc/php/conf.d/docker-php-ext-xdebug.ini
COPY php-base/common/spx.ini /usr/local/etc/php/conf.d/docker-php-ext-spx.ini
COPY php-base/common/pcov.ini /usr/local/etc/php/conf.d/docker-php-ext-pcov.ini
# An ini for an extension that was not built would warn on every PHP start.
RUN [ -f "$(php-config --extension-dir)/spx.so" ] || rm -f /usr/local/etc/php/conf.d/docker-php-ext-spx.ini

# ═══════════════════════════════════════════════════════════════════════════
# SLIM VARIANTS (root + rootless)
# ═══════════════════════════════════════════════════════════════════════════
FROM slim-base AS slim-root
ENV CBOX_ROOTLESS=false \
    CBOX_IMAGE_TIER=slim

FROM slim-base AS slim-rootless
RUN mkdir -p \
    /var/www/html /var/www/.composer /var/www/.npm \
    /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d && \
    chown -R www-data:www-data \
        /var/www /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d
ENV CBOX_ROOTLESS=true \
    CBOX_IMAGE_TIER=slim \
    HOME=/var/www
USER www-data
WORKDIR /var/www/html

# ═══════════════════════════════════════════════════════════════════════════
# STANDARD VARIANTS (root + rootless) - DEFAULT
# ═══════════════════════════════════════════════════════════════════════════
FROM standard-base AS root
ENV CBOX_ROOTLESS=false \
    CBOX_IMAGE_TIER=standard

FROM standard-base AS rootless
RUN mkdir -p \
    /var/www/html /var/www/.composer /var/www/.npm \
    /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d && \
    chown -R www-data:www-data \
        /var/www /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d
ENV CBOX_ROOTLESS=true \
    CBOX_IMAGE_TIER=standard \
    HOME=/var/www
USER www-data
WORKDIR /var/www/html

# ═══════════════════════════════════════════════════════════════════════════
# CHROMIUM VARIANTS (root + rootless)
# ═══════════════════════════════════════════════════════════════════════════
FROM chromium-base AS chromium-root
ENV CBOX_ROOTLESS=false \
    CBOX_IMAGE_TIER=chromium

FROM chromium-base AS chromium-rootless
RUN mkdir -p \
    /var/www/html /var/www/.composer /var/www/.npm \
    /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d && \
    chown -R www-data:www-data \
        /var/www /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d
ENV CBOX_ROOTLESS=true \
    CBOX_IMAGE_TIER=chromium \
    HOME=/var/www
USER www-data
WORKDIR /var/www/html

# ═══════════════════════════════════════════════════════════════════════════
# DEV VARIANTS (root + rootless) - Chromium + Xdebug, PCOV, SPX
# ═══════════════════════════════════════════════════════════════════════════
FROM dev-base AS dev-root
ENV CBOX_ROOTLESS=false \
    CBOX_IMAGE_TIER=dev

FROM dev-base AS dev-rootless
RUN mkdir -p \
    /var/www/html /var/www/.composer /var/www/.npm \
    /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d && \
    chown -R www-data:www-data \
        /var/www /var/lib/php/sessions /tmp/cbox /docker-entrypoint-init.d
ENV CBOX_ROOTLESS=true \
    CBOX_IMAGE_TIER=dev \
    HOME=/var/www
USER www-data
WORKDIR /var/www/html
