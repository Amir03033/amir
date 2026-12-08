<?php

namespace App\Http\Middleware;

use App\Support\SiteOffline as Offline;
use Closure;
use Illuminate\Http\Request;

/**
 * While the site is switched offline, every public page answers with a neutral 503 page
 * (no name, no photo). The admin panel, its login/2FA steps and the health check keep working,
 * and a signed-in admin still sees the real site to check it.
 *
 * 503 + Retry-After tells search engines the outage is temporary, so rankings are kept.
 * Note: static files (public/images, public/storage) are served by the web server directly
 * and never reach Laravel; see deploy/README.md for blocking those too.
 */
class SiteOffline
{
    public const ALWAYS_ALLOWED = [
        'admin', 'admin/*', 'livewire/*', 'filament/*', 'two-factor-check', 'up', 'build/*',
    ];

    public function handle(Request $request, Closure $next)
    {
        if (! Offline::active() || $request->is(...self::ALWAYS_ALLOWED) || $this->isAdmin($request)) {
            return $next($request);
        }

        return self::response();
    }

    public static function response()
    {
        return response()->view('offline', [], 503)->withHeaders([
            'Retry-After' => 3600,
            'Cache-Control' => 'no-store, no-cache, must-revalidate',
        ]);
    }

    protected function isAdmin(Request $request): bool
    {
        $user = $request->user();

        return $user
            && $user->canAccessPanel(\Filament\Facades\Filament::getPanel('Admin'))
            && $request->session()->get(RequireTwoFactor::SESSION_KEY) === $user->getKey();
    }
}
