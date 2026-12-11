import JavaScriptKit
import TailscaleBrowser

/// Deployment settings from `config.js`, which sets `globalThis.owlConfig` before the app
/// loads. Changing them needs no rebuild.
struct WebConfig {
	/// HB's MagicDNS name, for example `owl.example.ts.net`.
	var server: String
	/// Empty selects Tailscale's hosted control server.
	var controlURL: String
	/// The hostname each browser node registers with.
	var hostname: String

	@MainActor
	static func load() -> WebConfig {
		let config = JSObject.global.owlConfig.object
		func text(_ key: String) -> String {
			String((config?[key].string ?? "").filter { !$0.isWhitespace })
		}
		let hostname = text("hostname")
		return WebConfig(
			server: text("server").lowercased(),
			controlURL: text("controlURL"),
			hostname: hostname.isEmpty ? "owl-web" : hostname
		)
	}

	/// Every page load enrolls a new ephemeral node: the identity lives only in this page's
	/// memory, and control removes the node once the page has gone.
	var browser: BrowserConfiguration {
		BrowserConfiguration(
			hostname: hostname,
			controlURL: controlURL.isEmpty ? BrowserConfiguration.hostedControlURL : controlURL,
			ephemeral: true
		)
	}
}
