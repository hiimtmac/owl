package import Logging
package import Tailscale

extension TailscaleNode {
	/// Waits until the saved identity is authorized and has its tailnet address. A server
	/// enrolls with an auth key, so interactive login is a configuration error.
	package func waitUntilOnline(logger: Logger) async throws(any Error) {
		switch try await authorization() {
		case .authorized: break
		case .interactiveRequired(url: _): throw ServerFailure.interactiveAuthorizationRequired
		case .machineApprovalRequired:
			logger.warning("Waiting for a tailnet administrator to approve this device")
			for try await state in stateUpdates() where state.authorization == .authorized { break }
		case .keyExpired:
			logger.warning("This device's tailnet key expired; waiting for an administrator to extend it")
			for try await state in stateUpdates() where state.authorization == .authorized { break }
		}
		_ = try await ipv4Address()
	}
}
