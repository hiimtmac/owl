/// The APNs environment an app build registers its token in. A token only works against the
/// environment it was issued for: development builds use the sandbox, TestFlight and App Store
/// builds use production.
public enum APNSEnvironment: String, Codable, Sendable, CaseIterable {
	case development
	case production
}
