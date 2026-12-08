#!/usr/bin/env bash
#
# Update the live site on the VPS to the latest code from GitHub.
#
# Run as root:
#   sudo bash /path/to/site/deploy/update.sh            # one-off
#   sudo bash /path/to/site/deploy/update.sh --install  # once: adds the `amir-update` command
#   amir-update                                          # from then on, from anywhere
#
# Options:
#   --branch NAME   branch to deploy (default: the branch the server is on, usually main)
#   --force         rebuild even when there are no new commits
#   --skip-assets   skip the npm build (only PHP/Blade changes)
#   --install       install the `amir-update` command in /usr/local/bin and exit
#   -h, --help      show this help
#
# Every step runs as the user who owns the site files (not as root), so file
# ownership stays correct. Visitors see Laravel's maintenance page during the
# update; it is lifted again even if a step fails.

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
            ok "Installed: run 'amir-update' as root to update the site in $APP_DIR."
            exit 0 ;;
        -h|--help) sed -n '2,20p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "unknown option: $1 (see --help)" ;;
    esac
done

[[ $EUID -eq 0 ]] || die "run this as root (sudo amir-update)."
[[ -f "$APP_DIR/artisan" && -d "$APP_DIR/.git" ]] || die "$APP_DIR is not the site's git checkout. Set APP_DIR=/path/to/site."

APP_USER="${APP_USER:-$(stat -c '%U' "$APP_DIR")}"
APP_HOME="$(getent passwd "$APP_USER" | cut -d: -f6)"
cd "$APP_DIR"

# Run a command as the site owner, in the site directory.
as_app() {
    if [[ "$APP_USER" == "root" ]]; then
        (cd "$APP_DIR" && "$@")
    else
        runuser -u "$APP_USER" -- env HOME="${APP_HOME:-$APP_DIR}" PATH="$PATH" bash -c 'cd "$0" && exec "$@"' "$APP_DIR" "$@"
    fi
}
artisan() { as_app php artisan "$@"; }

echo "Site:   $APP_DIR"
echo "Owner:  $APP_USER"

# --- 1. what is new? ---
bold "Checking GitHub for new code"
[[ -n "$BRANCH" ]] || BRANCH="$(as_app git rev-parse --abbrev-ref HEAD)"
[[ "$BRANCH" != "HEAD" ]] || die "the checkout is not on a branch; use --branch main"

if [[ -n "$(as_app git status --porcelain --untracked-files=no)" ]]; then
    as_app git status --short --untracked-files=no
    die "there are local changes on the server (above). Commit, stash or discard them first; nothing was changed."
fi

as_app git fetch --prune origin "$BRANCH"
OLD_REV="$(as_app git rev-parse HEAD)"
NEW_REV="$(as_app git rev-parse "origin/$BRANCH")"

if [[ "$OLD_REV" == "$NEW_REV" && "$FORCE" -eq 0 && "$(as_app git rev-parse --abbrev-ref HEAD)" == "$BRANCH" ]]; then
    ok "Already up to date ($BRANCH @ ${OLD_REV:0:7}). Use --force to rebuild anyway."
    exit 0
fi

echo "Incoming on $BRANCH:"
as_app git --no-pager log --oneline --no-decorate "$OLD_REV..$NEW_REV" || true

# --- 2. maintenance mode, always lifted again on exit ---
WAS_DOWN=0
[[ -f storage/framework/down ]] && WAS_DOWN=1
finish() {
    local code=$?
    if [[ $WAS_DOWN -eq 0 && -f "$APP_DIR/storage/framework/down" ]]; then
        artisan up >/dev/null 2>&1 || true
    fi
    if [[ $code -ne 0 ]]; then
        printf '\033[31m\nUpdate FAILED (exit %s). Maintenance mode was lifted; read the error above.\033[0m\n' "$code" >&2
        printf 'Previous version: %s  (roll back: cd %s && sudo -u %s git reset --hard %s, then run amir-update --force)\n' \
            "${OLD_REV:0:7}" "$APP_DIR" "$APP_USER" "${OLD_REV:0:7}" >&2
    fi
}
trap finish EXIT

bold "Maintenance mode on"
[[ $WAS_DOWN -eq 1 ]] || artisan down --retry=60 --refresh=15

# --- 3. code + dependencies ---
bold "Pulling $BRANCH"
if [[ "$(as_app git rev-parse --abbrev-ref HEAD)" != "$BRANCH" ]]; then
    as_app git checkout "$BRANCH"
fi
as_app git merge --ff-only "origin/$BRANCH"

bold "Installing PHP packages"
as_app composer install --no-dev --optimize-autoloader --no-interaction --no-progress

if [[ $SKIP_ASSETS -eq 0 ]]; then
    if command -v npm >/dev/null 2>&1; then
        bold "Building CSS/JS"
        as_app npm install --no-audit --no-fund --loglevel=error
        as_app npm run build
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
