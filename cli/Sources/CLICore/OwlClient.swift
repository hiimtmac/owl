package import AsyncHTTPClient
#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
import NIOCore
import NIOHTTP1
package import OwlCore

/// Typed calls to the Owl API.
package struct OwlClient: Sendable {
	package let server: URL
	private let execute: @Sendable (HTTPClientRequest) async throws(any Error) -> HTTPClientResponse

	package init(
		server: URL,
		http: HTTPClient
	) {
		self.server = server
		self.execute = { try await http.execute($0, timeout: .seconds(15)) }
	}

	init(server: URL, execute: @escaping @Sendable (HTTPClientRequest) async throws(any Error) -> HTTPClientResponse) {
		self.server = server
		self.execute = execute
	}

	package func account() async throws(any Error) -> Account {
		try await call(
			.GET,
			OwlPath.me,
			body: Account?.none,
			as: Account.self
		)
	}

	/// Sends a notification, retrying temporary failures with the same request ID until
	/// `deadline`, so a retry the server already accepted is not stored twice.
	package func notify(
		_ request: NotificationRequest,
		deadline: ContinuousClock.Instant
	) async throws(any Error) -> NotificationAccepted {
		try await notify(request, deadline: deadline, clock: ContinuousClock())
	}

	/// Builds the draft's payload for the caller's account and sends it. The notification and
	/// request IDs stay the same across retries. A cached account the server rejects is looked
	/// up again once, for a machine whose sign-in changed. Returns the account used, for caching.
	package func notify(
		_ draft: NotificationDraft,
		cachedAccount: String?,
		deadline: ContinuousClock.Instant
	) async throws(any Error) -> (accepted: NotificationAccepted, account: String) {
		try await notify(draft, cachedAccount: cachedAccount, deadline: deadline, clock: ContinuousClock())
	}

	func notify<C: Clock<Duration>>(
		_ draft: NotificationDraft,
		cachedAccount: String?,
		deadline: C.Instant,
		clock: C
	) async throws(any Error) -> (accepted: NotificationAccepted, account: String) {
		let id = UUID().uuidString.lowercased()
		let now = Date.now
		let host = (server.host ?? "").lowercased()
		var account: String
		if let cachedAccount { account = cachedAccount } else { account = try await self.account().id }
		do {
			let request = try draft.request(account: account, server: host, id: id, now: now)
			return try await (notify(request, deadline: deadline, clock: clock), account)
		} catch CLIFailure.rejected(403, let error) where error?.error == "accountMismatch" && cachedAccount != nil {
			let current = try await self.account().id
			guard current != account else { throw CLIFailure.accountChanged }
			account = current
		}
		let request = try draft.request(account: account, server: host, id: id, now: now)
		return try await (notify(request, deadline: deadline, clock: clock), account)
	}

	func notify<C: Clock<Duration>>(
		_ request: NotificationRequest,
		deadline: C.Instant,
		clock: C
	) async throws(any Error) -> NotificationAccepted {
		var delay = Duration.milliseconds(500)
		while true {
			try Task.checkCancellation()
			guard clock.now < deadline else { throw CLIFailure.timedOut }
			do {
				return try await call(.POST, OwlPath.notifications, body: request, as: NotificationAccepted.self)
			} catch let failure as CLIFailure {
				let retryDelay: Duration
				switch failure {
				case .unreachable, .serverError, .timedOut: retryDelay = delay
				case .throttled(let retryAfter): retryDelay = max(delay, retryAfter ?? .zero)
				default: throw failure
				}
				guard clock.now.advanced(by: retryDelay) < deadline else { throw failure }
				try await clock.sleep(for: retryDelay)
				delay = min(delay * 2, .seconds(4))
			}
		}
	}

	func call<Body: Encodable, Response: Decodable>(
		_ method: HTTPMethod,
		_ path: String,
		body: Body?,
		as: Response.Type
	) async throws(any Error) -> Response {
		var request = HTTPClientRequest(url: server.absoluteString + path)
		request.method = method
		request.headers.add(name: "accept", value: "application/json")
		if let body {
			request.headers.add(name: "content-type", value: "application/json")
			request.body = try .bytes(ByteBuffer(bytes: OwlJSON.encoder().encode(body)))
		}
		let response: HTTPClientResponse
		let bytes: ByteBuffer
		do {
			response = try await execute(request)
			bytes = try await response.body.collect(upTo: 1024 * 1024)
		} catch  where Task.isCancelled {
			throw CancellationError()
		} catch let error as HTTPClientError where error == .invalidProxyResponse {
			// The local proxy refuses a CONNECT it cannot complete over the tailnet.
			throw CLIFailure.unreachable(server.host ?? server.absoluteString)
		} catch let error as HTTPClientError
			where error == .deadlineExceeded || error == .readTimeout || error == .connectTimeout
		{
			throw CLIFailure.timedOut
		} catch let error as HTTPClientError where error == .remoteConnectionClosed {
			throw CLIFailure.unreachable(server.host ?? server.absoluteString)
		} catch is NIOTooManyBytesError {
			throw CLIFailure.invalidResponse
		} catch is CancellationError {
			throw CancellationError()
		} catch {
			// Socket, DNS and TLS transport failures can arrive as several NIO error types.
			throw CLIFailure.unreachable(server.host ?? server.absoluteString)
		}
		let data = Data(bytes.readableBytesView)
		switch response.status.code {
		case 200..<300:
			do {
				return try OwlJSON.decoder().decode(Response.self, from: data)
			} catch {
				throw CLIFailure.invalidResponse
			}
		case 429:
			let retryAfter = response.headers.first(name: "retry-after").flatMap { Self.retryDelay($0) }
			throw CLIFailure.throttled(retryAfter: retryAfter)
		case 400..<500:
			let details: APIError?
			do { details = try OwlJSON.decoder().decode(APIError.self, from: data) } catch {
				// An HTML or empty rejection still has a meaningful HTTP status.
				details = nil
			}
			throw CLIFailure.rejected(status: response.status.code, details)
		default:
			throw CLIFailure.serverError(status: response.status.code)
		}
	}
	/// Retry-After permits either delta seconds or an HTTP date.
	static func retryDelay(
		_ value: String,
		now: Date = .now
	) -> Duration? {
		if !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }), let seconds = Int64(value) {
			return .seconds(min(seconds, 86_400))
		}
		// HTTP's IMF-fixdate has fixed English fields. Calendar avoids ICU-backed DateFormatter.
		let fields = value.split(separator: " ")
		guard fields.count == 6, fields[5] == "GMT",
			["Mon,", "Tue,", "Wed,", "Thu,", "Fri,", "Sat,", "Sun,"].contains(fields[0]),
			let day = Int(fields[1]), (1...31).contains(day),
			let year = Int(fields[3]), (0...9999).contains(year),
			let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
				.firstIndex(of: String(fields[2]))
		else { return nil }
		let timeFields = fields[4].split(separator: ":", omittingEmptySubsequences: false)
		let time = timeFields.compactMap { Int($0) }
		guard timeFields.count == 3, time.count == 3, (0...23).contains(time[0]), (0...59).contains(time[1]),
			(0...59).contains(time[2])
		else { return nil }
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		guard
			let date = calendar.date(
				from: DateComponents(
					year: year,
					month: month + 1,
					day: day,
					hour: time[0],
					minute: time[1],
					second: time[2]
				)
			), calendar.component(.year, from: date) == year,
			calendar.component(.month, from: date) == month + 1,
			calendar.component(.day, from: date) == day
		else { return nil }
		return .seconds(max(0, min(date.timeIntervalSince(now), 86_400)))
	}
}
