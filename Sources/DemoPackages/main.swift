import Foundation
import WifiCore

guard CommandLine.arguments.count == 2 else {
    print("Usage: swift run DemoPackages <folder>")
    exit(1)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for (name, draft) in try DemoData.packages() {
    let file = folder.appendingPathComponent(name + ".md"), text = Data(PackageExport.markdown(draft).utf8)
    try text.write(to: file)
    print("\(file.path), \(text.count / 1000) KB")
}
