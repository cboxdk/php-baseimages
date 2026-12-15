# Changelog

All notable changes to Cbox PHP Base Images.

## [Unreleased]

### Changed
- **A Laravel cache that fails to build now stops the container.** With `LARAVEL_OPTIMIZE_ENABLED=true`, the `php-fpm-nginx` entrypoint ran `config:cache`, `route:cache` and `view:cache` and ignored their exit codes, so a route that cannot be cached (a closure route, a duplicate route name) or a broken config file left the app running uncached or on a stale cache, and only the startup log said so. The entrypoint now exits with the failing command named, the way a failed migration already does. Set `LARAVEL_OPTIMIZE_ALLOW_FAILURE=true` to log a warning and continue. **If a container stops on this after upgrading, that cache was not being built before either**

## [2.2.0] - 2026-11-28

### Fixed
- **`PHP_UPLOAD_MAX_FILESIZE`, `PHP_POST_MAX_SIZE`, `PHP_MAX_FILE_UPLOADS`, `PHP_MAX_EXECUTION_TIME`, `PHP_MAX_INPUT_TIME` and `PHP_MEMORY_LIMIT` did nothing for web requests.** The FPM pool file pinned those limits as literal `php_admin_value` lines (100M, 20, 60) and the entrypoint wrote the environment's value as a second `php_admin_value` in a later file. PHP-FPM keeps the first definition, so a request always ran with the defaults while the CLI got the new value, with no warning. The pool file now expands each limit from the environment, one definition each, in both `php-fpm` and `php-fpm-nginx`. **If you set one of these variables, web requests now get the value you set**; with none set, nothing changes. Because FPM expands them itself, this also works on a read-only root filesystem

### Changed
- **A PHP limit that PHP would misread now stops the container at startup.** `PHP_MEMORY_LIMIT`, `PHP_UPLOAD_MAX_FILESIZE`, `PHP_POST_MAX_SIZE`, `PHP_MAX_FILE_UPLOADS`, `PHP_MAX_EXECUTION_TIME`, `PHP_MAX_INPUT_TIME` and their `PHP_FPM_*` variants must be a whole number, with an optional `K`, `M` or `G` for the sizes (`-1` is still no limit for the memory limit and the input time). PHP does not refuse anything else: it reads `100MB` as 100 bytes, `1.5G` as `1G` and `abc` as 0, logs one warning, and the container reports healthy while uploads fail. The entrypoint now exits with the variable named, as it already did for a `PHP_FPM_MAX_CHILDREN` that is not a number. **If a container stops on this after upgrading, the value it names was not being applied as written before either**

### Added
- `PHP_FPM_ACCESS_LOG=off` turns off PHP-FPM's access log (one line per request to stderr), in `php-fpm` and `php-fpm-nginx`. Behind nginx the request is already in nginx's access log. Any other value is used as the file to write to; unset, nothing changes
- `CBOX_INIT_SKIP_RUNTIME_VALIDATION=true` now also skips the `nginx -t` the `php-fpm-nginx` entrypoint runs at startup. cbox-init already skipped its own config check on this variable, but the entrypoint's ran regardless, so a container that shares the image and never starts nginx (a migration job, a CLI profile) could not start with an nginx config that only passes where nginx runs. Unset, the check runs as before
- `PHP_FPM_UPLOAD_MAX_FILESIZE`, `PHP_FPM_POST_MAX_SIZE`, `PHP_FPM_MAX_FILE_UPLOADS`, `PHP_FPM_MAX_EXECUTION_TIME` and `PHP_FPM_MAX_INPUT_TIME` set a limit for web requests only, the way `PHP_FPM_MEMORY_LIMIT` already did. Each falls back to its `PHP_*` variable, then to the default. `PHP_FPM_MEMORY_LIMIT` now falls back to `PHP_MEMORY_LIMIT` before `256M`

## [2.1.0] - 2026-11-20

### Added
- **PHP 8.6.** PHP 8.6.0 (released 2026-11-19) now builds in the same release chain as 8.2-8.5: all four tiers, root and rootless, amd64 and arm64, from a SHA256/GPG-verified php.net archive. 8.6 is built with ZTS, as the official 8.6 recipe is. Several extensions had no release that compiles on 8.6 on release day, so the 8.6 images pin them to upstream commits (full SHAs) in `versions.json` `extension_overrides`: redis, apcu, msgpack and imagick; opentelemetry moves to 1.5.0 and xdebug to 3.6.0alpha1 on 8.6 only; pcov comes from its unmerged 8.6 branch. SPX is left out of the 8.6 dev tier because nothing compiles on 8.6 yet. Each pin was verified by installing it on the official PHP 8.6.0 image with PIE 1.5.2. The default and `latest` tags stay on PHP 8.5 until those extensions tag releases. See [PHP 8.6 extension sources](docs/reference/available-extensions.md#php-86-extension-sources)

### Removed
- The PHP 8.6 preview lane (`build-php86-beta.yml`, `php-base/Dockerfile.php86-beta`, the `8.6-rc-*-beta` tags). It existed to measure 8.6 readiness before GA and is replaced by the release builds above

### Security
- **PHP 8.2.36, 8.3.37, 8.4.28 and 8.5.13** (released 2026-11-19), and Debian's nginx security update DSA-6642-1 (`1.26.3-3+deb13u11`, fixing CVE-2026-125283, CVE-2026-123007, CVE-2026-121810, CVE-2026-123634 and CVE-2026-113425) in the php-fpm-nginx images. The standalone `nginx` image already ran nginx 1.31.9 with these fixes
- **fpm-exporter 3.1.3** (from 3.1.2): rebuilt with Go 1.26.11 for CVE-2026-97054 (HIGH, `net/http`). The pre-promotion gate rejected 3.1.2's binary, so no PHP image tag was promoted, including the PHP 8.2.36 / 8.3.37 / 8.4.28 / 8.5.13 security releases and Debian's nginx DSA-6642-1. No behaviour change. See the [fpm-exporter 3.1.3 release](https://github.com/cboxdk/fpm-exporter/releases/tag/v3.1.3)
- **v1 also gets fpm-exporter 3.1.3.** The `-v1` tags (bookworm, built from `release/v1`) still carried 3.1.2 after the fix above; they were rebuilt on 2026-11-20 and every v1 php-cli and php-fpm-nginx image now ships 3.1.3

## [2.0.2] - 2026-11-17

### Changed
- **cbox-init 3.10.0: an opt-in circuit breaker for restarts.** Set `CBOX_INIT_GLOBAL_RESTART_COOLDOWN` (for example `1m`) and a process that has spent `max_restart_attempts` is no longer given up for good while the container keeps running: it stays failed (readiness red) and, after the cooldown, gets one more start; the cooldown doubles per failed attempt up to `CBOX_INIT_GLOBAL_RESTART_COOLDOWN_MAX` (default `10m`). Unset, nothing changes. Also skips a restart whose backoff ends after the instance was stopped, and is built with Go 1.26.11. See the [cbox-init 3.10.0 release](https://github.com/cboxdk/init/releases/tag/v3.10.0)

### Fixed
- **Builds failed on a random matrix job**: PIE's extension download got "Could not authenticate against github.com" once the job token's shared hourly API quota was spent by the rest of the matrix. A failed PIE install is now retried twice without the token, and mongodb (the one package PIE resolves through the API) falls back to building the same release archive from github.com's release download

## [2.0.1] - 2026-11-09

### Changed
- **cbox-init 3.9.2: warm sleep says why, and a missing checkpoint is no longer a failure.** When a node has no checkpoint images to restore (node replaced or rebooted, images swept, pod moved), cbox-init cold starts the workload in place and keeps warm sleep on, logged at info with `cause=checkpoint_missing`. It used to turn warm sleep off with "a checkpoint was lost", the same report as a real restore failure. `GET /api/v1/snapshot` and `cbox-init snapshot status` add `cause`, `level`, `message`, `last_restore`, `disabled_cause` and `last_event`; existing fields are unchanged. Only a present checkpoint that fails to restore twice in a row, a dump that fails three times, or the node agent itself can turn warm sleep off, and each says why. See the [cbox-init 3.9.2 release](https://github.com/cboxdk/init/releases/tag/v3.9.2)

### Fixed
- The README still called v2 a local-only candidate with no published images. v2 has been released and published since 2.0.0

## [2.0.0] - 2026-11-07

### Removed
- **The `vips` extension is gone from the standard tier and above** ([#23](https://github.com/cboxdk/php-baseimages/issues/23)) - **breaking for anyone using it.** It was the one extension with no PIE package under any name: PECL-only, with an upstream repository untouched since 2024-10 whose newest git tag (`v1.0.10`) is three releases behind what PECL serves. `pecl` does not exist in PHP 8.6 images and the PECL service has a stated shelf life, so `vips` could not survive that transition by waiting for a tag, by migrating, or by building from one. `intervention/image` runs on GD or ImageMagick, and ImageMagick covers the formats the comparison table gave libvips (HEIC/HEIF, SVG, colour profiles); what is lost is libvips' memory profile on very large images, which is better served by running libvips as its own service than in the PHP container. The removal also takes `libvips42`/`libvips-tools` out of php-fpm's standard tier, where they were left behind as dead weight

### Changed
- Hourly Debian security-index changes bypass the ordinary six-hour cadence. Batch PHP dispatches avoid GitHub pending-run replacement; unchanged failures back off without suppressing new security revisions.
- Add an hourly CVE watch of 18 architecture-specific PHP CLI/dev, FPM/Nginx/dev and standalone Nginx images. Cache immutable Trivy inventories, rescan against current advisories, and route OS fixes to rebuilds and bundled-tool fixes to dependency proposals.
- Gate standalone Nginx tag promotion on both architectures passing CVE and HTTP checks; refresh APT on every requested rebuild. Pin Trivy actions and scanner versions.
- Debian 13 Trixie across all image layers; PHP 8.2–8.5 source builds from per-series SHA256/GPG-verified locks, with PHP 8.6 kept in a separate preview lane.
- Install Trixie's separate AVIF/HEIC encoders explicitly. Verify image roundtrips, every required PHP extension and running FPM/Nginx health on each native architecture before promotion.
- Hourly source checks and package-index-aware scheduling. Matching published images receive apt-only patches or digest reuse; changed inputs, a changed Debian suite, packages held back by APT, 16 patch layers or 30 days force a full build. Failed downstream chains are retried.
- Keep Node on LTS 22 (22.23.4) and pin npm 12.2.2 separately, removing the fixable npm 10 dependency backlog. This is an npm major-version change.
- Pin Composer and Playwright and include them in dependency update proposals. Use Debian-packaged Brotli modules, allowing nginx and its modules to upgrade together without recompilation.
- **php-base installs every extension through PIE instead of `pecl`** ([#23](https://github.com/cboxdk/php-baseimages/issues/23)) - the `pecl` binary does not exist in `php:8.6` images (`--with-pear` dropped, PECL formally deprecated, docker-library/php#1682) and the PECL network service has a stated shelf life, so this had to happen whether or not 8.6 is added. Package names are not mechanical - pecl `redis` is PIE `phpredis/phpredis` - and each was verified against Packagist before the switch. PIE is delivered as a pinned, sha256-verified phar through `scripts/download-pie.sh`, the same pattern as cbox-init and fpm-exporter, rather than bind-mounted from a floating registry tag as upstream's examples do: a floating tag is neither reproducible nor dependably available (ghcr's blob CDN returned 502 for both `php/pie` tags for twenty minutes while this was written). The phar is bind-mounted from the build context, so none of its 8.6 MB lands in a layer. All three tiers verified by build: slim, standard and dev carry the same extensions at the same pinned versions as before, opentelemetry still lands in `conf.d-otel/` rather than the scan dir, and the dev tier's own xdebug/spx/pcov ini files still overwrite what PIE wrote - PIE uses the same `docker-php-ext-<name>.ini` filename `docker-php-ext-enable` did, which was measured before anything was migrated

### Fixed
- FPM dynamic defaults now follow the final autotuned environment and respect small worker pools. Previously, a literal six-worker spare limit could prevent startup in a 512 MiB container tuned to four workers. Explicit user values remain authoritative.
- Local image tests now apply the same lifecycle metadata and removal-date arithmetic as Linux CI, and include constrained-memory runtime checks.
- `SSL_MODE=full` redirects in the existing default HTTP server, preserving loopback `/healthz` and avoiding forwarded-HTTPS redirect loops (#58).
- **`SSL_MODE=on` made the container fail to start at all** ([#55](https://github.com/cboxdk/php-baseimages/issues/55)) - the generated HTTPS server used the standalone `http2 on;` directive, which nginx only learned in 1.25.1, while the image ships Debian bookworm's nginx 1.22.1. The result was not a degraded TLS setup but `[emerg] unknown directive "http2"` and a container that never booted, on every tier, whenever TLS was enabled. Nothing caught it because every other e2e scenario runs plain HTTP - TLS had no test at all. The entrypoint now reads `nginx -v` and picks the form that binary understands: `listen ... ssl http2` below 1.25.1, `http2 on;` from 1.25.1 up. Deliberately version-detected rather than reverted to the old form, because the trixie move ([#52](https://github.com/cboxdk/php-baseimages/issues/52)) brings nginx 1.26+ where the listen parameter is deprecated and the directive is correct - this way that migration needs no second edit here. `tests/e2e/scenarios/test-ssl.sh` boots with `SSL_MODE=on` and `=full`, fetches a page over TLS, asserts the HTTP-to-HTTPS redirect, and checks that the rendered config matches the running nginx in both directions; it also asserts that no TLS server is rendered when `SSL_MODE` is unset.
- **Laravel storage on a symlinked shared directory: the scaffold stayed root-owned while shared files were rewritten on every start** ([#54](https://github.com/cboxdk/php-baseimages/issues/54)) - on a release layout, `releases/<id>/storage` is a symlink to `shared/storage`, and GNU `chown -R` and `chmod -R` disagree about a symlink named on the command line. Measured in bookworm rather than assumed: `chown -R www-data release/storage` left a just-scaffolded `storage/app/public` as `root:root`, because `chown -R` defaults to `-P` and will not traverse it, so the app user could not write there; `chmod -R 775 release/storage` *did* follow the symlink and took an existing 644 file in shared storage to 775, on every single container start - sessions, logs, caches and uploads included. One operation did nothing and the other did far too much, and both were invisible without a symlink in the picture, which is precisely why every other Laravel test uses a plain directory. The startup now resolves the path with `realpath` once so the scaffold, the chown and the mode fix all act on the same real directory; skips the recursive walk when the tree is already owned by the app user, the same shortcut `setup_user_permissions` uses for mounted volumes; and applies 775 to directories and 664 to files via `find` instead of marking every log file executable. `tests/e2e/scenarios/test-laravel-storage.sh` builds a real symlinked release tree and asserts the scaffolded directory's owner through the symlink, that a pre-existing 644 file keeps its mode, that directories are 775, that php-fpm's user can write what the scaffold created, and that a second start skips the walk. `docs/guides/symlink-releases.md` documents the resolved behaviour next to the layout that triggers it
- **`cgi.fix_pathinfo=0` made every PHP request 403 on the default template** ([#49](https://github.com/cboxdk/php-baseimages/issues/49)) - the template sent `PATH_TRANSLATED` unconditionally as the script root plus `$fastcgi_path_info`. That path info is empty on every request here, because the PHP location is `~ \.php$` and so cannot match a URI with anything after the `.php` - frameworks are reached through `try_files` as `/index.php` with a query string instead. The value was therefore the web root DIRECTORY, and with `cgi.fix_pathinfo=0` PHP-FPM takes the script from `PATH_TRANSLATED` rather than `SCRIPT_FILENAME`, finds a directory, and `security.limit_extensions` refuses it: `Access to the script '<webroot>' has been denied`, 403 on everything. `cgi.fix_pathinfo=0` is a common hardening and is not set by the image's own ini, which is why nothing caught it; it predates the `$realpath_root` change and was equally broken with `$document_root`. The param is now built through a map and sent `if_not_empty`, so it is omitted when there is no path info and still correct if that location pattern is ever widened. Fixed in the template and in both baked fallback configs; `test-nginx-template.sh` grew a case that mounts `cgi.fix_pathinfo=0` and asserts a 200, no denial in the php-fpm log, and that the param is absent rather than empty - 3 failures on the published image, 0 after
- **The PIE phar download was the one release fetch without `--retry`, and a 40-second GitHub blip proved it** ([run 39595819843](https://github.com/cboxdk/php-baseimages/actions/runs/39595819843)) - at 12:05 UTC on 2026-10-21, minutes after the PIE migration landed on `main`, GitHub's release endpoint returned `500` for a few seconds. Two build jobs died, both at the same line: `curl: (22) The requested URL returned error: 500` fetching `pie.phar`. The cbox-init and fpm-exporter downloads sitting immediately above it in the same step went through the same blip untouched, checksums verified - because they carry `--retry 5 --retry-delay 5 --retry-all-errors` and the phar fetch, added later, did not. That is as clean a controlled experiment as CI ever hands you: same step, same seconds, same endpoint, one flag different. A lost build job is not a lost build - its `merge` job skips and that tier's tag is never promoted, which is the same mechanism as the October publishing outage. Every GitHub-release download in the repository now retries: the 7 `pie.phar` fetches across `_build-image.yml`, `e2e-tests.yml` and `integration-tests.yml`, and all four `scripts/download-*.sh` helpers that local builds use. The sweep also found that `e2e-tests.yml` and `integration-tests.yml` had **no** retries on any of their cbox-init, fpm-exporter or checksums fetches - 20 unprotected downloads, which is the likeliest reason those two workflows have been the flakiest in the repository - so those were fixed in the same pass. Verified that the flags do what is claimed rather than assuming it: a local server returning a hard `500` gets 1 + N requests with the delay applied, so curl does treat an HTTP 500 as retryable
- **A rate-limited Trivy database made the pre-promotion gate fail, which promotes no tag** - on run 39588448211 the `merge` job for slim 8.5 died at the SARIF scan with `failed to download vulnerability DB ... from mirror.gcr.io/aquasec/trivy-db:2: unexpected status code 429 Too Many Requests`. Note where it died: the *scanner*, not the gate - the gate step was skipped and never got to judge anything, so this was never a CVE finding. But a failed `merge` job moves no tags at all, which is the exact mechanism that kept the 8-20 October publishing outage invisible, so a scanner that cannot fetch its database is a publishing outage wearing a different hat. trivy-action does not set `TRIVY_DB_REPOSITORY`, so Trivy used its own default list - `[mirror.gcr.io/..., ghcr.io/...]` - and still aborted on the first entry's 429 rather than trying the second, so the built-in "order of priority" fallback does not cover a rate limit. All three trivy-action invocations across `_build-image.yml` and `check-updates.yml` now put `ghcr.io/aquasecurity/trivy-db:2` first: the merge job has already run `docker/login-action` against ghcr.io and Trivy's OCI client reads those credentials from the docker config, so that pull is authenticated instead of sharing one anonymous per-IP allowance with every other runner on the fleet. `mirror.gcr.io` stays as the second entry. The DB is still fetched once per merge job (~20 per chain) because only the Trivy *binary* is cached, not the database - caching the DB across jobs is the next improvement, not done here
- **PIE downloaded extension source from GitHub unauthenticated, so a wide matrix lost cells at random** - PIE resolves packages from Packagist but fetches the source from GitHub, and unauthenticated GitHub allows 60 requests/hour **per IP**. CI runners share IP ranges, so a full matrix burns that allowance in minutes and PIE fails with `Could not download mongodb/mongodb-extension using pre-packaged-source method: Could not authenticate against github.com` - Composer's HTTP layer raising 401/403, which is what a rate-limited anonymous request returns. What makes it dangerous is that it is probabilistic, not deterministic: the full-matrix proof run (39584014996) lost exactly one cell out of 95 - `dev-rootless (8.3)` on amd64 - while 8.3 on arm64 and 8.4 on amd64 installed the *same* mongodb package at the *same* pinned version without trouble. A single lost cell is not a single lost build: its `merge` job skips, and that tier's tag is then never promoted, so the published image silently keeps its old digest. At that rate across the ~97 jobs of the real chain, a run is likelier to lose a tag than not. All three PIE steps in `php-base/Dockerfile` now take `GITHUB_TOKEN` as a build **secret** (never a build-arg: a secret is not recorded in the `mode=max` provenance attestation, and does not land in a layer), and the five php-base builds across `_build-image.yml`, `e2e-tests.yml` and `integration-tests.yml` pass `secrets.GITHUB_TOKEN`, which raises the allowance to 1000 requests/hour per repository. `required=false`, so a local build with no secret still works and PIE simply runs anonymous - fine for one build at a time. Verified three ways before shipping: a build with no secret succeeds, a secret present reaches the subprocess PIE runs in, and a command failing in the middle of the chain still fails the build (that last one mattered most - getting the injected prologue's shell syntax wrong would have made genuine build failures exit 0 and go unnoticed)
- **CI had no step to fetch the PIE phar** - it is gitignored like the cbox-init and fpm-exporter binaries, and every workflow that builds php-base downloads those in a dedicated step. PIE was not added to them, so the first CI run of the migration failed on every architecture with `"/pie/binaries/pie.phar": not found`. All seven download steps across `_build-image.yml`, `e2e-tests.yml` and `integration-tests.yml` now fetch and sha256-verify it next to the other two. Local builds were green because `scripts/download-pie.sh` had already populated the directory - the gap existed only where nobody had run that script
- **php-base's extension ARG defaults had drifted from `versions.json`** - `apcu` (5.1.27 vs 5.1.28), `mongodb` (2.1.4 vs 2.5.2), `msgpack` (3.0.0 vs 3.0.1) and `xdebug` (3.5.0 vs 3.5.3). CI passes every version as a build-arg, so the defaults are used only by local builds - which means anyone reproducing a bug locally got a different extension set than production, silently. `pecl` hid it by happily serving those older versions; PIE does not, because Packagist carries only what a maintainer tagged and msgpack 3.0.0 does not exist there at all, so the stale default became a hard build failure. `tests/test-arg-defaults.sh` now gates it
- **The CVE gate had no pre-merge signal, and the alarm that should have caught it died on a missing label** ([#47](https://github.com/cboxdk/php-baseimages/issues/47)) - two separate failures kept a twelve-day publishing outage invisible. First, the Trivy check visible on a pull request could not fail: it ran without `--exit-code`, `--ignore-unfixed` or `.trivyignore`, uploaded SARIF, wrote a summary table and passed whatever it found, while the real gate - same scanner, three more flags - lives in the `merge` job of `_build-image.yml`, which is skipped on `pull_request` events. So the artifact that would actually be promoted was never verified until after the merge, and no PR ever went red while every publish on `main` was blocked. That job now ends with the gate's exact invocation, placed last so a failure never costs the SARIF upload or the summary above it, and its Trivy is pinned to the same version the gate runs (0.70.0, was 0.69.3 - two vintages disagree about what counts as fixable, and a PR that passes here must not fail there). Second, and this is why nobody noticed: the weekly Go-binary CVE watch **did** detect all three CVEs, on 12 and 19 October, and then failed with `could not add label: 'security' not found`. The label does not exist in this repository, so no tracking issue was ever opened - just a red weekly run. The alert now creates the label if it is missing and falls back to opening the issue unlabelled, because a missing label must never be what silences a security alarm. Verified both directions: the gate's command exits 0 on a `php-base` built from the current pins, and exits 1 naming CVE-2026-78667, -78669 and -97031 on an image carrying the old cbox-init 3.8.2 binary
- **cbox-init 3.8.3 and fpm-exporter 3.1.2: the image publish pipeline is unblocked** - no php-base, php-fpm, php-cli or php-fpm-nginx tag had been promoted since 2026-10-08. The Trivy pre-promotion gate was failing on every run on `main`, and by design that moves no tags: the published images kept their old digests while `main` moved on, which is why the published php-fpm still carried cbox-init 3.7.1 twelve days after 3.8.2 was pinned here. The Debian layer scanned clean the whole time; the gate failed on the two Go binaries this image COPYs in. `cbox-init` carried Go stdlib 1.26.8 and `golang.org/x/net` v0.58.0, `fpm-exporter` carried stdlib 1.26.7, and between them they tripped CVE-2026-78667 (net/http DoS via crafted Range headers), CVE-2026-78669 (DoS via excessive HTTP/2 SETTINGS frames, present in both stdlib and x/net) and CVE-2026-97031 (crypto/tls DoS via ECH outer extension references) - all HIGH, all denial-of-service, and not theoretical for binaries that serve metrics on :9090/:9114 and a readiness endpoint on :9091. Both tools were rebuilt upstream on Go 1.26.10 (cbox-init also on x/net v0.60.0) and re-released; the three CVEs are gone from the artifacts rather than added to the `.trivyignore` baseline, which was the other option and the wrong one. Verified on the published binaries before pinning them: `go version -m` reports go1.26.10 and x/net v0.60.0, the checksums match, and a gate-equivalent Trivy scan reports 0 findings on each gobinary. No behaviour change in either tool
- **`PUID`/`PGID` were accepted and silently ignored on every image except php-fpm-nginx** ([#44](https://github.com/cboxdk/php-baseimages/issues/44)) - the docs present them as a property of these images ("the most common Docker problem"), but only php-fpm-nginx remapped anything. On `php-fpm`, `php-cli` and `nginx` the variables were read by nothing, so `www-data` kept uid 33 and every file the container wrote into a bind mount came out owned by somebody the host user could not edit - the exact problem the variables exist to solve. php-cli stung most: it is the image people mount a project into for `composer install` and `artisan`, and every artefact it produced was uid 33. The cause was duplication - php-fpm-nginx carried a private superset of the mapping function while `entrypoint-lib.sh` shipped a weaker copy that nothing called. There is one implementation now, in the library, and all four entrypoints call it. In the standalone `nginx` image the user remapped is `nginx` (uid 101), because that is who its workers run as, and its startup chowns follow it instead of targeting `www-data` - a user nginx does not run as. Rootless images still skip the mapping (the container is already the app user), a non-root container still warns instead of failing, and a non-numeric value now names the variable it came from (`PUID must be a number (got 'bob')`) instead of a bare "Value must be numeric"
- **Queue workers, the scheduler, Horizon and Reverb ran as root even when `PUID`/`PGID` mapped the app user** ([#34](https://github.com/cboxdk/php-baseimages/issues/34)) - php-fpm and nginx ran as the mapped `www-data`, every Cbox Init app process stayed root. Each cache file, compiled view, log line and git object a job wrote came out root-owned, and the php-fpm workers could not write there afterwards. cbox-init has supported `user:` on a process all along; the shipped `cbox-init.yaml` just never set it. The app processes now carry `user: ${CBOX_APP_USER:-}`, which the entrypoint resolves to `$APP_USER` (`www-data`) when the container starts as root. It resolves deliberately to EMPTY when the container cannot drop privileges at all - the rootless images, `--user 1000:1000`, OpenShift's arbitrary UID - because cbox-init fails a process closed when it cannot setuid, and "the workers run as the wrong user" is a far smaller problem than "the workers do not run"; there the container's own user already *is* the app user. `CBOX_INIT_PROCESS_<NAME>_USER` still wins over both. Fixed in php-cli as well
- **`WORKDIR` moved everything except the processes** ([#35](https://github.com/cboxdk/php-baseimages/issues/35)) - `working_dir` was hardcoded to `/var/www/html` in `cbox-init.yaml`, so on a release-based layout (`WORKDIR=/app/current`, the Envoyer/Forge/Deployer shape) the entrypoint, php-fpm and nginx used the real path while every worker crash-looped on `Could not open input file: artisan`. Each app process now starts in `${WORKDIR:-/var/www/html}`, as does the Laravel log tail in the php-fpm process, and php-cli's startup chown follows `WORKDIR` instead of always chowning `/var/www/html`
- **The default nginx template denied `/vendor/`, which broke the Statamic Control Panel and the Horizon dashboard** ([#37](https://github.com/cboxdk/php-baseimages/issues/37)) - the web root is `public/`, so `/vendor/` means `public/vendor/`, which is exactly where Laravel packages publish their browser assets. Every `/vendor/statamic/cp/build/assets/*.js` and `/vendor/horizon/*` request 404'd, and the CP never rendered. The project's own `vendor/` sits beside `public/`, not under it, so the rule was never protecting that; what it was really guarding against is `NGINX_WEBROOT` pointed at the project root by mistake, and for that it is PHP execution that matters. PHP under `/vendor/` is now denied next to the existing `storage/` and `wp-content/uploads/` rules - above the `\.php$` block, where it has to sit to win - and the directory itself is served. `node_modules`, `storage/logs`, `storage/debugbar`, `tests`, `.github`, `.vscode` and `.idea` are still denied outright
- **Release-based deploys took effect late, or partly** ([#38](https://github.com/cboxdk/php-baseimages/issues/38)) - `SCRIPT_FILENAME` and `DOCUMENT_ROOT` came from `$document_root`, so with `/app/current -> releases/<id>` PHP resolved every include through the symlink and opcache (`validate_timestamps=0` in production) kept serving the PREVIOUS release's compiled files until FPM was reloaded. Both now use `$realpath_root`, as Forge and Envoyer templates have for years, so each request carries the release's real path and a swap takes effect on the next one. `NGINX_USE_REALPATH_ROOT=false` restores the old behaviour; for a web root with no symlinks the two are the same string. `DOCUMENT_ROOT` is set AFTER `include fastcgi_params;` on purpose - that file defines it too, and of two definitions of one param the last one reaches PHP. nginx's own `open_file_cache` can still serve STATIC files from the previous release for up to 30s after a swap; that one is a reload away (`nginx -s reload` starts workers with an empty cache) and is now documented where the knob is
- **Node.js 22.23.3** (from 22.23.1): the images missed the 22.23.2 security release. npm's bundled `brace-expansion` 2.0.2 (CVE-2026-102276, fixed in 2.1.5) is still in npm 10.9.9 and goes into the `.trivyignore` npm baseline with the others that follow Node bumps, as does CVE-2026-102278 in the same package, published hours later; they had blocked every image build
- **cbox-init 3.8.2: a process's own `shutdown.timeout` is honoured, and `1`/`0` in an env override are no longer booleans** - the images set `global.shutdown_timeout: 30`, and that bounded the whole stop: a queue worker given `shutdown.timeout: 1800` to finish its job was force-killed after 30 seconds. cbox-init now waits as long as the longest stop an enabled process asks for (up to 3600; the container's own grace period must allow it). Env overrides are converted to the type of the field they set: `CBOX_INIT_PROCESS_<NAME>_SCHEDULE_MAX_CONCURRENT=1` no longer stops the container with "cannot unmarshal !!bool into int", and `..._USER=1` is the user `1`, not `true`. Also from 3.8.0/3.8.1: `shutdown.kill_timeout`, `user`/`group` on exec health checks and hooks, an exit acted on while a child still holds the process's output, nested env overrides no longer create phantom processes

### Added
- **The env contract test now checks PER-IMAGE consumption** - the existing check passes when a documented variable is consumed *anywhere*, which is the blind spot #44 lived in for as long as it did (and the 1.9.0 changelog already recorded the same shape for `PHP_OPCACHE_PRELOAD`). Variables the docs present as universal - `PUID`, `PGID`, `APP_USER`, `APP_GROUP` - must now be consumed by every image's entrypoint, directly or through a shared-library function it calls. Comments are stripped before the check, because a comment left behind while the code was deleted is exactly how such a gap hides
- **A server-level nginx include hook: `/etc/nginx/server.d/*.conf`** ([#40](https://github.com/cboxdk/php-baseimages/issues/40)) - http-level config already had `conf.d/*.conf`, but an app that needs a location in front of PHP - a full-page cache, a redirect map, an IP-restricted admin path - had to replace `default.conf.template` wholesale, which meant forking it and missing every later fix to the health endpoints, security blocks and fastcgi params. Files here are included inside the image's own server block, before its locations, so a regex block can take precedence over them; a `location /` of your own collides with the image's and `nginx -t` says so at startup, with the filename and line number
- **A Statamic static-caching preset: `STATAMIC_STATIC_CACHING=off|half|full`** ([#40](https://github.com/cboxdk/php-baseimages/issues/40)) - Statamic's full measure writes rendered pages as `.html` under `public/` and expects nginx to serve them without booting PHP, which is the whole point of it. Those rules replace `location /`, so they cannot live in a drop-in next to it; `full` renders Statamic's documented chain instead, with non-GET requests and `?live-preview=` always reaching PHP. `STATAMIC_STATIC_PATH` (default `static`) and `STATAMIC_STATIC_IGNORE_QUERY_STRINGS` (default `false`, like Statamic's own) match the app's config; a mismatch is safe in both directions - nginx misses the file and the request falls through to PHP. The default comes from `STATAMIC_STATIC_CACHING_STRATEGY` when that is in the container's environment, which is the variable Statamic's own config reads, so the two halves cannot drift apart. `half` needs nothing from nginx and is accepted so the same value can be set in both places. On a read-only `/etc/nginx` the preset would exist only in a config that cannot be written, so it now refuses to boot rather than quietly sending every page back through PHP
- **`tests/e2e/scenarios/test-nginx-template.sh`** - the regression net for #38 and #40, with the decisive case as a real test: two releases on disk, a `current` symlink, `opcache.validate_timestamps=0`, and a swap that must show up on the very next request with no FPM reload and no cache flush. Plus `NGINX_USE_REALPATH_ROOT=false` restoring `$document_root`, `HTTP_HOST` surviving the new param ordering, a location served from `server.d`, and the static-caching chain including its POST and live-preview bypasses. 13 passes on the fixed image, 6 failures on the one before it. The #37 rules joined `test-security.sh`, next to the other deny rules, with a published `public/vendor/<package>/app.js` fixture asserting 200
- **`tests/e2e/scenarios/test-app-processes.sh`** - the regression net for the three above: the queue worker's uid equals the php-fpm pool's, a file the worker wrote is still writable by php-fpm's user, the workers start in `$WORKDIR` on a real symlink-release tree, `CBOX_INIT_PROCESS_QUEUE_DEFAULT_SCALE=1` loads and starts exactly one worker, and an explicit `_USER` override still wins. Verified in both directions - 11 passes on the fixed image, 7 failures on the one before it. No services needed: the fixture's `artisan` stand-in records its own cwd and uid and then idles, so the whole scenario is plain `docker run`
- **`docs/guides/symlink-releases.md`: zero-downtime symlink releases** ([#39](https://github.com/cboxdk/php-baseimages/issues/39)) - the Statamic guide covered mount mode and baked mode, and skipped the most common single-server shape of all: `releases/<id>`, shared `storage/`, and a `current` symlink swapped atomically. It crosses several things these images decide for you, and each one is silent when it goes wrong, so the page is the whole sequence with the traps where you meet them: `docker exec` runs as root and leaves caches the FPM workers cannot write (`-u www-data`); `ln -sfn` alone is not atomic and serves a 404 in the gap (`ln -sfn` + `mv -Tf`); `PHP_FPM_MEMORY_LIMIT` and `PHP_FPM_REQUEST_TERMINATE_TIMEOUT` are pool admin values that a mounted `php.ini` cannot override, while the CLI SAPI *does* see it - so the same code works from a worker and dies under a web request; nginx's `open_file_cache` can serve static files from the previous release for 30s after the swap; and a PHP-FPM reload, which `$realpath_root` makes unnecessary, needs `kill -USR2` on a master with no pid file (measured: USR2 dropped 0 of 5,624 requests under load, `cbox-init restart php-fpm` dropped 37). Plus the Statamic specifics, taken from Statamic's own zero-downtime tip rather than guessed: the Stache must not be shared between releases (a per-release cache store or Redis prefix, not an env var), `stache:warm` and `static:warm`, and the CP's `public/vendor/` assets. Verified by rehearsing it: six swaps, eight concurrent clients, 5,698 requests, zero non-200, every swap live on the next request
- **`tests/test-docs-links.sh`** - every relative link and heading anchor in `/docs` must resolve. cbox.dk serves that tree, so a dead link there is invisible from the repository: nothing renders it in CI and nothing clicks it. Two were already dead - a `./changelog` pointing at the docs copy this repo deliberately does not keep, and a `#php-ini` anchor for a heading called "PHP.ini Customization". Anchors follow GitHub's slug rules, which is what the existing links assume (an emoji leaves behind the space it came with, hence `#-management-api`). External links are not fetched; an offline lint job should stay offline

## [1.9.1] - 2026-09-24

### Fixed
- **cbox-init 3.7.1: removed or scaled-away processes no longer alert forever** - cbox-init left stale series behind whenever a process or instance went away on purpose. A live scale-down, a lower `scale` through a reload or API edit, removing a process, or turning it into a scheduled task all left `cbox_init_process_up` at 0 for good, so a `process_up == 0` alert fired on something the operator removed on purpose. Scheduled tasks also kept their old `desired_scale` and health status, which set off scale-drift and health alerts. Each of those paths now drops the series. No metric or label names changed, so existing dashboards and alerts keep working
- **The cbox-init Grafana dashboard and docs queried labels cbox-init does not emit** - `cbox_init_process_up`, `_restarts_total`, `_current_scale`, `_desired_scale` and `cbox_init_health_check_status` carry the process name under `name`, but the dashboard, `observability/README.md` and the docs selected on `process=` (and `check_type`, which is `type`), so the status, queue and health panels showed nothing. Only the resource metrics (`cbox_init_process_cpu_percent`, `_memory_bytes`, ...) use `process`. The docs now state the exact labels and the `instance` → `exported_instance` rename Prometheus applies under the default `honor_labels: false`
- **Panels and docs for metrics that do not exist are gone** - `cbox_init_process_cpu_seconds_total` was never a cbox-init metric; the CPU panel now uses `cbox_init_process_cpu_percent` (unit `percent`, not `percentunit`), and the memory panel shows RSS only instead of RSS and VMS under one legend. The whole `cbox_init_scheduled_task_*` family, its dashboard row and its alert rule were fiction too; cbox-init removed them from its own docs in August. The docs now point at the schedule API instead. The memory and CPU panels say they need `CBOX_INIT_GLOBAL_RESOURCE_METRICS_ENABLED=true`, because cbox-init ships with resource metrics off

## [1.9.0] - 2026-09-21

### Security
- **Session cookies were not HttpOnly** - these images ship their own `php.ini`, so the ENGINE defaults applied: `session.cookie_httponly` off and `session.use_strict_mode` off, where `php.ini-production` turns both on. Any XSS could read the session cookie, and a session id the attacker chose was accepted (fixation). Exactly the same trap as the `register_argc_argv` note already in that file. Laravel sets all three itself from `config/session.php` so Laravel apps were never exposed; the ones that were are anything calling `session_start()` directly - plain PHP, WordPress, legacy code. Now `cookie_httponly=On`, `use_strict_mode=1`, `cookie_samesite=Lax`. `cookie_secure` stays unset on purpose (it would break every local http:// container - `PHP_SESSION_COOKIE_SECURE=1` in production). The e2e security scenario now asserts these hard instead of warning. Prompted by serversideup/docker-php v5.0.0-beta1, which fixed the same default

### Fixed
- **`opcache.interned_strings_buffer` was too small for Laravel, measured** - 16M, while a single warm request through a real Laravel HTTP kernel interns **19.58M**. Past the ceiling, strings fall back to per-process storage, paid for by every worker, with no error anywhere. Now 32M. The rig: Laravel 13 with livewire, horizon, spatie/laravel-permission and sanctum, config/route/view cached, booted through `$app->handleRequest()` on `php-cli:8.5-bookworm` - warm set 633 scripts / 116.1 MB / 19.58 MB interned, versus 10,020 scripts / 268.2 MB / 40.93 MB when every `.php` file in the project is compiled
- **The other two OPcache numbers were checked and deliberately left alone.** `memory_consumption` stays 256 (2.2x headroom over the 116 MB warm set; raising it would cost shared memory in every small container to buy nothing) and `max_accelerated_files` stays 20000 (the compile-everything case is 10,020). Symfony's performance guide recommends 32531 and that number gets copied around the PHP world - for Laravel it is a 3x over-provisioned hash table

### Added
- **`PHP_OPCACHE_PRELOAD` and `PHP_OPCACHE_PRELOAD_USER`** - the images compile FFI with `ffi.enable=preload`, which is upstream's own default and the right one, but offered no way to preload anything: the only sanctioned path to FFI was closed and the extension was dead weight. A missing script is caught at boot with a named cause instead of PHP's startup fatal, which names the ini setting and not the fact that the path does not exist. `preload_user` defaults to `www-data` on root images and is left to PHP on rootless ones. Wired in **both** php-fpm and php-fpm-nginx - the first cut only did php-fpm-nginx while the docs promised it everywhere, which is the documented-but-dead failure this repo has a contract test for (the test passes when a variable is consumed *anywhere*, so it could not catch a per-image gap). Not wired in php-cli on purpose: `opcache.enable_cli` is off there, so a preload would be built and thrown away once per process
- **E2E smoke test now runs on arm64 as well as amd64** - every test job was `ubuntu-24.04`, so the arm64 manifests we publish on every build shipped on the strength of "it compiled" and nothing had ever executed one. GitHub's ARM runners are free for public repositories, so the honest version costs a runner, not money
- **`docs/advanced/custom-extensions.md`: how to actually use FFI** - the images ship FFI with `ffi.enable=preload` and, until this release, no way to preload; now there is one, and the recipe is written down. Both traps are in there because both were hit while verifying it: a `static` property assigned during preload is empty again at request time (preloading persists declarations, not state - use `FFI::load()` with an `FFI_SCOPE` and `FFI::scope()` per request), and `ffi.enable=preload` does NOT gate the CLI SAPI, so a working CLI script proves nothing about what FPM allows. Verified end to end: without the preload `FFI::scope('LIBC')` fails with `Failed loading scope`, with it the call returns
- **The security E2E scenario runs on every push** - it only ran on a manual dispatch before, which is how `session.cookie_httponly=0` shipped with a test file sitting in the repo that would have caught it

## [1.8.0] - 2026-09-16

### Changed
- **One changelog** - `CHANGELOG.md` at the repository root, and nothing else. cbox.dk takes the changelog from the root file, so the `docs/changelog.md` copy bought nothing and is deleted, along with the lint gate that was supposed to keep the two in step: it compared them in one direction only (root must carry docs' newest release), so it could fail when the root fell behind and not when docs did. Docs did, sitting at 1.5.1 for two minor releases while the root reached 1.7.0, green the whole way

### Added
- **`cboxdk/telemetry-native` ships in every tier from slim up (opt-in, `PHP_TELEMETRY_NATIVE=true`)** - the native half of `cboxdk/laravel-telemetry`: a statistical CPU profiler on a per-thread CPU timer, native timing for PDO/Redis connects and `curl_exec`, bounded runtime counters, and a signal-safe crash recorder that re-raises so the process still dies with its core dump. laravel-telemetry can say a request burned 410 ms of PHP CPU; this says which call stacks burned it. Built from source at the pinned tag (it is not on PECL), PHP 8.3+ only - the 8.2 images skip it and say so. **Off by default because it is pre-1.0 and its crash recorder installs fatal-signal handlers, NOT because it costs anything**: upstream's FPM measurements put loading it, installing the hooks and arming the recorder inside the harness's own noise floor, and profiling every request at 1 ms between nothing and ~5%. Same read-only-safe mechanism as the otel gate - the ini lives outside the default scan dir and the entrypoints append it to `PHP_INI_SCAN_DIR`, so nothing is written at boot. `PHP_TELEMETRY_NATIVE_AUTO=true` additionally opens a unit at `RINIT` so profiles cover framework boot: right for FPM, deliberately a separate switch because `RINIT` fires once per *process* in queue workers and Octane. The build asserts both the version it produced and `timer_backend=posix-thread-cputime`, so a silently wall-clock profiler fails the image instead of shipping. The 8.6 beta lane attempts it too, from the same pinned source tag: `OK cbox_telemetry source:v0.1.0 posix-thread-cputime` on 8.6.0beta2 - it compiles and runs a real per-thread CPU timer there despite declaring `^8.3|^8.4|^8.5`
- **PHP 8.6 beta lane, all four tiers (experimental, issue #23)** - `php-base/Dockerfile.php86-beta` builds slim/standard/chromium/dev against `php:8.6-rc` with the pecl-free PIE path, weekly and on demand, pushing clearly-marked `8.6-rc-bookworm{-slim,-,-chromium,-dev}-beta` tags. Blocked extensions are ATTEMPTED tolerantly: failures land in a per-image report (surfaced in the CI job summary) instead of killing the build, so the report flips to OK the week upstream tags an 8.6 fix. Discoveries so far on 8.6.0beta2: the stable `pie` binary refuses to run on 8.6 (nightly required); `mbstring` must be installed explicitly; 8.6's gd links libwebpdemux/libwebpmux; **all 24 php-src extensions across the tiers compile** (incl. soap/xsl/ldap/sysv*); **SPX does NOT compile on 8.6 - v0.4.22 nor master, a genuine upstream gap**; released redis/apcu/msgpack/imagick fail in make as predicted, but **all six blockers build from their dev branches** (redis dev-develop at 6.3.0RC1, apcu dev-master, msgpack dev-master, imagick dev-master, xdebug 3.6.0alpha1, pcov's unmerged fix branch dev-issue-php86a2), so the beta images carry the full production extension set except vips and SPX - and the -DEV attempts retire themselves the week released tags land. Browser stack (chromium, chromedriver, baked Playwright) carries over unchanged; mongodb + opentelemetry via PIE, otel behind the same opt-in gate as production

### Fixed
- **`php-base` and `php-cli` dev tiers shipped without `git`** - `dev-base` listed git among its build deps and then ran `apt-get purge -y --auto-remove $PHPIZE_DEPS git`, so the one tier that exists for CI and local development lost it; `--auto-remove` took `git-man`, `liberror-perl` and `patch` (which cweagans/composer-patches needs) along with it. Verified against the published images rather than the source: `git --version` is `not found` in both `php-base:8.4-bookworm-dev` and `php-cli:8.4-bookworm-dev` (which extends php-base directly), while the standard tiers of both have it. `php-fpm` and `php-fpm-nginx` dev images are NOT affected - they build FROM the official php-fpm image with their own apt layer and only COPY extensions out of php-base. git is a runtime dependency installed in slim-base - the baked `safe.directory = *` exists solely to make it work on bind-mounted apps - so it is no longer named in the dev tier's install or purge at all; the SPX clone uses the git that is already there. Rebuilt and confirmed: the dev tier now drops nothing relative to the chromium tier it extends. New `tests/test-runtime-deps.sh` fails any stage that purges a package slim-base installs as a runtime dep (verified to fail on the old line), and the e2e base scenario asserts git/ssh/unzip/curl plus `safe.directory` on the built image
- **arm64 built OpenTelemetry from the Dockerfile default, not `versions.json`** - the shared build workflow has two near-identical jobs, and only the amd64 one read `extensions.opentelemetry` out of `versions.json` and passed it as a build arg. The arm64 job fell back to the `ARG OPENTELEMETRY_VERSION` baked into `php-base/Dockerfile`, so the moment the weekly updater bumped the pin, the two architectures behind the same tag could carry different otel versions until somebody also edited the Dockerfile default. Both jobs now read and pass it; the version steps and php-base build-arg blocks are byte-identical between them, and the remaining differences are genuinely arch-specific (artifact name, the amd64-only disk-space step)

## [1.7.0] - 2026-09-14

### Added
- **Pest v4 browser testing works out of the box on the chromium tier** - the released pest-plugin-browser cannot use a system Chromium (Playwright allows no executable override; watch pest-plugin-browser#243), so the image bakes Playwright's own Chromium at `PLAYWRIGHT_BROWSERS_PATH=/ms-playwright`, revision-refreshed to `playwright@latest` by the weekly rebuild: `composer require pestphp/pest-plugin-browser && npm i playwright && vendor/bin/pest` with zero browser downloads. Launch smoke validated (root, no sandbox flags - Playwright defaults chromiumSandbox=false). Both plugin majors verified individually end-to-end against the same baked revision: Pest 4 (4.7.8 + plugin 4.3.1) and Pest 5 (5.1.4 + plugin 5.0.1), real composer projects, real browser tests, zero downloads
- **Zero-download Laravel Dusk** - `chromium-driver` added to the chromium tier; apt keeps it version-matched with chromium (validated: 152.0.7977.82 == 152.0.7977.82), so `dusk:chrome-driver` downloads are unnecessary. Recipe in the new browser-testing guide
- **Screenshot-fidelity fonts** (`fonts-noto-color-emoji`, `fonts-unifont`, `fonts-freefont-ttf`) on the chromium tier - screenshot assertions render glyphs instead of tofu
- **`docs/guides/browser-testing.md`** - Pest v4 and Dusk recipes, the Playwright version rule and its skew symptom, stability hints (--ipc, PID-1 reaping already covered by cbox-init)
- **GitHub Actions guide + standing verification** - `docs/guides/github-actions.md`: run CI inside the exact image you deploy (job containers with checkout working out of the box thanks to the baked `safe.directory`), databases as sibling services, browser tests with zero Playwright downloads, and php-fpm-nginx as a health-gated service container. Every claim is continuously proven by `.github/workflows/verify-actions-usage.yml` in a real runner, re-run weekly right after the image rebuilds - verified green before this release
- **E2E: pest-browser readiness scenario** - asserts the baked browser, env, chromedriver pairing, fonts, and a real playwright@latest launch against the baked build; verified red on pre-fix images

## [1.6.3] - 2026-09-13

### Added
- **Statamic guide: deployment modes** - mount mode vs baked (immutable) images, the multi-stage build pattern, and git-backed content on a volume in baked mode - including the empty-volume trap (a not-yet-existing volume mounted over a baked path yields an empty directory and a 404, hit while validating the pattern). Both modes verified against a real Statamic install on this image

## [1.6.2] - 2026-09-13

### Added
- **Statamic git integration works out of the box** - `openssh-client` (ssh + ssh-keyscan) is now in every runtime tier, and `safe.directory = *` is baked into `/etc/gitconfig`: git 2.35+ otherwise refuses bind-mounted repos owned by another UID ("dubious ownership"), the classic Statamic-in-Docker failure. Validated end-to-end against a real private GitHub repository: a genuine Statamic install in the container, `php please git:commit` as www-data, commit AND automatic push over SSH with a deploy key. New `docs/guides/statamic-guide.md` carries the full recipe including the ssh key-permission trap (0400 owned by the runtime user; ssh hard-refuses world-readable keys)
- **E2E: git-integration plumbing scenario** - asserts git/ssh/ssh-keyscan presence, `git status` as www-data in a root-owned repo (safe.directory), and commit+push as the runtime user to a bare remote. Verified failing on pre-fix images and green on this one

## [1.6.1] - 2026-09-11

### Changed
- **php-fpm-nginx defaults to the unix socket (`PHP_FPM_LISTEN=unix`)** - decided on the dedicated-hardware rig: +21% on the transport path over plain TCP at both 2 and 8 vCPU, the cleanest open-loop tail of any variant (p99.9 4.6ms), Laravel/work/static unchanged (the -3% Laravel reading was re-tested with an interleaved A/B and did not reproduce). The laptop measurement that previously reversed this did not transfer to cloud cores, where the per-request connect cost weighs ~3x heavier. `PHP_FPM_LISTEN=tcp` restores the classic pair; **standalone php-fpm keeps TCP** (remote FastCGI is its purpose); keepalive stays opt-in (+9% peak on micro but 742ms p99.9 recycling spikes - the wrong tradeoff for a default). On read-only rootfs the default degrades gracefully to the baked TCP set as before; an explicit `unix` still refuses loud

### Fixed
- **The container healthcheck is transport-aware** - it hardcoded TCP :9000 for the FPM probe, so a socket-mode container ran (unhealthy) forever (Docker healthchecks cannot see entrypoint exports, so the check now detects the live socket file instead of reading env). Caught by the benchmark rig the hour the default flipped

## [1.6.0] - 2026-09-11

### Added
- **The benchmark page is now real** - full rewrite of `docs/reference/benchmarks.md` on dedicated cloud hardware (2-box Hetzner EPYC rig, one machine under test, one generating load over LAN): disclosed methodology, image digests, coordinated-omission-corrected tails, committed raw JSONL data, and the losses printed next to the wins. The laptop-era numbers are retired. The whole rig ships in `bench/cloud/` and is reproducible on two fresh Ubuntu boxes
- **cbox-init 3.7.0** - boot-profile CPU cap 2.5 workers per core (was 4), measured on the same rig: the 4x cap booted memory-ceiling pools that lost to smaller competitors on every PHP axis; at 8 CPUs both stacks now converge on the same worker count and the Laravel result is a statistical tie

### Fixed
- **`entrypoint-lib.sh` now ships in the same layer as the entrypoint that sources it** (all php-fpm-nginx/php-fpm/php-cli targets) - an image whose entrypoint came from a newer repo state than its inherited base layer could call a lib function that did not exist yet and die with exit 127 at boot. Found the hard way when the benchmark rig built a fresh entrypoint against a registry base
- **Zero-loss `docker stop` under load** - cbox-init 3.6.0 stops processes in reverse-dependency LEVELS (nginx fully exits before php-fpm is signalled; previously both got their signals within 50µs and nginx served 502s from a draining backend). Measured proxy-free: 2-12 broken requests per stop before, **0-5 after** - the first zero-loss stops this stack has measured
- **Explicit graceful-stop contracts for every Laravel worker process** - queue workers get SIGTERM with a job-friendly 60s timeout (queue:work finishes the job in hand), Horizon gets `horizon:terminate` + 90s, scheduler/reverb SIGTERM + 10s - in both root and rootless supervisor configs. Previously only Horizon had an explicit shutdown block and everything else rode the 30s global default
- **Build chains serialized per ref** - concurrency groups on all five build workflows: two chains can no longer race the same tags (the exact mechanism behind the brief -v1 content mixup on 2026-09-10)

### Changed
- **The OpenTelemetry extension is opt-in (`PHP_OPENTELEMETRY=true`)** - loading it enables the Zend observer API, which taxes every PHP function call even with no OTel SDK installed: measured on dedicated EPYC hardware at **-18.5% throughput on a Laravel app** (0% on tight-loop code; the cost scales with function-call density). This was the single largest gap against serversideup on the cloud benchmark - with the extension unloaded the same image went from -11% to **+5% on the Laravel fixture**. The ini now lives in `conf.d-otel/`; the entrypoints append it to `PHP_INI_SCAN_DIR` when enabled, so the gate works on read-only filesystems
- **`open_basedir` is no longer set by default** - the restriction disables PHP's realpath cache entirely, measured at **-39% throughput on the Laravel benchmark fixture** (382 -> 625 rps at 2 CPUs; it hid at ~3% on single-file endpoints). The container boundary carries the isolation; re-enable the LFI defense-in-depth per deployment with `PHP_OPEN_BASEDIR` (the curated path list that keeps system-metrics alive under it is in the environment reference). With the restriction gone, the tuned realpath-cache settings (4096K/600s) actually apply for the first time
- **FastCGI keepalive: pool default raised to 32, stays opt-in** - `NGINX_FASTCGI_KEEP_CONN=on` measured +25-29% on sub-ms endpoints at 2 CPUs, but **-12% on the Laravel fixture** and worse over the unix socket - a micro-request optimization, not a universal one, so it remains off by default. The pool default is now 32 (was 8): the small pool interacted with `pm.max_requests` worker recycling into second-long tail stalls (CO-corrected p99 534ms at 8 conns, 8.4ms at 32 - found by the coordinated-omission-aware harness, invisible to wrk's closed loop)
- **The v2 channel is postponed; main is the v1 channel again** - the socket-as-default experiment was measured and reversed: with keepalive as the tcp default, tcp beats the socket outright (15.2k vs 13.3k) and keepalive-over-socket is counterproductive (12.2k). The unix socket remains the first-class opt-in it has been since 1.4.0. Kept from the v2 work because they are right regardless: channel-pinned FROM tags (`BASE_CHANNEL`), serialized build chains, the read-only-rootfs fallback mechanics, and the `release/v1` branch (now dormant; main builds `-v1` again)

## [1.5.1] - 2026-09-10

### Fixed
- **Zero-loss `docker stop` under load** - cbox-init 3.6.0 stops processes in reverse-dependency LEVELS (nginx fully exits before php-fpm is signalled). Measured proxy-free: 2-12 broken requests per stop before, **0-5 after**
- **Explicit graceful-stop contracts for every Laravel worker process** - queue workers SIGTERM + 60s (queue:work finishes the job in hand), Horizon `horizon:terminate` + 90s, scheduler/reverb SIGTERM + 10s, in both supervisor configs
- **Build chains serialized per ref** (concurrency groups) and **channel-pinned FROM tags** (`BASE_CHANNEL`), closing the race that briefly left `-v1` tags carrying an older build's content on 2026-09-10
- **Release-asset downloads retry** - transient fetch failures no longer fail whole build chains

## [1.5.0] - 2026-09-10

### Added
- **cbox-init 3.5.0 with fpm-tune v1.3.0 - a saturated pool converges to its measured parallelism** - with `CBOX_FPM_TUNE=true` + `CBOX_INIT_GLOBAL_FPM_TUNE_CPU_CEILING=true`, a CPU-saturated pool is now CUT to the cores it actually drives (kernel tick deltas) x headroom, instead of being held oversized ([cboxdk/fpm-tune#18](https://github.com/cboxdk/fpm-tune/pull/18)). Live proof on the benchmark harness: a 24-worker pool saturating 2 cores cut to 4 at the trust point - **+25% throughput (318 -> 392-398 rps), fifteen stable windows, one resize event in 46 minutes** - landing exactly on the worker-sweep's measured optimum. Double-gated: the ceiling env AND a trusted baseline; io-shaped pools on a busy host are explicitly protected

### Security
- **PHP execution blocked from user-upload trees** - `/storage/*.php` and `/wp-content/uploads/*.php` are denied in nginx before the PHP handler, PATH_INFO-safe (`(/|$)` anchored). A file uploaded to Laravel's public disk could previously be executed by requesting it directly (the Livewire-CVE class; a comparable image shipped a bypassable version of this block)
- **`register_argc_argv = Off`** - official PHP images ship no base php.ini, so the engine default (On) applied: a web request's query string became `$argv` in scripts that consult it (the CVE-2024-56145 class of RCE). CLI is unaffected (its SAPI always populates argv)
- **`/var/www/html` no longer sticky + world-writable** - upstream ships it 1777, letting any process in the container drop files beside the app, and making root-created symlinks unreadable by other UIDs under the kernel's `protected_symlinks` (docker-library/php#1556's bizarre-EACCES class). Now 0755, owned by the runtime user
- **Weekly Go-binary CVE watch** - the pinned cbox-init/fpm-exporter binaries carry a Go dependency tree that ages independently of apt; a new weekly scan opens a tracking issue the moment they carry fixable CRITICAL/HIGH CVEs, giving lead time before the image Trivy gate (which already scans gobinary targets) would block the weekly rebuild. A competitor shipped stdlib CVEs in every image for 21 months by not watching this

### Fixed
- **Graceful shutdown actually graceful: PHP-FPM now stopped with SIGQUIT** - FPM treats SIGTERM (the previous effective stop signal in every variant) as IMMEDIATE termination, so every `docker stop` and rolling deploy severed in-flight requests. cbox-init now sends SIGQUIT to php-fpm and nginx (bounded by `process_control_timeout` 10s + supervisor timeout), and the single-process php-fpm image sets `STOPSIGNAL SIGQUIT`. The ecosystem's S6-based images fought this for two years without a clean fix; a Go PID 1 makes it a config line
- **The FPM pool directory is now owned outright** - upstream reshuffled directives between `docker.conf` and `zz-docker.conf` in PATCH releases (docker-library/php#1635) and `zz-docker.conf` loads after our pool file, so a future upstream change could silently override the env-driven listen address - the exact failure that broke unix-socket setups ecosystem-wide in 8.4.17/8.5.2. Upstream's pool files are deleted at build; everything they provided lives in our own files; and the entrypoint now ASSERTS the effective listen (`php-fpm -tt`) equals what it configured, failing loud at boot instead of mysterious 502s
- **nginx `worker_processes` sized from the container's CPU limit** - nginx's `auto` reads the HOST's core count, so a 2-CPU-limited container on a 64-core node spawned 64 workers (serversideup#199, closed unfixed there). Both nginx images now compute it from the cgroup quota at boot, the same no-assumptions rule the FPM pool already follows; `NGINX_WORKER_PROCESSES` overrides, `auto` restores nginx's behavior
- **Rootless php-fpm: the env-driven pm surface actually works now** - the config directories were not writable by the runtime user, so the pm-mode and env-override drop-ins silently never applied in the single-process rootless image (masked until now by upstream's www.conf, whose removal exposed it as a CI smoke failure). The directories are now runtime-owned like php-fpm-nginx's, a default dynamic drop-in with env placeholders is BAKED into the image (FPM expands `PHP_FPM_*` itself, so read-only rootfs boots), and an explicit non-dynamic `PHP_FPM_PM` that cannot be written refuses to boot rather than silently running the wrong process manager. Bonus: `PHP_FPM_PM=ondemand`/`static` now work in rootless at all
- **`readOnlyRootFilesystem` no longer kills the container** - with only `/tmp` and `/run` writable, the nginx config render died hard even though a perfectly good baked default.conf ships in the image. Now: no `NGINX_*` env set → boot on the baked config with a clear warning (verified: HTTP 200 under `--read-only`); `NGINX_*` overrides set → fail loud naming exactly which variables could not be honored (silently ignoring explicit config would be worse). Docs gained the full emptyDir layout for the env-driven surface
- **Init scripts: version-sorted, no silent skips** - `/docker-entrypoint-init.d/` ran in glob order (`10-a.sh` before `2-b.sh`), silently skipped non-executable `*.sh` files, and swallowed failures. Now `sort -V` ordered, non-executable scripts log a warning, and `CBOX_INIT_SCRIPTS_STRICT=true` aborts boot on a failing script
- **`LARAVEL_MIGRATE_ENABLED` hardened for real fleets** - `--isolated` was passed unconditionally, but its cache lock cannot bootstrap on a FIRST deploy whose cache table does not exist yet (chicken-and-egg); now auto-detected with fallback (`LARAVEL_MIGRATE_ISOLATED=auto|true|false`). A not-yet-reachable database is retried with backoff (`LARAVEL_MIGRATE_RETRIES`, default 5) instead of crash-looping

### Added
- **Writable-path preflight that names the path** - the single biggest support category across every PHP image project is a bind-mount "Permission denied" diagnosed over days. The entrypoint now checks the detected framework's writable tree (Laravel `storage/`+`bootstrap/cache`, Symfony `var/`, WordPress uploads) and prints the offending path, its owner, and the runtime UID with the exact fix; `CBOX_PREFLIGHT_STRICT=true` aborts boot instead
- **Worker healthchecks for php-cli** - `healthcheck-worker.sh`, `healthcheck-schedule.sh`, `healthcheck-horizon.sh` ship in the CLI image, so queue/scheduler/Horizon containers get a real health signal instead of reusing a web check that lies in both directions
- **Optional FastCGI connection pooling** - `NGINX_FASTCGI_KEEP_CONN=on` + `NGINX_FASTCGI_KEEPALIVE` (default 8) pool nginx→FPM connections; off by default (idle pooled connections occupy FPM workers on small pools), valuable on CPU-throttled runtimes (Cloud Run) and very high rps
- **`PHP_FPM_MEMORY_LIMIT` env** (default 256M, unchanged) - the pool's per-worker memory_limit was hardcoded; now a first-class knob, deliberately FPM-only so CLI (composer/artisan) can diverge
- **OpenTelemetry extension in standard+ tiers** - enabled but inert until the application installs the OTel SDK (~0.3MB on disk, no hooks register without it). The alternative ecosystem answer is APM agents that fight PID 1
- **HEALTHCHECK `--start-interval=3s`** on every image - readiness surfaces in seconds during startup instead of waiting out the steady-state interval (Docker 25+; older engines ignore it)
- **Upstream preflight before the weekly build chain** - verifies `php:X-{cli,fpm}-bookworm` exists with BOTH architectures before any build starts; upstream rollouts fill manifests in gradually and have shipped wrong-arch pulls and days-stale tags. A failed preflight leaves last week's good tags in place
- **Bookworm suite watch** - upstream drops Debian suites in UNANNOUNCED patch releases (bullseye vanished mid-LTS); a weekly job alerts the week bookworm stops receiving upstream patches, with the migration playbook in the alert
- **Env contract test in CI** - every env var the docs promise must be consumed by the images; documented-but-dead variables (a chronic ecosystem disease: competitors shipped years of them) now fail lint. Found and fixed 3 on day one
- **PR test images** - every same-repo PR publishes `ghcr.io/cboxdk/php-baseimages/dev:pr-<N>` (php-fpm-nginx standard, amd64) so a fix can be verified by the reporter before merge
- **Docs: restricted runtimes guide** (Cloud Run/GKE/read-only rootfs/arbitrary UIDs) and four field-tested troubleshooting entries (ENTRYPOINT-resets-CMD, readv-reset = FPM segfault, mount-files-not-dirs, the un-strippable `error_log()` prefix)
- **PHP 8.6 readiness tracked in #23** - PIE migration (pecl is gone in 8.6), the NTS/ZTS decision, and the trixie migration playbook (benchmark first: the previous suite jump carried a 30-40% CPU regression for others)

## [1.4.0] - 2026-09-09

### Added
- **cbox-init 3.4.0 with fpm-tune v1.2.0 - the CPU ceiling now works for fast requests** - fpm-tune computes an aggregate CPU shape from worker tick deltas whenever per-request sampling is blind (requests under 50ms, or a pool so saturated no worker is idle at scrape time - [cboxdk/fpm-tune#14](https://github.com/cboxdk/fpm-tune/issues/14)). Verified end-to-end on the benchmark harness: a 3ms-request flood that always left `cpu_readings` at 0 now classifies, the ceiling engages, and the pool holds its size through 100s of saturation. This was the last piece of the fpm-tune worker-sizing regression the benchmark found (an 11-worker pool on a 2-core CPU-bound workload whose measured optimum is 2-4)
- **Benchmarks page in the docs** - the measured scaling proof against the field (ServerSideUp, webdevops, trafex, DIY vanilla, Apache, FrankenPHP): static worker defaults lose throughput when the container grows (DIY 0.82x hello going 2c->4c with its pm.max_children=5 default), while these images size from real limits at boot and correct from live measurements (1.7-2.1x). See docs/reference/benchmarks.md
- **Process-manager modes as first-class envs** - `PHP_FPM_PM=dynamic|ondemand|static` (default dynamic, unchanged behavior). ondemand spawns workers per burst and lets idle ones die (`PHP_FPM_PROCESS_IDLE_TIMEOUT`, default 10s) - the right shape for bursty/low-traffic pods, and what trafex ships as its default. Mode-specific directives are written as a drop-in so no mode boots with another mode's directives; fpm-tune is already mode-aware upstream (resizes only max_children for non-dynamic pools, and its advice engine flags mode/workload mismatches). Completed the pm env surface while at it: `PHP_FPM_MAX_SPAWN_RATE` (32), `PHP_FPM_LISTEN_BACKLOG` (511), and `PHP_FPM_REQUEST_TERMINATE_TIMEOUT`/`PHP_FPM_REQUEST_SLOWLOG_TIMEOUT` now actually drive the pool (previously hardcoded 60s/5s while the docs promised the env)
- **Unix-socket transport for the nginx->FPM hop** - `PHP_FPM_LISTEN=unix` serves FastCGI over a unix socket instead of TCP loopback: measured ~+23% PHP requests/second on the same hardware. TCP stays the default (`PHP_FPM_LISTEN=tcp`) because both have real use cases - sockets for single-container throughput, TCP for anything that reaches FPM from outside the container. nginx, the health probe (exec socket check), fpm-exporter autodiscovery and fpm-tune all follow the transport automatically; `PHP_FPM_SOCKET_PATH` overrides the location; works in root and rootless (rootless images now ship a writable `/run/php`)

## [1.3.0] - 2026-09-09

### Added
- **cbox-init 3.3.0 with fpm-tune v1.1.0** - a pool that queues while the host's CPU is full is now HELD at its current size instead of grown ([cboxdk/fpm-tune#15](https://github.com/cboxdk/fpm-tune/pull/15)): CBOX_FPM_TUNE no longer trades CPU-bound throughput (measured -16% before) for workers no core can run. Verified end-to-end on the benchmark harness: 90s saturated CPU load, pool steady at its size, throughput equal to the untuned default (363 vs 360 rps). Also exposes `fpm_tune.cpu_ceiling`/`cpu_headroom` (init#142) for CPU-bound pools with >=50ms requests

### Changed
- **Extension bumps from the first working weekly PR** - apcu 5.1.28, mongodb 2.5.2, msgpack 3.0.1, xdebug 3.5.3, uuid 1.3.0, excimer 1.2.6 (all verified on PECL)

### Fixed
- **Weekly update automation hardened after its first live run** - the workflow committed its own log files into the PR (outputs now live in runner temp and the PR only adds versions.json), and the Node.js fetcher wrote a bare major ("24") that would break the image build while silently jumping LTS lines - it now tracks patches on the current LTS line and warns when a newer LTS exists
- **Cold start 6.2s → 1.3s** - benchmarking against the field exposed that container start was dominated by cbox-init's silent 5s `initial_delay` default before the FIRST health probe (php-fpm listens ~50ms after start; nginx waited out the delay on the dependency chain). Fixed upstream (no `initial_delay` default + 100ms fast-start probing until first success, failure semantics unchanged - [cboxdk/init#143](https://github.com/cboxdk/init/pull/143)), and the entrypoint no longer runs a redundant pre-flight check-config (serve validates the rendered config with better errors). Measured: dependency gate 4.95s → 0.20s, whole-container start → first HTTP 200 median 6.15s → 1.26s

## [1.2.1] - 2026-09-08

### Fixed
- **Repo-root CHANGELOG.md brought back in sync** - GitHub renders the root file, but releases were only ever stamped in docs/changelog.md, so visitors saw a changelog frozen at the pre-1.0 April state. The root file now carries the full release history (pre-1.0 development history preserved at the bottom) and a lint gate fails any future drift
- **Stray cbox.com references corrected to cbox.dk** - documentation-standards guides, the observability README, the Grafana dashboard help link, and a template maintainer label pointed at a domain that is not ours
- **SBOMs made visible** - the SPDX SBOM attestations were always on the images but practically undiscoverable: SECURITY.md now shows the exact one-liner to extract the SBOM and provenance from any public image, and GitHub releases carry the default-PHP images' SBOMs as downloadable assets (added retroactively to v1.2.0)


## [1.2.0] - 2026-09-07

### Added
- **One scrape, one story: cbox-init 3.2.0** - the main `:9090` metrics endpoint now carries the whole container's telemetry. `fpm_tune_*` rides on it natively while the tuner runs, and `CBOX_FPM_EXPORTER=true` also folds `phpfpm_*`/`laravel_*` in via the new `metrics_federate` (activated by the entrypoint only when the exporter is enabled, so a disabled exporter never emits a permanent `cbox_init_federate_up 0`; a source that is down degrades to `up 0`, never a failed scrape). cbox-init 3.2.0 also fixes Symfony framework detection on fresh deploys ([cboxdk/init#137](https://github.com/cboxdk/init/pull/137)) - detection required the `var/cache` directory that permission setup itself creates, so fresh Symfony apps never got their cache directory; verified end-to-end by the Symfony E2E scenario going green
- **PHP-FPM metrics exporter dogfooded** - [cboxdk/fpm-exporter](https://github.com/cboxdk/fpm-exporter) v3.1.1 ships in every image as a disabled-by-default supervised process (`CBOX_FPM_EXPORTER=true`). Exposes `phpfpm_*` + Laravel metrics on :9114 via FastCGI pool autodiscovery - `listen_queue` and worker saturation are the horizontal-scaling signals the stack was missing (fpm-tune covers the vertical axis). Binaries verified against sha256 pins in versions.json (upstream publishes no checksums yet). Verified end-to-end in root and rootless: supervised with depends_on php-fpm, disabled default leaves no listener

### Fixed
- **E2E suite made trustworthy end-to-end** - a deep local run exposed that most "failures" were suite bugs masking each other: scenarios only cleaned up on success, so one failure leaked its containers and the shared ports (8090-8096) sank every later scenario; 32 `VAR=$(docker exec ...)` substitutions could kill scenarios mid-run under `set -e`; the pest fixture shipped three genuinely failing architecture tests and referenced a custom-expectation test that did not exist; the magento fixture's OpenSearch 2.15 refused to start (post-2.12 admin-password requirement); the rootless fixture mounted `public/` one level too high so every request 404'd; and the rootless scenario asserted a pre-Docker-20.10 kernel behavior (unprivileged port-80 bind refusal). The runner now guarantees teardown after every scenario, skips chromium-only scenarios on images without Chromium, and runs the rootless scenario against `ROOTLESS_IMAGE` when provided. Full suite is green locally: 17 passed, 2 tier-skips on the standard image, chromium pair green against the chromium tier
- **Symfony framework detection aligned with cbox-init fix** - shell-side `detect_framework()` required `symfony.lock`, missing non-Flex apps; it now also accepts a `symfony/framework-bundle` composer dependency, and `fix_symfony_permissions()` creates `var/cache`/`var/log` instead of skipping them when absent (mirrors [cboxdk/init#137](https://github.com/cboxdk/init/pull/137), where the same chicken-and-egg bug prevented fresh Symfony deploys from ever getting their cache directory)
- **Parent-image packages now receive security upgrades too** - upstream php/nginx images ship packages our `apt-get install` never touches (install does not upgrade unrelated preinstalled packages; libssh2 via curl was the caught case - the CVE gate refused promotion three cascades in a row). The weekly cache-refresh layer now runs `apt-get upgrade` against bookworm-security, making the weekly-patch promise hold for every package in the image, not only the ones we install
- **Weekly security rebuilds now actually refresh packages** - the CI layer cache had no cache busting, so a scheduled rebuild replayed cached apt layers whenever nothing else invalidated them: the "rebuilt weekly with security patches" promise only held when upstream PHP happened to push a new digest. Exposed by the pre-promotion CVE gate catching a libssh2 fix already published in bookworm-security that a fresh build did not contain. Root stages now take an ISO-week CACHE_REFRESH build-arg: scheduled rebuilds bust once per week, intra-week pushes keep full cache speed

### Changed
- **Default PHP version is now 8.5** - `php.default`, every Dockerfile's `ARG PHP_VERSION` default, docker-compose, and 260+ documentation/template/example references moved from 8.4 to 8.5. Version-matrix enumerations keep listing all supported versions. `latest` already followed 8.5

## [1.1.1] - 2026-09-07

### Fixed
- **Docs, templates and examples now use the release channel tag** - v1.1.0 introduced `-v1` channel tags but 250+ image references across the documentation, Dockerfile templates and example stacks still showed rolling tags. Every example now pins `-v1` (the recommended production pin), the tag-format references document the `[-vN]` dimension, and Available Images explains all three tag kinds
- **Stray root Dockerfile relocated** - an app template (Statamic/Laravel + Vite with composer-auth build secrets) sat at the repository root referencing a non-existent private tag; now lives at `templates/Dockerfile.statamic` with correct channel tags

## [1.1.0] - 2026-09-05

### Added
- **Digest promotion** - production tags now move only AFTER verification: the CVE regression gate and the per-image smoke test run against the pushed-by-digest image, and a failure leaves every tag pointing at the previous good image. Attestations carry over unchanged (promotion is a pure manifest operation)
- **SECURITY.md** - honest security policy: private vulnerability reporting via GitHub, the weekly-rebuild patch model, signature/attestation verification, and the supported-versions policy
- **Release channel tags (`-vN`)** - e.g. `8.4-bookworm-v1`: rebuilt weekly with OS security patches, but never crossing a tooling major. The recommended production pin: stable behavior without CVE rot. Rolling tags keep following the latest release; SHA/digest tags remain the immutable option. Channel comes from `release.channel` in versions.json; previous majors stay supported for 6 months after a new major (see docs/reference/tagging-strategy.md)
- **SLSA provenance + SPDX SBOM attestations** on every image (BuildKit `mode=max`; verified to survive the multi-arch manifest merge). Inspect with `docker buildx imagetools inspect --format '{{ json .Provenance }}'`
- **Trivy regression gate** - builds now FAIL on any new fixable CRITICAL/HIGH CVE not in the triaged `.trivyignore` baseline (84 pre-existing entries, each annotated with its fix path). Full unfiltered scans still go to the Security tab

### Fixed
- **Lifecycle banners now work in php-fpm and php-fpm-nginx** - these images COPY from php-base instead of building FROM it, so the baked lifecycle ENV never reached them and deprecation/EOL banners could only ever fire in php-cli. The lifecycle ARG/ENV block is now declared in both Dockerfiles (CI already passed the build-args). Verified: deprecated shows the banner, security-only and stable stay silent
- **PHP lifecycle data corrected** - `versions.json` carried pre-2022-policy EOL dates (e.g. 8.2: 2025-12-08; actual security support runs to 2026-12-31), so images showed FALSE deprecation banners for 8.2/8.3. Now modeled as `active_support_until` + `security_support_until` (php.net verified); a new `security-only` lifecycle state is banner-free (it is a normal, supported phase), and warnings key off security EOL
- **Weekly version automation repaired** - the update script died silently every week on a dead pre-rebrand endpoint (`gophpeek/phpeek-pm`) before writing its result, masked by `|| true`; it also tried to re-add removed swoole/frankenphp keys and skipped PHP 8.5 in patch checks. `latest_patch` and `_meta` are current again
- **`latest` tag concept clarified** - `latest` now follows `php.newest` (8.5) from versions.json instead of a hardcoded workflow default (8.4); `php.default` (8.4) remains the documented recommendation. Docs and CI agree again
- **ServerSideUp comparison page rewritten** - previous version claimed ServerSideUp lacks health checks (they ship native health checks); now an honest comparison verified against their current docs

## [1.0.0] - 2026-09-05

### Breaking Changes
- **OS Variant Simplification** - Only Debian 12 (Bookworm) is now supported
  - Removed Alpine variant
  - Removed Debian 13 (Trixie) variant
  - Removed Ubuntu variant (FrankenPHP, Swoole, OpenSwoole)
  - All images now based on Debian 12 (Bookworm) with glibc

### Migration from Alpine/Trixie

**Tag changes:**
```yaml
# OLD (Alpine)
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-alpine

# NEW (Bookworm)
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm
```

**Why this change?**
- Simplified maintenance and testing
- Better glibc compatibility for all extensions
- Consistent behavior across all deployments
- Focus on stability over variety

**Custom extension installation:**
```dockerfile
# OLD (Alpine)
RUN apk add --no-cache package-name

# NEW (Bookworm)
RUN apt-get update && apt-get install -y package-name && rm -rf /var/lib/apt/lists/*
```

### Added
- **Cbox Init v3.1.2 with runtime PHP-FPM tuning (fpm-tune)** - measures live per-worker memory (PSS) and resizes the pool via an atomic drop-in + graceful SIGUSR2 reload (master PID unchanged, zero dropped connections - verified under saturated load through 20 reloads). Off by default; enable with `CBOX_FPM_TUNE=true` (`CBOX_INIT_FPM_TUNE_MODE/INTERVAL/METRICS_ADDR` for mode, cadence and Prometheus metrics). Works in root and rootless variants
- **Small-container crash-loop fixed** - the published 3.0.0 images crash-looped every container under ~512MB at boot (the boot autotune exited PID 1 when the default `medium` profile did not fit the memory limit). Fixed upstream in cbox-init 3.1.2 (cboxdk/init#133): the calculator now clamps with a warning and boots; `PHP_FPM_AUTOTUNE_STRICT=1` restores fail-hard for deploy-time checks. Verified: 128MB and 256MB containers boot and serve with defaults
- **Cbox Init v3.0.0** - env-defined lifecycle hooks, full init signal plane, hardened API
  - Application warmup hooks via env vars (`CBOX_INIT_HOOK_PRE_START_<N>_COMMAND`, `_TIMEOUT`, `_ALLOW_FAILURE`) - run supervised pre-flight work (Statamic stache warm, Symfony cache warmup) before health checks start succeeding
  - `SIGHUP` reloads config; `SIGUSR1`/`SIGUSR2` forwarded to all managed process groups (`docker kill -s USR2` = php-fpm graceful reload)
  - Per-process signal action via CLI/API (e.g. nginx config reload without touching the stack)
  - Management API now binds loopback-only by default (plus Unix socket); new `CBOX_INIT_API_HOST` env var (set `0.0.0.0` + `CBOX_INIT_API_AUTH` to expose via a published port) - **breaking** if you previously published port 9180
  - REST log endpoints renamed fields to match the SSE stream (`timestamp`, `process`, `instance`) - **breaking** for API log consumers
  - Strict config validation: unknown YAML keys are rejected at load (shipped configs validated)
- **Brotli compression** in all php-fpm-nginx tiers - ngx_brotli compiled against Debian's exact nginx, statically linked. On by default (`NGINX_BROTLI`, `NGINX_BROTLI_COMP_LEVEL`, `NGINX_BROTLI_TYPES`, `NGINX_BROTLI_STATIC`); pre-compressed `.br` assets served straight from disk
- **headers-more nginx module** in all php-fpm-nginx tiers; `NGINX_SERVER_HEADER` rebrands the Server header (`none` removes it)
- **`NGINX_LOG_FORMAT`** - `combined` (default), `combined_no_query` (privacy: no query strings on disk), `json` (structured)
- **`gzip_static on`** by default (`NGINX_GZIP_STATIC`) - pre-compressed `.gz` assets served straight from disk
- PHP 8.5 support
- Laravel Reverb WebSocket support (`LARAVEL_REVERB=true`)
- mTLS client certificate authentication
- Reverse proxy support (Cloudflare, Traefik, HAProxy)
- **Cbox Init v2.1.0** - CLI commands, log file tailing, API authentication
  - CLI commands via Unix socket: `list`, `status`, `start`, `stop`, `restart`, `scale`, `logs -f`, `reload-config`
  - Log file tailing with JSON parsing and size-based rotation (Laravel log tailed by default)
  - SSE log streaming (`/api/v1/logs/stream` and `cbox-init logs -f`)
  - Bearer token authentication for Management API (`CBOX_INIT_API_AUTH`)
  - New API endpoints: `start`, `stop`, `health`, `logs/stream`
- Environment variable overrides for cbox-init global config (`CBOX_INIT_API_ENABLED`, `CBOX_INIT_API_PORT`, `CBOX_INIT_API_AUTH`, `CBOX_INIT_METRICS_ENABLED`, `CBOX_INIT_METRICS_PORT`, `CBOX_INIT_LOG_LEVEL`, `CBOX_INIT_LOG_FORMAT`)

---

## [2024.12] - December 2024

### Added
- **4-Tier Image System** - Slim, Standard, Chromium, Dev tiers for different use cases
  - **Slim** (~120 MiB): Core extensions, APIs/microservices
  - **Standard** (~250 MiB): + ImageMagick, vips, Node.js 22 (DEFAULT)
  - **Chromium** (~700 MiB): + Chromium for Browsershot/Dusk
  - **Dev** (~750 MiB): + Xdebug, PCOV, SPX for local development
- **gRPC extension** - Added to all tiers
- **Rootless variants** - All tiers support `-rootless` suffix
- New tag format: `{type}:{php-version}-{os}[-tier][-rootless]`

### Changed
- Renamed "Minimal" edition to "Slim" tier
- Renamed "Full" edition to "Standard" tier (now the default)
- New "Chromium" tier includes Chromium (previously separate)
- Tag format changed from `-minimal` suffix to `-slim` suffix
- Standard tier is now the default (no suffix)

### Migration Guide

**Tag format changes:**
```yaml
# OLD (2024.11)
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm           # Full edition
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm-minimal   # Minimal edition

# NEW (2024.12)
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm           # Standard tier (default)
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm-slim      # Slim tier
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm-chromium  # Chromium tier (with Chromium)
```

**Tier selection guide:**
| Old Tag | New Tag | When to Use |
|---------|---------|-------------|
| `8.4-bookworm` | `8.4-bookworm` | Most apps (Standard is default) |
| `8.4-bookworm-minimal` | `8.4-bookworm-slim` | APIs, microservices |
| N/A | `8.4-bookworm-chromium` | Browsershot, Dusk, PDF |
| N/A | `8.4-bookworm-dev` | Local development (Xdebug, PCOV, SPX) |

---

## [2024.11] - November 2024

### Added
- **Cbox Init** - Go-based process manager replacing bash scripts
- Laravel Horizon support (`LARAVEL_HORIZON=true`)
- Queue worker scaling (`CBOX_INIT_PROCESS_QUEUE_DEFAULT_SCALE`)
- JSON structured logging
- Graceful shutdown handling

### Changed
- Entrypoint rewritten in Go for better performance
- Health checks now include process monitoring
- Default PHP memory limit: 256M → 512M

### Security
- Weekly automated rebuilds for security patches
- Trivy CVE scanning in CI/CD
- Non-root container support

---

## [2024.10] - October 2024

### Added
- PHP 8.4 GA support
- Debian Trixie (testing) variant
- SPX Profiler in dev images
- Multi-architecture builds (amd64/arm64)

### Changed
- Base images updated to Alpine 3.20, Debian 12.7
- OPcache JIT enabled by default
- Redis extension updated to 6.0.2

---

## [2024.09] - September 2024

### Added
- Minimal edition (`-minimal` suffix) - now Slim tier
- Development edition (`-dev` suffix) with Xdebug
- Framework auto-detection (Laravel, Symfony, WordPress)
- Automatic permission fixes

### Changed
- Nginx security headers enabled by default
- PHP-FPM dynamic process management

---

## Upgrade Guide

### From 2024.11 to 2024.12 (Tier System)

**Step 1: Identify your current usage**

| If you used... | You need... |
|----------------|-------------|
| `8.4-bookworm` (Full edition) | `8.4-bookworm` (Standard tier) - same tag! |
| `8.4-bookworm-minimal` | `8.4-bookworm-slim` |
| Browsershot/Dusk | `8.4-bookworm-chromium` |

**Step 2: Update your docker-compose.yml**

```yaml
# Most apps - no change needed!
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm

# For Browsershot/Dusk users - use Chromium tier
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm-chromium

# For API/microservices - use Slim tier
image: ghcr.io/cboxdk/php-baseimages/php-fpm-nginx:8.4-bookworm-slim
```

### From bash-based entrypoint to Cbox Init

**Before (v2024.09)**:
```yaml
environment:
  - LARAVEL_SCHEDULER_ENABLED=true
```

**After (v2024.11)**:
```yaml
environment:
  - LARAVEL_SCHEDULER=true  # Simplified naming
```

### Environment variable changes

| Old Variable | New Variable |
|--------------|--------------|
| `LARAVEL_SCHEDULER_ENABLED` | `LARAVEL_SCHEDULER` |
| `LARAVEL_AUTO_OPTIMIZE` | `LARAVEL_OPTIMIZE_ENABLED` |
| `LARAVEL_AUTO_MIGRATE` | `LARAVEL_MIGRATE_ENABLED` |

---

## Security Updates

Cbox images are rebuilt weekly (Mondays 03:00 UTC) with latest security patches.

**To get updates**:
```bash
docker compose pull
docker compose up -d
```

**Check current version**:
```bash
docker compose exec app cat /etc/cbox-version
```

---

## Reporting Issues

- **Bugs**: [GitHub Issues](https://github.com/cboxdk/php-baseimages/issues)
- **Security**: See [SECURITY.md](https://github.com/cboxdk/php-baseimages/blob/main/SECURITY.md)
- **Questions**: [GitHub Discussions](https://github.com/cboxdk/php-baseimages/discussions)

---

## Pre-1.0 development history

Everything below predates the v1.0.0 release and the release-channel model.

## 2026-04-04

### Breaking Changes
- **Tier renamed: `full` → `chromium`** — Docker tags change from `-full` to `-chromium` (e.g., `8.4-bookworm-chromium`). The "full" name implied other tiers were incomplete; "chromium" is honest about what the extra 450MB adds.
- **Slim tier resized** — mongodb, soap, ldap, xsl, grpc, calendar, gettext, and System V IPC extensions moved from slim to standard. Slim is now truly minimal (~15 core extensions). If you use these extensions with slim, switch to standard.
- **igbinary removed** — Abandoned upstream, unable to keep up with PHP releases. Redis falls back to PHP's native serializer. Users with `Redis::SERIALIZER_IGBINARY` must switch to `Redis::SERIALIZER_PHP` or `Redis::SERIALIZER_MSGPACK`.
- **Migration failure now exits by default** — `LARAVEL_MIGRATE_ENABLED=true` will exit 1 on failure instead of continuing. Set `LARAVEL_MIGRATE_ALLOW_FAILURE=true` to restore the old behavior.

### Added
- **Custom command support** — `docker run myimage php artisan migrate` now works. Entrypoint runs setup (permissions, framework detection) then execs the command directly, without starting the process manager.
- **Reusable CI workflow** — `_build-image.yml` encapsulates the entire build-scan-test pipeline. Workflow YAML reduced from 3,976 to 1,610 lines (59% reduction).
- **Build dependency chain** — `workflow_run` triggers ensure base → fpm → fpm-nginx builds in correct order (no more relying on staggered cron times).
- **Binary download script** — `scripts/download-cbox-init.sh` downloads Cbox Init binaries for local development. Binaries removed from git (saves 35MB in repo).
- Ready-to-use Dockerfile templates (Node.js, Development, CI/CD)
- Rootless container documentation
- Development environment with Xdebug + SPX profiler

### Changed
- **Rebranded to "Cbox PHP Base Images"** — consistent naming across all docs, README, and CLAUDE.md
- **Docker image layer optimization** — Cbox Init binary no longer leaves dead layers (~17MB saved per image via multi-stage scratch approach)
- **php-fpm Dockerfile dedup** — Shared dependency stages eliminate 8x apt-get duplication (491 → 381 lines per Dockerfile)
- **Entrypoint function dedup** — Removed duplicate functions, consolidated with shared library
- **Reverb port in rootless mode** — Changed from 8080 to 6001 to avoid conflict with rootless Nginx
- **CI timeout** — Reduced from 8 hours (Alpine-era leftover) to 90 minutes
- Redis extension updated to 6.3.0 for PHP 8.4 compatibility
- APCu extension updated to 5.1.27 for PHP 8.4
- IMAP extension removed from PHP 8.4 (deprecated by PHP core)
- Cleaned 30+ stale Alpine references from CI and docs

### Documentation
- **Major docs refactor** — 48 → 41 files, 17k → 12.8k lines
- Landing page trimmed to ~70 lines, rebranded "Cbox PHP Base Images"
- New `choosing-your-image.md` with ServersideUp-style image size matrix
- Deleted 4 niche framework guides (Drupal, Magento, TYPO3, Statamic) — replaced with "Other Frameworks" section
- Trimmed security-hardening (1,341 → 340 lines), production-deployment (889 → 362), development-workflow (847 → 329)
- Eliminated duplicated docker-compose examples across 13+ pages
- Fixed all GitHub URLs (`cboxdk/baseimages` → `cboxdk/php-baseimages`)
- CLAUDE.md rewritten to reflect actual architecture (php-base layer, tier system)
- Internal planning docs moved from `docs/superpowers/` to `superpowers/`

## 2024-11-19

### Added
- Initial release with PHP 8.2, 8.3, 8.4 support
- Multi-service images (PHP-FPM + Nginx)
- Slim, Standard, Chromium, and Dev editions
- Alpine, Debian, and Ubuntu variants
- Cbox Init v1.0.0 integration
- Comprehensive documentation structure
- Weekly security rebuilds via GitHub Actions
- Multi-architecture support (amd64, arm64)

### PHP Versions
- PHP 8.2 (all variants)
- PHP 8.3 (all variants)
- PHP 8.4 (all variants)
- PHP 8.5 (all variants)

### Process Management
- Cbox Init v1.0.0 built-in for all php-fpm-nginx images
  - Multi-process orchestration
  - Structured logging
  - Health checks with auto-restart
  - Prometheus metrics
  - Scheduled tasks with cron expressions

### Documentation
- 5-minute quickstart guide
- Laravel complete guide
- Symfony complete guide
- WordPress complete guide
- Production deployment guide
- Development workflow guide
- Performance tuning guide
- Security hardening guide
- Troubleshooting guides
