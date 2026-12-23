#if os(Linux)
import Foundation
import LoomTools

let arguments = Array(CommandLine.arguments.dropFirst())
let usage = "Usage: loomc new <screen|component|plugin> [path]"
if arguments == ["help"] || arguments == ["--help"] {
    print(usage)
} else if arguments.first == "new", (2...3).contains(arguments.count) {
    do {
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let paths = try LoomScaffold.create(kind: arguments[1], path: arguments.count == 3 ? arguments[2] : nil, in: directory)
        print("Created \(paths.map(\.path).joined(separator: ", "))")
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
} else {
    FileHandle.standardError.write(Data("\(usage)\n".utf8))
    exit(2)
}
#else
import LoomCommandLine

LoomCommandLine.main()
#endif
