#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import Synchronization
import Tailscale
import TailscaleProxy

private let session = Mutex<Task<Void, Never>?>(nil)
private let activeNode = Mutex<TailscaleNode?>(nil)
private let status = Mutex(Status(state: "starting"))

private struct Status: Encodable, Sendable {
	var state: String
	var url: String? = nil
	var host: String? = nil
	var port: Int? = nil
	var username: String? = nil
	var password: String? = nil
	var reason: String? = nil
}

public func beginOwlNode(stateDirectory: String) throws {
	try session.withLock { task in
		guard task == nil else { throw SessionError.running }
		status.withLock { $0 = Status(state: "starting") }
		task = Task {
			var failure: (any Error)?
			defer {
				if !Task.isCancelled {
					status.withLock { $0 = Status(state: "failed", reason: failure.map(failureReason)) }
				}
			}
			do {
				try await runNode(stateDirectory: stateDirectory)
			} catch {
				// Report a failed session without exposing connection or identity details over JNI.
				failure = error
				// The full description goes only to app-private storage for on-device diagnosis.
				saveFailureLog(error, directory: stateDirectory)
			}
		}
	}
}

public func owlNodeStatus() throws -> String {
	let snapshot = status.withLock { $0 }
	return String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
}

public func logoutOwlNode() async throws {
	guard let node = activeNode.withLock({ $0 }) else { return }
	try await node.logout()
}

public func stopOwlNode() async {
	let task = session.withLock { $0 }
	task?.cancel()
	_ = await task?.value
	session.withLock {
		if $0 == task { $0 = nil }
	}
}

private func runNode(stateDirectory: String) async throws {
	let directory = URL(fileURLWithPath: stateDirectory, isDirectory: true)
	try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
	let identity = try await NodeIdentity(keyFile: directory.appending(path: "identity.json").path)
	try Task.checkCancellation()
	let node = try TailscaleNode(
		configuration: .init(hostname: "owl-android", ephemeral: false),
		identity: consume identity
	)
	activeNode.withLock { $0 = node }
	defer { activeNode.withLock { $0 = nil } }
	let proxy = LocalProxy(protocol: .httpConnect)
	try await withThrowingTaskGroup(of: Void.self) { tasks in
		tasks.addTask { try await node.run() }
		tasks.addTask { try await proxy.run(node: node) }
		tasks.addTask {
			for try await update in await node.stateUpdates() {
				if let failure = update.failure { throw failure }
				switch update.authorization {
				case .interactiveRequired(let url):
					status.withLock { $0 = Status(state: "login", url: url) }
				case .machineApprovalRequired:
					status.withLock { $0 = Status(state: "approval") }
				case .keyExpired:
					// A restarted node registers a new key, so fail and let the next start sign in again.
					throw SessionError.keyExpired
				case .authorized:
					_ = try await node.ipv4Address()
					let endpoint = try await proxy.endpoint
					status.withLock {
						$0 = Status(
							state: "ready",
							host: endpoint.host,
							port: endpoint.port,
							username: proxy.credentials.username,
							password: proxy.credentials.password
						)
					}
				case nil: continue
				}
			}
		}
		defer { tasks.cancelAll() }
		_ = try await tasks.next()
	}
}

private enum SessionError: Error { case running, keyExpired }

/// Records the latest failure's full description next to the node identity. The file
/// never crosses JNI; sign-out deletes it with the rest of the state directory.
private func saveFailureLog(_ error: any Error, directory: String) {
	let url = URL(fileURLWithPath: directory, isDirectory: true).appending(path: "failure.log")
	try? Data("\(failureReason(error)): \(error)\n".utf8).write(to: url)
}

/// Names the failing subsystem for the status's reason. Only error case names and
/// numeric codes cross JNI, never strings: associated values can carry connection
/// or identity details.
private func failureReason(_ error: any Error) -> String {
	reason(for: error, depth: 0)
}

private func reason(for value: Any, depth: Int) -> String {
	let mirror = Mirror(reflecting: value)
	switch mirror.displayStyle {
	case .enum:
		// A case without associated values describes itself as just its name.
		guard let child = mirror.children.first, let label = child.label else { return String(describing: value) }
		guard depth < 4 else { return label }
		return label + reasonSuffix(for: child.value, depth: depth)
	case .optional:
		guard let wrapped = mirror.children.first?.value, depth < 4 else {
			return String(describing: type(of: value))
		}
		return reason(for: wrapped, depth: depth + 1)
	default:
		return String(describing: type(of: value))
	}
}

private func reasonSuffix(for payload: Any, depth: Int) -> String {
	switch payload {
	case let code as Int32: return "(\(code))"
	case let code as Int: return "(\(code))"
	default: break
	}
	let mirror = Mirror(reflecting: payload)
	switch mirror.displayStyle {
	case .enum, .optional:
		return ": " + reason(for: payload, depth: depth + 1)
	case .tuple:
		// serviceFailed(NodeComponent, String): name the component, drop the string.
		guard let component = mirror.children.first?.value else { return "" }
		switch Mirror(reflecting: component).displayStyle {
		case .enum, .optional: return ": " + reason(for: component, depth: depth + 1)
		default: return ""
		}
	default:
		guard let nested = payload as? any Error else { return "" }
		return ": " + reason(for: nested, depth: depth + 1)
	}
}
