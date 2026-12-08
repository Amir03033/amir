{{-- Shown while the site is switched offline. Deliberately neutral: no name, photo or tracking. --}}
<!DOCTYPE html>
<html lang="nl">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <meta name="theme-color" content="#09090b">
    <title>Tijdelijk offline</title>
    <style>
        :root { color-scheme: dark; }
        * { box-sizing: border-box; }
        body { margin: 0; min-height: 100svh; display: grid; place-items: center; padding: 16px;
               background: #09090b; color: #e4e4e7; font: 16px/1.6 system-ui, -apple-system, "Segoe UI", sans-serif; }
        main { width: 100%; max-width: 28rem; border: 1px solid #27272a; border-radius: 14px; background: #111113; padding: 2rem; }
        .status { display: flex; align-items: center; gap: .5rem; font: 12px/1 ui-monospace, monospace; letter-spacing: .08em;
                  text-transform: uppercase; color: #fbbf24; }
        .dot { width: 8px; height: 8px; border-radius: 50%; background: #fbbf24; }
        h1 { margin: 1rem 0 .25rem; font-size: 1.5rem; letter-spacing: -.01em; }
        p { margin: 0; color: #a1a1aa; }
        hr { border: 0; border-top: 1px solid #27272a; margin: 1.5rem 0; }
    </style>
</head>
<body>
<main>
    <div class="status"><span class="dot"></span>503 · offline</div>
    <h1>Tijdelijk offline</h1>
    <p>Deze website is even niet bereikbaar. Probeer het later opnieuw.</p>
    <hr>
    <h1 lang="en">Temporarily offline</h1>
    <p lang="en">This website is unavailable for now. Please check back later.</p>
</main>
</body>
</html>
