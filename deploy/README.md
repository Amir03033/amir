# Deploying on the VPS

## Updating the site

One-time setup, as root, on the VPS (adjust the path to where the site lives):

```bash
sudo bash /var/www/amir/deploy/update.sh --install
```

After that, every update is one command:

```bash
sudo amir-update
```

It runs these steps:

1. Fetches GitHub, shows the new commits, and stops if there's nothing new. Use `--force` to rebuild anyway.
2. Stops if there are uncommitted changes on the server, so nothing gets overwritten.
3. Turns on Laravel's maintenance page. It's turned off again even if a step fails.
4. Runs `git merge --ff-only`, `composer install --no-dev`, and `npm install` + `npm run build`.
5. Runs `php artisan migrate --force`, then rebuilds the caches (`optimize`, `filament:optimize`) and restarts the queue.
6. Reloads PHP-FPM so OPcache picks up the new code, then takes the site out of maintenance mode.

The script runs every step as the user that owns the site folder, not as root, so file permissions stay correct.

Options: `--branch NAME`, `--force`, `--skip-assets`. Set `APP_DIR=/path` or `APP_USER=name` to override the detected values.

## Taking the site offline temporarily

The admin dashboard has a **Site offline halen** button, with **Site weer online zetten** to undo it.
The same switch works over SSH:

```bash
php artisan site:offline on      # off | status
```

While the site is offline:

- Visitors and search engines get a neutral 503 page with no name and no photo. Search engines read the 503 as temporary and keep your rankings.
- The admin panel keeps working, and you still see the real site when you're logged in. A red bar reminds you that it's offline.
- Running `amir-update` doesn't change this setting.

### Images

Laravel only handles page requests. The web server sends image files like `/images/amir-avatar.webp` and `/storage/...` directly, so someone who has the exact image URL can still open it. To block those too while the site is offline, add this to the nginx `server {}` block and reload nginx:

```nginx
# Block images while the site is switched offline (the flag file is written by the app).
location ~* ^/(images|storage)/ {
    if (-f $document_root/../storage/framework/site-offline) { return 503; }
    try_files $uri =404;
}
```
