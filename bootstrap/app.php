<?php

use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware) {
        $middleware->web(append: [
            // Before visit tracking, so offline hits are not counted as page views.
            \App\Http\Middleware\SiteOffline::class,
            \App\Http\Middleware\SetLocale::class,
            \App\Http\Middleware\TrackVisit::class,
        ]);
    })
    ->withExceptions(function (Exceptions $exceptions) {
        // Unknown URLs never reach route middleware; while offline they get the offline page, not the 404 page.
        $exceptions->render(function (\Symfony\Component\HttpKernel\Exception\NotFoundHttpException $e, $request) {
            if (\App\Support\SiteOffline::active() && ! $request->is(...\App\Http\Middleware\SiteOffline::ALWAYS_ALLOWED)) {
                return \App\Http\Middleware\SiteOffline::response();
            }
        });
    })->create();