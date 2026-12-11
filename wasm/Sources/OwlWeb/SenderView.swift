import ElementaryUI
import OwlCore
import Reactivity

@View @MainActor
struct SenderView {
	@State var model = SenderModel()

	var body: some View {
		div(.class("brand")) { "Owl" }
		h1 { "Send a notification" }
		p(.class("intro")) {
			"This page joins the Owl tailnet as its own browser node and sends to your registered devices, like the owl CLI."
		}
		div(.class("card")) {
			label {
				"Owl server"
				input(.type(.text), .id("server"), .autocomplete(.off), .placeholder("owl.example.ts.net"))
					.bindValue(#Binding(model.server))
					.attributes(.disabled, when: model.phase != .signedOut)
			}
			switch model.phase {
			case .signedOut:
				button(.id("sign-in")) { "Sign in" }
					.onClick { model.signIn() }
			case .connecting, .loadingAccount:
				button(.id("sign-in"), .disabled) { "Signing in…" }
			case .needsLogin(let url):
				p {
					a(.id("login"), .href(url), .target(.blank), .rel("noopener")) { "Open the Tailscale sign-in page" }
				}
				button(.id("continue")) { "Continue" }
					.onClick { model.signIn() }
				button(.class("secondary"), .id("cancel")) { "Start over" }
					.onClick { model.signOut() }
			case .ready:
				button(.class("secondary"), .id("refresh")) { "Refresh devices" }
					.attributes(.disabled, when: model.busy)
					.onClick { model.refresh() }
				button(.class("secondary"), .id("sign-out")) { "Sign out" }
					.onClick { model.signOut() }
			}
			p(.id("status"), .role("status")) { model.status }
		}
		if let account = model.account {
			div(.class("card")) {
				p(.class("account"), .id("account")) {
					strong { account.displayName }
					" · \(account.loginName)"
				}
				p(.class("hint")) { "Owl account \(account.id), via node \(account.node)" }
				fieldset(.id("devices")) {
					legend { "Deliver to" }
					if account.installations.isEmpty {
						p(.class("hint")) { "No registered devices. Sign in to the Owl app on a phone first." }
					} else {
						label(.class("choice")) {
							input(.type(.checkbox), .id("all-devices"))
								.bindChecked(Binding(get: { model.allDevices }, set: { model.setAllDevices($0) }))
							"All devices"
						}
						ForEach(account.installations) { installation in
							label(.class("choice")) {
								input(.type(.checkbox), .class("device"), .value(installation.id))
									.bindChecked(
										Binding(
											get: { !model.allDevices && model.selected.contains(installation.id) },
											set: { model.setDevice(installation.id, selected: $0) }
										)
									)
								Self.describe(installation)
							}
						}
						if !model.allDevices, model.selected.isEmpty {
							p(.class("hint")) { "Select at least one device, or All devices." }
						}
					}
				}
				label {
					"Title (optional)"
					input(.type(.text), .id("title"), .autocomplete(.off))
						.bindValue(#Binding(model.title))
				}
				label {
					"Message"
					input(.type(.text), .id("message"), .autocomplete(.off))
						.bindValue(#Binding(model.message))
				}
				button(.id("send")) { model.sending ? "Sending…" : "Send" }
					.attributes(.disabled, when: !model.canSend)
					.onClick { model.send() }
				if let outcome = model.outcome {
					p(.id("outcome"), .class(outcome.isError ? "outcome error" : "outcome ok"), .role("status")) {
						outcome.message
					}
				}
			}
		}
		footer {
			"Each page load enrolls a new ephemeral node whose keys stay in this page's memory. Nothing is stored in the browser."
		}
		.task { await model.run() }
		.onDisappear { model.signOut() }
	}

	static func describe(_ installation: Installation) -> String {
		let name = installation.name ?? "Unnamed device"
		let provider = installation.provider == .apns ? "iOS" : "Android"
		return "\(name) · \(provider) · …\(installation.tokenSuffix)"
	}
}
