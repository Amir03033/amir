<?php

namespace Tests\Feature;

use App\Filament\Admin\Pages\Dashboard;
use App\Models\User;
use App\Models\Visit;
use App\Support\SiteOffline;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;
use Tests\TestCase;

class SiteOfflineTest extends TestCase
{
    use RefreshDatabase;

    protected function tearDown(): void
    {
        @unlink(storage_path('framework/site-offline'));
        parent::tearDown();
    }

    private function admin(): User
    {
        $user = User::factory()->create(['email' => config('site.admin_email'), 'email_verified_at' => now()]);
        $user->forceFill(['two_factor_secret' => encrypt('JBSWY3DPEHPK3PXP'), 'two_factor_confirmed_at' => now()])->save();
        $this->withSession([\App\Http\Middleware\RequireTwoFactor::SESSION_KEY => $user->id]);

        return $user;
    }

    public function test_site_is_online_by_default(): void
    {
        $this->get('/')->assertOk();
        $this->assertFalse(SiteOffline::active());
    }

    public function test_offline_site_shows_neutral_503_on_every_public_page(): void
    {
        SiteOffline::set(true);

        foreach (['/', '/en', '/cv', '/blog', '/status', '/privacy', '/sitemap.xml', '/does-not-exist'] as $url) {
            $this->get($url)
                ->assertStatus(503)
                ->assertHeader('Retry-After')
                ->assertSee('Tijdelijk offline')
                ->assertDontSee(config('site.name'))
                ->assertDontSee('avatar');
        }

        $this->assertSame(0, Visit::count(), 'offline hits are not tracked as visits');
        $this->assertFileExists(storage_path('framework/site-offline'));
    }

    public function test_admin_panel_and_health_check_stay_reachable(): void
    {
        SiteOffline::set(true);

        $this->get('/up')->assertOk();
        $this->get('/admin/login')->assertOk();

        $this->actingAs($this->admin());
        $this->get('/admin')->assertOk()->assertSee('Site offline');
    }

    public function test_signed_in_admin_still_sees_the_site_with_a_warning(): void
    {
        SiteOffline::set(true);
        $this->actingAs($this->admin());

        $this->get('/')->assertOk()->assertSee('Site is offline');
    }

    public function test_dashboard_buttons_toggle_the_site(): void
    {
        $this->actingAs($this->admin());
        Filament::setCurrentPanel(Filament::getPanel('Admin'));

        Livewire::test(Dashboard::class)
            ->assertActionVisible('takeOffline')
            ->assertActionHidden('bringOnline')
            ->callAction('takeOffline');

        $this->assertTrue(SiteOffline::active());
        $this->app['auth']->forgetGuards();
        $this->get('/')->assertStatus(503);

        $this->actingAs(User::first());
        Livewire::test(Dashboard::class)
            ->assertActionVisible('bringOnline')
            ->callAction('bringOnline');

        $this->assertFalse(SiteOffline::active());
        $this->assertFileDoesNotExist(storage_path('framework/site-offline'));
    }

    public function test_artisan_command_toggles_the_site(): void
    {
        $this->artisan('site:offline on')->expectsOutputToContain('OFFLINE')->assertSuccessful();
        $this->assertTrue(SiteOffline::active());

        $this->artisan('site:offline off')->expectsOutputToContain('ONLINE')->assertSuccessful();
        $this->assertFalse(SiteOffline::active());

        $this->artisan('site:offline bogus')->assertFailed();
    }
}
