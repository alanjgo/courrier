import SwiftUI
import WebKit

private typealias ViewState<Value> = SwiftUI.State<Value>

struct LetterSkeleton: View {
    let showsHeader: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if showsHeader {
                HStack {
                    bar().frame(maxWidth: 140)
                    Spacer(minLength: 12)
                    bar().frame(maxWidth: 96)
                }
                .frame(height: 20)
            }
            VStack(alignment: .leading, spacing: 12) {
                bar(0.26).padding(.bottom, 10)
                bar(0.96)
                bar(0.88)
                bar(0.62).padding(.bottom, 10)
                bar(0.84)
                bar(0.46)
            }
            .padding(.vertical, 4)
        }
        .foregroundStyle(.quaternary)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chargement du message")
    }

    private func bar(_ fraction: CGFloat = 1) -> some View {
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: 4)
                .frame(width: geometry.size.width * fraction)
        }
        .frame(height: 11)
    }
}

struct LetterBody: View {
    let letter: Letter

    var body: some View {
        if let formatted = letter.formatted {
            HTMLLetterView(mail: formatted)
                .id(formatted.id)
        } else {
            if letter.previewOnly {
                Text("Aperçu de Gmail")
                    .font(CourrierFont.caption)
                    .foregroundStyle(.secondary)
            }
            Text(MailWebLink.linkedText(letter.text))
                .font(CourrierFont.messageBody)
                .lineSpacing(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct HTMLLetterView: View {
    let mail: MailHTML
    @ViewState private var height: CGFloat?

    var body: some View {
        ZStack(alignment: .topLeading) {
            MailWebView(mail: mail, height: $height)
                .frame(height: height)
                .opacity(height == nil ? 0 : 1)
            if height == nil {
                // Keep attachments and the reply editor below the viewport until WebKit measures the body.
                LetterSkeleton(showsHeader: false)
                    .containerRelativeFrame(.vertical, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MailWebView: NSViewRepresentable {
    let mail: MailHTML
    @Binding var height: CGFloat?
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator(height: $height, openURL: openURL) }

    func makeNSView(context: Context) -> MailBodyWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let controller = configuration.userContentController
        controller.add(context.coordinator, contentWorld: .defaultClient, name: "mailHeight")
        controller.addUserScript(WKUserScript(source: """
            const content = document.body;
            if (content) {
              const updateHeight = () => window.webkit.messageHandlers.mailHeight
                .postMessage(Math.ceil(content.getBoundingClientRect().bottom + (parseFloat(getComputedStyle(content).marginBottom) || 0)));
              new ResizeObserver(updateHeight).observe(content);
              updateHeight();
            }
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let view = MailBodyWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        // On macOS the page canvas and the area underneath it are painted separately.
        view.setValue(false, forKey: "drawsBackground")
        view.underPageBackgroundColor = .clear
        return view
    }

    func updateNSView(_ view: MailBodyWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.openURL = openURL
        guard coordinator.loadedID != mail.id else { return }
        coordinator.loadedID = mail.id
        view.loadHTMLString(mail.document(), baseURL: nil)
    }

    static func dismantleNSView(_ view: MailBodyWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "mailHeight", contentWorld: .defaultClient)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var loadedID: UUID?
        var openURL: OpenURLAction
        private var height: Binding<CGFloat?>

        init(height: Binding<CGFloat?>, openURL: OpenURLAction) {
            self.height = height
            self.openURL = openURL
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let address = action.request.url?.absoluteString
            // loadHTMLString uses about:blank when no base URL is supplied.
            if action.navigationType == .other, address == "about:blank" {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, let address, let url = MailWebLink.destination(address) {
                openURL(url)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let pixels = message.body as? Double, pixels.isFinite else { return }
            let measured = max(1, CGFloat(pixels))
            if height.wrappedValue != measured {
                height.wrappedValue = measured
            }
        }
    }
}

final class MailBodyWebView: WKWebView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Let AppKit target the conversation's ScrollView for the entire gesture.
        // WebKit still handles clicks, text selection and context menus.
        if NSApp.currentEvent?.type == .scrollWheel { return nil }
        return super.hitTest(point)
    }
}
