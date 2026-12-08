#!/usr/bin/env bash
#
# Update the live site on the VPS to the latest code from GitHub.
#
# Run as root:
#   bash /path/to/site/deploy/update.sh --install   # once: adds `amir-update`, then updates
#   amir-update                                      # from then on, from anywhere
#
# Options:
#   --branch NAME   branch to deploy (default: the branch the server is on, usually main)
#   --force         rebuild even when there are no new commits
#   --skip-assets   skip the npm build (only PHP/Blade changes)
#   --install       install the `amir-update` command in /usr/local/bin, then update
#   -h, --help      show this help
#
# Everything runs as root; no other server user is needed. Afterwards the files
# get their original owner back (storage/ and bootstrap/cache stay writable for
# the web server). Visitors see Laravel's maintenance page during the update;
# it is lifted again even if a step fails.

set -Eeuo pipefail

# --- where is the site? (this script lives in <site>/deploy, also when called via a symlink) ---
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
APP_DIR="${APP_DIR:-$(dirname "$(dirname "$SCRIPT_PATH")")}"

BRANCH=""
FORCE=0
SKIP_ASSETS=0

bold() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[32m%s\033[0m\n' "$*"; }
warn() { printf '\033[33m%s\033[0m\n' "$*"; }
die()  { printf '\033[31mError: %s\033[0m\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --branch) BRANCH="${2:-}"; [[ -n "$BRANCH" ]] || die "--branch needs a name"; shift 2 ;;
        --force) FORCE=1; shift ;;
        --skip-assets) SKIP_ASSETS=1; shift ;;
        --install)
            [[ $EUID -eq 0 ]] || die "run as root: sudo bash $SCRIPT_PATH --install"
            chmod +x "$SCRIPT_PATH"
            ln -sf "$SCRIPT_PATH" /usr/local/bin/amir-update
            ok "Installed: from now on run 'amir-update' as root. Running a first update now."
            FORCE=1; shift ;;
        -h|--help) sed -n '2,20p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "unknown option: $1 (see --help)" ;;
    esac
done

[[ $EUID -eq 0 ]] || die "run this as root (sudo amir-update)."
[[ -f "$APP_DIR/artisan" && -d "$APP_DIR/.git" ]] || die "$APP_DIR is not the site's git checkout. Set APP_DIR=/path/to/site."

cd "$APP_DIR"

# Remember who owns the files now, so root-created files can be handed back afterwards.
SITE_OWNER="$(stat -c '%U:%G' "$APP_DIR")"
WEB_OWNER="$(stat -c '%U:%G' "$APP_DIR/storage")"   # the user PHP writes as (e.g. www-data)

# Root may work in a folder owned by another user (otherwise git refuses: "dubious ownership").
# Done with a temporary `git` wrapper first in PATH, so git calls made by composer (which
# clears GIT_CONFIG_* variables) are covered too. Only for this run; nothing global changes.
REAL_GIT="$(command -v git)"
SHIM_DIR="$(mktemp -d)"
printf '#!/bin/sh\nexec "%s" -c safe.directory="*" "$@"\n' "$REAL_GIT" > "$SHIM_DIR/git"
chmod +x "$SHIM_DIR/git"
export PATH="$SHIM_DIR:$PATH"
export COMPOSER_ALLOW_SUPERUSER=1
artisan() { php artisan "$@"; }

fix_permissions() {
    [[ "$SITE_OWNER" == "root:root" ]] || chown -R "$SITE_OWNER" "$APP_DIR"
    chown -R "$WEB_OWNER" "$APP_DIR/storage" "$APP_DIR/bootstrap/cache"
}

echo "Site:      $APP_DIR"
echo "Files:     $SITE_OWNER  (storage: $WEB_OWNER)"

# --- 1. what is new? ---
bold "Checking GitHub for new code"
[[ -n "$BRANCH" ]] || BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[[ "$BRANCH" != "HEAD" ]] || die "the checkout is not on a branch; use --branch main"

if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    git status --short --untracked-files=no
    die "there are local changes on the server (above). Commit, stash or discard them first; nothing was changed."
fi

git fetch --prune origin "$BRANCH"
OLD_REV="$(git rev-parse HEAD)"
NEW_REV="$(git rev-parse "origin/$BRANCH")"

if [[ "$OLD_REV" == "$NEW_REV" && "$FORCE" -eq 0 && "$(git rev-parse --abbrev-ref HEAD)" == "$BRANCH" ]]; then
    ok "Already up to date ($BRANCH @ ${OLD_REV:0:7}). Use --force to rebuild anyway."
    exit 0
fi

echo "Incoming on $BRANCH:"
git --no-pager log --oneline --no-decorate "$OLD_REV..$NEW_REV" || true

# --- 2. maintenance mode, always lifted again on exit ---
WAS_DOWN=0
[[ -f storage/framework/down ]] && WAS_DOWN=1
finish() {
    local code=$?
    if [[ $WAS_DOWN -eq 0 && -f "$APP_DIR/storage/framework/down" ]]; then
        artisan up >/dev/null 2>&1 || true
    fi
    fix_permissions || true
    rm -rf "$SHIM_DIR"
    if [[ $code -ne 0 ]]; then
        printf '\033[31m\nUpdate FAILED (exit %s). Maintenance mode was lifted; read the error above.\033[0m\n' "$code" >&2
        printf 'Previous version: %s  (roll back: cd %s && git -c safe.directory=\"$PWD\" reset --hard %s && amir-update --force)\n' \
            "${OLD_REV:0:7}" "$APP_DIR" "${OLD_REV:0:7}" >&2
    fi
}
trap finish EXIT

bold "Maintenance mode on"
[[ $WAS_DOWN -eq 1 ]] || artisan down --retry=60 --refresh=15

# --- 3. code + dependencies ---
bold "Pulling $BRANCH"
if [[ "$(git rev-parse --abbrev-ref HEAD)" != "$BRANCH" ]]; then
    git checkout "$BRANCH"
fi
git merge --ff-only "origin/$BRANCH"

bold "Installing PHP packages"
composer install --no-dev --optimize-autoloader --no-interaction --no-progress

if [[ $SKIP_ASSETS -eq 0 ]]; then
    if command -v npm >/dev/null 2>&1; then
        bold "Building CSS/JS"
        npm install --no-audit --no-fund --loglevel=error
        npm run build
    else
        warn "npm not found: skipping the asset build (install Node.js, or build locally)."
    fi
fi

# --- 4. database + caches ---
bold "Running database migrations"
artisan migrate --force

[[ -e public/storage ]] || artisan storage:link

bold "Refreshing caches"
artisan optimize:clear
artisan optimize
artisan filament:optimize 2>/dev/null || true
artisan queue:restart

# --- 5. reload PHP so OPcache picks up the new code ---
bold "Reloading PHP-FPM"
if command -v systemctl >/dev/null 2>&1; then
    mapfile -t FPM < <(systemctl list-units --type=service --state=running --no-legend 'php*-fpm*' | awk '{print $1}')
    if [[ ${#FPM[@]} -gt 0 ]]; then
        for svc in "${FPM[@]}"; do systemctl reload "$svc" && echo "reloaded $svc"; done
    else
        warn "no running php-fpm service found; skip."
    fi
fi

# --- 6. back online ---
bold "Maintenance mode off"
[[ $WAS_DOWN -eq 1 ]] && warn "The site was already in maintenance mode before the update; leaving it down." || artisan up

echo
ok "Updated $BRANCH: ${OLD_REV:0:7} -> ${NEW_REV:0:7}"
artisan site:offline status || true
