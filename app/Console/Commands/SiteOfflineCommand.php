<?php

namespace App\Console\Commands;

use App\Support\SiteOffline;
use Illuminate\Console\Command;

/** Same switch as the button on the admin dashboard, for use over SSH. */
class SiteOfflineCommand extends Command
{
    protected $signature = 'site:offline {state? : on, off or status (default: status)}';

    protected $description = 'Take the public site offline (neutral 503 page) or bring it back online';

    public function handle(): int
    {
        $state = strtolower($this->argument('state') ?? 'status');

        if (! in_array($state, ['on', 'off', 'status'], true)) {
            $this->error('Use: php artisan site:offline on|off|status');

            return self::INVALID;
        }

        if ($state !== 'status') {
            SiteOffline::set($state === 'on');
        }

        SiteOffline::active()
            ? $this->warn('The public site is OFFLINE (since '.SiteOffline::since().').')
            : $this->info('The public site is ONLINE.');

        return self::SUCCESS;
    }
}
