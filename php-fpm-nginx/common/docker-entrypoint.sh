#!/bin/bash
set -e

# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  Cbox Base Image - Docker Entrypoint                                    ║
# ║  Powered by Cbox Init (Process Manager)                                   ║
# ║  https://github.com/cboxdk/init                                      ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
# shellcheck shell=bash

###########################################
# Lifecycle Warning (deprecation/preview)
###########################################
LIFECYCLE_CHECK="/usr/local/lib/cbox/lifecycle-check.sh"
if [ -f "$LIFECYCLE_CHECK" ]; then
    # shellcheck source=/dev/null
    . "$LIFECYCLE_CHECK"
    cbox_lifecycle_check
fi

# Source shared library
LIB_PATH="${CBOX_LIB_PATH:-/usr/local/lib/cbox/entrypoint-lib.sh}"
if [ -f "$LIB_PATH" ]; then
    # shellcheck source=/dev/null
    . "$LIB_PATH"
else
    # Fallback: minimal functions if library not found
    log_info()  { echo "[INFO] $1"; }
    log_warn()  { echo "[WARN] $1"; }
    log_error() { echo "[ERROR] $1" >&2; }
    validate_boolean() {
        case "$1" in
            true|false|TRUE|FALSE|1|0|yes|no|YES|NO|"") return 0 ;;
            *) echo "WARNING: Invalid boolean value: $1" >&2; return 1 ;;
        esac
    }
    validate_numeric() {
        case "$1" in
            ''|*[!0-9]*) echo "ERROR: Value must be numeric: $1" >&2; return 1 ;;
            *) return 0 ;;
        esac
    }
    is_true() {
        case "$1" in
            true|TRUE|1|yes|YES) return 0 ;;
            *) return 1 ;;
        esac
    }
    is_rootless() {
        [ "${CBOX_ROOTLESS:-false}" = "true" ]
    }
fi

###########################################
# Signal Handling for Graceful Shutdown/Reload
###########################################
CBOX_INIT_PID=""
PHP_FPM_PID=""
NGINX_PID=""

cleanup() {
    log_info "Received shutdown signal, cleaning up..."
    # Forward signal to Cbox Init (it handles child processes)
    if [ -n "$CBOX_INIT_PID" ] && kill -0 "$CBOX_INIT_PID" 2>/dev/null; then
        kill -TERM "$CBOX_INIT_PID" 2>/dev/null
        wait "$CBOX_INIT_PID" 2>/dev/null
    fi
    # Fallback mode cleanup
    if [ -n "$PHP_FPM_PID" ] && kill -0 "$PHP_FPM_PID" 2>/dev/null; then
        kill -QUIT "$PHP_FPM_PID" 2>/dev/null
    fi
    if [ -n "$NGINX_PID" ] && kill -0 "$NGINX_PID" 2>/dev/null; then
        kill -QUIT "$NGINX_PID" 2>/dev/null
    fi
    exit 0
}

graceful_reload() {
    log_info "Received SIGHUP, reloading services..."
    if [ -n "$PHP_FPM_PID" ] && kill -0 "$PHP_FPM_PID" 2>/dev/null; then
        log_info "Reloading PHP-FPM..."
        kill -USR2 "$PHP_FPM_PID" 2>/dev/null
    fi
    if [ -n "$NGINX_PID" ] && kill -0 "$NGINX_PID" 2>/dev/null; then
        log_info "Reloading Nginx..."
        kill -HUP "$NGINX_PID" 2>/dev/null
    fi
    if [ -n "$CBOX_INIT_PID" ] && kill -0 "$CBOX_INIT_PID" 2>/dev/null; then
        log_info "Forwarding reload to Cbox Init..."
        kill -HUP "$CBOX_INIT_PID" 2>/dev/null
    fi
}

# Use POSIX signal names (without SIG prefix) for dash compatibility on Debian
trap cleanup TERM INT QUIT
trap graceful_reload HUP

###########################################
# Nginx-specific Validation
###########################################
sanitize_nginx_value() {
    echo "$1" | sed 's/[;{}$`\\]//g'
}

# PUID/PGID mapping: setup_user_permissions() in entrypoint-lib.sh. This file
# used to carry a private superset of it, which is exactly why php-fpm, php-cli
# and nginx silently ignored PUID/PGID (#44) - one implementation now, called
# by every image.

# Laravel .env decryption: uses laravel_decrypt_env() from entrypoint-lib.sh

###########################################
# Environment Variable Aliases (DX)
# NOTE: Extended version of map_laravel_env_vars() from entrypoint-lib.sh.
# This version adds validate_boolean() checks before each export to catch
# invalid user input early. The lib version trusts input without validation.
###########################################
###########################################
# PHP-FPM listen transport (unix socket vs TCP)
# PHP_FPM_LISTEN=unix (default) serves the nginx->FPM hop over a unix
# socket - measured +21% on the transport path with the cleanest tails
# (dedicated-EPYC rig, bench/cloud/results/2026-09-11). PHP_FPM_LISTEN=tcp
# restores the classic 127.0.0.1:9000 - the right choice when something
# outside the container scrapes or proxies FPM directly.
# PHP_FPM_SOCKET_PATH overrides the default socket location.
###########################################
setup_fpm_listen() {
    # unix is the default in THIS image (nginx and FPM share the container;
    # the hop never leaves it). Decided on dedicated-EPYC measurements
    # (2026-09-11, bench/cloud/results): socket +21% over plain tcp on the
    # transport path with the cleanest open-loop tail of any variant
    # (p99.9 4.6ms), Laravel equal, work/static unchanged. The earlier
    # laptop run that reversed this (tcp+keepalive 15.2k vs socket 13.3k)
    # did not transfer to cloud cores, where per-request connect cost
    # weighs 3x heavier. Keepalive stays opt-in: +9% more peak on micro,
    # but 742ms p99.9 recycling spikes - wrong tradeoff for a default.
    # Standalone php-fpm keeps tcp: remote FastCGI is its purpose.
    # Whether the operator chose explicitly matters to the read-only-rootfs
    # fallback below: a default can quietly degrade with the baked config
    # set, an explicit choice must be honored or refused loud.
    if [ -n "${PHP_FPM_LISTEN+x}" ]; then
        CBOX_FPM_LISTEN_EXPLICIT=true
    else
        CBOX_FPM_LISTEN_EXPLICIT=false
    fi
    local mode="${PHP_FPM_LISTEN:-unix}"
    export PHP_FPM_LISTEN="$mode"
    case "$mode" in
        tcp)
            export PHP_FPM_LISTEN_ADDR="9000"
            ;;
        unix)
            local sock="${PHP_FPM_SOCKET_PATH:-/run/php/php-fpm.sock}"
            local dir
            dir="$(dirname "$sock")"
            if ! mkdir -p "$dir" 2>/dev/null || ! [ -w "$dir" ]; then
                # Rootless without a writable /run: fall back to /tmp rather
                # than failing the boot over a directory.
                log_warn "Socket dir $dir not writable; using /tmp/php-fpm.sock"
                sock="/tmp/php-fpm.sock"
            fi
            if [ "$(id -u)" = "0" ]; then
                chown www-data:www-data "$(dirname "$sock")" 2>/dev/null || true
            fi
            export PHP_FPM_LISTEN_ADDR="$sock"
            export PHP_FPM_SOCKET_URI="unix://$sock"
            # nginx follows automatically unless the operator pinned it.
            export NGINX_FASTCGI_PASS="${NGINX_FASTCGI_PASS:-unix:$sock}"
            log_info "PHP-FPM listening on unix socket: $sock"
            ;;
        *)
            log_error "PHP_FPM_LISTEN must be 'tcp' or 'unix' (got: $mode)"
            exit 1
            ;;
    esac
}

map_env_aliases() {
    [ -n "$LARAVEL_HORIZON" ] && validate_boolean "$LARAVEL_HORIZON" && export CBOX_INIT_PROCESS_HORIZON_ENABLED="$LARAVEL_HORIZON"
    [ -n "$LARAVEL_REVERB" ] && validate_boolean "$LARAVEL_REVERB" && export CBOX_INIT_PROCESS_REVERB_ENABLED="$LARAVEL_REVERB"
    [ -n "$LARAVEL_SCHEDULER" ] && validate_boolean "$LARAVEL_SCHEDULER" && export CBOX_INIT_PROCESS_SCHEDULER_ENABLED="$LARAVEL_SCHEDULER"
    [ -n "$LARAVEL_QUEUE" ] && validate_boolean "$LARAVEL_QUEUE" && export CBOX_INIT_PROCESS_QUEUE_DEFAULT_ENABLED="$LARAVEL_QUEUE"
    [ -n "$LARAVEL_QUEUE_HIGH" ] && validate_boolean "$LARAVEL_QUEUE_HIGH" && export CBOX_INIT_PROCESS_QUEUE_HIGH_ENABLED="$LARAVEL_QUEUE_HIGH"
    [ -n "$CBOX_QUEUE_AUTOSCALER" ] && validate_boolean "$CBOX_QUEUE_AUTOSCALER" && export CBOX_INIT_PROCESS_AUTOSCALER_ENABLED="$CBOX_QUEUE_AUTOSCALER"
    # FPM metrics exporter (phpfpm_* + laravel_* on :9114) - the listen-queue
    # and worker-saturation metrics that drive horizontal scaling decisions.
    [ -n "$CBOX_FPM_EXPORTER" ] && validate_boolean "$CBOX_FPM_EXPORTER" && export CBOX_INIT_PROCESS_FPM_EXPORTER_ENABLED="$CBOX_FPM_EXPORTER"
    # Runtime PHP-FPM autotuning (embedded fpm-tune, cbox-init 3.1+). Short
    # spellings map onto cbox-init's native CBOX_INIT_GLOBAL_* overrides,
    # which win over the fpm_tune block in cbox-init.yaml.
    [ -n "$CBOX_FPM_TUNE" ] && validate_boolean "$CBOX_FPM_TUNE" && export CBOX_INIT_GLOBAL_FPM_TUNE_ENABLED="$CBOX_FPM_TUNE"
    [ -n "$CBOX_INIT_FPM_TUNE_ENABLED" ] && export CBOX_INIT_GLOBAL_FPM_TUNE_ENABLED="$CBOX_INIT_FPM_TUNE_ENABLED"
    [ -n "$CBOX_INIT_FPM_TUNE_MODE" ] && export CBOX_INIT_GLOBAL_FPM_TUNE_MODE="$CBOX_INIT_FPM_TUNE_MODE"
    [ -n "$CBOX_INIT_FPM_TUNE_INTERVAL" ] && export CBOX_INIT_GLOBAL_FPM_TUNE_INTERVAL="$CBOX_INIT_FPM_TUNE_INTERVAL"
    [ -n "$CBOX_INIT_FPM_TUNE_METRICS_ADDR" ] && export CBOX_INIT_GLOBAL_FPM_TUNE_METRICS_ADDR="$CBOX_INIT_FPM_TUNE_METRICS_ADDR"
    # Backward compatibility
    [ -n "$LARAVEL_SCHEDULER_ENABLED" ] && export CBOX_INIT_PROCESS_SCHEDULER_ENABLED="$LARAVEL_SCHEDULER_ENABLED"
    [ -n "$LARAVEL_AUTO_OPTIMIZE" ] && export LARAVEL_OPTIMIZE_ENABLED="$LARAVEL_AUTO_OPTIMIZE"
    [ -n "$LARAVEL_AUTO_MIGRATE" ] && export LARAVEL_MIGRATE_ENABLED="$LARAVEL_AUTO_MIGRATE"
    return 0
}

# PHP Version Auto-Detection (uses detect_php_version from entrypoint-lib.sh,
# falls back to inline detection if lib was not loaded)
if command -v detect_php_version >/dev/null 2>&1; then
    PHP_VERSION=$(detect_php_version)
elif command -v php >/dev/null 2>&1; then
    PHP_VERSION=$(php -r "echo PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;")
else
    PHP_VERSION="8.3"
fi

###########################################
# Runtime Configuration Generation
###########################################
generate_php_config() {
    local template="$1"
    local output="$2"
    [ -f "$template" ] && envsubst < "$template" > "$output" 2>/dev/null || true
}

# WHAT A CONSUMER NEEDS ON TOP, without restating what it does not own.
#
# A platform that mounts something else into the container — a sibling package a
# developer is editing, an extra data directory — has to widen open_basedir to
# reach it, and the only way to do that used to be to set the WHOLE list. So a
# consumer copied this image's default into its own source, and the copy went
# stale the first time the default changed: the paths system-metrics reads were
# added here and the consumer kept overriding them away.
#
# `PHP_OPEN_BASEDIR_EXTRA` is appended instead. One owner for the default, one
# place for the addition.
if [ -n "${PHP_OPEN_BASEDIR_EXTRA:-}" ]; then
    PHP_OPEN_BASEDIR="${PHP_OPEN_BASEDIR:-}${PHP_OPEN_BASEDIR:+:}${PHP_OPEN_BASEDIR_EXTRA}"
    export PHP_OPEN_BASEDIR
fi

apply_php_env_overrides() {
    local ini="/usr/local/etc/php/conf.d/zz-env-overrides.ini"
    local fpm="/usr/local/etc/php-fpm.d/zz-env-overrides.conf"
    local content=""

    # PHP ini overrides (zz- prefix ensures it loads last and wins)
    content="; Auto-generated from environment variables"
    [ -n "$PHP_MEMORY_LIMIT" ] && content="${content}\nmemory_limit = $PHP_MEMORY_LIMIT"
    [ -n "$PHP_MAX_EXECUTION_TIME" ] && content="${content}\nmax_execution_time = $PHP_MAX_EXECUTION_TIME"
    [ -n "$PHP_MAX_INPUT_TIME" ] && content="${content}\nmax_input_time = $PHP_MAX_INPUT_TIME"
    [ -n "$PHP_POST_MAX_SIZE" ] && content="${content}\npost_max_size = $PHP_POST_MAX_SIZE"
    [ -n "$PHP_UPLOAD_MAX_FILESIZE" ] && content="${content}\nupload_max_filesize = $PHP_UPLOAD_MAX_FILESIZE"
    [ -n "$PHP_MAX_FILE_UPLOADS" ] && content="${content}\nmax_file_uploads = $PHP_MAX_FILE_UPLOADS"
    [ -n "$PHP_MAX_INPUT_VARS" ] && content="${content}\nmax_input_vars = $PHP_MAX_INPUT_VARS"
    [ -n "$PHP_DATE_TIMEZONE" ] && content="${content}\ndate.timezone = $PHP_DATE_TIMEZONE"
    [ -n "$PHP_DISPLAY_ERRORS" ] && content="${content}\ndisplay_errors = $PHP_DISPLAY_ERRORS"
    [ -n "$PHP_DISPLAY_STARTUP_ERRORS" ] && content="${content}\ndisplay_startup_errors = $PHP_DISPLAY_STARTUP_ERRORS"
    [ -n "$PHP_ERROR_REPORTING" ] && content="${content}\nerror_reporting = $PHP_ERROR_REPORTING"
    [ -n "$PHP_LOG_ERRORS" ] && content="${content}\nlog_errors = $PHP_LOG_ERRORS"
    [ -n "$PHP_ERROR_LOG" ] && content="${content}\nerror_log = $PHP_ERROR_LOG"
    [ -n "$PHP_SESSION_COOKIE_SECURE" ] && content="${content}\nsession.cookie_secure = $PHP_SESSION_COOKIE_SECURE"
    [ -n "$PHP_REALPATH_CACHE_TTL" ] && content="${content}\nrealpath_cache_ttl = $PHP_REALPATH_CACHE_TTL"

    # opcache.preload - the ONLY supported way to use the FFI this image ships.
    #
    # php-base compiles FFI with `ffi.enable=preload`, which is upstream's own
    # default and the right one: preloaded code may call into C, request code
    # may not. But until now the image offered no way to preload anything, so
    # the sanctioned path was closed and FFI was effectively dead weight.
    #
    # preload is PHP_INI_SYSTEM and runs once at MINIT, which is why it belongs
    # in a file written before php-fpm starts rather than in a pool directive.
    #
    # A missing script is checked here on purpose. PHP's own failure is a
    # startup fatal that names the ini setting but not the fact that the path
    # does not exist, in a container that then crash-loops.
    if [ -n "${PHP_OPCACHE_PRELOAD:-}" ]; then
        if [ ! -f "$PHP_OPCACHE_PRELOAD" ]; then
            log_error "PHP_OPCACHE_PRELOAD is set to '$PHP_OPCACHE_PRELOAD' but that file does not exist."
            log_error "Preload runs at startup - fix the path or unset the variable."
            exit 1
        fi
        content="${content}\nopcache.preload = $PHP_OPCACHE_PRELOAD"
        # PHP refuses to preload as root without preload_user, and the message
        # it gives is about the ini, not about the container running as root.
        # Rootless images are already a non-root user, where the setting is
        # unnecessary and PHP ignores it.
        if ! is_rootless; then
            content="${content}\nopcache.preload_user = ${PHP_OPCACHE_PRELOAD_USER:-www-data}"
        elif [ -n "${PHP_OPCACHE_PRELOAD_USER:-}" ]; then
            content="${content}\nopcache.preload_user = $PHP_OPCACHE_PRELOAD_USER"
        fi
        log_info "OPcache preload enabled: $PHP_OPCACHE_PRELOAD"
    fi
    # NOT open_basedir. It belongs to the FPM pool alone — see below — and this
    # file is php.ini, which the CLI reads too. Composer lives at
    # /usr/bin/composer, artisan runs from a scheduler, a queue worker opens
    # files all over the image: restricting the CLI to the document root breaks
    # every one of them with "open_basedir restriction in effect", and the
    # symptom composer gives is a phar error that names no cause.
    #
    # The line was here before and was harmless only because nothing set the
    # variable. Giving the image a default woke it up, and the post-push smoke
    # test caught it on `composer --version`.
    [ -n "$PHP_OPCACHE_ENABLE" ] && content="${content}\nopcache.enable = $PHP_OPCACHE_ENABLE"
    [ -n "$PHP_OPCACHE_MEMORY_CONSUMPTION" ] && content="${content}\nopcache.memory_consumption = $PHP_OPCACHE_MEMORY_CONSUMPTION"
    [ -n "$PHP_OPCACHE_INTERNED_STRINGS_BUFFER" ] && content="${content}\nopcache.interned_strings_buffer = $PHP_OPCACHE_INTERNED_STRINGS_BUFFER"
    [ -n "$PHP_OPCACHE_MAX_ACCELERATED_FILES" ] && content="${content}\nopcache.max_accelerated_files = $PHP_OPCACHE_MAX_ACCELERATED_FILES"
    [ -n "$PHP_OPCACHE_REVALIDATE_FREQ" ] && content="${content}\nopcache.revalidate_freq = $PHP_OPCACHE_REVALIDATE_FREQ"
    [ -n "$PHP_OPCACHE_VALIDATE_TIMESTAMPS" ] && content="${content}\nopcache.validate_timestamps = $PHP_OPCACHE_VALIDATE_TIMESTAMPS"
    if [ -n "$PHP_OPCACHE_JIT" ]; then
        content="${content}\nopcache.jit = $PHP_OPCACHE_JIT"
        # Turning JIT off must ALSO zero the buffer. opcache.jit=off/disable alone
        # still allocates the RWX JIT arena at module init, which (a) wastes the
        # configured buffer and (b) leaves the process un-checkpointable — CRIU
        # cannot parasite-inject through JIT'd executable memory, so scale-to-zero
        # suspend/resume silently fails. Set jit=off to make a service snapshotable.
        case "$PHP_OPCACHE_JIT" in
            off | disable | 0) content="${content}\nopcache.jit_buffer_size = 0" ;;
        esac
    fi
    [ -n "$PHP_OPCACHE_JIT_BUFFER_SIZE" ] && content="${content}\nopcache.jit_buffer_size = $PHP_OPCACHE_JIT_BUFFER_SIZE"
    printf '%b\n' "$content" > "$ini" 2>/dev/null || log_warn "Could not write $ini (read-only rootfs? mount an emptyDir at /usr/local/etc/php/conf.d)"

    # PHP-FPM pool overrides
    content="; Auto-generated from environment variables\n[www]"
    [ -n "$PHP_FPM_PM" ] && content="${content}\npm = $PHP_FPM_PM"
    [ -n "$PHP_FPM_PM_MAX_CHILDREN" ] && content="${content}\npm.max_children = $PHP_FPM_PM_MAX_CHILDREN"
    [ -n "$PHP_FPM_PM_START_SERVERS" ] && content="${content}\npm.start_servers = $PHP_FPM_PM_START_SERVERS"
    [ -n "$PHP_FPM_PM_MIN_SPARE_SERVERS" ] && content="${content}\npm.min_spare_servers = $PHP_FPM_PM_MIN_SPARE_SERVERS"
    [ -n "$PHP_FPM_PM_MAX_SPARE_SERVERS" ] && content="${content}\npm.max_spare_servers = $PHP_FPM_PM_MAX_SPARE_SERVERS"
    [ -n "$PHP_FPM_PM_MAX_REQUESTS" ] && content="${content}\npm.max_requests = $PHP_FPM_PM_MAX_REQUESTS"
    [ -n "$PHP_FPM_REQUEST_TERMINATE_TIMEOUT" ] && content="${content}\nrequest_terminate_timeout = $PHP_FPM_REQUEST_TERMINATE_TIMEOUT"
    # memory_limit, max_execution_time, max_input_time, upload_max_filesize
    # and post_max_size are NOT written here. They used to be, as a second
    # php_admin_value after the one in the pool file, and PHP-FPM keeps the
    # first - so setting them did nothing. The pool file now expands them from
    # the environment (resolve_fpm_php_limits), one definition each.
    [ -n "$PHP_OPEN_BASEDIR" ] && content="${content}\nphp_admin_value[open_basedir] = $PHP_OPEN_BASEDIR"
    printf '%b\n' "$content" > "$fpm" 2>/dev/null || log_warn "Could not write $fpm (read-only rootfs? mount an emptyDir at /usr/local/etc/php-fpm.d)"
}

generate_runtime_configs() {
    # PHP environment variable overrides
    apply_php_env_overrides

    # PHP custom templates (user-provided). These images are source-built
    # (php:*-fpm), so config lives under /usr/local/etc/php — the Debian-style
    # /etc/php/${PHP_VERSION}/fpm path does not exist and was a silent no-op.
    generate_php_config "/usr/local/etc/php/conf.d/99-custom.ini.template" "/usr/local/etc/php/conf.d/99-custom.ini"

    # Nginx configuration
    if [ -f /etc/nginx/conf.d/default.conf.template ]; then
        # Set defaults (rootless uses unprivileged ports)
        if is_rootless; then
            : ${NGINX_HTTP_PORT:=8080}
            : ${NGINX_HTTPS_PORT:=8443}
        else
            : ${NGINX_HTTP_PORT:=80}
            : ${NGINX_HTTPS_PORT:=443}
        fi
        : ${NGINX_WEBROOT:=/var/www/html/public}
        : ${NGINX_INDEX:=index.php index.html}
        : ${NGINX_CLIENT_MAX_BODY_SIZE:=100M}
        : ${NGINX_CLIENT_BODY_TIMEOUT:=60s}
        : ${NGINX_CLIENT_HEADER_TIMEOUT:=60s}
        : ${NGINX_HEADER_X_FRAME_OPTIONS:=SAMEORIGIN}
        : ${NGINX_HEADER_X_CONTENT_TYPE_OPTIONS:=nosniff}
        # X-XSS-Protection removed - deprecated and can be exploited (see serversideup/docker-php#31)
        : ${NGINX_HEADER_X_XSS_PROTECTION:=}
        # CSP empty by default - too complex for one-size-fits-all (like ServerSideUp)
        # Users can set via NGINX_HEADER_CSP env var
        : ${NGINX_HEADER_CSP:=}
        : ${NGINX_HEADER_REFERRER_POLICY:=strict-origin-when-cross-origin}
        : ${NGINX_HEADER_COOP:=}
        : ${NGINX_HEADER_COEP:=}
        : ${NGINX_HEADER_CORP:=}
        : "${NGINX_HEADER_PERMISSIONS_POLICY:=accelerometer=(), camera=(), geolocation=(), gyroscope=(), magnetometer=(), microphone=(), payment=(), usb=()}"
        : ${NGINX_SERVER_TOKENS:=off}

        if [ "${NGINX_ACCESS_LOG:-}" = "false" ] || [ "${NGINX_ACCESS_LOG:-}" = "FALSE" ]; then
            NGINX_ACCESS_LOG="off"
        fi
        : ${NGINX_ACCESS_LOG:=/var/log/nginx/access.log}
        : ${NGINX_ERROR_LOG:=/var/log/nginx/error.log}
        : ${NGINX_ERROR_LOG_LEVEL:=warn}
        : ${NGINX_LOG_FORMAT:=combined}
        case "${NGINX_LOG_FORMAT}" in
            combined|combined_no_query|json) ;;
            *)
                log_warn "Unknown NGINX_LOG_FORMAT '${NGINX_LOG_FORMAT}' (valid: combined, combined_no_query, json) - using combined"
                NGINX_LOG_FORMAT="combined"
                ;;
        esac
        : ${NGINX_TRY_FILES:=/index.php?\$query_string}
        : ${NGINX_FASTCGI_PASS:=127.0.0.1:9000}
        : ${NGINX_FASTCGI_BUFFERS:=8 8k}
        : ${NGINX_FASTCGI_BUFFER_SIZE:=8k}
        : ${NGINX_FASTCGI_BUSY_BUFFERS_SIZE:=16k}
        : ${NGINX_FASTCGI_CONNECT_TIMEOUT:=60s}
        : ${NGINX_FASTCGI_SEND_TIMEOUT:=60s}
        : ${NGINX_FASTCGI_READ_TIMEOUT:=60s}
        # FastCGI connection reuse toward FPM. OPT-IN, deliberately: it is a
        # MICRO-REQUEST optimization, not a universal one. Measured at 2 CPUs:
        # +25-29% on sub-ms hello requests (tcp), but -12% on a real Laravel
        # app, actively worse over the unix socket, and the pool size
        # interacts with pm.max_requests worker recycling (8 pooled conns put
        # a recycle stall on every connection: CO-corrected p99 534ms; 32
        # conns -> 8.4ms). Enable for high-rps micro-APIs and CPU-throttled
        # runtimes; leave off for framework apps.
        : ${NGINX_FASTCGI_KEEP_CONN:=off}
        : ${NGINX_FASTCGI_KEEPALIVE:=32}
        if [ "${NGINX_FASTCGI_KEEP_CONN}" = "on" ] || [ "${NGINX_FASTCGI_KEEP_CONN}" = "true" ]; then
            NGINX_FASTCGI_KEEP_CONN=on
            NGINX_UPSTREAM_CONFIG="upstream cbox_fpm {\n    server ${NGINX_FASTCGI_PASS};\n    keepalive ${NGINX_FASTCGI_KEEPALIVE};\n}"
            NGINX_UPSTREAM_CONFIG=$(printf '%b' "$NGINX_UPSTREAM_CONFIG")
            NGINX_FASTCGI_PASS="cbox_fpm"
            log_info "FastCGI keepalive enabled: ${NGINX_FASTCGI_KEEPALIVE} pooled connections to FPM"
        else
            NGINX_FASTCGI_KEEP_CONN=off
            NGINX_UPSTREAM_CONFIG="# FastCGI keepalive disabled (set NGINX_FASTCGI_KEEP_CONN=on to pool connections)"
        fi
        export NGINX_FASTCGI_KEEP_CONN NGINX_UPSTREAM_CONFIG
        : ${NGINX_STATIC_EXPIRES:=1y}
        : ${NGINX_STATIC_CACHE_CONTROL:=public, immutable}
        : ${NGINX_STATIC_ACCESS_LOG:=off}
        : ${NGINX_GZIP:=on}
        : ${NGINX_GZIP_VARY:=on}
        : ${NGINX_GZIP_PROXIED:=any}
        : ${NGINX_GZIP_COMP_LEVEL:=6}
        : ${NGINX_GZIP_MIN_LENGTH:=1000}
        : ${NGINX_GZIP_TYPES:=text/plain text/css text/xml text/javascript application/json application/javascript application/xml application/xml+rss application/x-javascript image/svg+xml}
        : ${NGINX_GZIP_STATIC:=on}
        : ${NGINX_BROTLI:=on}
        : ${NGINX_BROTLI_COMP_LEVEL:=6}
        : ${NGINX_BROTLI_TYPES:=${NGINX_GZIP_TYPES}}
        : ${NGINX_BROTLI_STATIC:=on}
        : ${NGINX_OPEN_FILE_CACHE:=max=10000 inactive=20s}
        : ${NGINX_OPEN_FILE_CACHE_VALID:=30s}
        : ${NGINX_OPEN_FILE_CACHE_MIN_USES:=2}
        : ${NGINX_OPEN_FILE_CACHE_ERRORS:=on}

        # The root every fastcgi block hands PHP. $realpath_root by default:
        # for a web root with no symlinks it is the same string as
        # $document_root, and for a release-based deploy (/app/current ->
        # releases/<id>) it is the only correct one - otherwise PHP resolves
        # includes through the symlink and opcache (validate_timestamps=0 in
        # production) keeps serving the previous release until FPM is reloaded.
        # Forge and Envoyer templates have shipped $realpath_root for years.
        # NGINX_USE_REALPATH_ROOT=false restores $document_root.
        #
        # NOTE for release-based deploys: nginx's own open_file_cache can still
        # serve STATIC files (including a static page cache under public/) from
        # the previous release for up to NGINX_OPEN_FILE_CACHE_VALID (30s)
        # after a swap. Reload nginx after the swap - new workers start with an
        # empty cache - or set NGINX_OPEN_FILE_CACHE=off.
        : ${NGINX_USE_REALPATH_ROOT:=true}
        if is_true "${NGINX_USE_REALPATH_ROOT}"; then
            NGINX_SCRIPT_ROOT='$realpath_root'
        else
            NGINX_SCRIPT_ROOT='$document_root'
        fi
        export NGINX_SCRIPT_ROOT
        : ${NGINX_TRUSTED_PROXIES:=}
        : ${NGINX_REAL_IP_HEADER:=X-Forwarded-For}
        : ${NGINX_REAL_IP_RECURSIVE:=on}
        : ${NGINX_PROXY_PROTOCOL:=off}
        # When fronted by an L4 proxy that speaks PROXY protocol (HAProxy TCP mode,
        # AWS NLB, Fastly): accept it on the listen sockets and take the real client
        # IP from the PROXY header. Otherwise nginx would 400 on the PROXY preamble.
        if [ "${NGINX_PROXY_PROTOCOL}" = "on" ] || [ "${NGINX_PROXY_PROTOCOL}" = "true" ]; then
            NGINX_LISTEN_EXTRA="proxy_protocol"
            NGINX_REAL_IP_HEADER="proxy_protocol"
        else
            NGINX_LISTEN_EXTRA=""
        fi
        : ${MTLS_ENABLED:=false}
        : ${MTLS_CLIENT_CA_FILE:=/etc/ssl/certs/client-ca.crt}
        : ${MTLS_VERIFY_CLIENT:=optional}
        : ${MTLS_VERIFY_DEPTH:=2}

        export NGINX_HTTP_PORT NGINX_HTTPS_PORT NGINX_WEBROOT NGINX_INDEX
        export NGINX_CLIENT_MAX_BODY_SIZE NGINX_CLIENT_BODY_TIMEOUT NGINX_CLIENT_HEADER_TIMEOUT
        export NGINX_HEADER_X_FRAME_OPTIONS NGINX_HEADER_X_CONTENT_TYPE_OPTIONS NGINX_HEADER_X_XSS_PROTECTION NGINX_HEADER_CSP
        export NGINX_HEADER_REFERRER_POLICY NGINX_HEADER_COOP NGINX_HEADER_COEP NGINX_HEADER_CORP NGINX_HEADER_PERMISSIONS_POLICY
        export NGINX_SERVER_TOKENS NGINX_ACCESS_LOG NGINX_ERROR_LOG NGINX_ERROR_LOG_LEVEL NGINX_TRY_FILES
        export NGINX_FASTCGI_PASS NGINX_FASTCGI_BUFFERS NGINX_FASTCGI_BUFFER_SIZE NGINX_FASTCGI_BUSY_BUFFERS_SIZE
        export NGINX_FASTCGI_CONNECT_TIMEOUT NGINX_FASTCGI_SEND_TIMEOUT NGINX_FASTCGI_READ_TIMEOUT
        export NGINX_STATIC_EXPIRES NGINX_STATIC_CACHE_CONTROL NGINX_STATIC_ACCESS_LOG
        export NGINX_GZIP NGINX_GZIP_VARY NGINX_GZIP_PROXIED NGINX_GZIP_COMP_LEVEL NGINX_GZIP_MIN_LENGTH NGINX_GZIP_TYPES NGINX_GZIP_STATIC
        export NGINX_BROTLI NGINX_BROTLI_COMP_LEVEL NGINX_BROTLI_TYPES NGINX_BROTLI_STATIC
        export NGINX_OPEN_FILE_CACHE NGINX_OPEN_FILE_CACHE_VALID NGINX_OPEN_FILE_CACHE_MIN_USES NGINX_OPEN_FILE_CACHE_ERRORS
        export NGINX_TRUSTED_PROXIES NGINX_REAL_IP_HEADER NGINX_REAL_IP_RECURSIVE
        export NGINX_PROXY_PROTOCOL NGINX_LISTEN_EXTRA
        export MTLS_ENABLED MTLS_CLIENT_CA_FILE MTLS_VERIFY_CLIENT MTLS_VERIFY_DEPTH

        # Trusted proxy configuration
        if [ -n "${NGINX_TRUSTED_PROXIES}" ]; then
            log_info "Configuring trusted proxies for real IP detection"
            NGINX_REAL_IP_CONFIG=""
            for proxy in ${NGINX_TRUSTED_PROXIES}; do
                # Proxies are IPs/CIDRs; strip characters that could break out
                # of the directive and inject arbitrary nginx config.
                proxy=$(sanitize_nginx_value "$proxy")
                [ -z "$proxy" ] && continue
                NGINX_REAL_IP_CONFIG="${NGINX_REAL_IP_CONFIG}set_real_ip_from ${proxy};\n"
            done
            NGINX_REAL_IP_CONFIG="${NGINX_REAL_IP_CONFIG}real_ip_header ${NGINX_REAL_IP_HEADER};\nreal_ip_recursive ${NGINX_REAL_IP_RECURSIVE};"
            # Convert \n to actual newlines (same as security headers below).
            # Without this the literal "\n" ends up in the config and nginx
            # aborts with: unknown directive "<newline>set_real_ip_from".
            NGINX_REAL_IP_CONFIG=$(printf '%b' "$NGINX_REAL_IP_CONFIG")
            export NGINX_REAL_IP_CONFIG
        else
            export NGINX_REAL_IP_CONFIG="# No trusted proxies configured"
        fi

        # mTLS configuration
        if [ "${MTLS_ENABLED}" = "true" ]; then
            if [ -f "${MTLS_CLIENT_CA_FILE}" ]; then
                log_info "Configuring mTLS client certificate authentication"
                export NGINX_MTLS_CONFIG="ssl_client_certificate ${MTLS_CLIENT_CA_FILE};\n    ssl_verify_client ${MTLS_VERIFY_CLIENT};\n    ssl_verify_depth ${MTLS_VERIFY_DEPTH};"
            else
                log_warn "mTLS enabled but client CA file not found: ${MTLS_CLIENT_CA_FILE}"
                export NGINX_MTLS_CONFIG="# mTLS enabled but CA file missing"
            fi
        else
            export NGINX_MTLS_CONFIG="# mTLS disabled"
        fi

        # Generate security headers (only non-empty values)
        NGINX_SECURITY_HEADERS=""
        [ -n "${NGINX_HEADER_X_FRAME_OPTIONS}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header X-Frame-Options \"${NGINX_HEADER_X_FRAME_OPTIONS}\" always;\n"
        [ -n "${NGINX_HEADER_X_CONTENT_TYPE_OPTIONS}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header X-Content-Type-Options \"${NGINX_HEADER_X_CONTENT_TYPE_OPTIONS}\" always;\n"
        [ -n "${NGINX_HEADER_X_XSS_PROTECTION}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header X-XSS-Protection \"${NGINX_HEADER_X_XSS_PROTECTION}\" always;\n"
        [ -n "${NGINX_HEADER_CSP}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header Content-Security-Policy \"${NGINX_HEADER_CSP}\" always;\n"
        [ -n "${NGINX_HEADER_REFERRER_POLICY}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header Referrer-Policy \"${NGINX_HEADER_REFERRER_POLICY}\" always;\n"
        [ -n "${NGINX_HEADER_COOP}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header Cross-Origin-Opener-Policy \"${NGINX_HEADER_COOP}\" always;\n"
        [ -n "${NGINX_HEADER_COEP}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header Cross-Origin-Embedder-Policy \"${NGINX_HEADER_COEP}\" always;\n"
        [ -n "${NGINX_HEADER_CORP}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header Cross-Origin-Resource-Policy \"${NGINX_HEADER_CORP}\" always;\n"
        [ -n "${NGINX_HEADER_PERMISSIONS_POLICY}" ] && NGINX_SECURITY_HEADERS="${NGINX_SECURITY_HEADERS}    add_header Permissions-Policy \"${NGINX_HEADER_PERMISSIONS_POLICY}\" always;\n"
        # Convert \n to actual newlines
        NGINX_SECURITY_HEADERS=$(printf '%b' "$NGINX_SECURITY_HEADERS")
        export NGINX_SECURITY_HEADERS

        # Access log format definitions. `combined` is nginx's built-in, so only
        # the alternatives render a log_format directive. `combined_no_query`
        # logs $uri (path only) so query strings — magic-link tokens, OAuth
        # codes, search terms — never reach disk or downstream log shippers.
        case "${NGINX_LOG_FORMAT}" in
            combined_no_query)
                NGINX_LOG_FORMAT_CONFIG='log_format combined_no_query '\''$remote_addr - $remote_user [$time_local] "$request_method $uri $server_protocol" $status $body_bytes_sent "$http_referer" "$http_user_agent"'\'';'
                ;;
            json)
                NGINX_LOG_FORMAT_CONFIG='log_format json escape=json '\''{"time":"$time_iso8601","remote_addr":"$remote_addr","method":"$request_method","path":"$uri","status":$status,"body_bytes_sent":$body_bytes_sent,"request_time":$request_time,"upstream_response_time":"$upstream_response_time","referer":"$http_referer","user_agent":"$http_user_agent","host":"$host"}'\'';'
                ;;
            *)
                NGINX_LOG_FORMAT_CONFIG="# combined (nginx built-in)"
                ;;
        esac
        export NGINX_LOG_FORMAT_CONFIG
        # Append the format name to the access_log directives (invalid after "off")
        [ "${NGINX_ACCESS_LOG}" != "off" ] && NGINX_ACCESS_LOG="${NGINX_ACCESS_LOG} ${NGINX_LOG_FORMAT}"
        [ "${NGINX_STATIC_ACCESS_LOG}" != "off" ] && NGINX_STATIC_ACCESS_LOG="${NGINX_STATIC_ACCESS_LOG} ${NGINX_LOG_FORMAT}"
        # NOTE, measured and rejected: buffering the access log (buffer=64k)
        # LOWERED throughput here (20.1k vs 25.5k hello at 8 CPUs) - the log
        # is a symlink to docker's stdout pipe, and large batched writes
        # block workers against the pipe while the collector drains it.
        # Small per-request writes flow better. NGINX_ACCESS_LOG=off remains
        # the documented knob for squeezing the last ~7% out of micro-request
        # workloads that do not need request logs.

        # Server header rebrand/removal via headers-more (more_set_headers can
        # replace or strip headers, which add_header cannot). Operator-supplied
        # value, but sanitize anyway: strip config metacharacters AND double
        # quotes — a stray quote would terminate the argument and let extra
        # quoted tokens smuggle in additional response headers.
        if [ -n "${NGINX_SERVER_HEADER:-}" ]; then
            _server_header=$(sanitize_nginx_value "${NGINX_SERVER_HEADER}" | tr -d '"')
            if [ "${_server_header}" = "none" ]; then
                NGINX_SERVER_HEADER_CONFIG='    more_clear_headers Server;'
            else
                NGINX_SERVER_HEADER_CONFIG="    more_set_headers \"Server: ${_server_header}\";"
            fi
        else
            NGINX_SERVER_HEADER_CONFIG='    # Server header unchanged (server_tokens applies)'
        fi
        export NGINX_SERVER_HEADER_CONFIG

        # ─────────────────────────────────────────────────────────────────────
        # Main location, and the optional Statamic static-caching chain.
        #
        # Statamic's "full measure" static caching writes rendered pages as
        # .html under public/ and expects nginx to serve them WITHOUT booting
        # PHP - that is the whole point of it. Those rules replace `location /`,
        # so they cannot live in a drop-in next to it; the entrypoint renders
        # one or the other here.
        #
        # STATAMIC_STATIC_CACHING: off (default) | half | full
        #   half needs nothing from nginx - Statamic serves it from the app,
        #   after Laravel boots - and is accepted so the same value can be set
        #   in both places. It defaults to STATAMIC_STATIC_CACHING_STRATEGY
        #   when that is in the container's environment, which is the variable
        #   Statamic's own config reads, so the two cannot drift apart.
        # STATAMIC_STATIC_PATH: directory under the web root (default: static)
        # STATAMIC_STATIC_IGNORE_QUERY_STRINGS: must match
        #   static_caching.ignore_query_strings in the app's config. Default
        #   false, like Statamic's own. A mismatch is safe either way - nginx
        #   simply misses the file and the request falls through to PHP.
        #
        # https://statamic.dev/advanced-topics/static-caching#nginx
        # ─────────────────────────────────────────────────────────────────────
        : "${STATAMIC_STATIC_CACHING:=${STATAMIC_STATIC_CACHING_STRATEGY:-off}}"
        : ${STATAMIC_STATIC_PATH:=static}
        : ${STATAMIC_STATIC_IGNORE_QUERY_STRINGS:=false}

        case "${STATAMIC_STATIC_CACHING}" in
            full|half|off) : ;;
            *)
                log_warn "Unknown STATAMIC_STATIC_CACHING '${STATAMIC_STATIC_CACHING}' (valid: off, half, full) - using off"
                STATAMIC_STATIC_CACHING=off
                ;;
        esac

        if [ "${STATAMIC_STATIC_CACHING}" = "full" ]; then
            # Strip surrounding slashes so both `static` and `/static/` work.
            _statamic_path=$(sanitize_nginx_value "${STATAMIC_STATIC_PATH}" | sed 's#^/*##; s#/*$##')
            if is_true "${STATAMIC_STATIC_IGNORE_QUERY_STRINGS}"; then
                _statamic_file="/${_statamic_path}\${uri}_.html"
            else
                _statamic_file="/${_statamic_path}\${uri}_\${args}.html"
            fi
            # Quoted heredoc: every $ in here is an nginx variable, not a shell
            # one. The two @@...@@ tokens are filled in below.
            NGINX_MAIN_LOCATION=$(cat <<'STATAMIC_EOF'
    # Statamic full static caching (STATAMIC_STATIC_CACHING=full).
    # A cache hit is served straight from disk; anything that must not be
    # cached - a non-GET request, a live preview - goes to PHP.
    set $try_location @static;
    if ($request_method != GET) { set $try_location @not_static; }
    if ($args ~* "live-preview=(.*)") { set $try_location @not_static; }

    location / {
        try_files $uri $try_location;
    }

    location @static {
        try_files @@STATAMIC_FILE@@ $uri $uri/ @@TRY_FILES@@;
    }

    location @not_static {
        try_files $uri @@TRY_FILES@@;
    }
STATAMIC_EOF
)
            NGINX_MAIN_LOCATION="${NGINX_MAIN_LOCATION//@@STATAMIC_FILE@@/$_statamic_file}"
            log_info "Statamic full static caching: serving /${_statamic_path}/ from disk before PHP"
            # The preset only exists in the RENDERED config. On a read-only
            # /etc/nginx the fallback below boots the baked default instead,
            # which has the plain `location /` - every page would quietly go
            # through PHP again. Join the list that makes that failure fatal
            # instead of a warning.
            NGINX_USER_OVERRIDES="${NGINX_USER_OVERRIDES:-}STATAMIC_STATIC_CACHING "
        else
            NGINX_MAIN_LOCATION=$(cat <<'MAIN_EOF'
    location / {
        try_files $uri $uri/ @@TRY_FILES@@;
    }
MAIN_EOF
)
            [ "${STATAMIC_STATIC_CACHING}" = "half" ] && \
                log_info "Statamic half static caching needs no nginx rules - the app serves it"
        fi
        NGINX_MAIN_LOCATION="${NGINX_MAIN_LOCATION//@@TRY_FILES@@/$NGINX_TRY_FILES}"
        export NGINX_MAIN_LOCATION

        envsubst '${NGINX_HTTP_PORT} ${NGINX_HTTPS_PORT} ${NGINX_WEBROOT} ${NGINX_INDEX} ${NGINX_CLIENT_MAX_BODY_SIZE} ${NGINX_CLIENT_BODY_TIMEOUT} ${NGINX_CLIENT_HEADER_TIMEOUT} ${NGINX_SERVER_TOKENS} ${NGINX_ACCESS_LOG} ${NGINX_ERROR_LOG} ${NGINX_ERROR_LOG_LEVEL} ${NGINX_TRY_FILES} ${NGINX_FASTCGI_PASS} ${NGINX_FASTCGI_BUFFERS} ${NGINX_FASTCGI_BUFFER_SIZE} ${NGINX_FASTCGI_BUSY_BUFFERS_SIZE} ${NGINX_FASTCGI_CONNECT_TIMEOUT} ${NGINX_FASTCGI_SEND_TIMEOUT} ${NGINX_FASTCGI_READ_TIMEOUT} ${NGINX_STATIC_EXPIRES} ${NGINX_STATIC_CACHE_CONTROL} ${NGINX_STATIC_ACCESS_LOG} ${NGINX_GZIP} ${NGINX_GZIP_VARY} ${NGINX_GZIP_PROXIED} ${NGINX_GZIP_COMP_LEVEL} ${NGINX_GZIP_MIN_LENGTH} ${NGINX_GZIP_TYPES} ${NGINX_OPEN_FILE_CACHE} ${NGINX_OPEN_FILE_CACHE_VALID} ${NGINX_OPEN_FILE_CACHE_MIN_USES} ${NGINX_OPEN_FILE_CACHE_ERRORS} ${NGINX_REAL_IP_CONFIG} ${NGINX_UPSTREAM_CONFIG} ${NGINX_FASTCGI_KEEP_CONN} ${NGINX_MTLS_CONFIG} ${NGINX_SECURITY_HEADERS} ${NGINX_LISTEN_EXTRA} ${NGINX_GZIP_STATIC} ${NGINX_LOG_FORMAT_CONFIG} ${NGINX_SERVER_HEADER_CONFIG} ${NGINX_BROTLI} ${NGINX_BROTLI_COMP_LEVEL} ${NGINX_BROTLI_TYPES} ${NGINX_BROTLI_STATIC} ${NGINX_SCRIPT_ROOT} ${NGINX_MAIN_LOCATION}' \
            < /etc/nginx/conf.d/default.conf.template \
            > /etc/nginx/conf.d/default.conf || {
            # A read-only /etc/nginx (readOnlyRootFilesystem without an
            # emptyDir there) used to kill the container here - even though a
            # perfectly good baked default.conf ships in the image. Custom
            # NGINX_* env is what actually NEEDS the render: with none set,
            # the baked config IS the rendered default, so booting on it is
            # correct, not merely convenient. With overrides set we still fail
            # loud - silently ignoring explicit config would be worse.
            if [ -n "${NGINX_USER_OVERRIDES:-}" ]; then
                log_error "Failed to render Nginx config while these were configured via env: ${NGINX_USER_OVERRIDES}- refusing to boot on the baked defaults. Mount a writable emptyDir at /etc/nginx/conf.d (see docs: restricted runtimes)."
                exit 1
            fi
            if [ "${CBOX_FPM_LISTEN_EXPLICIT:-false}" = "true" ] && [ "${PHP_FPM_LISTEN}" = "unix" ]; then
                log_error "Failed to render Nginx config while PHP_FPM_LISTEN=unix was set explicitly - the baked fallback config speaks TCP, so the socket cannot be honored. Mount a writable emptyDir at /etc/nginx/conf.d (see docs: restricted runtimes)."
                exit 1
            fi
            log_warn "Could not write /etc/nginx/conf.d/default.conf (read-only rootfs?) - booting on the image's baked default config. For env-driven nginx config, mount an emptyDir at /etc/nginx/conf.d."
            if [ "${PHP_FPM_LISTEN}" = "unix" ]; then
                # The baked configs are a consistent TCP pair (nginx pass,
                # FPM listen via env, cbox-init health probe). The socket
                # DEFAULT degrades with them as a set; an explicit choice
                # was refused above instead.
                log_warn "Socket default degrades to TCP with the baked config set (PHP_FPM_LISTEN=unix explicitly to insist)."
                export PHP_FPM_LISTEN=tcp
                export PHP_FPM_LISTEN_ADDR=9000
                unset PHP_FPM_SOCKET_URI 2>/dev/null || true
            fi
        }
    fi

    # SSL configuration
    [ -n "${SSL_MODE}" ] && [ "${SSL_MODE}" != "off" ] && generate_ssl_config

    # Fail closed: validate the generated nginx config so a bad env-supplied
    # value surfaces here with a clear message instead of crash-looping nginx
    # under cbox-init. `nginx -t` only checks syntax, not upstream liveness, so
    # it is safe to run before php-fpm is up.
    #
    # CBOX_INIT_SKIP_RUNTIME_VALIDATION=true skips it, as it does for the same
    # check inside cbox-init: an image that runs a profile without nginx (a
    # migration job, without the TLS certificates its server blocks name) has a
    # config that cannot pass and a process that will never start.
    if command -v nginx >/dev/null 2>&1 && ! is_true "${CBOX_INIT_SKIP_RUNTIME_VALIDATION:-false}"; then
        if ! nginx -t 2>/tmp/nginx-test.err; then
            log_error "Generated Nginx configuration is invalid:"
            cat /tmp/nginx-test.err >&2 || true
            exit 1
        fi
    fi
    return 0
}

###########################################
# SSL Configuration
###########################################
generate_ssl_config() {
    SSL_CERTIFICATE_FILE="${SSL_CERTIFICATE_FILE:-/etc/ssl/certs/cbox-selfsigned.crt}"
    SSL_PRIVATE_KEY_FILE="${SSL_PRIVATE_KEY_FILE:-/etc/ssl/private/cbox-selfsigned.key}"

    # Generate self-signed certificate if not present
    if [ ! -f "$SSL_CERTIFICATE_FILE" ] || [ ! -f "$SSL_PRIVATE_KEY_FILE" ]; then
        mkdir -p "$(dirname "$SSL_CERTIFICATE_FILE")" "$(dirname "$SSL_PRIVATE_KEY_FILE")"
        openssl req -x509 -nodes -days 365 -newkey rsa:4096 \
            -keyout "$SSL_PRIVATE_KEY_FILE" \
            -out "$SSL_CERTIFICATE_FILE" \
            -subj "/CN=localhost" \
            -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" 2>/dev/null || \
        openssl req -x509 -nodes -days 365 -newkey rsa:4096 \
            -keyout "$SSL_PRIVATE_KEY_FILE" \
            -out "$SSL_CERTIFICATE_FILE" \
            -subj "/CN=localhost" 2>/dev/null
        chmod 600 "$SSL_PRIVATE_KEY_FILE"
    fi

    : ${SSL_PROTOCOLS:=TLSv1.2 TLSv1.3}
    : ${SSL_CIPHERS:=ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:DHE-RSA-AES128-GCM-SHA256:DHE-RSA-AES256-GCM-SHA384}
    # Cipher strings never legitimately contain shell/nginx metacharacters;
    # strip them so a supplied value can't inject directives.
    SSL_CIPHERS=$(sanitize_nginx_value "$SSL_CIPHERS")

    local ssl_mtls_config=""
    [ "${MTLS_ENABLED}" = "true" ] && [ -f "${MTLS_CLIENT_CA_FILE}" ] && \
        ssl_mtls_config="ssl_client_certificate ${MTLS_CLIENT_CA_FILE};
    ssl_verify_client ${MTLS_VERIFY_CLIENT};
    ssl_verify_depth ${MTLS_VERIFY_DEPTH};"

    # nginx moved HTTP/2 from a `listen` parameter to its own directive in
    # 1.25.1, and emitting the new form on an older build aborts startup
    # outright: `[emerg] unknown directive "http2"`, so SSL_MODE=on never
    # booted on trixie at all (#55). trixie ships 1.22.1. Pick the form
    # from the running nginx rather than hardcoding either, so the trixie move
    # (#52, nginx 1.26+, where the listen parameter is deprecated) needs no
    # second edit here.
    local ssl_listen_http2="" ssl_http2_directive="" nginx_ver
    nginx_ver=$(nginx -v 2>&1 | sed -n 's|.*nginx/\([0-9][0-9.]*\).*|\1|p')
    if [ -n "$nginx_ver" ] && \
       [ "$(printf '%s\n' "1.25.1" "$nginx_ver" | sort -V | head -1)" = "1.25.1" ]; then
        ssl_http2_directive="http2 on;"
    else
        ssl_listen_http2="http2"
    fi
    log_info "HTTPS enabled (nginx ${nginx_ver:-unknown}, HTTP/2 via ${ssl_http2_directive:-listen parameter})"

    cat >> /etc/nginx/conf.d/default.conf <<EOF

server {
    listen ${NGINX_HTTPS_PORT:-443} ssl ${ssl_listen_http2} ${NGINX_LISTEN_EXTRA};
    ${ssl_http2_directive}
    server_name _;
    root ${NGINX_WEBROOT:-/var/www/html/public};
    index ${NGINX_INDEX:-index.php index.html};

    ssl_certificate ${SSL_CERTIFICATE_FILE};
    ssl_certificate_key ${SSL_PRIVATE_KEY_FILE};
    ssl_protocols ${SSL_PROTOCOLS};
    ssl_ciphers ${SSL_CIPHERS};
    ssl_prefer_server_ciphers off;
    ssl_session_timeout 1d;
    ssl_session_cache shared:SSL:10m;
    ssl_session_tickets off;

    ${ssl_mtls_config}

    client_max_body_size ${NGINX_CLIENT_MAX_BODY_SIZE:-100M};

    add_header Strict-Transport-Security "${SSL_HSTS_HEADER:-max-age=31536000; includeSubDomains}" always;
${NGINX_SECURITY_HEADERS}

    location / { try_files \$uri \$uri/ ${NGINX_TRY_FILES:-/index.php?\$query_string}; }

    location ~ \.php\$ {
        try_files \$uri =404;
        fastcgi_split_path_info ^(.+\.php)(/.+)\$;
        fastcgi_pass ${NGINX_FASTCGI_PASS:-127.0.0.1:9000};
        fastcgi_index index.php;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_param HTTP_X_FORWARDED_FOR \$proxy_add_x_forwarded_for;
        fastcgi_param HTTP_X_FORWARDED_PROTO \$forwarded_proto;
        fastcgi_param HTTP_X_FORWARDED_PORT \$forwarded_port;
        fastcgi_param HTTPS \$forwarded_https;
        fastcgi_param HTTP_X_FORWARDED_HOST \$host;
        fastcgi_param HTTP_X_REAL_IP \$remote_addr;
        fastcgi_param SSL_CLIENT_VERIFY \$ssl_client_verify;
        fastcgi_param SSL_CLIENT_S_DN \$ssl_client_s_dn;
        fastcgi_param SSL_CLIENT_I_DN \$ssl_client_i_dn;
        fastcgi_param SSL_CLIENT_SERIAL \$ssl_client_serial;
        fastcgi_param SSL_CLIENT_FINGERPRINT \$ssl_client_fingerprint;
    }

    # Internal nginx liveness (localhost only) for cbox-init's process check.
    # The app owns /health and /up; k8s should probe cbox-init's /tmp/cbox-ready.
    location = /healthz {
        allow 127.0.0.1;
        allow ::1;
        deny all;
        access_log off;
        return 200 "healthy\n";
        add_header Content-Type text/plain;
    }

    location ~ /\.(env|git|svn|htpasswd) { deny all; return 404; }
    location ~ /(composer\.(json|lock)|package(-lock)?\.json|yarn\.lock|Dockerfile)$ { deny all; return 404; }
}
EOF

    # The existing default HTTP server owns this port. A second server with
    # the same server_name is ignored (#58). Inject the redirect into that
    # server, exempting liveness before nginx evaluates the server rewrite.
    # Forwarded HTTPS over plaintext gets 404, preserving the intended full-mode
    # behavior without exposing the app over HTTP or creating a redirect loop.
    rm -f /etc/nginx/conf.d/http-redirect.conf
    if [ "$SSL_MODE" = "full" ]; then
        local redirect_config
        redirect_config=$(mktemp)
        awk '
            BEGIN {
                print "map \"$uri:$forwarded_proto\" $cbox_https_redirect {"
                print "    default 2;"
                print "    ~^/healthz: 0;"
                print "    ~:http$ 1;"
                print "}"
            }
            { print }
            !inserted && /^server[[:space:]]*\{/ {
                print "    if ($cbox_https_redirect = 1) { return 301 https://$host$request_uri; }"
                print "    if ($cbox_https_redirect = 2) { return 404; }"
                inserted=1
            }
        ' /etc/nginx/conf.d/default.conf > "$redirect_config"
        cat "$redirect_config" > /etc/nginx/conf.d/default.conf
        rm -f "$redirect_config"
    fi
    return 0
}

###########################################
# Cbox Init Environment Variable Overrides
# The Go binary reads global config from YAML only (no env binding for
# api_enabled, api_port, etc.). This function copies the template config
# to /tmp and patches it with sed so that env vars like
# CBOX_INIT_API_ENABLED actually take effect.
###########################################
apply_cbox_init_env_overrides() {
    local src="${CBOX_INIT_CONFIG:-/etc/cbox-init/cbox-init.yaml}"
    local dst="/tmp/cbox-init.yaml"

    [ ! -f "$src" ] && return 0

    # The rendered config holds the management-API bearer token, so it must not
    # be world-readable. Create it 0600 (umask for the copy, chmod to be sure)
    # so other UIDs in the container — e.g. a compromised php-fpm worker — can't
    # read the token from /tmp.
    (umask 077 && cp "$src" "$dst")
    chmod 600 "$dst" 2>/dev/null || true

    # Escape a value for safe use on the RHS of a sed s### replacement.
    _sed_escape() { printf '%s' "$1" | sed 's/[&/\]/\\&/g'; }

    # Management API overrides
    [ -n "$CBOX_INIT_API_ENABLED" ] && sed -i "s/^\(\s*\)api_enabled:.*/\1api_enabled: $(_sed_escape "${CBOX_INIT_API_ENABLED}")/" "$dst"
    [ -n "$CBOX_INIT_API_HOST" ] && sed -i "s/^\(\s*\)api_host:.*/\1api_host: $(_sed_escape "${CBOX_INIT_API_HOST}")/" "$dst"
    [ -n "$CBOX_INIT_API_PORT" ] && sed -i "s/^\(\s*\)api_port:.*/\1api_port: $(_sed_escape "${CBOX_INIT_API_PORT}")/" "$dst"
    [ -n "$CBOX_INIT_API_AUTH" ] && sed -i "s/^\(\s*\)api_auth:.*/\1api_auth: \"$(_sed_escape "${CBOX_INIT_API_AUTH}")\"/" "$dst"

    # Metrics overrides
    [ -n "$CBOX_INIT_METRICS_ENABLED" ] && sed -i "s/^\(\s*\)metrics_enabled:.*/\1metrics_enabled: $(_sed_escape "${CBOX_INIT_METRICS_ENABLED}")/" "$dst"
    [ -n "$CBOX_INIT_METRICS_PORT" ] && sed -i "s/^\(\s*\)metrics_port:.*/\1metrics_port: $(_sed_escape "${CBOX_INIT_METRICS_PORT}")/" "$dst"

    # PHP_FPM_LISTEN=unix: swap the php-fpm health probe from the TCP pair
    # to the exec socket probe (marker pattern, see cbox-init.yaml).
    if [ "${PHP_FPM_LISTEN:-tcp}" = "unix" ]; then
        sed -i '/# @fpm-tcp$/d; s/^#@FPMSOCK#//' "$dst"
    fi

    # Fold fpm-exporter's series into the main /metrics response when the
    # exporter process is enabled (cbox-init 3.2+ metrics_federate). The block
    # ships commented out so a disabled exporter never emits a permanent
    # cbox_init_federate_up 0.
    case "${CBOX_INIT_PROCESS_FPM_EXPORTER_ENABLED:-}" in
        true|TRUE|1|yes|YES)
            sed -i 's/^  #@FEDERATE#//' "$dst"
            ;;
    esac

    # Logging overrides
    [ -n "$CBOX_INIT_LOG_LEVEL" ] && sed -i "s/^\(\s*\)log_level:.*/\1log_level: $(_sed_escape "${CBOX_INIT_LOG_LEVEL}")/" "$dst"
    [ -n "$CBOX_INIT_LOG_FORMAT" ] && sed -i "s/^\(\s*\)log_format:.*/\1log_format: $(_sed_escape "${CBOX_INIT_LOG_FORMAT}")/" "$dst"

    # Shutdown timeout override
    [ -n "$CBOX_INIT_SHUTDOWN_TIMEOUT" ] && sed -i "s/^\(\s*\)shutdown_timeout:.*/\1shutdown_timeout: $(_sed_escape "${CBOX_INIT_SHUTDOWN_TIMEOUT}")/" "$dst"

    # Keep the nginx health-check port in sync with NGINX_HTTP_PORT, otherwise
    # cbox-init probes the hard-coded :80 and restart-loops nginx when the port
    # is overridden.
    if [ -n "${NGINX_HTTP_PORT}" ] && [ "${NGINX_HTTP_PORT}" != "80" ]; then
        sed -i "s#http://127.0.0.1:80/health#http://127.0.0.1:$(_sed_escape "${NGINX_HTTP_PORT}")/health#" "$dst"
    fi

    # Re-assert 0600 in case an in-place edit reset the mode (defence in depth;
    # GNU sed -i preserves it, but don't rely on that for a secret-bearing file).
    chmod 600 "$dst" 2>/dev/null || true

    export CBOX_INIT_CONFIG="$dst"
}

###########################################
# Cbox Init Validation
# NOTE: Similar to validate_cbox_init() from entrypoint-lib.sh but uses
# exit 1 instead of return 1 on failure. During container startup, a missing
# or broken cbox-init is fatal and must abort the entrypoint immediately.
###########################################
validate_cbox_init_local() {
    local config="${CBOX_INIT_CONFIG:-/etc/cbox-init/cbox-init.yaml}"

    if ! command -v cbox-init >/dev/null 2>&1; then
        log_error "Cbox Init binary not found"
        exit 1
    fi

    if [ ! -f "$config" ]; then
        log_warn "Cbox Init config not found, generating default..."
        if ! cbox-init scaffold --output "$config" 2>/dev/null; then
            log_error "Could not generate Cbox Init config"
            exit 1
        fi
    fi

    # No check-config here: serve validates the RENDERED config (after env
    # overrides) with the same strict loader and better error output, so a
    # pre-flight check of the template was pure duplication - one full
    # process spawn (~90ms) on every container start.
    log_info "Cbox Init present"
}

###########################################
# Preflight Checks
###########################################
preflight_checks() {
    local warnings=0
    local workdir="${WORKDIR:-/var/www/html}"

    if [ -f "$workdir/artisan" ]; then
        log_info "Laravel application detected"

        # Check enabled services
        if is_true "${CBOX_INIT_PROCESS_HORIZON_ENABLED:-false}"; then
            [ -f "$workdir/composer.lock" ] && ! grep -q '"laravel/horizon"' "$workdir/composer.lock" 2>/dev/null && {
                log_warn "LARAVEL_HORIZON=true but laravel/horizon not found"
                warnings=$((warnings + 1))
            }
        fi

        if is_true "${CBOX_INIT_PROCESS_REVERB_ENABLED:-false}"; then
            [ -f "$workdir/composer.lock" ] && ! grep -q '"laravel/reverb"' "$workdir/composer.lock" 2>/dev/null && {
                log_warn "LARAVEL_REVERB=true but laravel/reverb not found"
                warnings=$((warnings + 1))
            }
        fi

        # On a release layout, storage is usually a SYMLINK to shared storage
        # (releases/<id>/storage -> ../../shared/storage), and chown and chmod
        # disagree about a symlink named on the command line: GNU `chown -R`
        # defaults to -P and will NOT traverse it, while `chmod -R` follows it.
        # Measured in trixie, not assumed (#54):
        #
        #   chown -R www-data release/storage  -> app/public still root:root
        #   chmod -R 775     release/storage  -> an existing 644 file became 775
        #
        # So the chown silently did nothing while the chmod rewrote every file
        # in the SHARED tree - sessions, logs, caches - on every single start.
        # Resolve the path once up front and let scaffold, chown and chmod all
        # act on the same real directory.
        local storage_dir bootstrap_dir
        storage_dir=$(realpath "$workdir/storage" 2>/dev/null || printf '%s' "$workdir/storage")
        bootstrap_dir=$(realpath "$workdir/bootstrap/cache" 2>/dev/null || printf '%s' "$workdir/bootstrap/cache")

        # Scaffold the Laravel storage tree first: a freshly-provisioned (empty)
        # volume mounted over storage/ otherwise lacks framework/{cache,sessions,
        # views} and logs/, and the app fatals ("directory does not exist").
        for d in framework/cache framework/sessions framework/views app/public logs; do
            mkdir -p "$storage_dir/$d" 2>/dev/null || true
        done
        mkdir -p "$bootstrap_dir" 2>/dev/null || true

        # Auto-fix permissions if running as root (skip in rootless mode)
        if [ "$(id -u)" = "0" ] && ! is_rootless; then
            local laravel_user="${APP_USER:-www-data}"
            local laravel_group="${APP_GROUP:-$laravel_user}"
            local laravel_uid
            laravel_uid=$(id -u "$laravel_user" 2>/dev/null || echo "")
            local dir
            for dir in "$storage_dir" "$bootstrap_dir"; do
                [ -d "$dir" ] || continue
                # Same shortcut as setup_user_permissions: a tree already owned
                # by the app user needs no recursive walk, and on a large shared
                # storage that walk is O(files) on every start.
                if [ -n "$laravel_uid" ] && [ "$(stat -c %u "$dir" 2>/dev/null)" = "$laravel_uid" ]; then
                    log_info "Ownership of $dir already correct - skipping recursive chown/chmod"
                    continue
                fi
                log_info "Auto-fixing Laravel directory permissions on $dir"
                chown -R "$laravel_user:$laravel_group" "$dir" 2>/dev/null || true
                # Directories need the execute bit; files do not. A blanket
                # `chmod -R 775` marked every log, session and cache file
                # executable, which is both wrong and noisy in audits.
                find "$dir" -type d -exec chmod 775 {} + 2>/dev/null || true
                find "$dir" -type f -exec chmod 664 {} + 2>/dev/null || true
            done
        fi

        # Name any still-unwritable path NOW, with owner and runtime UID -
        # instead of a cryptic 500 from the framework later. Rootless bind
        # mounts are where this bites (auto-fix above can't chown there).
        if command -v preflight_writable >/dev/null 2>&1; then
            preflight_writable "$workdir/storage" "$workdir/storage/logs" \
                "$workdir/storage/framework/cache" "$workdir/bootstrap/cache"
        fi
    fi

    # Symfony: var/ is the writable tree
    if [ -f "$workdir/bin/console" ] && command -v preflight_writable >/dev/null 2>&1; then
        preflight_writable "$workdir/var" "$workdir/var/cache" "$workdir/var/log"
    fi

    # WordPress: uploads
    if [ -f "$workdir/wp-config.php" ] && command -v preflight_writable >/dev/null 2>&1; then
        preflight_writable "$workdir/wp-content/uploads"
    fi

    validate_cbox_init_local

    [ $warnings -gt 0 ] && log_info "Preflight completed with $warnings warnings"
    return 0
}

###########################################
# Main Execution
###########################################
print_banner "Cbox Base Image" 2>/dev/null || {
    echo "╔═══════════════════════════════════════════════════════════════════════════╗"
    echo "║  Cbox Base Image                                                        ║"
    echo "╚═══════════════════════════════════════════════════════════════════════════╝"
}
log_info "PHP Version: $PHP_VERSION"

# Snapshot which NGINX_* vars the USER provided, before any function exports
# its own defaults - the read-only-rootfs fallback below must distinguish "the
# operator configured nginx via env" (fail loud if it cannot render) from "the
# entrypoint defaulted everything" (booting on the baked config is correct).
NGINX_USER_OVERRIDES=$(env | grep -oE '^NGINX_[A-Z0-9_]+' | tr '\n' ' ')

# Map environment variable aliases
setup_opentelemetry
setup_telemetry_native
setup_fpm_listen
map_env_aliases

# Resolve WORKDIR and the user the cbox-init app processes run as, before
# anything reads either. Must run BEFORE setup_user_permissions,
# which chowns $WORKDIR, and before preflight_checks.
if command -v setup_app_process_identity >/dev/null 2>&1; then
    setup_app_process_identity
fi

# Setup PUID/PGID user permissions, and bring $WORKDIR's ownership with it
setup_user_permissions "$WORKDIR"

# Decrypt Laravel .env.encrypted (uses lib function if available)
if command -v laravel_decrypt_env >/dev/null 2>&1; then
    laravel_decrypt_env "${WORKDIR:-/var/www/html}"
fi

# Run preflight checks
preflight_checks

# Generate runtime configs
generate_runtime_configs

# Size nginx worker_processes from the CONTAINER's CPU limit - the same
# no-assumptions rule the FPM pool already follows. NGINX_WORKER_PROCESSES
# overrides; 'auto' restores nginx's host-core-count behavior.
if command -v apply_nginx_worker_processes >/dev/null 2>&1; then
    apply_nginx_worker_processes /etc/nginx/nginx.conf
fi

# Set working directory (resolved and exported by setup_app_process_identity)
WORKDIR="${WORKDIR:-/var/www/html}"
cd "$WORKDIR" 2>/dev/null || cd /var/www/html

# Execute user-provided init scripts
if command -v run_init_scripts >/dev/null 2>&1; then
    run_init_scripts /docker-entrypoint-init.d
elif [ -d /docker-entrypoint-init.d ]; then
    for script in /docker-entrypoint-init.d/*.sh; do
        [ -x "$script" ] && {
            log_info "Running init script: $script"
            "$script" || log_warn "Init script $script failed"
        }
    done
fi

# Run migrations if enabled
# NOTE: Not using laravel_run_migrations() from entrypoint-lib.sh because this
# version supports LARAVEL_MIGRATE_ALLOW_FAILURE and can abort the container on
# failure, which the lib version does not (it always warns and continues).
if is_true "${LARAVEL_MIGRATE_ENABLED:-false}"; then
    [ -f "$WORKDIR/artisan" ] && {
        log_info "Running Laravel migrations..."
        # --isolated takes an atomic cache lock so that when several replicas
        # boot together (rolling update) only ONE runs migrations. But the lock
        # needs a lock-capable cache store, and on a FIRST deploy with the
        # database/sqlite cache driver the cache table does not exist yet
        # (chicken-and-egg). LARAVEL_MIGRATE_ISOLATED: auto (default; use it
        # when supported, drop it if the lock itself cannot bootstrap), true, false.
        migrate_isolated="${LARAVEL_MIGRATE_ISOLATED:-auto}"
        isolated_flag=""
        case "$migrate_isolated" in
            true) isolated_flag="--isolated" ;;
            auto) php artisan migrate --help 2>/dev/null | grep -q -- '--isolated' && isolated_flag="--isolated" ;;
        esac
        prod_flag=""
        [ "${APP_ENV:-production}" = "production" ] && prod_flag="--force"
        # A database is routinely NOT ready the second a pod boots: retry
        # connection-class failures with backoff instead of crash-looping.
        migration_failed=1
        attempt=1
        max_attempts="${LARAVEL_MIGRATE_RETRIES:-5}"
        while [ "$attempt" -le "$max_attempts" ]; do
            if migrate_output=$(php artisan migrate $prod_flag --no-interaction $isolated_flag 2>&1); then
                printf '%s\n' "$migrate_output"
                migration_failed=0
                break
            fi
            printf '%s\n' "$migrate_output"
            if [ -n "$isolated_flag" ] && [ "$migrate_isolated" = "auto" ] && printf '%s' "$migrate_output" | grep -qiE 'cache table|lock'; then
                log_warn "Isolated migration could not take its cache lock (first deploy without cache table?) - retrying WITHOUT --isolated"
                isolated_flag=""
                continue
            fi
            if [ "$attempt" -lt "$max_attempts" ] && printf '%s' "$migrate_output" | grep -qiE 'SQLSTATE\[HY000\] \[2002\]|Connection refused|could not connect|Connection timed out|getaddrinfo|No such file or directory.*sock'; then
                log_warn "Database not reachable yet (attempt $attempt/$max_attempts) - retrying in 3s"
                attempt=$((attempt + 1))
                sleep 3
                continue
            fi
            break
        done
        if [ "$migration_failed" = "1" ]; then
            if is_true "${LARAVEL_MIGRATE_ALLOW_FAILURE:-false}"; then
                log_warn "Migration failed - continuing anyway (LARAVEL_MIGRATE_ALLOW_FAILURE=true)"
            else
                log_error "Migration failed - aborting container startup. Set LARAVEL_MIGRATE_ALLOW_FAILURE=true to continue on failure."
                exit 1
            fi
        fi
    }
fi

# Optimize Laravel caches (uses lib function if available)
if command -v laravel_optimize >/dev/null 2>&1; then
    laravel_optimize "$WORKDIR" || exit 1
elif is_true "${LARAVEL_OPTIMIZE_ENABLED:-false}"; then
    [ -f "$WORKDIR/artisan" ] && {
        log_info "Optimizing Laravel caches..."
        for cmd in config:cache route:cache view:cache; do
            php artisan "$cmd" 2>&1 && continue
            if is_true "${LARAVEL_OPTIMIZE_ALLOW_FAILURE:-false}"; then
                log_warn "php artisan $cmd failed - continuing (LARAVEL_OPTIMIZE_ALLOW_FAILURE=true)"
            else
                log_error "php artisan $cmd failed - aborting startup. Set LARAVEL_OPTIMIZE_ALLOW_FAILURE=true to continue on failure."
                exit 1
            fi
        done
    }
fi

# If a custom command was passed (not cbox-init, not empty, not a flag),
# run it directly after setup instead of starting the process manager.
# This supports: docker run myimage php artisan migrate
#                docker run myimage bash
if [ $# -gt 0 ] && [ "$1" != "cbox-init" ] && [ "${1#-}" = "$1" ]; then
    log_info "Running custom command: $*"
    exec "$@"
fi

# The image CMD is ["cbox-init"]. Strip it so it is not handed to `serve` as
# a stray positional arg. Anything following it other than serve flags is a
# real cbox-init CLI invocation (--version, check-config, status, ...) — exec
# the binary directly; cbox-init 3.x rejects such args under `serve`.
if [ "${1:-}" = "cbox-init" ]; then
    shift
    case "${1:-}" in
        --version|-v|--help|-h) exec /usr/local/bin/cbox-init "$@" ;;
        ""|-*) : ;;  # serve flags (e.g. --watch) continue to the serve exec below
        *) exec /usr/local/bin/cbox-init "$@" ;;
    esac
fi

# --- PHP-FPM worker autotuning ----------------------------------------------
# cbox-init sizes php-fpm workers from the container's memory/CPU limits when a
# profile is set, exporting PHP_FPM_* which fpm-pool.conf expands. Autotune is on
# by default (profile: medium); an explicit PHP_FPM_MAX_CHILDREN pins the count
# and turns autotune off unless a profile is also given. The fallbacks below make
# the pool resolve even with autotune disabled (cbox-init overrides them when it
# runs, so the tuned values win).
# Since cbox-init 3.1.2 the boot calculator CLAMPS when the memory limit
# cannot fit the profile (down to one worker, with a WARN naming the smallest
# limit that would run the profile) instead of exiting PID 1, and the embedded
# runtime tuner refines the number from there — so a fixed default is safe on
# any container size. Set PHP_FPM_AUTOTUNE_STRICT=1 to get the old fail-hard
# behavior back for deploy-time misconfiguration checks.
if [ -n "${PHP_FPM_MAX_CHILDREN:-}" ]; then
    export PHP_FPM_AUTOTUNE_PROFILE="${PHP_FPM_AUTOTUNE_PROFILE:-}"   # manual sizing wins
else
    export PHP_FPM_AUTOTUNE_PROFILE="${PHP_FPM_AUTOTUNE_PROFILE-medium}"
fi
export PHP_FPM_MAX_CHILDREN="${PHP_FPM_MAX_CHILDREN:-10}"
export PHP_FPM_PM="${PHP_FPM_PM:-dynamic}"
export PHP_FPM_LISTEN_BACKLOG="${PHP_FPM_LISTEN_BACKLOG:-511}"
export PHP_FPM_REQUEST_TERMINATE_TIMEOUT="${PHP_FPM_REQUEST_TERMINATE_TIMEOUT:-60s}"
export PHP_FPM_REQUEST_SLOWLOG_TIMEOUT="${PHP_FPM_REQUEST_SLOWLOG_TIMEOUT:-5s}"
resolve_fpm_php_limits || exit 1
resolve_fpm_access_log


# Exported because the BAKED zz-pm-mode.conf carries ${PHP_FPM_MAX_SPAWN_RATE}
# for FPM's own env expansion (the read-only-rootfs path).
export PHP_FPM_MAX_SPAWN_RATE="${PHP_FPM_MAX_SPAWN_RATE:-32}"

export PHP_FPM_MAX_REQUESTS="${PHP_FPM_MAX_REQUESTS:-500}"
[ -n "$PHP_FPM_AUTOTUNE_PROFILE" ] && log_info "PHP-FPM autotune: profile=$PHP_FPM_AUTOTUNE_PROFILE (memory-derived worker sizing)"

# --- Live config reload ------------------------------------------------------
# Watch mode reloads changed processes when the config file changes, and
# `cbox-init reload-config` / `scale` / `restart` apply changes over the Unix
# socket — daemons reload without a container restart. Disable with CBOX_INIT_WATCH=false.
CBOX_INIT_SERVE_ARGS=""
if is_true "${CBOX_INIT_WATCH:-true}"; then
    CBOX_INIT_SERVE_ARGS="--watch"
    log_info "Live config reload enabled (watch mode)"
fi

# Start Cbox Init
CBOX_INIT_CONFIG="${CBOX_INIT_CONFIG:-/etc/cbox-init/cbox-init.yaml}"
write_pm_mode_dropin || exit 1
# Assert the EFFECTIVE pool listen matches what setup_fpm_listen exported -
# the tripwire against any conf file loading after ours (docker-library/php#1635).
# Must run AFTER every PHP_FPM_* export and drop-in write: php-fpm -tt parses
# the full config, and unresolved ${PHP_FPM_PM} makes the parse itself fail.
if command -v verify_fpm_listen >/dev/null 2>&1; then
    verify_fpm_listen
fi
apply_cbox_init_env_overrides
log_info "Starting Cbox Init process manager"
log_info "Config: $CBOX_INIT_CONFIG"

exec /usr/local/bin/cbox-init serve --config "$CBOX_INIT_CONFIG" $CBOX_INIT_SERVE_ARGS "$@"
