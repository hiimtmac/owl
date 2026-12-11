import ElementaryUI
import JavaScriptEventLoop

@main
struct OwlWeb {
	@MainActor
	static func main() {
		JavaScriptEventLoop.installGlobalExecutor()
		Application(SenderView()).mount(in: "#app")
	}
}
