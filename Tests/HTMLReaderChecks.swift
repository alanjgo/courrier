@testable import Courrier
import SwiftUI
import WebKit

extension PrototypeChecks {
    @MainActor
    static func verifyHTMLReader() async throws {
        let plain = "📎 Voir (https://example.test/guide?a=1&b=2), puis www.apple.com.\ncontact@example.test"
        let linkedPlain = MailWebLink.linkedText(plain)
        try check(String(linkedPlain.characters) == plain, "Texte brut conservé avec ses liens")
        let links = linkedPlain.runs.filter { $0.link != nil }
        let guide = "https://example.test/guide?a=1&b=2"
        try check(links.map { String(linkedPlain[$0.range].characters) } == [guide, "www.apple.com"],
                  "URL web détectées dans le texte brut")
        // Pour une adresse sans schéma, NSDataDetector peut choisir HTTP ou HTTPS.
        try check(links.first?.link?.absoluteString == guide &&
                  ["http://www.apple.com", "https://www.apple.com"].contains(links.last?.link?.absoluteString ?? ""),
                  "Destinations des liens du texte brut")

        guard let mail = MailHTML("""
        <html lang="fr" style="height:100%"><head>
        <style>
          #preview, .mobile { display:none }
          body > table { width:100%; max-width:640px; margin:auto }
        </style>
        <style media="(max-width: 600px)">
          .desktop { display:none }
          .mobile { display:block }
        </style>
        </head><body bgcolor="#ffffff" style="height:100%" onload="document.title='actif'">
        <script>document.title='actif'</script>
        <div id="preview">Aperçu de la boîte de réception</div>
        <table cellpadding="8" cellspacing="0"><tr><td>
        <h1 class="desktop">Titre ordinateur</h1>
        <h1 class="mobile">Titre mobile</h1>
        <div style="height:120px;border-radius:20px">Illustration</div>
        <a id="web-link" href="https://example.test/guide?a=1&amp;b=2" target="_blank">Lire la suite</a>
        <a id="script-link" href="javascript:alert(1)">Autre lien</a>
        </td></tr></table></body></html>
        """) else { throw CheckFailure("Lecture de la newsletter de test") }

        _ = NSApplication.shared
        var openedURLs: [URL] = []
        let openURL = OpenURLAction { url in
            openedURLs.append(url)
            return .handled
        }
        let host = NSHostingView(rootView: HTMLLetterView(mail: mail).environment(\.openURL, openURL))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: 0, width: 900, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        func webView(in view: NSView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            return view.subviews.lazy.compactMap { webView(in: $0) }.first
        }
        for width in [900, 420, 900] {
            window.setContentSize(NSSize(width: width, height: 600))
            host.layoutSubtreeIfNeeded()
            let deadline = ContinuousClock.now + .seconds(10)
            var rendered = false
            while !rendered, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(30))
                guard let web = webView(in: host), !web.isLoading else { continue }
                try check(!web.configuration.defaultWebpagePreferences.allowsContentJavaScript,
                          "JavaScript du message désactivé dans le lecteur")
                let script = """
                (() => {
                  const table = document.querySelector("table");
                  if (!table || window.innerWidth !== \(width)) return false;
                  const visible = selector => !!document.querySelector(selector).getClientRects().length;
                  return !visible("#preview") && visible(".desktop") === (innerWidth > 600)
                    && visible(".mobile") === (innerWidth <= 600)
                    && table.offsetWidth === Math.min(innerWidth, 640)
                    && getComputedStyle(document.querySelector("td")).paddingLeft === "8px"
                    && getComputedStyle(document.querySelector("td div")).borderRadius === "20px"
                    && getComputedStyle(document.body).backgroundColor === "rgb(255, 255, 255)"
                    && innerHeight >= table.offsetHeight && innerHeight <= table.offsetHeight + 1
                    && document.querySelector("#web-link").href === "https://example.test/guide?a=1&b=2"
                    && !document.querySelector("#script-link").hasAttribute("href")
                    && document.title === "" && !document.querySelector("script, [onload]");
                })()
                """
                rendered = try await withCheckedThrowingContinuation { continuation in
                    web.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                        continuation.resume(with: result.map { $0 as? Bool == true })
                    }
                }
            }
            try check(rendered, "Mise en page et hauteur de la newsletter à \(width) points")
        }
        guard let web = webView(in: host) else { throw CheckFailure("Vue WebKit absente") }
        try check(openedURLs.isEmpty, "Aucun lien ouvert pendant le chargement du mail")
        _ = try await web.evaluateJavaScript("document.querySelector('#web-link').click()", in: nil, contentWorld: .defaultClient)
        let clickDeadline = ContinuousClock.now + .seconds(2)
        while openedURLs.isEmpty, ContinuousClock.now < clickDeadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        try check(openedURLs.map(\.absoluteString) == ["https://example.test/guide?a=1&b=2"] && web.url?.absoluteString == "about:blank",
                  "Clic transmis au système sans quitter le mail dans WebKit")
        func pixel(at fraction: Double) async throws -> NSColor {
            let image = try await web.takeSnapshot(configuration: nil)
            guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
                  let color = bitmap.colorAt(x: Int(Double(bitmap.pixelsWide) * fraction), y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) else {
                throw CheckFailure("Capture du fond du message")
            }
            return color
        }
        let white = try await pixel(at: 0.02)
        try check(white.alphaComponent > 0.99 && white.redComponent > 0.99 &&
                  white.greenComponent > 0.99 && white.blueComponent > 0.99, "Fond blanc de l’expéditeur")

        guard let transparent = MailHTML("""
        <body><div style="background:#008000;width:50%;height:100px"></div></body>
        """) else { throw CheckFailure("Lecture du message transparent") }
        host.rootView = HTMLLetterView(mail: transparent).environment(\.openURL, openURL)
        let deadline = ContinuousClock.now + .seconds(10)
        while abs(web.frame.height - 100) > 1 {
            guard ContinuousClock.now < deadline else { throw CheckFailure("Chargement du message transparent") }
            try await Task.sleep(for: .milliseconds(30))
        }
        let green = try await pixel(at: 0.02)
        try check(green.alphaComponent > 0.99 && green.greenComponent > 0.45 &&
                  green.redComponent < 0.05 && green.blueComponent < 0.05, "Fond CSS du bloc conservé")
        let clear = try await pixel(at: 0.90)
        try check(clear.alphaComponent < 0.01, "Le fond du lecteur laisse apparaître Courrier")
        print("Newsletter vérifiée dans WebKit en vue large et étroite, scripts du message bloqués.")
    }
}
