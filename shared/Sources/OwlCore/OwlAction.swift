/// The operations an Owl capability grant can allow.
public enum OwlAction: String, Codable, Sendable, CaseIterable, Comparable {
	case register
	case send

	public static func < (lhs: Self, rhs: Self) -> Bool {
		allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
	}
}
