@if (\App\Support\SiteOffline::active())
    <a href="{{ \App\Filament\Admin\Pages\Dashboard::getUrl() }}" title="De publieke site is offline gehaald. Zet hem op het dashboard weer online."
       class="flex items-center gap-1.5 rounded-lg bg-danger-500/10 px-3 py-1.5 text-sm font-medium text-danger-600 ring-1 ring-danger-500/30 dark:text-danger-400">
        <x-filament::icon icon="heroicon-m-eye-slash" class="h-4 w-4" />
        Site offline
    </a>
@endif
