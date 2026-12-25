import Foundation
import MacPulseCore
import Observation

/// The pinned websites and their open pages.
@MainActor
@Observable
final class WebsitesModel {
    static let shared = WebsitesModel()

    private(set) var websites: [Website] = []
    private(set) var errorMessage: String?
    @ObservationIgnored private var pages: [UUID: WebPage] = [:]
    @ObservationIgnored private let store: WebsiteStore
    @ObservationIgnored private var canSave = true

    private init() {
        var store = WebsiteStore()
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MACPULSE_WEBSITES_FILE"] {
            store = WebsiteStore(fileURL: URL(fileURLWithPath: path))
        }
        #endif
        self.store = store
        do {
            websites = try store.load()
        } catch {
            canSave = false
            errorMessage = "Không đọc được \(store.fileURL.path), nên sẽ không ghi đè."
        }
    }

    func website(_ id: UUID) -> Website? {
        websites.first { $0.id == id }
    }

    func add(_ website: Website) {
        websites.append(website)
        save()
    }

    /// Pins a ready-made site, or returns the one already pinned for its host.
    /// Its icon is fetched afterwards, so the rail does not wait for the network.
    func addPreset(_ preset: Website) -> UUID {
        if let existing = websites.first(where: { $0.url.host == preset.url.host }) {
            return existing.id
        }
        var website = preset
        website.id = UUID()
        add(website)
        let id = website.id
        Task {
            guard let icon = try? await SiteScanner.scan(preset.url).icon,
                  let index = websites.firstIndex(where: { $0.id == id })
            else { return }
            websites[index].icon = icon
            save()
        }
        return id
    }

    func remove(_ id: UUID) {
        pages.removeValue(forKey: id)?.close()
        websites.removeAll { $0.id == id }
        AppStateController.shared.state.websitePages?[id.uuidString] = nil
        save()
    }

    func setBrowserSignIn(_ enabled: Bool, for id: UUID) {
        guard let index = websites.firstIndex(where: { $0.id == id }) else { return }
        websites[index].browserSignIn = enabled
        pages[id]?.usesBrowserSignIn = enabled
        save()
    }

    /// Where each site is now. Ones not opened this time keep their saved page.
    func savedPages(keeping saved: [String: URL]?) -> [String: URL]? {
        var result = saved ?? [:]
        for website in websites {
            if let address = pages[website.id]?.address, website.canRestore(address) {
                result[website.id.uuidString] = address
            }
        }
        return result.isEmpty ? nil : result
    }

    /// Kept while the app runs, so switching screens does not reload the page.
    func page(for website: Website) -> WebPage {
        if let page = pages[website.id] { return page }
        let last = AppStateController.shared.state.websitePages?[website.id.uuidString]
        let page = WebPage(url: website.url, restoring: last.flatMap { website.canRestore($0) ? $0 : nil })
        page.usesBrowserSignIn = website.browserSignIn == true
        pages[website.id] = page
        return page
    }

    private func save() {
        guard canSave else { return }
        do {
            try store.save(websites)
            errorMessage = nil
        } catch {
            errorMessage = "Không lưu được danh sách website: \(error.localizedDescription)"
        }
    }
}
