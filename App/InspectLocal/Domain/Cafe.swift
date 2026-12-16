import Foundation

struct GeoPoint: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

struct CafeValue: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var sourceID: String?
    var name: String
    var address: String
    var internalCode: String?
    var latitude: Double?
    var longitude: Double?
    var mapURL: String?
    var isArchived: Bool
}

struct CafeDraft: Equatable, Sendable {
    var name = ""
    var address = ""
    var internalCode = ""
    var latitude = ""
    var longitude = ""
    var mapURL = ""
    var routeReviewed = false

    init() {}
    init(_ value: CafeValue) {
        name = value.name; address = value.address; internalCode = value.internalCode ?? ""
        latitude = value.latitude.map { String($0) } ?? ""
        longitude = value.longitude.map { String($0) } ?? ""
        mapURL = value.mapURL ?? ""
    }

    var routeFingerprint: String { [address, latitude, longitude, mapURL].joined(separator: "\n") }
    func needsRouteReview(original: CafeValue?) -> Bool {
        guard let original else { return false }
        return address.trimmingCharacters(in: .whitespacesAndNewlines) != original.address
            && ![latitude, longitude, mapURL].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func validated(original: CafeValue? = nil) throws -> CafeValue {
        let cleanName = try cleaned(name, limit: 200, required: true, field: "Название")
        let cleanAddress = try cleaned(address, limit: 500, required: true, field: "Адрес")
        let code = try cleaned(internalCode, limit: 100, field: "БК")
        let link = try cleaned(mapURL, limit: 2000, field: "Ссылка")
        if !link.isEmpty && !CafeRoute.isMapsLink(link) { throw CafeError.invalidLink }
        let lat = latitude.trimmingCharacters(in: .whitespacesAndNewlines)
        let lon = longitude.trimmingCharacters(in: .whitespacesAndNewlines)
        var point: GeoPoint?
        if !lat.isEmpty || !lon.isEmpty {
            guard let a = Double(lat.replacingOccurrences(of: ",", with: ".")),
                  let b = Double(lon.replacingOccurrences(of: ",", with: ".")) else { throw CafeError.invalidCoordinates }
            let parsed = GeoPoint(latitude: a, longitude: b)
            guard parsed.isValid else { throw CafeError.invalidCoordinates }
            point = parsed
        }
        if let point, let linkPoint = CafeRoute.point(in: link),
           abs(point.latitude - linkPoint.latitude) > 0.000001 || abs(point.longitude - linkPoint.longitude) > 0.000001 {
            throw CafeError.inconsistentCoordinates
        }
        if needsRouteReview(original: original) && !routeReviewed { throw CafeError.routeReviewRequired }
        return CafeValue(id: original?.id ?? UUID(), sourceID: original?.sourceID,
            name: cleanName, address: cleanAddress, internalCode: code.isEmpty ? nil : code,
            latitude: point?.latitude, longitude: point?.longitude,
            mapURL: link.isEmpty ? nil : link, isArchived: original?.isArchived ?? false)
    }

    private func cleaned(_ value: String, limit: Int, required: Bool = false, field: String) throws -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!required || !text.isEmpty), text.count <= limit,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw CafeError.invalidField(field) }
        return text
    }
}

enum CafeError: LocalizedError {
    case invalidField(String), invalidCoordinates, invalidLink, inconsistentCoordinates
    case routeReviewRequired, missingCafe, invalidSeed, seedConflict
    var errorDescription: String? {
        switch self {
        case .invalidField(let field): "Проверьте поле «\(field)»: оно не должно содержать управляющие символы или слишком длинный текст. Название и адрес обязательны."
        case .invalidCoordinates: "Укажите обе координаты: широту от −90 до 90 и долготу от −180 до 180. Можно использовать точку или запятую."
        case .invalidLink: "Нужна HTTPS-ссылка Яндекс Карт на yandex.ru/maps или yandex.com/maps."
        case .inconsistentCoordinates: "Координаты не совпадают с маршрутом в ссылке. Исправьте координаты или ссылку."
        case .routeReviewRequired: "Адрес изменён. Проверьте координаты и ссылку и подтвердите их либо очистите маршрутные данные."
        case .missingCafe: "Адрес больше не найден. Закройте карточку и откройте список заново."
        case .invalidSeed, .seedConflict: "Не удалось подготовить справочник адресов. Существующие данные не заменены."
        }
    }
}

func cafeSearchKey(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU"))
        .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
}

struct CafeSeed: Codable, Sendable {
    var formatVersion: Int
    var sourceTag: String
    var exportedAtUTC: String
    var cafes: [Entry]
    struct Entry: Codable, Sendable {
        var id: UUID
        var sourceID: String
        var name: String
        var address: String
        var internalCode: String?
        var latitude: Double?
        var longitude: Double?
        var mapURL: String?
        var isArchived: Bool

        func validated() throws -> CafeValue {
            var draft = CafeDraft()
            draft.name = name; draft.address = address; draft.internalCode = internalCode ?? ""
            draft.latitude = latitude.map { String($0) } ?? ""
            draft.longitude = longitude.map { String($0) } ?? ""
            draft.mapURL = mapURL ?? ""
            var result = try draft.validated()
            result = CafeValue(id: id, sourceID: sourceID, name: result.name, address: result.address,
                internalCode: result.internalCode, latitude: result.latitude, longitude: result.longitude,
                mapURL: result.mapURL, isArchived: isArchived)
            return result
        }
    }

    static func bundled() throws -> Self {
        guard let url = Bundle.main.url(forResource: "cafes-seed", withExtension: "json") else { throw CafeError.invalidSeed }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
