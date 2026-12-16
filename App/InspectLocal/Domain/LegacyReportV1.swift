import Foundation

// Frozen rendering defaults for the stage-3 snapshots, which contained labels but no grammar metadata.
// New snapshots store these fields themselves. Do not change these compatibility defaults in place.
enum LegacyReportV1 {
    static func resolved(_ source: QuestionDefinition) -> QuestionDefinition {
        guard source.reportRole == nil else { return source }
        var q = source
        let roles = ["employee_mode": ("employees", 0), "line_greeting": ("greeting", 10),
            "app_asked": ("checkout", 20), "app_download_offer": ("checkout", 30),
            "line_offers": ("line_offers", 40), "checkout_offers": ("checkout_offers", 41),
            "discount_mentioned": ("checkout", 50), "inspection_time": ("time", 60)]
        guard let (role, order) = roles[q.id] else { return q }
        let expectedKind = role == "employees" ? "employees" : role.contains("offers") ? "multiple" : role == "time" ? "time" : "single"
        guard q.kind == expectedKind else { return q }
        q.reportRole = role; q.reportOrder = order
        if role == "line_offers" {
            q.reportPrefixFemale = "предложила на линии: "; q.reportPrefixMale = "предложил на линии: "
            q.reportEmptyPrefix = "на линии "
        } else if role == "checkout_offers" {
            q.reportPrefixFemale = "предложила на кассе: "; q.reportPrefixMale = "предложил на кассе: "
            q.reportEmptyPrefix = "на кассе "
        }
        let plain = ["line_greeting": ["yes": "на линии есть приветствие", "no": "на линии нет приветствия"]]
        let female = ["app_asked": ["yes": "приложение спросила", "no": "приложение не спросила"],
            "app_download_offer": ["download_points": "предложила скачать и накапливать баллы", "download": "предложила скачать", "no": "скачать не предложила"],
            "discount_mentioned": ["yes": "про скидку сказала", "no": "про скидку не сказала"]]
        let male = ["app_asked": ["yes": "приложение спросил", "no": "приложение не спросил"],
            "app_download_offer": ["download_points": "предложил скачать и накапливать баллы", "download": "предложил скачать", "no": "скачать не предложил"],
            "discount_mentioned": ["yes": "про скидку сказал", "no": "про скидку не сказал"]]
        q.options = q.options.map { source in
            var option = source
            if let text = plain[q.id]?[option.id] { option.reportText = text }
            option.reportTextFemale = female[q.id]?[option.id]
            option.reportTextMale = male[q.id]?[option.id]
            if q.id == "discount_mentioned" && option.id == "omit" { option.omitsReport = true }
            return option
        }
        return q
    }
}
