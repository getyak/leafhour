import Foundation
import LeafhourCore

struct DesktopReadingPlan: Codable, Identifiable {
    struct Item: Codable, Identifiable {
        let id: String
        let title: String
        let detail: String
        let minutes: Int

        init?(_ value: CloudJSON) {
            guard let id = value["id"].string, let title = value["title"].string,
                  let minutes = Int(exactly: value["minutes"].number ?? 0), minutes > 0 else { return nil }
            self.id = id
            self.title = title
            self.detail = value["detail"].string ?? ""
            self.minutes = minutes
        }
    }

    let id: String
    let title: String
    let date: String?
    let minutes: Int
    let items: [Item]

    init?(_ value: CloudJSON, expectedID: String) {
        let rows = value["items"].array
        let items = rows.compactMap(Item.init)
        guard value["id"].string == expectedID, value["origin"].string == "agent", let title = value["title"].string,
              let minutes = Int(exactly: value["targetMinutes"].number ?? 0), minutes > 0,
              !items.isEmpty, items.count == rows.count, items.count <= 80 else { return nil }
        self.id = expectedID
        self.title = title
        self.date = value["date"].string
        self.minutes = minutes
        self.items = items
    }

    func url(relativeTo base: URL) -> URL? {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)
        parts?.path = "/library"
        parts?.queryItems = [URLQueryItem(name: "workspace", value: "plans"), URLQueryItem(name: "plan", value: id)]
        return parts?.url
    }
}
