import Foundation

// Only constructs a public Maps URL; location and route calculation belong to Maps.
enum CafeRoute {
    static func isMapsLink(_ text: String) -> Bool {
        guard let url = URLComponents(string: text), url.scheme?.lowercased() == "https",
              ["yandex.ru", "yandex.com"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.path == "/maps" || url.path.hasPrefix("/maps/") else { return false }
        return true
    }

    static func point(in link: String) -> GeoPoint? {
        guard isMapsLink(link), let parts = URLComponents(string: link),
              let items = parts.queryItems else { return nil }
        let routes = items.filter { $0.name == "rtext" }
        guard routes.count == 1, let text = routes.first?.value, text.hasPrefix("~") else { return nil }
        let numbers = text.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
        guard numbers.count == 2, let lat = Double(numbers[0]), let lon = Double(numbers[1]) else { return nil }
        let point = GeoPoint(latitude: lat, longitude: lon)
        return point.isValid ? point : nil
    }

    static func point(for cafe: CafeValue) -> GeoPoint? {
        if let lat = cafe.latitude, let lon = cafe.longitude {
            let point = GeoPoint(latitude: lat, longitude: lon)
            return point.isValid ? point : nil
        }
        guard cafe.latitude == nil, cafe.longitude == nil else { return nil }
        return cafe.mapURL.flatMap { point(in: $0) }
    }

    static func transitURL(for cafe: CafeValue, visitAddress: String? = nil) -> URL? {
        if let visitAddress, visitAddress != cafe.address { return nil }
        guard let point = point(for: cafe) else { return nil }
        var url = URLComponents()
        url.scheme = "https"; url.host = "yandex.ru"; url.path = "/maps/"
        url.queryItems = [URLQueryItem(name: "mode", value: "routes"),
            URLQueryItem(name: "rtext", value: "~\(point.latitude),\(point.longitude)"),
            URLQueryItem(name: "rtt", value: "mt")]
        return url.url
    }
}
