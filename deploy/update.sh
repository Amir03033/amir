#!/usr/bin/env bash
#
# Update the live site on the VPS to the latest code from GitHub. Run as root.
#
#   bash /path/to/site/deploy/update.sh --install   # once: adds `amir-update`, then updates
#   amir-update                                      # from then on, from anywhere
#
# Works with both setups (detected automatically):
#   - Plesk Git: the site has no .git folder; Plesk pulls and deploys the repo
#     (plesk ext git --fetch / --deploy), then this script builds the site.
#   - Plain git checkout: the site folder itself is the git repository.
#
# Options:
#   --domain NAME   Plesk: the domain (default: taken from /var/www/vhosts/<domain>/...)
#   --repo NAME     Plesk: the repository name as shown in Plesk (default: the only one)
#   --branch NAME   plain git: branch to deploy (default: the current branch)
#   --force         rebuild even when there are no new commits
#   --skip-assets   skip the npm build (only PHP/Blade changes)
#   --install       install the `amir-update` command in /usr/local/bin, then update
#   -h, --help      show this help
#
# Override detection with APP_DIR=/path/to/site and PHP_BIN=/opt/plesk/php/8.3/bin/php.
# Files root creates get the site's owner afterwards. Visitors see Laravel's
# maintenance page during the update; it is lifted again even if a step fails.

set -Eeuo pipefail

# --- where is the site? (this script lives in <site>/deploy, also when called via a symlink) ---
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
APP_DIR="${APP_DIR:-$(dirname "$(dirname "$SCRIPT_PATH")")}"

DOMAIN=""
REPO=""
BRANCH=""
FORCE=0
SKIP_ASSETS=0

bold() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m%s\033[0m\n' "$*"; }
warn() { printf '\033[33m%s\033[0m\n' "$*"; }
die()  { printf '\033[31mError: %s\033[0m\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --domain) DOMAIN="${2:-}"; [[ -n "$DOMAIN" ]] || die "--domain needs a name"; shift 2 ;;
        --repo) REPO="${2:-}"; [[ -n "$REPO" ]] || die "--repo needs a name"; shift 2 ;;
        --branch) BRANCH="${2:-}"; [[ -n "$BRANCH" ]] || die "--branch needs a name"; shift 2 ;;
        --force) FORCE=1; shift ;;
        --skip-assets) SKIP_ASSETS=1; shift ;;
        --install)
            [[ $EUID -eq 0 ]] || die "run as root: bash $SCRIPT_PATH --install"
            chmod +x "$SCRIPT_PATH"
            ln -sf "$SCRIPT_PATH" /usr/local/bin/amir-update
            ok "Installed: from now on run 'amir-update' as root. Running a first update now."
            FORCE=1; shift ;;
        -h|--help) sed -n '2,25p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "unknown option: $1 (see --help)" ;;
    esac
done

[[ $EUID -eq 0 ]] || die "run this as root."
[[ -f "$APP_DIR/artisan" ]] || die "$APP_DIR is not the site folder (no artisan file). Set APP_DIR=/path/to/site."
cd "$APP_DIR"

# The version this script last built successfully. "Up to date" means that version is built,
# not just fetched (Plesk's "Pull now"/"Deploy now" fetch and copy code, but don't build it).
STATE_FILE="$APP_DIR/storage/framework/last-update"
BUILT_REV="$(cat "$STATE_FILE" 2>/dev/null || true)"

# Remember who owns the files now, so files root creates can be handed back afterwards.
FILE_OWNER="$(stat -c '%U:%G' "$APP_DIR/artisan")"
WEB_OWNER="$(stat -c '%U:%G' "$APP_DIR/storage")"   # the user PHP writes as
fix_permissions() {
    find "$APP_DIR" -xdev -uid 0 -not -path "$APP_DIR/storage/*" -not -path "$APP_DIR/bootstrap/cache/*" \
        -exec chown -h "$FILE_OWNER" {} + 2>/dev/null || true
    find "$APP_DIR/storage" "$APP_DIR/bootstrap/cache" -xdev -uid 0 -exec chown -h "$WEB_OWNER" {} + 2>/dev/null || true
}

# Root may use git in folders owned by another user (otherwise: "dubious ownership"). A temporary
# `git` wrapper first in PATH also covers composer's git calls. Only for this run.
SHIM_DIR="$(mktemp -d)"
if command -v git >/dev/null 2>&1; then
    printf '#!/bin/sh\nexec "%s" -c safe.directory="*" "$@"\n' "$(command -v git)" > "$SHIM_DIR/git"
    chmod +x "$SHIM_DIR/git"
fi
export PATH="$SHIM_DIR:$PATH"
export COMPOSER_ALLOW_SUPERUSER=1

# --- which setup? ---
if [[ -d "$APP_DIR/.git" ]]; then
    MODE=git
elif command -v plesk >/dev/null 2>&1; then
    MODE=plesk
else
    die "$APP_DIR has no .git folder and Plesk was not found; cannot pull new code."
fi

REPO_PATH=""
if [[ $MODE == plesk ]]; then
    if [[ -z "$DOMAIN" && "$APP_DIR" =~ ^/var/www/vhosts/([^/]+)/ ]]; then
        DOMAIN="${BASH_REMATCH[1]}"
    fi
    [[ -n "$DOMAIN" ]] || die "could not tell the domain from $APP_DIR; use --domain example.com"

    if [[ -z "$REPO" ]]; then
        # Plesk's own list is the truth ("Domain name  Repository name  Type" + one row per repo);
        # other *.git folders on disk may be leftovers that Plesk does not know about.
        PLESK_LIST="$(plesk ext git --list -domain "$DOMAIN" 2>/dev/null || true)"
        mapfile -t REPOS < <(awk -v d="$DOMAIN" '$1 == d && $2 != "" {print $2}' <<< "$PLESK_LIST")
        if [[ ${#REPOS[@]} -eq 1 ]]; then
            REPO="${REPOS[0]}"
        else
            echo "$PLESK_LIST"
            die "found ${#REPOS[@]} Plesk Git repositories for $DOMAIN; say which one with --repo NAME (see the list above or Plesk > Git)."
        fi
    fi
    # Where Plesk keeps that repository (used only to show what's new; optional).
    if [[ -d "/var/www/vhosts/$DOMAIN/git/$REPO" ]]; then
        REPO_PATH="/var/www/vhosts/$DOMAIN/git/$REPO"
    else
        REPO_PATH="$(find "/var/www/vhosts/$DOMAIN" -maxdepth 3 -type d -name "$REPO" 2>/dev/null | head -1 || true)"
    fi
fi

# PHP: the version Plesk uses for this domain, else the newest Plesk PHP, else `php`.
if [[ -z "${PHP_BIN:-}" ]]; then
    if [[ $MODE == plesk ]]; then
        HANDLER="$(plesk db -Ne "SELECT h.php_handler_id FROM hosting h JOIN domains d ON d.id = h.dom_id WHERE d.name = '$DOMAIN'" 2>/dev/null || true)"
        if [[ "$HANDLER" =~ php([0-9])([0-9]+) && -x "/opt/plesk/php/${BASH_REMATCH[1]}.${BASH_REMATCH[2]}/bin/php" ]]; then
            PHP_BIN="/opt/plesk/php/${BASH_REMATCH[1]}.${BASH_REMATCH[2]}/bin/php"
        fi
    fi
    [[ -n "${PHP_BIN:-}" ]] || PHP_BIN="$(ls -d /opt/plesk/php/*/bin/php 2>/dev/null | sort -V | tail -1 || true)"
    [[ -n "${PHP_BIN:-}" ]] || PHP_BIN="$(command -v php || true)"
fi
[[ -n "$PHP_BIN" && -x "$PHP_BIN" ]] || die "PHP not found; set PHP_BIN=/opt/plesk/php/8.3/bin/php"
# Make `php` (used by composer scripts such as `@php artisan`) the same version.
ln -sf "$PHP_BIN" "$SHIM_DIR/php"

# Composer: on PATH, or the copy Plesk ships.
COMPOSER_BIN="$(command -v composer || true)"
for c in /usr/lib/plesk-9.0/composer.phar /opt/psa/admin/plib/modules/composer/composer.phar; do
    [[ -z "$COMPOSER_BIN" && -f "$c" ]] && COMPOSER_BIN="$c"
done
[[ -n "$COMPOSER_BIN" ]] || die "Composer not found. Install it (https://getcomposer.org) or the Plesk 'PHP Composer' extension."
composer() { "$PHP_BIN" "$COMPOSER_BIN" "$@"; }

# Node.js: on PATH, or the newest Plesk Node.js.
if ! command -v npm >/dev/null 2>&1; then
    NODE_DIR="$(ls -d /opt/plesk/node/*/bin 2>/dev/null | sort -V | tail -1 || true)"
    [[ -n "$NODE_DIR" ]] && export PATH="$PATH:$NODE_DIR"
fi

artisan() { "$PHP_BIN" artisan "$@"; }

echo "Site:   $APP_DIR"
echo "Setup:  $MODE${DOMAIN:+ (domain $DOMAIN, repository $REPO)}"
echo "PHP:    $PHP_BIN ($("$PHP_BIN" -r 'echo PHP_VERSION;'))"
echo "Files:  $FILE_OWNER (storage: $WEB_OWNER)"

# --- 1. what is new? ---
bold "Checking GitHub for new code"
if [[ $MODE == plesk ]]; then
    # Fingerprint of all branches in Plesk's copy: it changes when the fetch brings anything new.
    refs() { { [[ -n "$REPO_PATH" ]] && git --git-dir="$REPO_PATH" for-each-ref --format='%(objectname)' refs/heads 2>/dev/null | sort | sha1sum; } || echo "?"; }
    latest() { { [[ -n "$REPO_PATH" ]] && git --git-dir="$REPO_PATH" log -1 --all --format='%h' 2>/dev/null; } || echo "?"; }
    OLD_REFS="$(refs)"; OLD_REV="$(latest)"
    plesk ext git --fetch -domain "$DOMAIN" -name "$REPO"
    NEW_REFS="$(refs)"; NEW_REV="$(latest)"
    if [[ "$OLD_REFS" != "?" && "$OLD_REFS" == "$NEW_REFS" && "$BUILT_REV" == "$NEW_REV" && $FORCE -eq 0 ]]; then
        ok "Already up to date ($OLD_REV). Use --force to deploy and rebuild anyway."
        rm -rf "$SHIM_DIR"; exit 0
    fi
    [[ "$OLD_REV" == "?" ]] || git --git-dir="$REPO_PATH" --no-pager log --oneline --no-decorate --all "^$OLD_REV" 2>/dev/null || true
else
    [[ -n "$BRANCH" ]] || BRANCH="$(git rev-parse --abbrev-ref HEAD)"
    [[ "$BRANCH" != "HEAD" ]] || die "the checkout is not on a branch; use --branch main"
    if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
        git status --short --untracked-files=no
        die "there are local changes on the server (above). Commit, stash or discard them first; nothing was changed."
    fi
    git fetch --prune origin "$BRANCH"
    OLD_REV="$(git rev-parse --short HEAD)"
    NEW_REV="$(git rev-parse --short "origin/$BRANCH")"
    if [[ "$OLD_REV" == "$NEW_REV" && "$BUILT_REV" == "$NEW_REV" && $FORCE -eq 0 && "$(git rev-parse --abbrev-ref HEAD)" == "$BRANCH" ]]; then
        ok "Already up to date ($BRANCH @ $OLD_REV). Use --force to rebuild anyway."
        rm -rf "$SHIM_DIR"; exit 0
    fi
    git --no-pager log --oneline --no-decorate "$OLD_REV..$NEW_REV" || true
fi

# --- 2. maintenance mode, always lifted again on exit ---
WAS_DOWN=0
[[ -f storage/framework/down ]] && WAS_DOWN=1
finish() {
    local code=$?
    if [[ $WAS_DOWN -eq 0 && -f "$APP_DIR/storage/framework/down" ]]; then
        (cd "$APP_DIR" && artisan up >/dev/null 2>&1) || true
    fi
    fix_permissions
    rm -rf "$SHIM_DIR"
    if [[ $code -ne 0 ]]; then
        printf '\033[31m\nUpdate FAILED (exit %s). Maintenance mode was lifted; read the error above.\033[0m\n' "$code" >&2
    fi
}
trap finish EXIT

bold "Maintenance mode on"
[[ $WAS_DOWN -eq 1 ]] || artisan down --retry=60 --refresh=15

# --- 3. code + dependencies ---
if [[ $MODE == plesk ]]; then
    bold "Deploying $REPO with Plesk"
    plesk ext git --deploy -domain "$DOMAIN" -name "$REPO"
else
    bold "Pulling $BRANCH"
    [[ "$(git rev-parse --abbrev-ref HEAD)" == "$BRANCH" ]] || git checkout "$BRANCH"
    git merge --ff-only "origin/$BRANCH"
fi

bold "Installing PHP packages"
composer install --no-dev --optimize-autoloader --no-interaction --no-progress

if [[ $SKIP_ASSETS -eq 0 ]]; then
    if command -v npm >/dev/null 2>&1; then
        bold "Building CSS/JS"
        npm install --no-audit --no-fund --loglevel=error
        npm run build
    else
        warn "npm not found: skipping the asset build (install Node.js, e.g. the Plesk Node.js extension)."
    fi
fi
# Every page loads the built CSS/JS; without them the whole site (admin too) answers 500.
[[ -f public/build/manifest.json ]] || die "public/build/manifest.json is missing, so every page would give a 500 error.
Install Node.js (Plesk: Extensions > Node.js, or: apt install nodejs npm) and run amir-update --force."

# --- 4. database + caches ---
bold "Running database migrations"
artisan migrate --force

[[ -e public/storage ]] || artisan storage:link

bold "Refreshing caches"
artisan optimize:clear
artisan optimize
artisan filament:optimize 2>/dev/null || true
artisan queue:restart

# --- 5. reload PHP so OPcache picks up the new code (php8.3-fpm, plesk-php83-fpm, ...) ---
bold "Reloading PHP-FPM"
FPM=()
if command -v systemctl >/dev/null 2>&1; then
    mapfile -t FPM < <(systemctl list-units --type=service --state=running --no-legend '*php*-fpm*' 2>/dev/null | awk '{print $1}')
fi
if [[ ${#FPM[@]} -gt 0 ]]; then
    for svc in "${FPM[@]}"; do systemctl reload "$svc" && echo "reloaded $svc"; done
else
    warn "no running PHP-FPM service found; skip."
fi

# --- 6. back online ---
bold "Maintenance mode off"
if [[ $WAS_DOWN -eq 1 ]]; then
    warn "The site was already in maintenance mode before the update; leaving it down."
else
    artisan up
fi

echo
echo "$NEW_REV" > "$STATE_FILE"
ok "Updated: $OLD_REV -> $NEW_REV"
artisan site:offline status || true
