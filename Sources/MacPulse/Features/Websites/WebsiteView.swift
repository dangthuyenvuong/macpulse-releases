import MacPulseCore
import SwiftUI
import WebKit

struct WebsiteView: View {
    let website: Website

    var body: some View {
        let page = WebsitesModel.shared.page(for: website)

        VStack(spacing: 0) {
            HStack(spacing: 4) {
                DetailActionButton(title: "Quay lại", icon: "chevron.left", isIconOnly: true) {
                    page.view.goBack()
                }
                .disabled(!page.canGoBack)
                DetailActionButton(title: "Tiến tới", icon: "chevron.right", isIconOnly: true) {
                    page.view.goForward()
                }
                .disabled(!page.canGoForward)
                DetailActionButton(title: "Tải lại", icon: "arrow.clockwise", isIconOnly: true) {
                    page.reload()
                }
                DetailActionButton(title: "Về trang đầu", icon: "house", isIconOnly: true) {
                    page.goHome()
                }

                Text(page.address.host ?? website.url.absoluteString)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .padding(.leading, 6)

                if page.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                }

                Spacer(minLength: 0)

                DetailActionButton(title: "Mở trong trình duyệt", icon: "safari", isIconOnly: true) {
                    NSWorkspace.shared.open(page.address)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)

            Divider()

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
