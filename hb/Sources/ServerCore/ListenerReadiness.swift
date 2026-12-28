/// Publishes HTTPS readiness only after every required listener has bound.
actor ListenerReadiness {
	private var remaining: Int
	private let readiness: Readiness

	init(
		count: Int,
		readiness: Readiness
	) {
		remaining = count
		self.readiness = readiness
	}

	func didBind() {
		// The tailnet server reports each endpoint again when a node restart rebinds it.
		guard remaining > 0 else { return }
		remaining -= 1
		if remaining == 0 { readiness.serving(true) }
	}
}
