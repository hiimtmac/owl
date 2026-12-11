import OwlNative

public func beginNode(stateDirectory: String) throws {
	try beginOwlNode(stateDirectory: stateDirectory)
}

public func nodeStatus() throws -> String {
	try owlNodeStatus()
}

public func logoutNode() async throws {
	try await logoutOwlNode()
}

public func disconnectNode() async {
	await stopOwlNode()
}
