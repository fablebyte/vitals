import AppKit

setvbuf(stdout, nil, _IONBF, 0)  // unbuffered: self-test logs must land live

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
