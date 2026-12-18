import Foundation
import libxml2

struct MailHTML: Sendable {
    let id = UUID()
    private let pieces: [Piece]
    private(set) var inlineImages: [String: MailImage] = [:]

    private let htmlAttributes: String
    private let bodyAttributes: String
    private let headStyles: String

    var inlineIDs: Set<String> {
        Set(pieces.compactMap { if case .image(.inline(let id), _) = $0 { id } else { nil } })
    }

    init?(_ html: String) {
        guard let count = Int32(exactly: html.utf8.count) else { return nil }
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NODEFDTD.rawValue
            | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        guard let document = html.withCString({ htmlReadMemory($0, count, nil, "UTF-8", Int32(options)) }) else {
            return nil
        }
        defer { xmlFreeDoc(document) }
        guard let root = xmlDocGetRootElement(document) else { return nil }
        htmlAttributes = Self.presentationAttributes(of: root)
        var styles = ""
        var body: xmlNodePtr?
        var child = xmlFirstElementChild(root)
        while let node = child {
            switch String(cString: node.pointee.name) {
            case "head":
                var element = xmlFirstElementChild(node)
                while let item = element {
                    if String(cString: item.pointee.name) == "style" {
                        styles += Self.styleElement(item)
                    }
                    element = xmlNextElementSibling(item)
                }
            case "body": body = node
            default: break
            }
            child = xmlNextElementSibling(node)
        }
        guard let body else { return nil }
        headStyles = styles
        bodyAttributes = Self.presentationAttributes(of: body)
        var pieces: [Piece] = []
        Self.append(body.pointee.children, to: &pieces)
        guard !pieces.isEmpty else { return nil }
        self.pieces = pieces
    }

    mutating func embed(_ image: MailImage, for id: String) {
        inlineImages[id] = image
    }

    func document() -> String {
        let body = pieces.map { piece -> String in
            switch piece {
            case .markup(let markup):
                return markup
            case .image(let source, let attributes):
                let url: String?
                switch source {
                case .inline(let id): url = inlineImages[id]?.dataURL
                case .data(let image): url = image.dataURL
                case .remote(let address): url = address
                }
                guard let url else {
                    return attributes.alt.escapedHTML
                }
                return "<img src=\"\(url.escapedHTML)\" alt=\"\(attributes.alt.escapedHTML)\"\(attributes.presentation)>"
            }
        }.joined()
        return """
        <!doctype html>
        <html\(htmlAttributes)><head>
        <meta charset="utf-8">
        <meta name="referrer" content="no-referrer">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; img-src data: https:; font-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>
          /* The message determines the height of its WebView. */
          html { height: auto !important; min-height: 0 !important; }
          :where(body) { margin: 0; display: flow-root; font-family: "SF Pro Text", -apple-system, sans-serif; }
          :where(img) { max-width: 100%; }
        </style>
        \(headStyles)
        </head><body\(bodyAttributes)>\(body)</body></html>
        """
    }

    static func contentID(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            .lowercased()
    }

    private enum Piece: Sendable {
        case markup(String)
        case image(ImageSource, ImageAttributes)
    }

    private enum ImageSource: Sendable {
        case inline(String)
        case remote(String)
        case data(MailImage)

        init?(_ value: String) {
            let scheme = value.prefix(5).lowercased()
            if scheme.hasPrefix("cid:") {
                let reference = String(value.dropFirst(4))
                let id = MailHTML.contentID(reference.removingPercentEncoding ?? reference)
                guard !id.isEmpty else { return nil }
                self = .inline(id)
            } else if scheme == "data:" {
                guard let comma = value.firstIndex(of: ",") else { return nil }
                let header = value[..<comma].lowercased()
                guard let type = header.dropFirst(5).split(separator: ";").first,
                      header.hasSuffix(";base64"),
                      let image = MailImage(type: String(type), encoded: String(value[value.index(after: comma)...])) else {
                    return nil
                }
                self = .data(image)
            } else {
                let address = value.hasPrefix("//") ? "https:" + value : value
                guard let url = URLComponents(string: address), url.scheme?.lowercased() == "https",
                      let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
                      let normalized = url.url?.absoluteString else { return nil }
                self = .remote(normalized)
            }
        }
    }

    private struct ImageAttributes: Sendable {
        let alt: String
        let presentation: String
    }

    // Resource loads are constrained by CSP and web links are handled by the reader.
    private static let containers: Set<String> = [
        "a", "address", "article", "b", "bdi", "bdo", "big", "blockquote", "caption", "center",
        "code", "colgroup", "dd", "del", "div", "dl", "dt", "em", "figure", "figcaption", "font",
        "footer", "h1", "h2", "h3", "h4", "h5", "h6", "header", "i", "ins", "li", "main",
        "ol", "p", "pre", "s", "section", "small", "span", "strike", "strong", "sub", "sup",
        "table", "tbody", "td", "tfoot", "th", "thead", "tr", "tt", "u", "ul"
    ]
    private static let discarded: Set<String> = [
        "head", "title", "script", "iframe", "object", "template", "svg", "math", "noscript"
    ]
    private static let presentationNames: Set<String> = [
        "align", "aria-hidden", "aria-label", "background", "bgcolor", "border", "cellpadding",
        "cellspacing", "class", "color", "colspan", "dir", "face", "height", "hidden", "id",
        "lang", "nowrap", "role", "rowspan", "size", "span", "start", "style", "title", "valign", "width"
    ]

    private static func presentationAttributes(of node: xmlNodePtr) -> String {
        var result = ""
        var next = node.pointee.properties
        while let property = next {
            next = property.pointee.next
            let name = String(cString: property.pointee.name)
            if presentationNames.contains(name), let value = attribute(name, of: node) {
                result += " \(name)=\"\(value.escapedHTML)\""
            }
        }
        return result
    }

    private static func styleElement(_ node: xmlNodePtr) -> String {
        guard let content = xmlNodeGetContent(node) else { return "" }
        defer { xmlFree(content) }
        let css = String(cString: content)
        // Raw-text elements must never introduce markup when serialized back to HTML.
        guard css.range(of: "</style", options: .caseInsensitive) == nil else { return "" }
        let media = attribute("media", of: node).map { " media=\"\($0.escapedHTML)\"" } ?? ""
        return "<style\(media)>\(css)</style>"
    }

    private static func append(_ first: xmlNodePtr?, to pieces: inout [Piece]) {
        var next = first
        while let node = next {
            next = node.pointee.next
            if node.pointee.type == XML_TEXT_NODE, let content = node.pointee.content {
                pieces.append(.markup(String(cString: content).escapedHTML))
                continue
            }
            guard node.pointee.type == XML_ELEMENT_NODE, let name = node.pointee.name else { continue }
            let tag = String(cString: name).lowercased()
            if discarded.contains(tag) { continue }
            switch tag {
            case "img":
                if let value = attribute("src", of: node)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   let source = ImageSource(value) {
                    let attributes = ImageAttributes(alt: attribute("alt", of: node) ?? "",
                                                     presentation: presentationAttributes(of: node))
                    pieces.append(.image(source, attributes))
                }
            case "style":
                pieces.append(.markup(styleElement(node)))
            case "br", "hr", "col", "wbr":
                pieces.append(.markup("<\(tag)\(presentationAttributes(of: node))>"))
            default:
                let allowed = containers.contains(tag)
                if allowed {
                    var attributes = presentationAttributes(of: node)
                    if tag == "a", let address = attribute("href", of: node),
                       let url = MailWebLink.destination(address) {
                        attributes += " href=\"\(url.absoluteString.escapedHTML)\""
                    }
                    pieces.append(.markup("<\(tag)\(attributes)>"))
                }
                append(node.pointee.children, to: &pieces)
                if allowed { pieces.append(.markup("</\(tag)>")) }
            }
        }
    }

    private static func attribute(_ name: String, of node: xmlNodePtr) -> String? {
        guard let value = xmlGetProp(node, name) else { return nil }
        defer { xmlFree(value) }
        return String(cString: value)
    }
}

struct MailImage: Sendable {
    private static let formats: Set<String> = [
        "image/png", "image/jpeg", "image/gif", "image/webp", "image/avif", "image/bmp", "image/tiff"
    ]

    let dataURL: String

    static func supports(_ type: String) -> Bool {
        formats.contains(type.lowercased())
    }

    init?(type: String, data: Data) {
        guard Self.supports(type), !data.isEmpty else { return nil }
        dataURL = "data:\(type.lowercased());base64,\(data.base64EncodedString())"
    }

    init?(type: String, encoded: String) {
        guard Self.supports(type), let data = Data(base64Encoded: encoded) else { return nil }
        self.init(type: type, data: data)
    }
}

private extension String {
    var escapedHTML: String {
        replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
