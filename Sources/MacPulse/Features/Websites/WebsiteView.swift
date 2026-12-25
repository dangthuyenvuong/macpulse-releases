import MacPulseCore
import SwiftUI
import WebKit

struct WebsiteView: View {
    let website: Website

    var body: some View {
        let page = WebsitesModel.shared.page(for: website)

        ZStack {
            WebPageHost(page: page)
                .id(website.id)

            if let failure = page.failure {
                VStack(spacing: 10) {
                    Text("Không mở được trang")
                        .font(.system(size: 15, weight: .semibold))
                    Text(failure)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                    Button("Thử lại") { page.reload() }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.windowBackground)
            }
        }
        .background(Theme.windowBackground)
    }
}

private struct WebPageHost: NSViewRepresentable {
    let page: WebPage

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let web = page.view
        web.removeFromSuperview()
        web.frame = container.bounds
        web.autoresizingMask = [.width, .height]
        container.addSubview(web)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {}
}
