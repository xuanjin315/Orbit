import AppKit

@main
enum OrbitMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = OrbitController()
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
