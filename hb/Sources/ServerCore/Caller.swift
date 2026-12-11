package import OwlCore

/// A caller the authorizer accepted: a person's node, with the actions their grants allow.
package struct Caller: Sendable, Equatable {
	/// The stable ownership key: the user's ID scoped to the configured tailnet. Display names,
	/// hostnames and anything in the request body are never ownership proof.
	package var owner: String
	package var loginName: String
	package var displayName: String
	package var hostname: String
	package var actions: Set<OwlAction>

	package func require(_ action: OwlAction) throws(OwlHTTPError) {
		guard actions.contains(action) else {
			throw .forbidden("Your Owl grant does not include the \(action.rawValue) action.")
		}
	}
}
