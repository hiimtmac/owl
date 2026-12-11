import SafariServices
import SwiftUI

/// Uses the system browser UI for identity-provider login. SwiftUI's WebView (iOS 26)
/// embeds app-owned web content, but does not supply Safari's browser controls or the
/// same identity-provider compatibility; some providers reject embedded web views.
/// The tailnet login page in an in-app browser. Login completes at control, not through a
/// callback, so the app watches node state and closes this when authorization arrives.
struct SafariView: UIViewControllerRepresentable {
	let url: URL

	func makeUIViewController(context: Context) -> SFSafariViewController {
		SFSafariViewController(url: url)
	}

	func updateUIViewController(
		_ controller: SFSafariViewController,
		context: Context
	) {}
}
