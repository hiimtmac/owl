package import OwlCore

/// Failures the CLI reports, each with a distinct exit status so hook wrappers can tell a
/// configuration problem from a temporary outage.
package enum CLIFailure: Error, CustomStringConvertible, Sendable, Equatable {
	case notLoggedIn
	case noServer
	case invalidServer(String)
	case sessionEnded
	case throttled(retryAfter: Duration?)
	case loginTimedOut
	case machineApprovalRequired
	case keyExpired
	case busy
	case timedOut
	case unreachable(String)
	case rejected(status: UInt, APIError?)
	case serverError(status: UInt)
	case invalidResponse
	case emptyMessage
	case invalidPayload(String)
	/// The server's account for this machine changed between lookup and send.
	case accountChanged

	/// 2: setup needed; 3: the request was refused, by the server or local validation; 4: temporary,
	/// worth retrying later.
	package var exitCode: Int32 {
		switch self {
		case .notLoggedIn, .noServer, .invalidServer, .machineApprovalRequired, .keyExpired, .emptyMessage: 2
		case .rejected, .invalidPayload, .accountChanged: 3
		case .loginTimedOut, .busy, .timedOut, .unreachable, .serverError, .invalidResponse, .sessionEnded, .throttled:
			4
		}
	}

	package var description: String {
		switch self {
		case .notLoggedIn: "This machine is not signed in to Owl. Run `owl login`."
		case .noServer: "No Owl server is configured. Run `owl login --server https://owl.<tailnet>.ts.net`."
		case .invalidServer(let text): "\(text) is not an https:// server URL without a path."
		case .sessionEnded: "The Owl session stopped before the command completed."
		case .throttled: "The server is busy; retry later."
		case .loginTimedOut: "Login was not completed in time."
		case .machineApprovalRequired: "A tailnet administrator must approve this device before it can reach Owl."
		case .keyExpired: "This machine's tailnet key expired. Run `owl login`."
		case .busy: "Another owl command is using this machine's identity; try again."
		case .timedOut: "Owl did not answer in time."
		case .unreachable(let server):
			"The tailnet could not reach \(server). Check the server name, that it is running and the tailnet policy."
		case .rejected(let status, let error):
			"The server refused the request (HTTP \(status))\(error.map { ": \($0.message)" } ?? ".")"
		case .serverError(let status): "The server failed (HTTP \(status)); try again later."
		case .invalidResponse: "The server's response was not understood."
		case .emptyMessage: "No message: pass it as arguments or on standard input."
		case .invalidPayload(let reason): "The notification cannot be sent: \(reason)"
		case .accountChanged: "The server identified this machine as a different account; run `owl status`."
		}
	}
}
