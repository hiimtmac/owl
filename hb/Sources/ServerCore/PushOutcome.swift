/// The outcome of submitting a push to its provider.
package enum PushOutcome: Sendable, Equatable {
	/// The provider accepted the request. Display on the phone is not confirmed.
	case accepted(messageID: String?)
	/// A temporary failure or an unknown outcome; submit again later.
	case retry(reason: String, minimumDelay: Double? = nil)
	/// A permanent failure. `retireToken` deletes the installation, as for `Unregistered`.
	case rejected(reason: String, retireToken: Bool)
}
