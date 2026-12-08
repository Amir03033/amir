<?php

namespace App\Filament\Admin\Pages;

use App\Support\SiteOffline;
use Filament\Actions\Action;
use Filament\Notifications\Notification;
use Filament\Pages\Dashboard as BaseDashboard;

class Dashboard extends BaseDashboard
{
    protected function getHeaderActions(): array
    {
        return [
            Action::make('takeOffline')
                ->label('Site offline halen')
                ->icon('heroicon-o-eye-slash')
                ->color('danger')
                ->visible(fn () => ! SiteOffline::active())
                ->requiresConfirmation()
                ->modalHeading('Site offline halen?')
                ->modalDescription('Bezoekers zien alleen een neutrale "tijdelijk offline"-pagina, zonder naam of foto. Het adminpaneel blijft werken en jij ziet de site gewoon (ingelogd). Zoekmachines krijgen een 503, dus je posities blijven behouden.')
                ->modalSubmitActionLabel('Ja, offline halen')
                ->action(function () {
                    SiteOffline::set(true);
                    Notification::make()->title('De site is offline')->warning()->send();
                }),

            Action::make('bringOnline')
                ->label('Site weer online zetten')
                ->icon('heroicon-o-eye')
                ->color('success')
                ->visible(fn () => SiteOffline::active())
                ->requiresConfirmation()
                ->modalHeading('Site weer online zetten?')
                ->modalDescription('Alle pagina\'s zijn direct weer zichtbaar voor iedereen.')
                ->modalSubmitActionLabel('Ja, online zetten')
                ->action(function () {
                    SiteOffline::set(false);
                    Notification::make()->title('De site is weer online')->success()->send();
                }),
        ];
    }
}
