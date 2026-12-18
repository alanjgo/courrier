import Foundation

/// Gmail returns one application/http part for each request, in request order.
enum GmailBatch {
    struct Part {
        let status: Int
        let headers: [String: String]
        let body: Data
    }

    static func request(for reads: [URLRequest], token: String) throws -> URLRequest {
        let boundary = "courrier-" + UUID().uuidString
        var body = ""
        for read in reads {
            guard let url = read.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw URLError(.badURL)
            }
            let target = components.percentEncodedPath + (components.percentEncodedQuery.map { "?" + $0 } ?? "")
            body += "--\(boundary)\r\nContent-Type: application/http\r\n\r\nGET \(target) HTTP/1.1\r\n\r\n\r\n"
        }
        body += "--\(boundary)--\r\n"
        var request = URLRequest(url: URL(string: "https://gmail.googleapis.com/batch")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/mixed; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return request
    }

    static func decode(_ data: Data, contentType: String?, count: Int) throws -> [Part] {
        let parameters = (contentType ?? "").components(separatedBy: ";")
        guard parameters.first?.lowercased() == "multipart/mixed",
              let parameter = parameters.dropFirst().map({ $0.trimmingCharacters(in: .whitespaces) })
                .first(where: { $0.lowercased().hasPrefix("boundary=") }),
              let raw = String(data: data, encoding: .utf8) else { throw URLError(.cannotParseResponse) }
        let boundary = String(parameter.dropFirst("boundary=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        guard !boundary.isEmpty else { throw URLError(.cannotParseResponse) }
        let sections = ("\n" + raw.replacingOccurrences(of: "\r\n", with: "\n")).components(separatedBy: "\n--" + boundary)
        guard sections.count == count + 2, sections.last?.hasPrefix("--") == true else { throw URLError(.cannotParseResponse) }
        return try sections.dropFirst().dropLast().map { section in
            guard let mimeEnd = section.range(of: "\n\n") else { throw URLError(.cannotParseResponse) }
            let response = section[mimeEnd.upperBound...]
            guard let headEnd = response.range(of: "\n\n") else { throw URLError(.cannotParseResponse) }
            let lines = response[..<headEnd.lowerBound].split(separator: "\n")
            guard let line = lines.first, line.hasPrefix("HTTP/"),
                  let code = line.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else {
                throw URLError(.cannotParseResponse)
            }
            var headers: [String: String] = [:]
            for header in lines.dropFirst() {
                if let colon = header.firstIndex(of: ":") {
                    headers[header[..<colon].lowercased()] = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
            return Part(status: code, headers: headers, body: Data(response[headEnd.upperBound...].utf8))
        }
    }
}
