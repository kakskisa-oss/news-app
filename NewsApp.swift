import SwiftUI

// Источники новостей: можно менять и добавлять свои RSS-ленты
let feeds: [(name: String, url: String)] = [
    ("BBC", "https://feeds.bbci.co.uk/russian/rss.xml"),
    ("DW", "https://rss.dw.com/xml/rss-ru-all"),
    ("Укр. правда", "https://www.pravda.com.ua/rus/rss/")
]

struct NewsItem: Identifiable {
    var id: String { link }
    let title: String
    let link: String
    let date: Date
    let source: String
}

final class RSSParser: NSObject, XMLParserDelegate {
    private var items: [NewsItem] = []
    private var inItem = false
    private var element = ""
    private var title = ""
    private var link = ""
    private var date = ""
    private let source: String

    init(source: String) { self.source = source }

    func parse(_ data: Data) -> [NewsItem] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        element = name
        if name == "item" {
            inItem = true
            title = ""; link = ""; date = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        switch element {
        case "title": title += string
        case "link": link += string
        case "pubDate", "dc:date": date += string
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        element = ""
        guard name == "item" else { return }
        inItem = false
        items.append(NewsItem(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            link: link.trimmingCharacters(in: .whitespacesAndNewlines),
            date: parseDate(date.trimmingCharacters(in: .whitespacesAndNewlines)),
            source: source))
    }

    private func parseDate(_ text: String) -> Date {
        if let d = ISO8601DateFormatter().date(from: text) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz"] {
            f.dateFormat = format
            if let d = f.date(from: text) { return d }
        }
        return .distantPast
    }
}

@MainActor
final class NewsStore: ObservableObject {
    @Published var items: [NewsItem] = []
    @Published var message = "Загрузка…"

    func load() async {
        var all: [NewsItem] = []
        await withTaskGroup(of: [NewsItem].self) { group in
            for feed in feeds {
                group.addTask {
                    guard let url = URL(string: feed.url) else { return [] }
                    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
                    guard let (data, _) = try? await URLSession.shared.data(for: request) else { return [] }
                    return RSSParser(source: feed.name).parse(data)
                }
            }
            for await result in group { all += result }
        }
        if all.isEmpty {
            message = "Не удалось загрузить новости. Потяните вниз, чтобы повторить."
        } else {
            items = all.sorted { $0.date > $1.date }
        }
    }
}

struct ContentView: View {
    @StateObject private var store = NewsStore()

    var body: some View {
        NavigationStack {
            List {
                if store.items.isEmpty {
                    Text(store.message).foregroundStyle(.secondary)
                }
                ForEach(store.items) { item in
                    if let url = URL(string: item.link) {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title).font(.headline).foregroundStyle(.primary)
                                HStack {
                                    Text(item.source)
                                    if item.date != .distantPast {
                                        Text(item.date, format: .dateTime.day().month().hour().minute())
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Новости дня")
            .refreshable { await store.load() }
            .task {
                // автообновление каждые 5 минут, пока приложение открыто
                while !Task.isCancelled {
                    await store.load()
                    try? await Task.sleep(nanoseconds: 300_000_000_000)
                }
            }
        }
    }
}

@main
struct NewsApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
