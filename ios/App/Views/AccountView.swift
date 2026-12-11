import OwlCore
import SwiftUI

struct AccountView: View {
	let model: AppModel
	@State private var serverText = ""
	@State private var serverError: String?
	@State private var confirmingSignOut = false

	var body: some View {
		Form {
			Section("Connection") {
				ConnectionBanner(model: model)
				if model.connection == .connected {
					Label("Connected over the Owl tailnet", systemImage: "checkmark.circle")
				}
				if let status = model.accountStatus {
					Label(status, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
				}
				if let account = model.account {
					LabeledContent("Signed in as", value: account.loginName)
					LabeledContent("Allowed", value: account.actions.map(\.rawValue).joined(separator: ", "))
				}
			}
			Section {
				switch model.permission {
				case .unknown:
					ProgressView()
				case .notRequested:
					Button("Allow Notifications") { Task { await model.requestPermission() } }
				case .denied:
					Text("Notifications are off for Owl. Enable them in Settings.")
				case .allowed:
					LabeledContent("Permission", value: "Allowed")
				}
				Toggle("Quiet", isOn: Bindable(model).quiet)
				LabeledContent("This phone", value: model.tokenSync.summary)
				Button("Send Test Notification") { Task { await model.sendTestNotification() } }
					.disabled(model.connection != .connected)
				if let status = model.testStatus { Text(status).font(.footnote) }
			} header: {
				Text("Notifications")
			} footer: {
				Text(
					"Quiet saves notifications to the inbox and Notification Center without sound, banner or badge. `owl mute` on a machine stops it sending instead."
				)
			}
			if let installations = model.account?.installations, !installations.isEmpty {
				Section("Your installations") {
					ForEach(installations) { installation in
						LabeledContent(
							installation.name ?? installation.id,
							value: installation.environment?.rawValue ?? installation.provider.rawValue
						)
					}
				}
			}
			Section {
				TextField(model.defaultServer?.host ?? "owl.example.ts.net", text: $serverText)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.keyboardType(.URL)
				Button("Use Server") {
					Task {
						serverError =
							await model.setServer(serverText) ? nil : "Enter an https:// server name without a path."
					}
				}
				if let serverError { Text(serverError).foregroundStyle(.red) }
			} header: {
				Text("Server")
			} footer: {
				Text(
					"Currently \(model.server?.absoluteString ?? "not set"). Leave empty to use the built-in default. Changing servers changes where this phone registers, and deletes its notification history."
				)
			}
			Section {
				Button("Sign Out", role: .destructive) { confirmingSignOut = true }
			} footer: {
				Text(
					"Unregisters only this phone, removes it from the Owl tailnet and deletes its notification history."
				)
			}
		}
		.navigationTitle("Account")
		.onAppear { serverText = model.serverOverride?.host ?? "" }
		.confirmationDialog("Sign out of Owl?", isPresented: $confirmingSignOut) {
			Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
		}
		.task { await model.refreshPermission() }
	}
}

extension AppModel.TokenSync {
	var summary: String {
		switch self {
		case .waitingForToken: "Waiting for an APNs token"
		case .pending: "Registration pending"
		case .synced(let date): "Registered \(date.formatted(date: .omitted, time: .shortened))"
		case .failed(let message): "Not registered: \(message)"
		}
	}
}
