import AppKit

let app = NSApplication.shared
let model = AppModel()
app.delegate = model
app.setActivationPolicy(.regular)
app.run()
