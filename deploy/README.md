# Deploying on the VPS

## Updating the site

You only need root. The script detects your setup on its own:

- **Plesk Git (your setup).** Plesk keeps the repository in `/var/www/vhosts/<domain>/git/` and copies the
  files into the site, so the site folder has no `.git`. The script asks Plesk to fetch from GitHub and deploy
  (`plesk ext git --fetch` and `--deploy`), then builds the site.
- **Plain git checkout.** If the site folder is itself a git repository, the script pulls it directly.

### One-time setup (Plesk)

1. In Plesk, go to **Websites & Domains > Git** and click **Pull now**, then **Deploy now**, so this script
   reaches the server.
2. Log in to the server over SSH as root and run this (replace the domain, and use `httpdocs` or whichever
   folder Plesk deploys to):

   ```bash
   bash /var/www/vhosts/your-domain.nl/httpdocs/deploy/update.sh --install
   ```

   That adds the `amir-update` command and runs a first update.

### Every update after that

```bash
amir-update
```

It runs these steps:

1. Fetches from GitHub, shows the new commits, and stops if there's nothing new. Use `--force` to run anyway.
2. Turns on Laravel's maintenance page. It's turned off again even if a step fails.
3. Gets the new code: Plesk deploys it, or plain git runs `git merge --ff-only`.
4. Runs `composer install --no-dev`, and `npm install` + `npm run build`.
5. Runs `php artisan migrate --force`, then rebuilds the caches and restarts the queue.
6. Reloads PHP-FPM (`plesk-php83-fpm` or similar), then takes the site out of maintenance mode.

On Plesk the script uses the PHP version set for your domain (`/opt/plesk/php/8.x`), and Plesk's own Composer
and Node.js if they aren't on the PATH. Files that root creates are handed back to the site's owner.

Options:

- `--domain example.nl` and `--repo name.git`: use these if it can't detect your domain or repository.
  It finds the repository automatically when the domain has only one.
- `--force` and `--skip-assets`.
- Environment overrides: `APP_DIR=/path` and `PHP_BIN=/opt/plesk/php/8.3/bin/php`.

**Tip:** in Plesk's Git settings, set the deployment mode to **Manual**. Otherwise Plesk deploys new code by
itself before the build steps have run.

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
