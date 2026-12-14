import Foundation

/// The first page every browser session loads. It has no network dependency and
/// exercises local HTML, CSS animation and JavaScript before an external site opens.
enum YolStreamBrowserStartPage {
    static let title = "YolStream Browser Lab"

    static let html = """
    <!doctype html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="color-scheme" content="dark">
    <meta name="theme-color" content="#050b18">
    <title>YolStream Browser Lab</title>
    <style>
    :root {
      color-scheme: dark;
      --night: #050b18;
      --panel: #0b1e38;
      --cyan: #5bd7ff;
      --blue: #168bff;
      --violet: #7773ff;
      --muted: #aec1da;
    }
    * { box-sizing: border-box; }
    html, body {
      margin: 0;
      min-height: 100%;
      background: radial-gradient(circle at 85% -10%, #113b67 0, transparent 55%), var(--night);
      color: #fff;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
    }
    body { padding: 24px 18px 40px; }
    main { max-width: 720px; margin: 0 auto; }
    .badge {
      display: inline-flex;
      align-items: center;
      gap: 8px;
      padding: 6px 12px;
      border: 1px solid rgba(91, 215, 255, 0.28);
      border-radius: 999px;
      background: rgba(11, 30, 56, 0.75);
      color: var(--cyan);
      font-size: 13px;
      font-weight: 600;
      letter-spacing: 0.02em;
    }
    h1 { margin: 18px 0 8px; font-size: clamp(30px, 8vw, 46px); line-height: 1.05; letter-spacing: -0.03em; }
    p { color: var(--muted); line-height: 1.55; }
    .orb {
      width: 116px;
      height: 116px;
      margin: 26px 0;
      border-radius: 34px;
      background: conic-gradient(from 210deg at 50% 50%, #5bd7ff, #168bff, #7773ff, #5bd7ff);
      box-shadow: 0 18px 50px rgba(22, 139, 255, 0.35);
      animation: float 3.4s ease-in-out infinite;
    }
    @keyframes float {
      0%, 100% { transform: translateY(0) rotate(-2deg) scale(1); }
      50% { transform: translateY(-14px) rotate(3deg) scale(1.04); }
    }
    .card {
      margin-top: 18px;
      padding: 20px;
      border-radius: 22px;
      background: linear-gradient(150deg, rgba(22, 139, 255, 0.16), rgba(119, 115, 255, 0.08) 55%, rgba(0, 0, 0, 0.2));
      border: 1px solid rgba(91, 215, 255, 0.22);
    }
    button, .shortcut {
      min-height: 46px;
      border: 0;
      border-radius: 14px;
      padding: 12px 16px;
      font: inherit;
      font-weight: 650;
      color: #fff;
      background: linear-gradient(135deg, #086bcb, #104ca4);
      text-decoration: none;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      gap: 8px;
      cursor: pointer;
    }
    button:active, .shortcut:active { transform: scale(0.98); }
    #count {
      display: inline-grid;
      place-items: center;
      min-width: 30px;
      height: 30px;
      border-radius: 999px;
      background: rgba(255, 255, 255, 0.16);
    }
    .shortcuts { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 10px; margin-top: 14px; }
    .shortcut { background: var(--panel); border: 1px solid rgba(91, 215, 255, 0.22); }
    .shortcut span { font-size: 13px; color: var(--muted); font-weight: 500; }
    .note {
      margin-top: 22px;
      padding: 14px 16px;
      border-left: 3px solid var(--cyan);
      background: rgba(11, 30, 56, 0.65);
      border-radius: 0 12px 12px 0;
      font-size: 14px;
    }
    footer { margin-top: 30px; color: rgba(174, 193, 218, 0.6); font-size: 12px; }
    @media (max-width: 520px) { .shortcuts { grid-template-columns: 1fr; } }
    </style>
    </head>
    <body>
    <main>
      <span class="badge">&#9679; Local page &middot; no network</span>
      <h1>YolStream Browser Lab</h1>
      <p>This page is loaded from an in-app HTML string. It verifies local rendering, animation and JavaScript before any external site is opened.</p>
      <div class="orb" aria-hidden="true"></div>
      <section class="card">
        <p style="margin-top:0">If the orb moves and the counter increments, the local web surface is working.</p>
        <button type="button" onclick="bump()">Local interaction &middot; <span id="count" aria-live="polite">0</span></button>
        <div class="shortcuts">
          <a class="shortcut" href="https://www.google.com"><span>Search</span>Google</a>
          <a class="shortcut" href="https://m.youtube.com"><span>Video</span>YouTube</a>
          <a class="shortcut" href="https://www.tiktok.com"><span>Social</span>TikTok</a>
        </div>
      </section>
      <p class="note">External pages need a network connection. CarPlay browser presentation is unavailable in this edition; the browser and its controls remain on the iPhone. Returning to Navigation does not cancel an active route.</p>
      <footer>YolStream &middot; Browser Lab &middot; iPhone only</footer>
    </main>
    <script>
    let count = 0;
    function bump() {
      count += 1;
      const node = document.getElementById("count");
      node.textContent = String(count);
      node.animate(
        [{ transform: "scale(1)" }, { transform: "scale(1.35)" }, { transform: "scale(1)" }],
        { duration: 220 }
      );
    }
    </script>
    </body>
    </html>
    """
}
