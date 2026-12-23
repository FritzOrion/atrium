import DesignSystem
import SwiftUI
import WebEmbedding

/// A window a page opened over its tab, such as Sign in with Apple's, with the address of whose page it is.
struct PopupSheet: View {
    let popup: WebPopup
    let siteName: String
    let close: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let host = popup.page?.foreignHost {
                    AddressBar(host: host)
                }
                WebViewHost(popup.webView)
            }
            .atriumNavigationCanvas(inSheet: true)
            .navigationTitle(siteName)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close)
                }
            }
        }
        .modifier(MacSheetSize(minWidth: 480, idealWidth: 540, minHeight: 600, idealHeight: 720))
    }
}

/// A sheet's size on the Mac, which doesn't size sheets to their content the way iPhone and iPad do.
struct MacSheetSize: ViewModifier {
    let minWidth: CGFloat
    let idealWidth: CGFloat
    let minHeight: CGFloat
    let idealHeight: CGFloat

    func body(content: Content) -> some View {
        #if os(macOS)
        content.frame(minWidth: minWidth, idealWidth: idealWidth, minHeight: minHeight, idealHeight: idealHeight)
        #else
        content
        #endif
    }
}
