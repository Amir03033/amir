<?php

namespace App\Support;

use App\Models\Setting;

/** The "take the site offline" switch from the admin dashboard (and `php artisan site:offline`). */
class SiteOffline
{
    public const KEY = 'site.offline';

    public static function active(): bool
    {
        try {
            return (bool) Setting::get(self::KEY);
        } catch (\Throwable) {
            // No settings table yet (fresh install, first migrate): the site is online.
            return false;
        }
    }

    public static function since(): ?string
    {
        return self::active() ? Setting::get(self::KEY) : null;
    }

    public static function set(bool $offline): void
    {
        Setting::put([self::KEY => $offline ? now()->toIso8601String() : null]);

        // Flag file for the web server, so it can block static images too (see deploy/README.md).
        $flag = storage_path('framework/site-offline');
        $offline ? @file_put_contents($flag, now()->toIso8601String()) : @unlink($flag);
    }
}
