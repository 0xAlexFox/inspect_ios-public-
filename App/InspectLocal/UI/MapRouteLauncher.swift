import Foundation
import Observation
import UIKit

@Observable @MainActor final class MapRouteLauncher {
    private let opener: @MainActor (URL, Bool) async -> Bool
    private(set) var isOpening = false
    private(set) var message: String?

    init(opener: @escaping @MainActor (URL, Bool) async -> Bool = { url, appOnly in
        await UIApplication.shared.open(url, options: appOnly ? [.universalLinksOnly: true] : [:])
    }) { self.opener = opener }

    func open(_ cafe: CafeValue) async {
        guard !isOpening else { return }
        guard let url = CafeRoute.transitURL(for: cafe) else {
            message = "Для маршрута нужны координаты или ссылка с координатами. Скопируйте адрес и найдите его в Картах."
            return
        }
        isOpening = true
        defer { isOpening = false }
        let openedApp = await opener(url, true)
        let accepted = openedApp ? true : await opener(url, false)
        message = accepted ? "Ссылка открыта. Проверьте точку назначения и маршрут в Картах."
            : "Не удалось открыть Карты. Скопируйте адрес и откройте их вручную."
    }
}
